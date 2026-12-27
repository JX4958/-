import { AppConst } from '../../common/AppConst';
import { AsyncLock, AuthExpiredException } from '../../common/ArkTypes';
import { AuthSystem, TicketResult, TicketState, probeTargets, serviceFor } from './AuthSystem';
import { CasSession } from './CasSession';
import { CookieStore } from '../net/CookieStore';
import { DiagLog } from '../../common/DiagLog';
import { Prefs } from '../../common/Prefs';
import { JwHttpClient, HttpResponse, defaultOpt, slowOpt, SessionBodyGuard } from '../net/HttpClient';

// 会话状态：ALIVE 120s 窗口、epoch 登出作废、每系统 Mutex + 3s 最小间隔。
export class SessionManager {
  private cookies: CookieStore;
  private client: JwHttpClient;
  private locks: Map<AuthSystem, AsyncLock> = new Map<AuthSystem, AsyncLock>();
  private lastAlive: Map<AuthSystem, number> = new Map<AuthSystem, number>();
  private lastTicketAt: Map<AuthSystem, number> = new Map<AuthSystem, number>();
  // 某个子系统被服务端判「要重新登录」后的冷却时间：冷却期内直接抛错，不再反复换票。
  // 关键是它只影响这一个子系统，不会把全局登录态翻成 false —— 否则 Index 收到
  // 只影响当前子系统，不清空全局登录态
  private deadUntil: Map<AuthSystem, number> = new Map<AuthSystem, number>();
  private epoch: number = 0;
  private loggedIn: boolean = false;
  // 正方(ZF)登录落地后从 Index.aspx?sid= 抓到的会话号，用于后续 ?sid= 抓页面。
  private zfSid: string = '';
  private sidLoad: (() => Promise<string>) | null = null;
  private sidSave: ((text: string) => Promise<void>) | null = null;
  private onState: ((loggedIn: boolean) => void) | null = null;

  constructor(cookies: CookieStore, client: JwHttpClient) {
    this.cookies = cookies;
    this.client = client;
    this.locks.set(AuthSystem.ZF, new AsyncLock());
    this.locks.set(AuthSystem.JWCXK, new AsyncLock());
    this.locks.set(AuthSystem.ZHXG, new AsyncLock());
  }

  setObserver(fn: (loggedIn: boolean) => void): void {
    this.onState = fn;
  }

  isLoggedIn(): boolean {
    return this.loggedIn;
  }

  setZfSid(sid: string): void {
    this.zfSid = sid;
    // 落盘：否则进程一退，下次启动就只剩 Cookie 没有 sid，等于要重新登录。
    if (this.sidSave !== null) {
      this.sidSave(sid);
    }
  }

  getZfSid(): string {
    return this.zfSid;
  }

  attachSidStorage(loadFn: () => Promise<string>, saveFn: (text: string) => Promise<void>): void {
    this.sidLoad = loadFn;
    this.sidSave = saveFn;
  }

  async restoreSid(): Promise<void> {
    if (this.sidLoad === null) {
      return;
    }
    try {
      const v: string = await this.sidLoad();
      if (v.length > 0) {
        this.zfSid = v.trim();
      }
    } catch (e) {
      // 读不到就当没有，走重新登录。
    }
  }

  // 是否还有可用的持久化凭据。冷启动据此决定「直接进主界面」还是「显示登录页」。
  hasCredentials(): boolean {
    if (this.zfSid.length > 0) {
      return true;
    }
    if (this.cookies.has('CASTGC')) {
      return true;
    }
    return this.cookies.hasSessionFor(AppConst.CAS_ORIGIN) ||
      this.cookies.hasSessionFor(AppConst.ZF_ORIGIN);
  }

  markInteractiveSuccess(): void {
    this.loggedIn = true;
    // 登录状态页「票根 · 预计还剩 N 天」要用到这次登录的时间点，落一份本地的
    Prefs.setNumber(Prefs.CAS_LOGIN_AT, Date.now());
    // 只把「交互式登录的那个系统」当成已建立。三个子系统各自的会话 Cookie 是分开的，
    // 请求实际拿到的是登录页（HTTP 200 + 6923 字节），页面就一直卡着或报「未获取学期」。
    this.markAlive(AuthSystem.ZF);
    this.deadUntil.clear();
    this.markAlive(AuthSystem.JWCXK);
    DiagLog.add('登录', '统一身份认证会话建立');
    if (this.onState !== null) {
      this.onState(true);
    }
  }

  // 服务端会自己重定向到 CAS 换 ticket 再跳回业务系统，同时把会话 Cookie 种进 CookieStore。
  async silentSso(system: AuthSystem): Promise<boolean> {
    if (!this.hasCredentials()) {
      return false;
    }    let url: string = '';
    if (system === AuthSystem.JWCXK) {
      url = AppConst.JWCXK_ORIGIN + '/student/sso/login';
    } else {
      url = serviceFor(system);
    }
    try {
      const opt = defaultOpt();
      opt.timeoutMs = 20000;
      const resp: HttpResponse = await this.client.get(url, opt);
      if (resp.code < 200 || resp.code >= 400) {
        return false;
      }
      const stillLogin: boolean = SessionBodyGuard.isJwcxkLoginPage(resp.body) ||
        SessionBodyGuard.isZfLoginExpired(resp.body);
      return !stillLogin;
    } catch (e) {
      return false;
    }
  }

  // 静默换票成功：只把该子系统标为可用，不当作「交互式登录」。
  // 用于已经在「我的」里完成统一身份认证、课表页只想复用票据的场景。
  markSilentSuccess(system: AuthSystem): void {
    this.deadUntil.delete(system);
    this.markAlive(system);
  }

  async logout(): Promise<void> {
    this.epoch++;
    this.loggedIn = false;
    DiagLog.add('登出', '主动退出，清空 Cookie 与 sid');
    this.setZfSid('');
    this.cookies.clear();
    await this.cookies.persist();
    this.lastAlive.clear();
    this.lastTicketAt.clear();
    if (this.onState !== null) {
      this.onState(false);
    }
  }

  // 冷启动预热：先给三个子系统各做一次静默换票，把各自的会话 Cookie 建立起来。
  // 不这么做的话，只有「交互式登录过的那一个系统」能用，课表／成绩／综测会一直显示未登录。
  async warmUp(): Promise<boolean> {
    if (!this.hasCredentials()) {
      return false;
    }
    const systems: AuthSystem[] = [AuthSystem.ZF, AuthSystem.JWCXK, AuthSystem.ZHXG];
    for (let i: number = 0; i < systems.length; i++) {
      try {
        await this.require(systems[i]);
      } catch (e) {
        // 单个子系统换票失败不影响其余系统，也不弹登录。
      }
    }
    return this.loggedIn;
  }

  async require(system: AuthSystem): Promise<void> {
    if (this.isAlive(system)) {
      return;
    }
    // 刚判过「要重新登录」的子系统，冷却期内不再发探测请求，直接让页面显示登录引导。
    if (this.recentlyDead(system)) {
      throw new AuthExpiredException(this.deadMessage(system));
    }
    try {
      await this.renew(system);
    } catch (e) {
      if (e instanceof AuthExpiredException) {
        // 已经进冷却就直接抛；否则按原逻辑再换一次票。
        if (this.recentlyDead(system)) {
          throw new AuthExpiredException(this.deadMessage(system));
        }
        await this.renew(system);
      } else {
        const wrapped: AuthExpiredException = new AuthExpiredException(
          e instanceof Error ? e.message : '会话换取失败');
        throw wrapped;
      }
    }
  }

  private recentlyDead(system: AuthSystem): boolean {
    const t: number = this.deadUntil.get(system) ?? 0;
    return Date.now() < t;
  }

  private deadMessage(system: AuthSystem): string {
    if (system === AuthSystem.JWCXK) {
      return '课表系统会话已失效，需要重新登录一次';
    }
    if (system === AuthSystem.ZHXG) {
      return '学工系统会话已失效，需要重新登录一次';
    }
    return '教务系统会话已失效，需要重新登录一次';
  }

  private async renew(system: AuthSystem): Promise<void> {
    const lock: AsyncLock | undefined = this.locks.get(system);
    if (lock === undefined) {
      return;
    }
    const capturedEpoch: number = this.epoch;
    await lock.run(async (): Promise<void> => {
      if (this.epoch !== capturedEpoch) {
        return;
      }
      if (this.isAlive(system)) {
        return;
      }
      const last: number = this.lastTicketAt.get(system) ?? 0;
      const wait: number = AppConst.TICKET_MIN_INTERVAL_MS - (Date.now() - last);
      if (wait > 0) {
        await new Promise<void>((resolve: () => void): void => {
          setTimeout(resolve, wait);
        });
      }
      // 先静默换票把会话 Cookie 建起来，再探测；否则课表/成绩一类子系统
      // 会因为缺自己的会话 Cookie 一直被当成「未登录」。
      await this.silentSso(system);
      const r: TicketResult = await this.requestTicket(system);
      this.lastTicketAt.set(system, Date.now());
      if (r.state === TicketState.Ticket) {
        if (this.epoch === capturedEpoch) {
          // 冷启动时 Cookie 还在、但进程内 loggedIn 还是 false：
          // 校园网慢的时候（单请求 10–60s）页面就一直卡在「正在读取…」。
          // 探测通过就等于会话有效，这里补上登录态并广播一次。
          const wasLoggedIn: boolean = this.loggedIn;
          this.loggedIn = true;
          this.markAlive(system);
          this.deadUntil.delete(system);
          if (!wasLoggedIn && this.onState !== null) {
            this.onState(true);
          }
          await this.verifyWithRetry(system, 3);
        }
      } else if (r.state === TicketState.NeedPassword || r.state === TicketState.NeedMfa) {
        // 只有这个子系统过期。不要动全局 loggedIn，也不要广播 —— 那会让 Index
        // 清空二级页栈，表现就是「打开课表页立刻被弹回上一页」。
        this.deadUntil.set(system, Date.now() + AppConst.REAUTH_COOLDOWN_MS);
        this.lastAlive.delete(system);
        DiagLog.add('会话', system.toString() + ' 需重新登录：' + r.detail);
        throw new AuthExpiredException(this.deadMessage(system));
      }
    });
  }

  // 各子系统「登录页」的真实特征。正方未登录会被 302 到 CasLogin.aspx；
  // 课表系统是树维，未登录落在统一身份认证表单（pwdFromId）；学工返回「用户未登录」。
  private static looksExpired(system: AuthSystem, body: string): boolean {
    if (system === AuthSystem.JWCXK) {
      return SessionBodyGuard.isJwcxkLoginPage(body);
    }
    if (system === AuthSystem.ZHXG) {
      return SessionBodyGuard.isZhxgUnauthorized(body) ||
        SessionBodyGuard.isZfLoginExpired(body);
    }
    return SessionBodyGuard.isZfLoginExpired(body) || body.indexOf('CasLogin.aspx') >= 0;
  }

  // 深路径探测：命中登录页特征即视为该子系统会话失效。
  private async requestTicket(system: AuthSystem): Promise<TicketResult> {
    const targets = probeTargets();
    let sawLogin: boolean = false;
    for (let i: number = 0; i < targets.length; i++) {
      if (targets[i].system !== system) {
        continue;
      }
      const url: string = targets[i].url;
      try {
        const opt = defaultOpt();
        opt.timeoutMs = 8000;
        const resp: HttpResponse = await this.client.get(url, opt);
        const expired: boolean = SessionManager.looksExpired(system, resp.body);
        if (!expired && resp.code >= 200 && resp.code < 400) {
          return {
            state: TicketState.Ticket, ticket: '', detail: '会话有效（探测）'
          };
        }
        sawLogin = true;
      } catch (e) {
        // 单个探测失败继续下一档。
      }
    }
    if (sawLogin) {
      return { state: TicketState.NeedPassword, ticket: '', detail: '会话已失效，需重新登录' };
    }
    return { state: TicketState.Transient, ticket: '', detail: '网络异常，稍后重试' };
  }

  private async verifyWithRetry(system: AuthSystem, times: number): Promise<void> {
    const url: string = serviceFor(system);
    for (let i: number = 0; i < times; i++) {
      const resp: HttpResponse = await this.client.get(url, slowOpt());
      SessionBodyGuard.assertAlive(resp.body, system);
      if (resp.code >= 200 && resp.code < 400) {
        return;
      }
    }
  }

  // 登录状态页用：最近一次复检时间（三套系统里最新的那次）
  lastVisitAt(): number {
    let t: number = 0;
    this.lastAlive.forEach((v: number): void => {
      if (v > t) {
        t = v;
      }
    });
    return t;
  }

  private isAlive(system: AuthSystem): boolean {    const t: number = this.lastAlive.get(system) ?? 0;
    return this.loggedIn && Date.now() - t < AppConst.ALIVE_WINDOW_MS;
  }

  private markAlive(system: AuthSystem): void {
    this.lastAlive.set(system, Date.now());
  }

  private markAliveAll(): void {
    this.markAlive(AuthSystem.ZF);
    this.markAlive(AuthSystem.JWCXK);
    this.markAlive(AuthSystem.ZHXG);
  }

  async onForeground(): Promise<void> {
    if (!this.loggedIn) {
      return;
    }
    try {
      await this.require(AuthSystem.ZF);
    } catch (e) {
      // 只标记当前子系统失效，不弹窗打断用户。
    }
  }
}
