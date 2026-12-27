import { AppState } from '../../common/AppState';
import { AppConst } from '../../common/AppConst';
import { CookieStore } from '../net/CookieStore';
import { HttpResponse, defaultOpt, slowOpt, RequestOpt } from '../net/HttpClient';
import { DiagLog } from '../../common/DiagLog';
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { image } from '@kit.ImageKit';

//   1) LibicStatusRepository.restoreSessionIfNeeded：先用 ic-cookie 调 auth/userInfo 复检
//   2) LibicAutoLogin.hasCasTicket：CASTGC（authserver.sicnu.edu.cn，Path=/authserver，Secure）
//      —— 只按域名根路径取 Cookie 会漏掉它，必须「深路径 + origin」两档探测
//   4) 手动跟随 302（cas hop#N / Location / reAuthCheck）
//   5) /auth/token → data.token；随后校验 ic-cookie 已建立（换票成功 ≠ 登录成功）
//   6) auth/userInfo；业务接口统一带 header token / lan:1 / Accept: application/json
//   7) 无票 / 需多因子 → LibicAutoLoginResult.NeedManual(url, reason) → LibicCasScreen
//      应用内 WebView 完成统一认证 → 重跑 1~6
//   8) 另一条手动链路：login/publicKey + captcha?t= + RSA/ECB/PKCS1Padding → login/user
//
// 平台差异：系统 http 自动跟随 302 且不暴露逐跳 Location，无法逐跳处理
// 兜底），完成后用 WebCookieBridge 把 CASTGC / ic-cookie 回灌，再在应用侧换 token。

const LIBIC: string = 'https://libic.sicnu.edu.cn';
const API: string = LIBIC + '/ic-web';
const LIBIC_UA: string =
  'Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0 Mobile Safari/537.36';
// CASTGC=...; Path=/authserver; Secure —— 深路径探测才取得到
const CAS_DEEP: string = AppConst.CAS_ORIGIN + '/authserver/';

type Raw = Record<string, Object>;

export interface LibicChallenge {
  publicKey: string;
  nonceStr: string;
  captcha: image.PixelMap | null;
}

// 对象字面量赋给 Record<string, Object>，必须有具名 interface。
interface LoginPayload {
  logonName: string;
  password: string;
  captcha: string;
  consoleType: number;
}

export class LibicClient {
  private static token: string = '';
  private static ticketWarned: boolean = false;
  private static blockedUntil: number = 0;
  private static lastSync: number = 0;
  private static manualUrl: string = '';
  // auth/address 返回的 toLoginPage 地址里带一次性的 uuid，换 token 必须带同一个 uuid
  private static casUuid: string = '';
  private static user: string = '';

  static hasToken(): boolean {
    return LibicClient.token.length > 0;
  }

  // 登录态有两种形态：header token，或者 CAS 走完后服务端发的 ic-cookie / 名为 token 的 Cookie。
  // 所以判断「是否已登录」不能只看 token，否则 UI 会一直喊「去登录」。
  static hasSession(): boolean {
    if (LibicClient.token.length > 0) {
      return true;
    }
    const store: CookieStore = AppState.get().cookies;
    return store.has('ic-cookie') || store.valueOf('token').length > 8;
  }

  // auth/address 的正确调用式（来自图书馆手机端自身发出的请求，不是猜的）：
  //   GET /ic-web/auth/address?finalAddress=<encodeURI(libic原文地址)>/mobile.html#/&manager=false&consoleType=4
  // 少 finalAddress 时服务端直接回 {"code":500,"message":"系统繁忙，请稍后重试"}，
  // 这就是「自动登录永远拿不到 CAS 地址」的根因。
  private static addressUrl(): string {
    const finalAddress: string = encodeURIComponent(LIBIC + '/mobile.html#/');
    return API + '/auth/address?finalAddress=' + finalAddress + '&manager=false&consoleType=4';
  }

  static tokenValue(): string {
    return LibicClient.token;
  }

  static userName(): string {
    return LibicClient.user;
  }

  static setToken(t: string): void {
    LibicClient.token = t;
    LibicClient.blockedUntil = 0;
    LibicClient.ticketWarned = false;
  }

  static reset(): void {
    LibicClient.token = '';
    LibicClient.blockedUntil = 0;
    LibicClient.ticketWarned = false;
  }

  // 在里面登录既拿不到 authserver 域的 CASTGC，也不会触发应用侧换票 ——「登录了也没用」。
  // 现在兜底改成「CAS 登录 + service 指回 libic」：CAS 成功后浏览器带 ST 跳回 libic
  // 域并下发 ic-cookie，应用侧同步 Cookie 后就能直接换 token。
  static manualCasUrl(): string {
    if (LibicClient.manualUrl.length > 0) {
      return LibicClient.manualUrl;
    }
    return AppConst.CAS_ORIGIN + '/authserver/login?service=' +
      encodeURIComponent(LIBIC + '/mobile.html#/ic/home');
  }

  // 点「统一身份认证登录」时先主动取一次 auth/address，拿它返回的 finalAddress
  // 时 ensureLogin 会提前返回，auth/address 根本没被调用，于是永远退化成官网地址。
  static async prepareCasUrl(): Promise<string> {
    const addr: string = await LibicClient.casAddress();
    if (addr.length > 0) {
      LibicClient.manualUrl = addr;
      return addr;
    }
    return LibicClient.manualCasUrl();
  }

  private static headers(): Map<string, string> {
    const h: Map<string, string> = new Map<string, string>();
    h.set('lan', '1');
    h.set('Accept', 'application/json');
    h.set('Content-Type', 'application/json; charset=utf-8');
    if (LibicClient.token.length > 0) {
      h.set('token', LibicClient.token);
    }
    return h;
  }

  private static opt(withCookies: boolean): RequestOpt {
    const o: RequestOpt = slowOpt();
    o.withCookies = withCookies;
    o.ua = LIBIC_UA;
    o.headers = LibicClient.headers();
    return o;
  }

  // 全局 CAS 登录成功后 CASTGC 落在 /authserver；libic 的 ic-cookie 落在 libic 域。
  static async syncWebCookies(): Promise<void> {
    const urls: string[] = [
      CAS_DEEP,
      AppConst.CAS_ORIGIN + '/',
      LIBIC + '/ic-web/',
      LIBIC + '/mobile.html',
      LIBIC + '/'
    ];
    const bridge = AppState.get().webBridge;
    for (let i: number = 0; i < urls.length; i++) {
      await bridge.syncFromWeb(urls[i]);
    }
  }

  private static str(o: Raw, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = o[keys[i]];
      if (v !== undefined && v !== null && typeof v === 'string' && (v as string).length > 0) {
        return v as string;
      }
    }
    return '';
  }

  // 网页视图里 CAS 落地后，用落地地址里的 uuid 再换一次 token。
  // 这时 ic-cookie 已由 libic 域下发，Cookie 只打给 libic 同一域，不涉及跨域跳转，
  // 所以这一跳在鸿蒙 http 上是可靠的（不像 authserver 那一跳拿不到 Cookie）。
  static async tokenByUuid(uuid: string): Promise<string> {
    if (uuid.length === 0) {
      return '';
    }
    const urls: string[] = [
      LIBIC + '/ic-web//auth/token?uuid=' + uuid,
      API + '/auth/token?uuid=' + uuid
    ];
    const c = AppState.get().client;
    for (let i: number = 0; i < urls.length; i++) {
      try {
        const resp: HttpResponse = await c.get(urls[i], LibicClient.opt(true));
        DiagLog.add('图书馆', 'auth/token(uuid) → ' + resp.code + ' 长度 ' + resp.body.length);
        const t: string = LibicClient.tokenFromJson(resp.body);
        if (t.length > 0) {
          LibicClient.token = t;
          return t;
        }
      } catch (e) {
        // 换下一个
      }
    }
    return '';
  }

  // 从换票地址 / redirectUrl 参数里取 uuid
  static uuidFromUrl(url: string): string {
    return LibicClient.uuidOf(url);
  }

  // 图书馆移动端请求链路
  //   auth/address(带 finalAddress/manager/consoleType) → 得到 toLoginPage 地址（内含一次性 uuid）
  //   GET 该地址 → 未登录时 302 到 authserver CAS；已登录/刚登完则落到 /auth/token?uuid=…
  //   落到 auth/token 的响应就是 token JSON（或服务器同时下发 ic-cookie）
  // 早先直接 POST /auth/token 一定是 405，这条链路根本没被走通。
  static async ensureLogin(): Promise<boolean> {
    const store: CookieStore = AppState.get().cookies;
    if (LibicClient.token.length > 0) {
      const alive: boolean = await LibicClient.fetchUserInfo();
      if (alive) {
        return true;
      }
      LibicClient.token = '';
    }

    // ① 会话 Cookie 优先：网页里走完 CAS 后，登录态就落在 ic-cookie 上，
    //    这时 auth/userInfo 一次就能确认（不需要再回 authserver 那一跳）。
    const ct: string = store.valueOf('token');
    if (ct.length > 8) {
      LibicClient.token = ct;
    }
    if (store.has('ic-cookie') || ct.length > 8) {
      const alive: boolean = await LibicClient.fetchUserInfo();
      if (alive) {
        DiagLog.add('图书馆', 'ic-cookie 会话可用' + (LibicClient.token.length > 0 ? '（已取到 token）' : ''));
        return true;
      }
    }

    if (Date.now() < LibicClient.blockedUntil) {
      return false;
    }

    // ② WebView 里刚登录完、Cookie 还没回灌的情况（CASTGC / ic-cookie 尤其容易漏）
    if (Date.now() - LibicClient.lastSync > 3000) {
      LibicClient.lastSync = Date.now();
      await LibicClient.syncWebCookies();
      if (store.has('CASTGC') && !LibicClient.ticketWarned) {
        DiagLog.add('图书馆', '已从 WebView 补回 CAS 票据 CASTGC');
      }
    }
    if (store.has('ic-cookie')) {
      const alive: boolean = await LibicClient.fetchUserInfo();
      if (alive) {
        DiagLog.add('图书馆', '补回 ic-cookie 后可读会话');
        return true;
      }
    }

    // ③ auth/address → toLoginPage 地址 + 本次 uuid
    const cas: string = await LibicClient.casAddress();
    if (cas.length === 0) {
      LibicClient.blockedUntil = Date.now() + 30000;
      return false;
    }
    LibicClient.manualUrl = cas;

    // ④ 带 Cookie 跑这条链。CASTGC 在 CookieStore 里时这一步就能静默换到票。
    try {
      const o: RequestOpt = defaultOpt();
      o.timeoutMs = 25000;
      o.ua = LIBIC_UA;
      o.withCookies = true;
      o.headers = LibicClient.headers();
      const resp: HttpResponse = await AppState.get().client.get(cas, o);
      DiagLog.add('图书馆', 'CAS 链落地 ' + resp.code + ' 长度 ' + resp.body.length);
      const t: string = LibicClient.tokenFromJson(resp.body);
      if (t.length > 0) {
        LibicClient.token = t;
        DiagLog.add('图书馆', 'CAS 链已换到 token');
        await LibicClient.syncWebCookies();
        await LibicClient.fetchUserInfo();
        return true;
      }
      if (LibicClient.looksLikeLoginPage(resp.body)) {
        DiagLog.add('图书馆', 'CAS 回到登录页，需在应用内完成统一认证');
        LibicClient.blockedUntil = Date.now() + 30000;
        return false;
      }
    } catch (e) {
      DiagLog.add('图书馆', 'CAS 链请求失败：' + ((e instanceof Error) ? e.message : ''));
    }

    // ⑤ 用 uuid 换 token（/ic-web/auth/token?uuid=…，GET）
    if (await LibicClient.fetchToken()) {
      await LibicClient.syncWebCookies();
      await LibicClient.fetchUserInfo();
      return true;
    }

    // ⑥ 服务器只认 ic-cookie 时，会话仍然可用
    if (store.has('ic-cookie')) {
      const alive: boolean = await LibicClient.fetchUserInfo();
      if (alive) {
        DiagLog.add('图书馆', 'ic-cookie 会话可用');
        return true;
      }
    }
    LibicClient.blockedUntil = Date.now() + 30000;
    return false;
  }

  private static looksLikeLoginPage(body: string): boolean {
    if (body.length === 0) {
      return false;
    }
    return body.indexOf('/authserver/login') >= 0 ||
      body.indexOf('reAuthCheck') >= 0 ||
      body.indexOf('pwdEncryptSalt') >= 0 ||
      body.indexOf('统一身份认证登录') >= 0;
  }

  // 换票接口是 GET /ic-web/auth/token?uuid=…（POST 一定 405），uuid 来自 auth/address。
  private static async fetchToken(): Promise<boolean> {
    if (LibicClient.casUuid.length === 0) {
      return false;
    }
    const urls: string[] = [
      // 服务器 auth/address 给的 redirectUrl 就是 //auth/token 的双斜杠形态
      LIBIC + '/ic-web//auth/token?uuid=' + LibicClient.casUuid,
      API + '/auth/token?uuid=' + LibicClient.casUuid
    ];
    const c = AppState.get().client;
    for (let i: number = 0; i < urls.length; i++) {
      try {
        const resp: HttpResponse = await c.get(urls[i], LibicClient.opt(true));
        // token 是凭据，日志只记状态码与长度，不记响应原文
        DiagLog.add('图书馆', 'auth/token(GET uuid) → ' + resp.code + ' 长度 ' + resp.body.length);
        const t: string = LibicClient.tokenFromJson(resp.body);
        if (t.length > 0) {
          LibicClient.token = t;
          return true;
        }
      } catch (e) {
        // 换下一个
      }
    }
    return false;
  }

  // auth/address：必须带 finalAddress / manager / consoleType 三个参数，否则 500 系统繁忙。
  // data 是一条 toLoginPage 地址，形如
  //   https://libic.sicnu.edu.cn/authcenter/toLoginPage?redirectUrl=…%2Fauth%2Ftoken%3Fuuid%3D<32位>&extInfo=<32位>
  // 里面的 uuid 就是这次换票的凭据，必须记下来给 fetchToken 用。
  private static async casAddress(): Promise<string> {
    const c = AppState.get().client;
    try {
      const resp: HttpResponse = await c.get(LibicClient.addressUrl(), LibicClient.opt(true));
      DiagLog.addPage('图书馆', 'auth/address → ' + resp.code, resp.body);
      const url: string = LibicClient.parseAddress(resp.body);
      if (url.length > 0) {
        LibicClient.casUuid = LibicClient.uuidOf(url);
        return url;
      }
      DiagLog.add('图书馆', 'auth/address 没有给出 CAS 地址：' + LibicClient.shortBody(resp.body));
    } catch (e) {
      DiagLog.add('图书馆', 'auth/address 失败：' + ((e instanceof Error) ? e.message : ''));
    }
    return '';
  }

  private static shortBody(body: string): string {
    return body.length > 120 ? body.substring(0, 120) : body;
  }

  private static uuidOf(url: string): string {
    const marks: string[] = ['uuid%3D', 'uuid='];
    for (let i: number = 0; i < marks.length; i++) {
      const at: number = url.indexOf(marks[i]);
      if (at < 0) {
        continue;
      }
      const rest: string = url.substring(at + marks[i].length);
      const amp: number = rest.indexOf('&');
      const val: string = amp < 0 ? rest : rest.substring(0, amp);
      if (val.length >= 20) {
        return val;
      }
    }
    return '';
  }

  private static parseAddress(body: string): string {
    try {
      const r: Raw = JSON.parse(body) as Raw;
      const d: Object | undefined = r['data'];
      if (d !== undefined && d !== null) {
        if (typeof d === 'string') {
          return LibicClient.httpUrl(d as string);
        }
        const rec: Raw = d as Raw;
        const keys: string[] = ['finalAddress', 'address', 'url', 'casUrl', 'loginUrl'];
        for (let i: number = 0; i < keys.length; i++) {
          const v: Object | undefined = rec[keys[i]];
          if (v !== undefined && v !== null && typeof v === 'string') {
            const s: string = LibicClient.httpUrl(v as string);
            if (s.length > 0) {
              return s;
            }
          }
        }
      }
      const top: Raw = r;
      const keys2: string[] = ['finalAddress', 'address', 'url'];
      for (let i: number = 0; i < keys2.length; i++) {
        const v: Object | undefined = top[keys2[i]];
        if (v !== undefined && v !== null && typeof v === 'string') {
          const s: string = LibicClient.httpUrl(v as string);
          if (s.length > 0) {
            return s;
          }
        }
      }
      return '';
    } catch (e) {
      return '';
    }
  }

  private static httpUrl(s: string): string {
    return s.startsWith('http://') || s.startsWith('https://') ? s : '';
  }

  // token 可能出现在 data（字符串或 {token}）、也可能在顶层 token 字段。
  // 换票页、userInfo 页、WebView 里抓到的 JSON 都用这一个解析器。
  static tokenFromJson(body: string): string {
    if (body.length === 0) {
      return '';
    }
    try {
      const r: Raw = JSON.parse(body) as Raw;
      const d: Object | undefined = r['data'];
      if (d !== undefined && d !== null) {
        if (typeof d === 'string') {
          return (d as string).length > 8 ? d as string : '';
        }
        const rec: Raw = d as Raw;
        const t: Object | undefined = rec['token'];
        if (t !== undefined && t !== null && typeof t === 'string' && (t as string).length > 0) {
          return t as string;
        }
      }
      const t2: Object | undefined = r['token'];
      if (t2 !== undefined && t2 !== null && typeof t2 === 'string' && (t2 as string).length > 0) {
        return t2 as string;
      }
      return '';
    } catch (e) {
      return '';
    }
  }

  // data 为空 / 明确「用户未登录」都判未登录；同时把 data.token 收下来（有的部署只在这里给 token）。
  private static async fetchUserInfo(): Promise<boolean> {
    const urls: string[] = [LIBIC + '/auth/userInfo', API + '/auth/userInfo'];
    const c = AppState.get().client;
    for (let i: number = 0; i < urls.length; i++) {
      try {
        const resp: HttpResponse = await c.get(urls[i], LibicClient.opt(true));
        DiagLog.add('图书馆', 'auth/userInfo → ' + resp.code + ' 长度 ' + resp.body.length);
        if (resp.body.indexOf('用户未登录') >= 0 || resp.code === 401 || resp.code === 404) {
          continue;
        }
        const r: Raw = JSON.parse(resp.body) as Raw;
        const d: Object | undefined = r['data'];
        if (d === undefined || d === null) {
          DiagLog.add('图书馆', 'userInfo 无数据：' + LibicClient.shortBody(resp.body));
          continue;
        }
        if (typeof d === 'string') {
          continue;
        }
        const rec: Raw = d as Raw;
        const name: string = LibicClient.str(rec, ['trueName', 'logonName', 'accNo', 'name', 'userName']);
        if (name.length > 0) {
          LibicClient.user = name;
        }
        const tk: string = LibicClient.str(rec, ['token']);
        if (tk.length > 0) {
          LibicClient.token = tk;
        }
        return true;
      } catch (e) {
        // 换下一个
      }
    }
    return false;
  }

  // /seatMenu 是首页那块「全馆空位 / 使用中」真正的取数口：
  //   data = 校区数组，每项 { name, totalCount, remainCount, children: [区域…] }，
  //   区域节点同样带 totalCount / remainCount。
  // 这条是逐个探针打出来的——/homeMenu 恒空、/homeCampus 只有 id/name、
  // /homeMenu/seatTree 要 roomIds+devIds（那是单房间座位图，不是首页汇总）。
  static async seatMenuRaw(): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/seatMenu?sysKind=8', LibicClient.opt(true));
    DiagLog.addPage('图书馆', 'seatMenu → ' + resp.code, resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  // 我的预约：/reserve/endList 分页列表（/reserve/record 必须带房间参数，首页拿不到）
  static async reservationsRaw(): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/reserve/endList?page=1&pageSize=5', LibicClient.opt(true));
    DiagLog.addPage('图书馆', 'reserve/endList → ' + resp.code, resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  // 我的预约条数（服务端自己数，比客户端数列表更准）
  static async reserveCountRaw(): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/reserve/count', LibicClient.opt(true));
    DiagLog.addPage('图书馆', '解析结果为空：count', resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  // 当前登录读者（accNo / pid / 姓名）
  static async accountRaw(): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/account/info', LibicClient.opt(true));
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  // 公开可读，登录态未建立也先试一次；status 不额外过滤。
  static async noticesRaw(): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/news?page=1&pageNum=5&orderKey=gmt_create&orderModel=desc', LibicClient.opt(true));
    DiagLog.addPage('图书馆', 'news → ' + resp.code, resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  // login/publicKey 取 publicKey + nonceStr；captcha?t= 取图；
  // RSA/ECB/PKCS1Padding 加密口令；POST login/user {logonName,password,captcha,consoleType:4}。
  static async loadChallenge(): Promise<LibicChallenge> {
    let pk: string = '';
    let nonce: string = '';
    try {
      const resp: HttpResponse = await AppState.get().client.get(
        API + '/login/publicKey', LibicClient.opt(true));
      DiagLog.add('图书馆', 'login/publicKey → ' + resp.code);
      const r: Raw = JSON.parse(resp.body) as Raw;
      const d: Object | undefined = r['data'];
      if (d !== undefined && d !== null) {
        const rec: Raw = d as Raw;
        pk = LibicClient.str(rec, ['publicKey']);
        nonce = LibicClient.str(rec, ['nonceStr']);
      }
    } catch (e) {
      DiagLog.add('图书馆', 'login/publicKey 读取失败');
    }
    let pm: image.PixelMap | null = null;
    try {
      const buf: ArrayBuffer = await AppState.get().client.getBytes(
        API + '/captcha?t=' + Date.now(), LibicClient.opt(true));
      const src: image.ImageSource = image.createImageSource(buf);
      pm = await src.createPixelMap();
    } catch (e) {
      DiagLog.add('图书馆', '验证码图片读取失败');
    }
    const out: LibicChallenge = { publicKey: pk, nonceStr: nonce, captcha: pm };
    return out;
  }

  // 常量顺序：plainPassword | nonceStr | publicKeyBase64 | RSA |
  // RSA/ECB/PKCS1Padding | ; | getBytes | encodeToString」，分号用于拼接。
  private static async rsaEncrypt(plain: string, keyB64: string): Promise<string> {
    const helper = new util.Base64Helper();
    const clean: string = keyB64.replace(/-----[^-]+-----/g, '').replace(/\s/g, '');
    const keyData: Uint8Array = helper.decodeSync(clean);
    const gen = cryptoFramework.createAsyKeyGenerator('RSA2048');
    const pair = await gen.convertKey({ data: keyData }, null);
    const cipher = cryptoFramework.createCipher('RSA2048|PKCS1');
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, pair.pubKey, null);
    const input: cryptoFramework.DataBlob = { data: new util.TextEncoder().encodeInto(plain) };
    const out = await cipher.doFinal(input);
    return helper.encodeToStringSync(out.data);
  }

  // 成功返回空串并写入 token；失败返回可直接展示的服务端文案。
  static async loginByAccount(logonName: string, password: string, captcha: string,
                              ch: LibicChallenge): Promise<string> {
    if (logonName.length === 0 || password.length === 0 || captcha.length === 0) {
      return '请填写学号、密码和验证码';
    }
    if (ch.publicKey.length === 0) {
      return '还没有取到登录公钥，点验证码图片重试一次';
    }
    let enc: string = '';
    try {
      enc = await LibicClient.rsaEncrypt(password + ';' + ch.nonceStr, ch.publicKey);
    } catch (e) {
      DiagLog.add('图书馆', '登录口令加密失败');
      return '登录口令加密失败，请改用统一身份认证登录';
    }
    const payload: LoginPayload = {
      logonName: logonName,
      password: enc,
      captcha: captcha,
      consoleType: 4
    };
    try {
      const resp: HttpResponse = await AppState.get().client.postJson(
        API + '/login/user', JSON.stringify(payload), LibicClient.opt(true));
      DiagLog.add('图书馆', 'login/user → ' + resp.code);
      const t: string = LibicClient.tokenFromJson(resp.body);
      if (t.length > 0) {
        LibicClient.setToken(t);
        return '';
      }
      return LibicClient.errText(resp.body);
    } catch (e) {
      return '登录请求失败：' + ((e instanceof Error) ? e.message : '网络异常');
    }
  }

  //   GET  reserve/resvInfo      ?beginDate=yyyy-MM-dd&endDate=yyyy-MM-dd  → 我的预约（日期必须是带横线格式，
  //                              不带横线或只给一个日期服务端回「系统繁忙」）
  //   GET  roomMenu              ?sysKind=8                    → 可预约的房间（学习空间）
  //   GET  psgSeatMenu           ?sysKind=8                    → 自习室房间（按馆/楼层/房间三层）
  //   GET  roomDevice/devInfo    ?roomSn=<房间名>              → 房间内的设备（devId 就是要预约的座位/空间）
  //   GET  seatRoom/openScope    ?roomId=<房间 id>             → 一周开放时间（08:00-22:00）
  //   POST reserve                                             → 建预约（payload 见 LibicPayloads）
  //   POST reserve/delete        {"resvId":…}                   → 取消
  //   POST reserve/endAhaed      {"resvId":…}                   → 提前结束（服务端拼写就是 Ahaed）
  static async reserveInfoRaw(beginYmd: string, endYmd: string): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/reserve/resvInfo?beginDate=' + beginYmd + '&endDate=' + endYmd, LibicClient.opt(true));
    DiagLog.addPage('图书馆', 'reserve/resvInfo → ' + resp.code, resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  static async roomMenuRaw(): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/roomMenu?sysKind=8', LibicClient.opt(true));
    DiagLog.addPage('图书馆', 'roomMenu → ' + resp.code, resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  static async psgMenuRaw(): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/psgSeatMenu?sysKind=8', LibicClient.opt(true));
    DiagLog.addPage('图书馆', 'psgSeatMenu → ' + resp.code, resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  //   GET /ic-web/reserve?resvDates=yyyyMMdd&sysKind=8&roomIds=<房间 id>
  // 注意路径是 /reserve（不是 /reserve/seatArea，后者恒回「请求参数缺失」）；
  // resvDates 必须是 yyyyMMdd、不带横线。
  static async seatDevicesRaw(roomId: number, ymd: string): Promise<string> {
    if (roomId <= 0 || ymd.length !== 8) {
      return '';
    }
    const url: string = API + '/reserve?resvDates=' + ymd + '&sysKind=8&roomIds=' + roomId;
    const resp: HttpResponse = await AppState.get().client.get(url, LibicClient.opt(true));
    DiagLog.addPage('图书馆', 'reserve(seats) → ' + resp.code, resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  // roomSn 是房间自己的「编号字符串」（如 105），不是 id；传 id 只会拿到空列表
  static async roomDevicesRaw(roomSn: string): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/roomDevice/devInfo?roomSn=' + encodeURIComponent(roomSn), LibicClient.opt(true));
    DiagLog.addPage('图书馆', 'roomDevice/devInfo(' + roomSn + ') → ' + resp.code, resp.body);
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  static async openScopeRaw(roomId: number): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(
      API + '/seatRoom/openScope?roomId=' + roomId, LibicClient.opt(true));
    return resp.code >= 200 && resp.code < 400 ? resp.body : '';
  }

  // 预约 payload 里的 appAccNo / resvMember 都必须用它，缺了服务端会拒。
  private static accNoCache: number = 0;
  static async ensureAccNo(): Promise<number> {
    if (LibicClient.accNoCache > 0) {
      return LibicClient.accNoCache;
    }
    try {
      const raw: string = await LibicClient.accountRaw();
      const root: Raw = JSON.parse(raw) as Raw;
      const d: Object | undefined = root['data'];
      if (d !== undefined && d !== null) {
        const rec: Record<string, Object> = d as Record<string, Object>;
        const v: Object | undefined = rec['accNo'];
        if (v !== undefined && v !== null) {
          LibicClient.accNoCache = Number(v.toString());
        }
      }
    } catch (e) {
      DiagLog.add('图书馆', '读取 accNo 失败');
    }
    return LibicClient.accNoCache;
  }

  //   appAccNo / memberKind(1) / resvDev[devId] / resvMember[appAccNo] / resvProperty(0) /
  //   sysKind(8) / resvBeginTime / resvEndTime / memo
  // 返回空串表示成功，否则是可直接展示的服务端文案。
  static async createReserve(devId: number, begin: string, end: string, memo: string): Promise<string> {
    if (devId <= 0) {
      return '没有选中座位';
    }
    const accNo: number = await LibicClient.ensureAccNo();
    if (accNo <= 0) {
      return '缺少账号信息（appAccNo），请重新登录后再预约';
    }
    if (begin >= end) {
      return '预约结束时间必须晚于开始时间';
    }
    const devList: number[] = [devId];
    const memberList: number[] = [accNo];
    try {
      const payload: Record<string, Object> = {
        'appAccNo': accNo,
        'memberKind': 1,
        'resvDev': devList,
        'resvMember': memberList,
        'resvProperty': 0,
        'sysKind': 8,
        'resvBeginTime': begin,
        'resvEndTime': end,
        'memo': memo
      };
      const resp: HttpResponse = await AppState.get().client.postJson(
        API + '/reserve', JSON.stringify(payload), LibicClient.opt(true));
      DiagLog.addPage('图书馆', 'reserve → ' + resp.code, resp.body);
      if (resp.code >= 200 && resp.code < 400) {
        const msg: string = LibicClient.bizMessage(resp.body);
        return msg;
      }
      return '预约请求失败（HTTP ' + resp.code + '）';
    } catch (e) {
      return '预约请求失败：' + ((e instanceof Error) ? e.message : '网络异常');
    }
  }

  static async cancelReserve(resvId: number, uuid: string): Promise<string> {
    return LibicClient.resvAction('/reserve/delete', resvId, uuid, '取消预约');
  }

  static async endAhead(resvId: number, uuid: string): Promise<string> {
    return LibicClient.resvAction('/reserve/endAhaed', resvId, uuid, '提前结束');
  }

  private static async resvAction(path: string, resvId: number, uuid: string, what: string): Promise<string> {
    if (resvId <= 0) {
      return '缺少预约编号';
    }
    try {
      const payload: Record<string, Object> = { 'resvId': resvId };
      if (uuid.length > 0) {
        payload['uuid'] = uuid;
      }
      const resp: HttpResponse = await AppState.get().client.postJson(
        API + path, JSON.stringify(payload), LibicClient.opt(true));
      DiagLog.addPage('图书馆', path + ' → ' + resp.code, resp.body);
      if (resp.code >= 200 && resp.code < 400) {
        return LibicClient.bizMessage(resp.body);
      }
      return what + '失败（HTTP ' + resp.code + '）';
    } catch (e) {
      return what + '失败：' + ((e instanceof Error) ? e.message : '网络异常');
    }
  }

  // 业务返回 {code:0,"message":"查询成功"} 时算成功；code 非 0 就把 message 当错误文案抛回去
  private static bizMessage(body: string): string {
    try {
      const r: Raw = JSON.parse(body) as Raw;
      const code: Object | undefined = r['code'];
      const msg: string = LibicClient.str(r, ['message']);
      if (code !== undefined && code !== null && Number(code.toString()) === 0) {
        return '';
      }
      if (msg.length > 0) {
        return msg;
      }
    } catch (e) {
      // 不是 JSON 就当失败，不吞
    }
    return '服务端没有确认这次操作';
  }

  private static errText(body: string): string {
    try {
      const r: Raw = JSON.parse(body) as Raw;
      const m: string = LibicClient.str(r, ['message', 'msg']);
      if (m.length > 0) {
        return m;
      }
    } catch (e) {
      // 交给下面的通用文案
    }
    return '认证失败（验证码错误或账号密码不正确），请重新取图再试';
  }
}
