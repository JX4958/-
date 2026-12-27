import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { image } from '@kit.ImageKit';
import { Theme, ThemeColors } from '../common/ThemeModel';
import { AppConst } from '../common/AppConst';
import { Router } from '../common/Router';
import { NoticeBar, fmtAgo } from '../common/UiKit';
import { DiagLog } from '../common/DiagLog';
import { BrowserUtil } from '../util/BrowserUtil';
import { LibicClient, LibicChallenge } from '../core/libic/LibicClient';
import { LibraryParser } from '../core/libic/LibraryParser';
import { LibraryStore, LibraryStatus, LibCampus } from '../core/libic/LibraryStore';
import { GlassPage } from '../common/GlassPage';

// ───────────────────── 图书馆（原生页，libic / Information Commons）─────────────────────
// 数据链路：LibicClient.ensureLogin() 走 CAS 自动换票 → auth/token 拿 token，
// 再 seatTreeRaw()（全馆空位 / 使用中）、reservationsRaw()（我的预约）两个接口直连；
// 两段响应合成后交给 LibraryParser.parse() 解析，成功写进 LibraryStore 供首页卡片复用。
// 拿不到票据或接口无数据时，明确写「未登录 / 暂不可用」，绝不编造数字。
// 「预约座位」「网页版」走应用内 ArkWeb 打开官方移动页，沿用 WebView 里的 CAS 登录态，
// 失败时再给系统浏览器兜底。

const LIBIC_MOBILE_HOME: string = 'https://libic.sicnu.edu.cn/mobile.html#/ic/home';
const LIBIC_MOBILE_RESERVE: string = 'https://libic.sicnu.edu.cn/mobile.html#/ic/reserveList';
// 走 LibicCasScreen（应用内 WebView 完成统一认证 / 多因子），完成后重跑自动换票。
// 另有 LibicLoginScreen 的「图书馆独立账号」链路，两个入口都要给，不能只让用户「去我的页登录」。
const LOGIN_HINT: string =
  '自动登录需要统一身份认证票据。点「统一身份认证登录」会在应用内打开学校 CAS 登录页（建议勾选信任此设备），' +
  '登录成功后自动同步票据并返回本页读取数据；也可用图书馆独立账号登录。';

interface LibNotice {
  uuid: string;
  title: string;
  date: string;
}

@Component
export struct LibraryPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State loading: boolean = false;
  @State loggedIn: boolean = false;
  @State err: string = '';
  // 数据是否成功读到（区分「没登录」和「登录了但今天没有空位」）
  @State hasData: boolean = false;
  @State freeTotal: number = 0;
  @State usedTotal: number = 0;
  @State reservationText: string = '';
  @State campuses: LibCampus[] = [];
  @State updatedAt: number = 0;
  // 当前读者（/account/info）与我的预约条数（/reserve/count）
  @State readerName: string = '';
  @State readerNo: string = '';
  @State reserveCount: number = 0;
  @State notices: LibNotice[] = [];
  @State noticeHint: string = '';
  @State view: 'home' | 'web' | 'login' = 'home';
  @State webUrl: string = '';
  @State webTitle: string = '';
  @State progress: number = 0;
  @State failed: boolean = false;
  // true 表示这个 Web 视图是为完成统一身份认证而开的，落地后要回灌 Cookie 并重试换票
  @State webForLogin: boolean = false;
  @State accountName: string = '';
  @State accountPwd: string = '';
  @State accountCode: string = '';
  @State accountBusy: boolean = false;
  @State accountErr: string = '';
  @State captchaHint: string = '';
  @State captcha: image.PixelMap | null = null;
  private publicKey: string = '';
  private nonceStr: string = '';
  // CAS WebView 落地判定：必须先进过 authserver 页，再回到 libic 域才算登录完成。
  // 否则 finalAddress 本身就在 libic 域，首次加载就会被误判成「已完成」。
  private casVisited: boolean = false;
  private loginFinishing: boolean = false;
  // 换票落地页地址 / 本次换票 uuid（网页里没抓到 token 时用它带 Cookie 再换一次）
  private landingUrl: string = '';
  private currentUuid: string = '';
  controller: webview.WebviewController = new webview.WebviewController();

  aboutToAppear(): void {
    this.loggedIn = LibicClient.hasSession();
    // 先把上次抓到的实时空位铺上，避免进来是一屏「—」；随后 load() 会覆盖成最新值。
    const cached: LibraryStatus | null = LibraryStore.status();
    if (cached !== null && cached.ok) {
      this.apply(cached);
    }
    LibraryStore.refreshIfStale();
    this.load();
    this.loadNotices();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  // 把 LibraryStatus 摊平成 @State 基本类型 / 数组，build() 里就不用到处判空了
  private apply(s: LibraryStatus): void {
    this.hasData = s.ok;
    this.freeTotal = s.freeTotal;
    this.usedTotal = s.usedTotal;
    this.reservationText = s.reservationText;
    this.campuses = s.campuses;
    this.updatedAt = s.updatedAt;
    this.readerName = s.readerName;
    this.readerNo = s.readerNo;
    this.reserveCount = s.reserveCount;
    if (s.readerName.length > 0) {
      this.loggedIn = true;
    }
  }

  // LibraryParser.parse 约定入参是几段响应拼在一起的合成对象：
  //   { seat: <seatMenu 的响应>, own: <reserve/endList 的响应>,
  //     count: <reserve/count 的响应>, acct: <account/info 的响应> }
  // 字段解析全在 LibraryParser 内用 Record<string, Object> 完成，这里只做合并。
  private mergeRaw(seat: string, resv: string, cnt: string, acct: string): string {
    const wrapper: Record<string, Object> = {};
    const put = (key: string, raw: string, label: string): void => {
      if (raw.length === 0) {
        return;
      }
      try {
        const v: Object = JSON.parse(raw) as Object;
        wrapper[key] = v;
      } catch (e) {
        DiagLog.add('图书馆', label + '响应不是合法 JSON');
      }
    };
    put('seat', seat, '座位');
    put('own', resv, '预约记录');
    put('count', cnt, '预约条数');
    put('acct', acct, '读者');
    return JSON.stringify(wrapper);
  }

  // 刷新 / 「去登录」共用：第一步就是 LibicClient.ensureLogin()（CAS 自动登录换 token）
  private async load(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    try {
      // 拉回应用侧，否则「网页版里已登录、原生接口仍 300」。
      await LibicClient.syncWebCookies();
      const ok: boolean = await LibicClient.ensureLogin();
      this.loggedIn = ok;
      if (!ok) {
        this.err = LOGIN_HINT;
        this.loading = false;
        return;
      }
      const seat: string = await LibicClient.seatMenuRaw();
      const resv: string = await LibicClient.reservationsRaw();
      const cnt: string = await LibicClient.reserveCountRaw();
      const acct: string = await LibicClient.accountRaw();
      const s: LibraryStatus = LibraryParser.parse(this.mergeRaw(seat, resv, cnt, acct));
      if (s.ok) {
        this.apply(s);
        LibraryStore.set(s);
        DiagLog.add('图书馆', '数据已更新：空位 ' + s.freeTotal + ' 使用中 ' + s.usedTotal);
      } else {
        // 保留上一次的缓存值不再覆盖，只明确提示本次没读到
        this.err = '暂不可用：图书馆接口没有返回可解析的空位 / 预约数据（可能登录态失效或接口调整）。';
        DiagLog.add('图书馆', '解析结果为空：seat 长度 ' + seat.length + ' resv 长度 ' + resv.length);
      }
    } catch (e) {
      this.err = '暂不可用：' + ((e instanceof Error) ? e.message : '读取失败');
      DiagLog.add('图书馆', '读取异常：' + ((e instanceof Error) ? e.message : ''));
    }
    this.loading = false;
  }

  // 首页下拉刷新：同时更新实时空位/预约数据和图书馆通知
  private async refreshHome(): Promise<void> {
    await this.load();
    await this.loadNotices();
  }

  // 公开可读，登录态没建立也先试一次；读不到明确提示，不编造通知。
  private async loadNotices(): Promise<void> {
    try {
      const raw: string = await LibicClient.noticesRaw();
      if (raw.length === 0) {
        this.noticeHint = '图书馆通知暂时读不到';
        return;
      }
      const root: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      let arr: Object[] | null = null;
      const d: Object | undefined = root['data'];
      if (d !== undefined && d !== null && Array.isArray(d)) {
        arr = d as Object[];
      } else if (d !== undefined && d !== null) {
        const rec: Record<string, Object> = d as Record<string, Object>;
        const l: Object | undefined = rec['list'];
        if (l !== undefined && l !== null && Array.isArray(l)) {
          arr = l as Object[];
        }
      }
      if (arr === null) {
        const l2: Object | undefined = root['list'];
        if (l2 !== undefined && l2 !== null && Array.isArray(l2)) {
          arr = l2 as Object[];
        }
      }
      if (arr === null) {
        this.noticeHint = '暂无图书馆通知';
        return;
      }
      const out: LibNotice[] = [];
      for (let i: number = 0; i < arr.length && out.length < 5; i++) {
        const rec: Record<string, Object> = arr[i] as Record<string, Object>;
        const n: LibNotice = {
          uuid: this.textOf(rec, ['uuid', 'id', 'sid']),
          title: this.textOf(rec, ['title', 'noticeTitle', 'name', 'subject']),
          date: this.textOf(rec, ['gmtCreate', 'noticeTime', 'createTime', 'publishedAt'])
        };
        if (n.title.length > 0) {
          out.push(n);
        }
      }
      this.notices = out;
      this.noticeHint = out.length === 0 ? '暂无图书馆通知' : '';
    } catch (e) {
      this.noticeHint = '图书馆通知暂时读不到';
    }
  }

  private textOf(o: Record<string, Object>, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = o[keys[i]];
      if (v !== undefined && v !== null && typeof v === 'string' && (v as string).length > 0) {
        return v as string;
      }
    }
    return '';
  }

  private freeText(): string {
    return this.hasData ? this.freeTotal.toString() : '—';
  }

  private usedText(): string {
    return this.hasData ? this.usedTotal.toString() : '—';
  }

  private resvText(): string {
    if (!this.hasData) {
      return '—';
    }
    if (this.reservationText.length > 0) {
      return this.reservationText;
    }
    return '0 条';
  }

  private goBack(): void {
    if (this.view !== 'home') {
      this.view = 'home';
      this.failed = false;
      this.webForLogin = false;
      return;
    }
    Router.back();
  }

  private onActionTap(): void {
    if (this.view === 'web') {
      this.failed = false;
      this.progress = 0;
      this.controller.refresh();
      return;
    }
    if (this.view === 'login') {
      this.refreshChallenge();
      return;
    }
    this.load();
  }

  private onSecondTap(): void {
    if (this.view === 'web') {
      if (this.webForLogin) {
        this.finishWebLogin();
      } else {
        this.copyLink();
      }
      return;
    }
    if (this.view === 'login') {
      this.view = 'home';
      this.load();
      return;
    }
    this.openWeb('图书馆 · 网页版', LIBIC_MOBILE_HOME);
  }

  private openWeb(title: string, url: string): void {
    this.webTitle = title;
    this.webUrl = url;
    this.progress = 0;
    this.failed = false;
    this.webForLogin = false;
    this.view = 'web';
    DiagLog.add('图书馆', '打开网页 ' + title);
  }

  // 完成统一认证 / 多因子，落地后回灌 Cookie 并重跑自动换票。不是打开 mobile.html 当登录页。
  private openCasWeb(url: string): void {
    this.webTitle = '统一身份认证登录';
    this.webUrl = url;
    this.progress = 0;
    this.failed = false;
    this.webForLogin = true;
    this.casVisited = false;
    this.loginFinishing = false;
    this.landingUrl = '';
    this.currentUuid = LibicClient.uuidFromUrl(url);
    this.view = 'web';
    DiagLog.add('图书馆', '打开 CAS 统一认证 ' +
      (url.indexOf('authserver.sicnu.edu.cn') >= 0 ? '(authserver)' : '(libic/address)'));
  }

  // 仍失败才落应用内 WebView，避免已经能静默登录还让用户多登一次。
  private async login(): Promise<void> {
    await this.load();
    if (this.loggedIn) {
      if (this.view !== 'home') {
        this.view = 'home';
        this.webForLogin = false;
      }
      return;
    }
    // 主动拿 auth/address 的 CAS 地址，不再退化成「打开图书馆官网」
    const url: string = await LibicClient.prepareCasUrl();
    this.openCasWeb(url);
  }

  private openAccountLogin(): void {
    this.view = 'login';
    this.accountErr = '';
    this.refreshChallenge();
  }

  private refreshChallenge(): void {
    this.captchaHint = '正在取验证码…';
    LibicClient.loadChallenge()
      .then((ch: LibicChallenge): void => {
        this.publicKey = ch.publicKey;
        this.nonceStr = ch.nonceStr;
        this.captcha = ch.captcha;
        this.captchaHint = ch.captcha === null ? '验证码还没有加载出来，点验证码图片重试。' : '';
        if (ch.publicKey.length === 0) {
          this.accountErr = '登录公钥暂时读不到，可改用统一身份认证登录';
        }
      })
      .catch((): void => {
        this.captchaHint = '验证码还没有加载出来，点验证码图片重试。';
      });
  }

  private submitAccount(): void {
    if (this.accountBusy) {
      return;
    }
    this.accountBusy = true;
    this.accountErr = '';
    const ch: LibicChallenge = {
      publicKey: this.publicKey,
      nonceStr: this.nonceStr,
      captcha: this.captcha
    };
    LibicClient.loginByAccount(this.accountName, this.accountPwd, this.accountCode, ch)
      .then((err: string): void => {
        this.accountBusy = false;
        if (err.length > 0) {
          this.accountErr = err;
          this.accountCode = '';
          this.refreshChallenge();
          return;
        }
        this.loggedIn = true;
        this.view = 'home';
        this.load();
      })
      .catch((): void => {
        this.accountBusy = false;
        this.accountErr = '登录失败，请重试或改用统一身份认证登录';
        this.refreshChallenge();
      });
  }

  // 逐跳判定 CAS 是否完成：先进过 authserver，再落到 libic 的换票页 /ic-web//auth/token?uuid=…
  // 注意：中间的 authcenter/doAuth?ticket=… 只是 CAS 回调，不是终点，
  // 早先把它当成功会提前收网，token 还没下发就回主页，于是永远「未登录」。
  private trackCasLanding(url: string): void {
    if (url.indexOf('authserver.sicnu.edu.cn') >= 0) {
      this.casVisited = true;
      return;
    }
    if (!this.casVisited || this.loginFinishing) {
      return;
    }
    if (url.indexOf('/auth/token') < 0) {
      return;
    }
    this.landingUrl = url;
    const u: string = LibicClient.uuidFromUrl(url);
    if (u.length > 0) {
      this.currentUuid = u;
    }
    this.loginFinishing = true;
    DiagLog.add('图书馆', '换票落地，读取 token 并同步会话');
    // 等 Set-Cookie 落盘再取一次，两拍同步
    setTimeout((): void => { this.finishWebLogin(); }, 900);
  }

  // 用户点「完成登录」：先从落地页把 token 抓出来（换票页本身就是 JSON），
  // 再回灌 Cookie，最后回原生页重跑自动登录。
  private finishWebLogin(): void {
    this.captureTokenFromPage()
      .then((t: string): void => {
        if (t.length > 0) {
          LibicClient.setToken(t);
          DiagLog.add('图书馆', '换票页已读到 token');
        }
        LibicClient.syncWebCookies()
          .then(async (): Promise<void> => {
            if (!LibicClient.hasSession()) {
              // 网页里 token 没显示出来（有的部署正文为空，token 只落在 Cookie 上）：
              // 用落地地址里的 uuid 带 ic-cookie 再换一次。
              const uuid: string = LibicClient.uuidFromUrl(this.landingUrl);
              const t2: string = await LibicClient.tokenByUuid(uuid.length > 0 ?
                uuid : this.currentUuid);
              if (t2.length > 0) {
                DiagLog.add('图书馆', '用落地 uuid 换到 token');
              }
            }
            this.afterWebLogin();
          })
          .catch((): void => { this.afterWebLogin(); });
      })
      .catch((): void => {
        LibicClient.syncWebCookies()
          .then((): void => { this.afterWebLogin(); })
          .catch((): void => { this.afterWebLogin(); });
      });
  }

  // 图书馆的换票页（/ic-web//auth/token?uuid=…）正文就是 token JSON，
  // 仅当正文确实是合法 JSON 且能解析出 token 时才采用，绝不把页面其它文字当凭据。
  private captureTokenFromPage(): Promise<string> {
    return new Promise<string>((resolve: (v: string) => void): void => {
      try {
        this.controller.runJavaScript(
          '((document.body && document.body.textContent) || (document.documentElement && document.documentElement.textContent) || "").trim()')
          .then((text: string): void => {
            const t: string = LibicClient.tokenFromJson(text);
            // 抓到 token 不记原文（凭据）；没抓到才记正文片段，用于判断是哪种返回
            DiagLog.add('图书馆', '换票页正文长度 ' + text.length + '，取到 token ' + (t.length > 0 ? '是' : '否') +
              (t.length > 0 ? '' : '：' + (text.length > 160 ? text.substring(0, 160) : text)));
            resolve(t);
          })
          .catch((): void => { resolve(''); });
      } catch (e) {
        resolve('');
      }
    });
  }

  private afterWebLogin(): void {
    // 已经抓到 token 就不要清（reset 会把它一起清掉并重新触发 30s 节流）；
    // 没抓到才清一次，让自动登录能立刻带着新 Cookie 重试。
    if (!LibicClient.hasSession()) {
      LibicClient.reset();
    }
    this.casVisited = false;
    this.loginFinishing = false;
    this.view = 'home';
    this.webForLogin = false;
    DiagLog.add('图书馆', '统一认证落地，重跑 CAS 自动换票');
    this.load();
  }

  private copyLink(): void {
    try {
      const data: pasteboard.PasteData =
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.webUrl);
      pasteboard.getSystemPasteboard().setDataSync(data);
      DiagLog.add('图书馆', '已复制地址');
    } catch (e) {
      // 剪贴板不可用时静默，不打断浏览
    }
  }

  private openInBrowser(): void {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      BrowserUtil.openLink(ctx, this.webUrl);
    } catch (e) {
      DiagLog.add('图书馆', '系统浏览器打开失败');
    }
  }

  private reloadWeb(): void {
    this.failed = false;
    this.progress = 0;
    try {
      this.controller.loadUrl(this.webUrl);
    } catch (e) {
      this.controller.refresh();
    }
  }

  @Builder
  statCell(label: string, value: string, big: boolean) {
    Column({ space: 6 }) {
      Text(value)
        .fontSize(big ? 26 : 13)
        .fontWeight(big ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(big ? this.theme().primary : this.theme().textPrimary)
        .maxLines(big ? 1 : 3)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .textAlign(TextAlign.Center)
      Text(label)
        .fontSize(11)
        .fontColor(this.theme().textSecondary)
        .textAlign(TextAlign.Center)
    }
    .layoutWeight(1)
    .height(88)
    .padding({ left: 6, right: 6, top: 12, bottom: 12 })
    .backgroundColor(this.theme().surface)
    .borderRadius(14)
    .justifyContent(FlexAlign.Center)
  }

  @Builder
  campusRow(c: LibCampus) {
    Column({ space: 2 }) {
      Row({ space: 10 }) {
        Text(c.name.length > 0 ? c.name : '未命名区域')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text('空位 ' + c.free + ' / 共 ' + c.total)
          .fontSize(12)
          .fontColor(this.theme().primary)
      }
      .width('100%')
      .padding({ top: 10, bottom: 6 })
      // 馆下具体区域：自习室 / 阅览室，各带空位与总数
      if (c.areas.length > 0) {
        ForEach(c.areas, (a: LibCampus, i: number): void => {
          Row({ space: 10 }) {
            Text(a.name)
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(a.free + ' / ' + a.total)
              .fontSize(11)
              .fontColor(a.free > 0 ? this.theme().textSecondary : this.theme().tabInactive)
          }
          .width('100%')
          .padding({ left: 14, top: 3, bottom: 3 })
        }, (a: LibCampus, i: number): string => 'libArea' + c.name + i + a.name)
      }
    }
    .width('100%')
  }

  @Builder
  homeBody() {
    Scroll() {
      Column({ space: 14 }) {
        Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
        if (this.err.length > 0) {
          NoticeBar({ text: this.err })
        }

        // 登录态 / 读取状态行
        Row({ space: 8 }) {
          if (this.loading) {
            LoadingProgress()
              .width(16)
              .height(16)
              .color(this.theme().primary)
            Text('正在登录图书馆并读取实时数据…')
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
          } else if (!this.loggedIn) {
            Text('未登录')
              .fontSize(12)
              .fontColor('#B23A3A')
            Text('首页数据暂不可用')
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
          } else {
            // 读者名 / 证号来自 /account/info，这比一句「已登录」有用得多
            Text(this.readerName.length > 0 ?
              ('已登录 · ' + this.readerName + (this.readerNo.length > 0 ? '（' + this.readerNo + '）' : '')) :
              (this.hasData ? '已登录 · 数据实时读取' : '已登录 · 暂不可用'))
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
              .layoutWeight(1)
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text('更新于 ' + fmtAgo(this.updatedAt))
              .fontSize(11)
              .fontColor(this.theme().tabInactive)
          }
        }
        .width('100%')

        // 三格数据：全馆空位 / 使用中 / 我的预约
        Row({ space: 10 }) {
          this.statCell('全馆空位', this.freeText(), true)
          this.statCell('使用中', this.usedText(), true)
          this.statCell('我的预约', this.resvText(), false)
        }
        .width('100%')

        // 预约走原生页（我的预约 / 选座 / 取消 / 提前结束），不再跳 mobile.html
        Button('预约座位', { type: ButtonType.Capsule })
          .width('100%')
          .height(44)
          .backgroundColor(this.theme().primary)
          .fontColor('#FFFFFF')
          .onClick((): void => { Router.push('library_reserve'); })

        // 各校区 / 区域空位明细（座位树里带名字的节点）
        if (this.hasData && this.campuses.length > 0) {
          Column({ space: 2 }) {
            Text('各区域空位')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().textSecondary)
              .width('100%')
              .margin({ bottom: 2 })
            ForEach(this.campuses, (c: LibCampus, i: number): void => {
              this.campusRow(c)
              if (i < this.campuses.length - 1) {
                Divider().color(this.theme().divider)
              }
            }, (c: LibCampus, i: number): string => 'libCampus' + i + c.name)
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.theme().surface)
          .borderRadius(16)
          .alignItems(HorizontalAlign.Start)
        }

        // 我的预约：一行摘要（房间 · 时段），点进原生预约页（可取消 / 提前结束）
        if (this.hasData && this.reservationText.length > 0) {
          Column({ space: 6 }) {
            Row() {
              Text('我的预约')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme().textSecondary)
                .layoutWeight(1)
              Text('查看 ›')
                .fontSize(12)
                .fontColor(this.theme().primary)
            }
            .width('100%')
            Text(this.reservationText)
              .fontSize(14)
              .fontColor(this.theme().textPrimary)
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.theme().surface)
          .borderRadius(16)
          .alignItems(HorizontalAlign.Start)
          .onClick((): void => { Router.push('library_reserve'); })
        }

        Column({ space: 4 }) {
          Row() {
            Text('图书馆通知')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().textSecondary)
              .layoutWeight(1)
            Text('刷新')
              .fontSize(12)
              .fontColor(this.theme().primary)
              .onClick((): void => { this.loadNotices(); })
          }
          .width('100%')
          if (this.notices.length === 0) {
            Text(this.noticeHint.length > 0 ? this.noticeHint : '图书馆还没有发布通知公告。')
              .fontSize(11)
              .fontColor(this.theme().textSecondary)
              .width('100%')
              .padding({ top: 6, bottom: 4 })
          } else {
            ForEach(this.notices, (n: LibNotice): void => {
              Row({ space: 8 }) {
                Image($rawfile('icons/book.svg'))
                  .width(20).height(20)
                  .objectFit(ImageFit.Contain)
                Column({ space: 2 }) {
                  Text(n.title.length > 0 ? n.title : '无标题通知')
                    .fontSize(12.5)
                    .fontColor(this.theme().textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (n.date.length > 0) {
                    Text(n.date)
                      .fontSize(10)
                      .fontColor(this.theme().textSecondary)
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
              }
              .width('100%')
              .padding({ top: 8, bottom: 8 })
              .onClick((): void => { this.openWeb('图书馆 · 网页版', LIBIC_MOBILE_HOME); })
            }, (n: LibNotice, i: number): string => 'libNotice' + i.toString() + n.uuid)
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor(this.theme().surface)
        .borderRadius(16)
        .alignItems(HorizontalAlign.Start)

        Button('打开图书馆网页版', { type: ButtonType.Capsule })
          .width('100%')
          .height(42)
          .backgroundColor(this.theme().surfaceAlt)
          .fontColor(this.theme().textPrimary)
          .onClick((): void => { this.openWeb('图书馆 · 网页版', LIBIC_MOBILE_HOME); })

        // 「登录」(图书馆独立账号)。自动登录失败时这两个入口都在，不只给一个刷新按钮。
        if (!this.loggedIn) {
          Column({ space: 10 }) {
            Text('登录方式')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().textSecondary)
              .width('100%')
            Button('统一身份认证登录', { type: ButtonType.Capsule })
              .width('100%')
              .height(44)
              .backgroundColor(this.theme().surfaceAlt)
              .fontColor(this.theme().primary)
              .onClick((): void => { this.login(); })
            Button('图书馆账号登录', { type: ButtonType.Capsule })
              .width('100%')
              .height(44)
              .backgroundColor(this.theme().primary)
              .fontColor('#FFFFFF')
              .onClick((): void => { this.openAccountLogin(); })
            Text('图书馆独立账号，默认密码为身份证后 6 位；自动登录首次可能需要验证。')
              .fontSize(11)
              .fontColor(this.theme().textSecondary)
              .width('100%')
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.theme().surface)
          .borderRadius(16)
          .alignItems(HorizontalAlign.Start)
        }
      }
      .width('100%')
      .justifyContent(FlexAlign.Start)
      .padding({left: 16, right: 16, bottom: 24})
    }.align(Alignment.Top)
    .edgeEffect(EdgeEffect.None)
    .onScrollEdge((side: Edge) => {
      if (side === Edge.End) {
        AppStorage.setOrCreate('edgeSquash', 0.962);
        animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
          AppStorage.setOrCreate('edgeSquash', 1);
        });
      }
    })
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  // 口令按 LibicCrypto 用 login/publicKey 的 RSA 公钥加密，验证码来自 captcha?t=。
  @Builder
  loginBody() {
    Scroll() {
      Column({ space: 14 }) {
        Text('图书馆登录')
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
          .width('100%')
        Text('座位预约账号')
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .width('100%')

        TextInput({ placeholder: '请输入学号', text: this.accountName })
          .width('100%')
          .height(46)
          .backgroundColor(this.theme().surface)
          .borderRadius(12)
          .onChange((v: string): void => { this.accountName = v; })

        TextInput({ placeholder: '请输入密码（默认身份证后 6 位）', text: this.accountPwd })
          .width('100%')
          .height(46)
          .type(InputType.Password)
          .backgroundColor(this.theme().surface)
          .borderRadius(12)
          .onChange((v: string): void => { this.accountPwd = v; })

        Row({ space: 10 }) {
          TextInput({ placeholder: '请输入验证码', text: this.accountCode })
            .layoutWeight(1)
            .height(46)
            .backgroundColor(this.theme().surface)
            .borderRadius(12)
            .onChange((v: string): void => { this.accountCode = v; })
          if (this.captcha !== null) {
            Image(this.captcha as image.PixelMap)
              .width(100)
              .height(42)
              .objectFit(ImageFit.Fill)
              .borderRadius(6)
              .onClick((): void => { this.refreshChallenge(); })
          } else {
            Text('重试 / 换一张')
              .fontSize(11)
              .fontColor(this.theme().primary)
              .width(100)
              .height(42)
              .textAlign(TextAlign.Center)
              .backgroundColor(this.theme().surface)
              .borderRadius(6)
              .onClick((): void => { this.refreshChallenge(); })
          }
        }
        .width('100%')

        Text(this.captchaHint.length > 0 ? this.captchaHint :
          '看不清验证码？点击图片换一张。登录失败后旧验证码会作废，需要重新取图。')
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .width('100%')

        if (this.accountErr.length > 0) {
          NoticeBar({ text: this.accountErr })
        }

        Button(this.accountBusy ? '登录中…' : '登录', { type: ButtonType.Capsule })
          .width('100%')
          .height(44)
          .enabled(!this.accountBusy)
          .backgroundColor(this.theme().primary)
          .fontColor('#FFFFFF')
          .onClick((): void => { this.submitAccount(); })

        Button('统一身份认证登录', { type: ButtonType.Capsule })
          .width('100%')
          .height(44)
          .backgroundColor(this.theme().surfaceAlt)
          .fontColor(this.theme().primary)
          .onClick((): void => { this.login(); })

        Text('进入图书馆时自动用统一认证静默登录；会话由独立 ic-cookie 保存。' +
          '账号登录失败时请改用统一身份认证登录。')
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .width('100%')
      }
      .width('100%')
      // 内容从页头下方第一条开始依次往下排，绝不允许在顶部留出一大片空白
      .justifyContent(FlexAlign.Start)
      .padding({ left: 16, right: 16, top: 8, bottom: 28 })
    }.align(Alignment.Top)
    .edgeEffect(EdgeEffect.None)
    .onScrollEdge((side: Edge) => {
      if (side === Edge.End) {
        AppStorage.setOrCreate('edgeSquash', 0.962);
        animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
          AppStorage.setOrCreate('edgeSquash', 1);
        });
      }
    })
    .layoutWeight(1)
    .align(Alignment.Top)
    .scrollBar(BarState.Off)
  }

  @Builder
  webBody() {
    if (this.failed) {
      Column({ space: 12 }) {
        Text('页面没有打开')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
        Text('检查网络后重试，或改用系统浏览器打开官方页。')
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .textAlign(TextAlign.Center)
        Button('重试', { type: ButtonType.Capsule })
          .width('80%')
          .height(40)
          .backgroundColor(this.theme().primary)
          .fontColor('#FFFFFF')
          .onClick((): void => { this.reloadWeb(); })
        Button('在系统浏览器打开', { type: ButtonType.Capsule })
          .width('80%')
          .height(40)
          .backgroundColor(this.theme().surfaceAlt)
          .fontColor(this.theme().textPrimary)
          .onClick((): void => { this.openInBrowser(); })
      }
      .width('100%')
      .layoutWeight(1)
      .justifyContent(FlexAlign.Center)
      .padding(24)
    } else {
      Stack() {
        Web({ src: this.webUrl, controller: this.controller })
          .width('100%')
          .height('100%')
          .domStorageAccess(true)
          .javaScriptAccess(true)
          .mixedMode(MixedMode.All)
          .fileAccess(false)
          .userAgent(AppConst.UA_MOBILE)
          .onProgressChange((e: OnProgressChangeEvent): void => {
            this.progress = e.newProgress;
          })
          // onLoadIntercept 能拿到 302 的每一跳，onPageEnd 兜底 SPA 导航。
          .onLoadIntercept((e: OnLoadInterceptEvent): boolean => {
            if (this.webForLogin) {
              this.trackCasLanding(e.data.getRequestUrl());
            }
            return false;
          })
          .onPageEnd((e: OnPageEndEvent): void => {
            this.progress = 100;
            if (this.webForLogin) {
              this.trackCasLanding(e.url);
            }
          })
          .onErrorReceive((e: OnErrorReceiveEvent): void => {
            if (e.request.isMainFrame()) {
              this.failed = true;
              DiagLog.add('图书馆', '网页失败 ' + e.error.getErrorCode());
            }
          })

        // 明确告诉用户这不是图书馆官网，而是学校 CAS 登录页，且完成后会自动返回
        if (this.webForLogin) {
          Text('学校统一身份认证 · 登录成功后自动返回并同步')
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 6, bottom: 6 })
            .backgroundColor(this.theme().surfaceAlt)
            .position({ x: 0, y: 0 })
            .hitTestBehavior(HitTestMode.None)
        }

        if (this.progress < 100) {
          Column() {
            LoadingProgress()
              .width(32)
              .height(32)
              .color(this.theme().primary)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
          .hitTestBehavior(HitTestMode.None)
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      fixedHead: this.view !== 'home',
      underBar: false,
      title: this.view === 'web' ? this.webTitle : (this.view === 'login' ? '图书馆登录' : '图书馆'),
      // 首页不再放右上角刷新，改为下拉刷新；网页版刷新网页、登录页换验证码仍保留
      actionLabel: this.view === 'web' ? '刷新' : (this.view === 'login' ? '换验证码' : ''),
      actionEnabled: this.view === 'home' ? !this.loading : true,
      pullEnabled: this.view === 'home',
      pull: (done: () => void): void => {
        if (this.view !== 'home') {
          done();
          return;
        }
        this.refreshHome().then((): void => { done(); }).catch((): void => { done(); });
      },
      secondLabel: this.view === 'web' ? (this.webForLogin ? '完成登录' : '复制') :
        (this.view === 'login' ? '返回' : '网页版'),
      onBack: (): void => { this.goBack(); },
      onAction: (): void => { this.onActionTap(); },
      onSecond: (): void => { this.onSecondTap(); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      if (this.view === 'web') {
        this.webBody()
      } else if (this.view === 'login') {
        this.loginBody()
      } else {
        this.homeBody()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme().bg)
  }
}
