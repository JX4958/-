import { http } from '@kit.NetworkKit';
import { FileUtil } from '../../util/FileUtil';
import { DiagLog } from '../../common/DiagLog';

// 川师微生活（学校 WSL 服务大厅）。整套鉴权是「微信授权换 openid」：
//   1. GET  /api/wechat/auth?tenantCode=S10113&frontUrl=…   → 微信授权链接（微信里打开）
//   2. 微信回调 frontUrl?code=xxx
//   3. GET  /api/wechat/openid?code=xxx&tenantCode=S10113   → openid（即 userCode）
//   4. GET  /api/wap/vcard/user-info?tenantCode=&userCode=  → 用户信息
//   5. GET  /api/wap/vcard/menu/list                        → 服务大厅目录
// 拿到 userCode 之后，电费/座位/报修/监督各自的服务端都认这个身份。
// 页面侧（saas-wap）靠 localStorage 里的 tenantCode/userCode/userInfo 维持登录态，
//
// frontUrl 由 WslBindServer 提供：手机局域网地址 + 本机回调端口，微信授权完成后

const SAAS_API: string = 'https://saas-api.sicnu.edu.cn';
const SAAS_WAP: string = 'https://saas-wap.sicnu.edu.cn';
const TENANT: string = 'S10113';
const SESSION_FILE: string = '/wsl_session.json';

export interface WslSession {
  tenantCode: string;
  userCode: string;   // 就是 openid
  userInfo: string;   // 原样保存的 JSON 串，页面要注入 localStorage
  accountType: string;
  ding: string;
  userName: string;   // 仅用于界面显示，从 userInfo 里取
}

export interface WslMenuItem {
  id: string;
  name: string;
  categoryId: string;
  categoryName: string;
  rawUrl: string;
  logo: string;
}

export interface WslMenuCategory {
  id: string;
  name: string;
  items: WslMenuItem[];
}

// —— JSON 结构未知时用的宽松类型：字段全可选，按多种别名取，取不到就空 ——
// ArkTS 不允许对字段做下标访问（arkts-no-props-by-index），但 Record 是允许的，
// 所以未知结构的 JSON 一律先当 Record<string, Object> 用。
type RawMap = Record<string, Object>;

interface RawResp {
  code?: number;
  msg?: string;
  message?: string;
  data?: Object;
}

export class WslApi {
  private static session: WslSession | null = null;

  // ── 会话持久化 ──
  static attachAndLoad(ctx: Context): void {
    const text: string = FileUtil.syncPeek(ctx.filesDir + SESSION_FILE);
    if (text.length === 0) {
      return;
    }
    try {
      const s: WslSession = JSON.parse(text) as WslSession;
      if (s.userCode !== undefined && s.userCode.length > 0) {
        WslApi.session = s;
        DiagLog.add('微生活', '已载入本地绑定 userCode=' + s.userCode);
      }
    } catch (e) {
      WslApi.session = null;
    }
  }

  static current(): WslSession | null {
    return WslApi.session;
  }

  static isBound(): boolean {
    return WslApi.session !== null && WslApi.session.userCode.length > 0;
  }

  // 启动时补拉一次，把姓名/余额补齐，失败不影响使用。
  static async refreshUserInfoIfNeeded(ctx: Context): Promise<void> {
    const s: WslSession | null = WslApi.session;
    if (s === null) {
      return;
    }
    if (s.userInfo.length > 0 && s.userName.length > 0) {
      return;
    }
    try {
      const info: string = await WslApi.fetchUserInfo(s.userCode);
      if (info.length === 0) {
        return;
      }
      const up: WslSession = {
        tenantCode: s.tenantCode,
        userCode: s.userCode,
        userInfo: info,
        accountType: s.accountType,
        ding: s.ding,
        userName: WslApi.displayName(info)
      };
      await WslApi.save(ctx, up);
      DiagLog.add('微生活', '已补齐用户信息：' + up.userName);
    } catch (e) {
      // BusinessError 不是 Error 的子类，直接读 e.message 会得到空串 ——
      DiagLog.add('微生活', '补拉用户信息失败：' + WslApi.errText(e));
    }
  }

  private static async save(ctx: Context, s: WslSession): Promise<void> {
    WslApi.session = s;
    await FileUtil.writeText(ctx.filesDir + SESSION_FILE, JSON.stringify(s));
  }

  static async unbind(ctx: Context): Promise<void> {
    WslApi.session = null;
    await FileUtil.remove(ctx.filesDir + SESSION_FILE);
    DiagLog.add('微生活', '已解绑并清除本地身份');
  }

  // ── 1. 授权链接 ──
  // frontUrl 传局域网回调地址时全自动；传 WAP 首页就是「手动粘 code」兜底方案。
  static authUrlFor(frontUrl: string): string {
    const front: string = frontUrl.length > 0 ? frontUrl : SAAS_WAP + '/';
    return SAAS_API + '/api/wechat/auth?tenantCode=' + TENANT +
      '&frontUrl=' + encodeURIComponent(front);
  }

  static authUrl(): string {
    return WslApi.authUrlFor('');
  }

  private static async getJson(url: string, extraHeaders: Record<string, string>): Promise<string> {
    const req: http.HttpRequest = http.createHttp();
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/json';
    headers['tenantCode'] = TENANT;
    const keys: string[] = Object.keys(extraHeaders);
    for (let i: number = 0; i < keys.length; i++) {
      headers[keys[i]] = extraHeaders[keys[i]];
    }
    try {
      const resp: http.HttpResponse = await req.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 15000,
        readTimeout: 20000
      });
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('微生活GET', url + ' → ' + resp.responseCode, body);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      return body;
    } finally {
      req.destroy();
    }
  }

  // 从回跳链接里抠 code：整条 URL、或用户直接粘的 code 都认。
  static extractCode(input: string): string {
    const s: string = input.trim();
    const idx: number = s.indexOf('code=');
    if (idx < 0) {
      return s;
    }
    let tail: string = s.substring(idx + 5);
    const amp: number = tail.indexOf('&');
    if (amp >= 0) {
      tail = tail.substring(0, amp);
    }
    return decodeURIComponent(tail);
  }

  // ── 3. code → openid ──
  static async exchangeCode(code: string): Promise<string> {
    const url: string = SAAS_API + '/api/wechat/openid?code=' + encodeURIComponent(code) +
      '&tenantCode=' + TENANT;
    const body: string = await WslApi.getJson(url, {});
    const r: RawResp = JSON.parse(body) as RawResp;
    const openid: string = WslApi.pickOpenid(r);
    if (openid.length === 0) {
      const msg: string = r.msg ?? r.message ?? '未返回 openid';
      throw new Error('微信授权校验失败：' + msg);
    }
    return openid;
  }

  // data 可能是字符串，也可能是 {openid:...} / {userCode:...}
  private static pickOpenid(r: RawResp): string {
    const d: Object | undefined = r.data;
    if (d === undefined || d === null) {
      return '';
    }
    if (typeof d === 'string') {
      return d;
    }
    return WslApi.pickStr(d as RawMap, ['openid', 'openId', 'userCode', 'userid']);
  }

  // ── 4. 用户信息 ──
  static async fetchUserInfo(userCode: string): Promise<string> {
    const url: string = SAAS_API + '/api/wap/vcard/user-info?tenantCode=' + TENANT +
      '&userCode=' + encodeURIComponent(userCode);
    // 「code=401 Parameter error」；带上表单参数就能正常返回 real_name/balance。
    // curl 四种组合验证：POST + query + form body = 200，POST + 空 body 在端上失败。
    const form: string = 'tenantCode=' + encodeURIComponent(TENANT) +
      '&userCode=' + encodeURIComponent(userCode);
    const body: string = await WslApi.post(url, form);
    const r: RawResp = JSON.parse(body) as RawResp;
    const d: Object | undefined = r.data;
    if (d === undefined || d === null) {
      return '';
    }
    // 失败时服务端会回 data:""（空串），别把它当成「有 userInfo」存下来
    if (typeof d === 'string') {
      return (d as string).length > 0 ? (d as string) : '';
    }
    return JSON.stringify(d);
  }

  private static async post(url: string, form: string): Promise<string> {
    const req: http.HttpRequest = http.createHttp();
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/json';
    headers['tenantCode'] = TENANT;
    headers['Content-Type'] = 'application/x-www-form-urlencoded';
    try {
      const resp: http.HttpResponse = await req.request(url, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: form,
        connectTimeout: 15000,
        readTimeout: 20000
      });
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('微生活POST', url + ' → ' + resp.responseCode, body);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      return body;
    } catch (e) {
      // 一条 POST 都没有，就是因为异常路径没打日志，死因成谜。
      DiagLog.addPage('微生活POST', url + ' → 异常', WslApi.errText(e));
      throw new Error(WslApi.errText(e));
    } finally {
      req.destroy();
    }
  }

  // 统一的错误文案提取（BusinessError 有 code/message，普通 Error 只有 message）
  static errText(e: Object): string {
    if (e instanceof Error) {
      return e.message;
    }
    const m: RawMap = e as RawMap;
    const msg: Object | undefined = m['message'];
    const code: Object | undefined = m['code'];
    const parts: string[] = [];
    if (typeof code === 'number') {
      parts.push('code=' + (code as number).toString());
    }
    if (typeof msg === 'string' && (msg as string).length > 0) {
      parts.push(msg as string);
    }
    return parts.length > 0 ? parts.join(' ') : JSON.stringify(e);
  }

  static displayName(userInfo: string): string {
    if (userInfo.length === 0) {
      return '';
    }
    try {
      const m: RawMap = JSON.parse(userInfo) as RawMap;
      return WslApi.pickStr(m, ['real_name', 'realName', 'nickname', 'name', 'userName', 'user_name']);
    } catch (e) {
      return '';
    }
  }

  // 一卡通余额（user-info 里带 balance / total_balance），没绑或没值就空串
  static balanceOf(userInfo: string): string {
    if (userInfo.length === 0) {
      return '';
    }
    try {
      const m: RawMap = JSON.parse(userInfo) as RawMap;
      const v: Object | undefined = m['balance'];
      if (typeof v === 'number') {
        return (v as number).toFixed(2);
      }
      const t: Object | undefined = m['total_balance'];
      if (typeof t === 'number') {
        return (t as number).toFixed(2);
      }
    } catch (e) {
      return '';
    }
    return '';
  }

  // 完整绑定：code → openid → userInfo → 落盘
  // 关键：user-info 只是补充姓名/余额的资料接口，它失败绝不能拦住绑定 ——
  // 同一条回调链接粘进手动框，第二次 exchangeCode 撞上「授权码已被使用」的
  // 400（微信授权码一次性），日志里就是同一 code 被请求两次、第二次 400。
  static async bindByCode(ctx: Context, code: string): Promise<WslSession> {
    if (code.length === 0) {
      throw new Error('没有读到 code，请重新获取二维码');
    }
    const userCode: string = await WslApi.exchangeCode(code);
    let userInfo: string = '';
    let userName: string = '';
    try {
      userInfo = await WslApi.fetchUserInfo(userCode);
      userName = WslApi.displayName(userInfo);
    } catch (e) {
      DiagLog.add('微生活', '拉取用户信息失败（不影响绑定）：' + WslApi.errText(e));
    }
    const s: WslSession = {
      tenantCode: TENANT,
      userCode: userCode,
      userInfo: userInfo,
      accountType: '2',
      ding: '',
      userName: userName
    };
    await WslApi.save(ctx, s);
    // 通知首页 / 全部功能页立刻重取电费与绑定态（否则要等 60s 节流窗口过去，
    // 用户绑定完回到首页还看到「去绑定 / 余额 —」）。
    AppStorage.setOrCreate('wslTick', Date.now());
    DiagLog.add('微生活', '绑定成功 userCode=' + userCode +
      (userName.length > 0 ? ' 姓名=' + userName : '（用户信息未取到，进入微生活页会补拉）'));
    return s;
  }

  // 兼容手动粘贴：整条链接进来先抠 code
  static async bind(ctx: Context, rawInput: string): Promise<WslSession> {
    return await WslApi.bindByCode(ctx, WslApi.extractCode(rawInput));
  }

  // ── 5. 服务目录 ──
  static async fetchMenu(): Promise<WslMenuCategory[]> {
    const s: WslSession | null = WslApi.session;
    const h: Record<string, string> = {};
    if (s !== null) {
      h['userCode'] = s.userCode;
    }
    const body: string = await WslApi.getJson(SAAS_API + '/api/wap/vcard/menu/list', h);
    return WslApi.parseMenu(body);
  }

  // 目录结构没有公开文档，字段名按多种可能取；日志里留了原始响应，结构变了能立刻发现。
  private static parseMenu(body: string): WslMenuCategory[] {
    let root: Object | null = null;
    try {
      root = JSON.parse(body) as Object;
    } catch (e) {
      return [];
    }
    let list: Object[] = [];
    if (Array.isArray(root)) {
      list = root as Object[];
    } else {
      const r: RawResp = root as RawResp;
      const d: Object | undefined = r.data;
      if (Array.isArray(d)) {
        list = d as Object[];
      } else if (d !== undefined && d !== null) {
        const inner: Object[] = WslApi.arr(d as RawMap, ['list', 'menus', 'categories']);
        if (inner.length > 0) {
          list = inner;
        }
      }
    }
    const out: WslMenuCategory[] = [];
    for (let i: number = 0; i < list.length; i++) {
      const cm: RawMap = list[i] as RawMap;
      const catId: string = WslApi.pickStr(cm, ['id', 'categoryId', 'code']);
      const catName: string = WslApi.pickStr(cm, ['name', 'categoryName', 'title']);
      // 目录里有个「测试入口（请勿支付）」分类，是校方测试用的，别摆给学生
      if (catName.indexOf('测试') >= 0) {
        continue;
      }
      const arr: Object[] = WslApi.arr(cm, ['menu', 'items', 'list', 'menus', 'children']);
      const items: WslMenuItem[] = [];
      for (let j: number = 0; j < arr.length; j++) {
        const im: RawMap = arr[j] as RawMap;
        const name: string = WslApi.pickStr(im, ['name', 'itemName', 'title']);
        // url 里混过 BOM（\uFEFF）和首尾空白，直接拿去 loadUrl 会打不开
        const url: string = WslApi.cleanUrl(
          WslApi.pickStr(im, ['url', 'rawUrl', 'path', 'href', 'link', 'page_path', 'pagePath']));
        if (name.length === 0) {
          continue;
        }
        items.push({
          id: WslApi.pickStr(im, ['id', 'itemId', 'code']),
          name: name,
          categoryId: WslApi.pickStr(im, ['menu_category_id', 'categoryId', 'parentId']) || catId,
          categoryName: WslApi.pickStr(im, ['categoryName', 'parentName']) || catName,
          rawUrl: url,
          logo: WslApi.cleanUrl(WslApi.pickStr(im, ['logo', 'icon', 'image']))
        });
      }
      if (items.length > 0) {
        out.push({ id: catId, name: catName, items: items });
      }
    }
    return out;
  }

  private static pickStr(m: RawMap, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = m[keys[i]];
      if (typeof v === 'string' && (v as string).length > 0) {
        return v as string;
      }
      if (typeof v === 'number') {
        return (v as number).toString();
      }
    }
    return '';
  }

  // 按别名取数组：目录接口里同一个含义可能叫 items / list / menus / children
  private static arr(m: RawMap, keys: string[]): Object[] {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = m[keys[i]];
      if (Array.isArray(v)) {
        return v as Object[];
      }
    }
    return [];
  }

  // 去掉 BOM / 零宽字符 / 首尾空白
  private static cleanUrl(u: string): string {
    if (u.length === 0) {
      return '';
    }
    let s: string = u;
    while (s.length > 0) {
      const c: number = s.charCodeAt(0);
      if (c === 0xFEFF || c === 0x200B || c === 0x20 || c === 0x0A || c === 0x0D || c === 0x09) {
        s = s.substring(1);
      } else {
        break;
      }
    }
    while (s.length > 0) {
      const c: number = s.charCodeAt(s.length - 1);
      if (c === 0xFEFF || c === 0x200B || c === 0x20 || c === 0x0A || c === 0x0D || c === 0x09) {
        s = s.substring(0, s.length - 1);
      } else {
        break;
      }
    }
    return s;
  }

  // 服务项落地地址。返回空串表示「这个入口不是网页」（微信小程序一类的 app_type=2，
  // url 字段可能是 'a' 这种占位符），调用方据此提示用户去微信里打开。
  //
  // 关键：校外那几个子系统（报修 / 座位预约 / 公车 / 服务监督 / 公寓）都是同一套
  // 「微信 H5」模板，身份不是从 localStorage 读的，而是从 **URL 查询串**里取：
  //     var userCode = getQueryString('userCode');
  //     var tenantCode = getQueryString('tenantCode');
  //     post('/api/wechat/userauthlogin', {userCode, tenantCode, ...})
  // 所以每个入口都补上 userCode + tenantCode；页面不认这两个参数也无副作用。
  static itemUrl(item: WslMenuItem): string {
    const base: string = WslApi.resolveUrl(item);
    if (base.length === 0) {
      return '';
    }
    return WslApi.shorten(WslApi.withIdentity(base));
  }

  private static withIdentity(url: string): string {
    const s: WslSession | null = WslApi.session;
    if (s === null || s.userCode.length === 0) {
      return url;
    }
    if (url.indexOf('userCode=') >= 0) {
      return url;
    }
    const hash: number = url.indexOf('#');
    const head: string = hash >= 0 ? url.substring(0, hash) : url;
    const tail: string = hash >= 0 ? url.substring(hash) : '';
    const sep: string = head.indexOf('?') >= 0 ? '&' : '?';
    return head + sep + 'userCode=' + encodeURIComponent(s.userCode) +
      '&tenantCode=' + encodeURIComponent(s.tenantCode) + tail;
  }

  private static resolveUrl(item: WslMenuItem): string {
    const u: string = item.rawUrl;
    if (u.length === 0) {
      return '';
    }
    if (u.startsWith('http://') || u.startsWith('https://')) {
      return u;
    }
    if (u.startsWith('#')) {
      return SAAS_WAP + '/' + u;
    }
    if (u.startsWith('/')) {
      return SAAS_WAP + '/#' + u;
    }
    // 单个字母/普通单词这种，肯定不是可打开的地址
    if (u.indexOf('.') < 0 && u.indexOf('/') < 0) {
      return '';
    }
    return SAAS_WAP + '/#/' + u;
  }

  // 菜单里个别入口的地址长到几 KB（带了一大串签名字符串），直接 loadUrl 会被服务端
  // 身份已经写进 localStorage 了，所以把查询串去掉、只留路由，页面照样能进。
  private static shorten(url: string): string {
    if (url.length < 900) {
      return url;
    }
    const hash: number = url.indexOf('#');
    const q: number = url.indexOf('?');
    if (q < 0 || (hash >= 0 && q > hash)) {
      return url;
    }
    const head: string = url.substring(0, q);
    const tail: string = hash >= 0 ? url.substring(hash) : '';
    DiagLog.add('微生活H5', '入口地址过长已裁掉查询串 len=' + url.length);
    return head + tail;
  }

  // 页面侧靠 localStorage 认身份，进页面后先写进去再让它自己跑
  static injectScript(s: WslSession): string {
    const esc = (t: string): string => t.replace(/\\/g, '\\\\').replace(/'/g, "\\'");
    return "(function(){try{" +
      "localStorage.setItem('tenantCode','" + esc(s.tenantCode) + "');" +
      "localStorage.setItem('userCode','" + esc(s.userCode) + "');" +
      "localStorage.setItem('userInfo','" + esc(s.userInfo) + "');" +
      "localStorage.setItem('account_type','" + esc(s.accountType) + "');" +
      "localStorage.setItem('ding','" + esc(s.ding) + "');" +
      "return 'ok';}catch(e){return 'err';}})()";
  }

  // saas-wap 那套 H5 的页头是绝对定位的，被塞进 WebView（少了微信的工具栏）之后
  // 正文白盒会跑到页头下面去，看着像「排版错乱 + 大面积留白」。
  // 白盒钉在 64vp 处、宽度留 12 边距、内部自己滚。不跑这段，页面就是错的。
  static layoutPatchScript(): string {
    return "(function(){try{" +
      "var bg=document.querySelectorAll('.common-mobile-page-title-box,.top-box');" +
      "for(var i=0;i<bg.length;i++){" +
      "bg[i].style.setProperty('background','linear-gradient(180deg,#1A4429,#10291B)','important');}" +
      "var wb=document.querySelector('.mobile-page-white-box');" +
      "if(wb){var s=wb.style;" +
      "s.setProperty('position','fixed','important');" +
      "s.setProperty('top','64px','important');" +
      "s.setProperty('left','50%','important');" +
      "s.setProperty('transform','translateX(-50%)','important');" +
      "s.setProperty('width','calc(100% - 24px)','important');" +
      "s.setProperty('max-height','calc(100% - 80px)','important');" +
      "s.setProperty('overflow-y','auto','important');" +
      "s.setProperty('z-index','50','important');" +
      "s.setProperty('background','#ffffff','important');" +
      "return 'unplugged';}return 'no-white-box';" +
      "}catch(e){return 'err';}})()";
  }
}
