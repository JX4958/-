import { http } from '@kit.NetworkKit';
import { util } from '@kit.ArkTS';
import { QzxyMd5 } from '../qzxy/QzxyCrypto';
import { FileUtil } from '../../util/FileUtil';
import { DiagLog } from '../../common/DiagLog';

// 住理生活（助理生活）· 饮水。
//   平台层 https://pm.whxinna.com
//         → data( base64 或 JSON ) { codeImg }（图形验证码，base64 PNG）
//         → data { user_info{id, identity_code, is_pwd}, server_info{server_addr, session_secret, server_appid, server_id}, platform_token }
//   业务层 {server_addr}/webapi/v1/{path}?user_id&identitycode&pid&appid&sign
//     staff/get_user_detail_by_id → total_balance / balance
//     consume/list_record_by_staffid?staff_id&start&end → 消费记录
// 签名 = MD5( 按 key 升序 join("k=v","&") 去掉引号与空格 + "&key=" + secret ).toUpperCase()

const PLATFORM: string = 'https://pm.whxinna.com';
const API_PREFIX: string = '/webapi/v1/';
const APP_VERSION: string = '3.12.11';
const APP_KEY: string = '6d5dbb85b949447a95ff8fda9a9b759b';
const SESSION_FILE: string = '/zhuli_session.json';

type RawMap = Record<string, Object>;

export interface ZhuliSession {
  userId: string;
  identityCode: string;
  serverAddr: string;    // 形如 https://xxx.whxinna.com
  sessionSecret: string;
  serverAppId: string;   // pid
  serverId: string;      // appid
  platformToken: string;
  phone: string;
  balance: string;       // 登录时一并带回，读详情失败时兜底
}

// 设备详情（device/get_by_id）
export interface ZhuliDevice {
  id: string;
  name: string;
  location: string;      // 楼栋 楼层 房间 拼起来
  deviceType: number;
  status: number;
  netType: number;
  primaryNetType: number;
  changeNetwork: boolean;
  netModule: string;
  raw: string;
}

export interface ZhuliSaved {
  id: string;
  name: string;
  location: string;
}

// 账单（staff/get_bill_detail_by_id）
export interface ZhuliBill {
  orderId: string;
  status: string;
  amount: string;
}

// 正在进行的订单（consume/get_staff_consumeing）
export interface ZhuliActiveOrder {
  orderId: string;
  deviceId: string;
  deviceName: string;
  startedAt: string;
}

export interface ZhuliRecord {
  createAt: string;
  amount: string;
  deviceName: string;
  type: string;
}

export interface ZhuliPrepared {
  device: ZhuliDevice;
  netType: number;
  balance: string;
}

export class ZhuliApi {
  private static session: ZhuliSession | null = null;
  private static deviceToken: string = '';
  // 不自己存就会丢掉验证码会话，表现就是验证码永远不对/登录失败。
  private static cookieJar: Map<string, string> = new Map<string, string>();

  // ── 会话 ──
  static attachAndLoad(ctx: Context): void {
    if (ZhuliApi.deviceToken.length === 0) {
      ZhuliApi.deviceToken = ZhuliApi.random(16);
    }
    const text: string = FileUtil.syncPeek(ctx.filesDir + SESSION_FILE);
    if (text.length === 0) {
      return;
    }
    try {
      const s: ZhuliSession = JSON.parse(text) as ZhuliSession;
      if (s.serverAddr !== undefined && s.serverAddr.length > 0) {
        ZhuliApi.session = s;
      }
    } catch (e) {
      ZhuliApi.session = null;
    }
  }

  static current(): ZhuliSession | null {
    return ZhuliApi.session;
  }

  static isLogged(): boolean {
    return ZhuliApi.session !== null;
  }

  static async save(ctx: Context, s: ZhuliSession): Promise<void> {
    ZhuliApi.session = s;
    await FileUtil.writeText(ctx.filesDir + SESSION_FILE, JSON.stringify(s));
  }

  static async logout(ctx: Context): Promise<void> {
    ZhuliApi.session = null;
    ZhuliApi.cookieJar.clear();
    await FileUtil.remove(ctx.filesDir + SESSION_FILE);
  }

  static errText(e: Object): string {
    if (e instanceof Error) {
      return e.message;
    }
    const m: RawMap = e as RawMap;
    const msg: Object | undefined = m['message'];
    return typeof msg === 'string' ? (msg as string) : JSON.stringify(e);
  }

  private static random(n: number): string {
    const pool: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789';
    let s: string = '';
    for (let i: number = 0; i < n; i++) {
      s = s + pool.charAt(Math.floor(Math.random() * pool.length));
    }
    return s;
  }

  private static query(m: RawMap): string {
    const keys: string[] = Object.keys(m).sort();
    const parts: string[] = [];
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = m[keys[i]];
      let val: string = '';
      if (v !== undefined && v !== null) {
        val = typeof v === 'string' ? (v as string) : v.toString();
      }
      parts.push(encodeURIComponent(keys[i]) + '=' + encodeURIComponent(val));
    }
    return parts.join('&');
  }

  // MD5( "k=v" 拼 & 顺序、去引号去空格 + "&key=secret" ).toUpperCase()
  private static sign(m: RawMap, secret: string): string {
    const keys: string[] = Object.keys(m).sort();
    const parts: string[] = [];
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      const v: Object | undefined = m[k];
      if (k === 'sign' || v === undefined || v === null) {
        continue;
      }
      let val: string = typeof v === 'string' ? (v as string) : v.toString();
      if (val.length === 0) {
        continue;
      }
      val = val.replace(/"/g, '').replace(/ /g, '');
      parts.push(k + '=' + val);
    }
    const raw: string = parts.join('&') + '&key=' + secret;
    return QzxyMd5.hex(raw).toUpperCase();
  }

  private static hostOf(url: string): string {
    const scheme: number = url.indexOf('://');
    if (scheme < 0) {
      return '';
    }
    const rest: string = url.substring(scheme + 3);
    const slash: number = rest.indexOf('/');
    const hostPort: string = slash < 0 ? rest : rest.substring(0, slash);
    const colon: number = hostPort.indexOf(':');
    return colon < 0 ? hostPort : hostPort.substring(0, colon);
  }

  // 只保留 name=value，丢掉 Path/Expires/HttpOnly 这些 Set-Cookie 属性。
  // 鸿蒙的 resp.cookies 有时把多个 Set-Cookie 拼成一个字符串（用 ; 或 , 分隔），
  // 还会出现 "HttpOnly csrfToken=..." 这种属性名和 cookie 名粘在一起的形式，
  // 这里都要拆干净，否则登录请求带不上 csrfToken。
  private static cookiePairs(raw: string): Map<string, string> {
    const out: Map<string, string> = new Map<string, string>();
    const normalized: string = raw.replace(/,\s*(?=[A-Za-z0-9_-]+=)/g, ';');
    const parts: string[] = normalized.split(';');
    for (let i: number = 0; i < parts.length; i++) {
      let p: string = parts[i].trim();
      if (p.length === 0) {
        continue;
      }
      // "HttpOnly csrfToken=..." / "Secure csrfToken=..." → "csrfToken=..."
      p = p.replace(/^(HttpOnly|Secure)\s+/i, '');
      const eq: number = p.indexOf('=');
      if (eq <= 0) {
        continue;
      }
      let name: string = p.substring(0, eq).trim();
      // cookie 名不允许空格；若还粘着属性，取最后一个空格后的部分
      const lastSpace: number = name.lastIndexOf(' ');
      if (lastSpace >= 0) {
        name = name.substring(lastSpace + 1);
      }
      const low: string = name.toLowerCase();
      if (low.length === 0 || low === 'path' || low === 'domain' || low === 'expires' ||
        low === 'max-age' || low === 'secure' || low === 'httponly' || low === 'samesite') {
        continue;
      }
      out.set(name, p.substring(eq + 1).trim());
    }
    return out;
  }

  private static responseCookies(resp: http.HttpResponse): string {
    const ck: Object | undefined = resp.cookies;
    if (typeof ck === 'string' && (ck as string).length > 0) {
      return ck as string;
    }
    if (Array.isArray(ck)) {
      const arr: string[] = ck as string[];
      if (arr.length > 0) {
        return arr.join('; ');
      }
    }
    const headers: Record<string, string> = resp.header as Record<string, string>;
    const low: string = headers['set-cookie'] ?? '';
    if (low.length > 0) {
      return low;
    }
    const up: string = headers['Set-Cookie'] ?? '';
    return up;
  }

  private static absorbCookie(url: string, raw: string | undefined): void {
    if (typeof raw !== 'string' || raw.length === 0) {
      return;
    }
    const host: string = ZhuliApi.hostOf(url);
    if (host.length === 0) {
      return;
    }
    const oldText: string = ZhuliApi.cookieJar.get(host) ?? '';
    const merged: Map<string, string> = ZhuliApi.cookiePairs(oldText);
    const fresh: Map<string, string> = ZhuliApi.cookiePairs(raw);
    fresh.forEach((v: string, k: string): void => {
      merged.set(k, v);
    });
    const parts: string[] = [];
    merged.forEach((v: string, k: string): void => {
      parts.push(k + '=' + v);
    });
    ZhuliApi.cookieJar.set(host, parts.join('; '));
    if (fresh.size > 0) {
      DiagLog.add('饮水', '保存登录 Cookie host=' + host + '，' + fresh.size.toString() + ' 项');
    }
  }

  private static cookieFor(url: string): string {
    return ZhuliApi.cookieJar.get(ZhuliApi.hostOf(url)) ?? '';
  }

  private static async getJson(url: string): Promise<string> {
    const req: http.HttpRequest = http.createHttp();
    try {
      const cookie: string = ZhuliApi.cookieFor(url);
      const headers: Record<string, string> = {};
      headers['Accept'] = 'application/json';
      if (cookie.length > 0) {
        headers['Cookie'] = cookie;
      }
      const resp: http.HttpResponse = await req.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 15000,
        readTimeout: 30000
      });
      ZhuliApi.absorbCookie(url, ZhuliApi.responseCookies(resp));
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('饮水', url.substring(0, Math.min(url.indexOf('?'), 60)) + ' → ' + resp.responseCode, body);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      return body;
    } finally {
      req.destroy();
    }
  }

  // data 可能是 JSON 对象/数组、base64 过的 JSON，也可能就是普通字符串（例如订单号）。
  private static decode(data: Object | undefined): Object | null {
    if (data === undefined || data === null) {
      return null;
    }
    if (typeof data !== 'string') {
      return data;
    }
    const text: string = data as string;
    if (text.startsWith('{') || text.startsWith('[')) {
      try {
        return JSON.parse(text) as Object;
      } catch (e) {
        return text;
      }
    }
    let decoded: string = text;
    try {
      const helper: util.Base64Helper = new util.Base64Helper();
      let bytes: Uint8Array;
      try {
        bytes = helper.decodeSync(text);
      } catch (e) {
        // 平台偶尔给 URL-safe 变体（- _），换成标准表再解一次
        const fixed: string = text.replace(/-/g, '+').replace(/_/g, '/');
        bytes = helper.decodeSync(fixed);
      }
      decoded = new util.TextDecoder().decodeToString(bytes);
    } catch (e) {
      return text;
    }
    const trimmed: string = decoded.trim();
    if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
      try {
        return JSON.parse(trimmed) as Object;
      } catch (e) {
        return trimmed;
      }
    }
    return trimmed.length > 0 ? trimmed : text;
  }

  private static checkMsg(root: RawMap): void {
    const result: Object | undefined = root['result'];
    const ok: boolean = result === true ||
      (result !== undefined && result !== null && result.toString() === 'true');
    if (!ok) {
      const em: Object | undefined = root['err_msg'];
      const msg: Object | undefined = root['message'];
      let text: string = typeof em === 'string' ? (em as string) :
        (typeof msg === 'string' ? (msg as string) : '');
      if (ZhuliApi.reauth(text)) {
        throw new Error('住理登录已失效，请重新登录');
      }
      if (text === 'CAPTCHA_REQUIRED' || text === 'CAPTCHA_ERROR') {
        throw new Error('需要图形验证码，请刷新后重试');
      }
      if (text === 'error_id_empty') {
        throw new Error('账号信息不完整，请重新登录');
      }
      const code: Object | undefined = root['code'];
      const trace: Object | undefined = root['traceCode'];
      if (code !== undefined && code.toString().length > 0 && code.toString() !== '0') {
        text = text + (text.length > 0 ? '（' : '') + 'code=' + code.toString() +
          (text.length > 0 ? '）' : '');
      }
      if (trace !== undefined && trace.toString().length > 0) {
        text = text + (text.length > 0 ? '（' : '') + 'trace=' + trace.toString() +
          (text.length > 0 ? '）' : '');
      }
      if (text.length === 0) {
        text = '住理请求未成功';
      }
      throw new Error(text);
    }
  }

  private static reauth(err: string): boolean {
    return err === 'api_sign_error' || err === 'login_timeout' || err === 'login_error' ||
      err === 'forbidden' || err === 'error_user_id';
  }

  private static platformGet(path: string, params: RawMap): Promise<Object | null> {
    const m: RawMap = {};
    const keys: string[] = Object.keys(params);
    for (let i: number = 0; i < keys.length; i++) {
      m[keys[i]] = params[keys[i]];
    }
    m['oauth_type'] = 'android';
    m['timestamp'] = Math.floor(Date.now() / 1000).toString();
    m['noncestr'] = ZhuliApi.random(32);
    m['sign'] = ZhuliApi.sign(m, APP_KEY);
    const url: string = PLATFORM + path + '?' + ZhuliApi.query(m);
    // 平台和业务响应里的 data 都是 base64 过的 JSON（或 JSON 对象/字符串），
    return ZhuliApi.doPlatform(url, true);
  }

  private static async doPlatform(url: string, decodeData: boolean): Promise<Object | null> {
    const body: string = await ZhuliApi.getJson(url);
    const root: RawMap = JSON.parse(body) as RawMap;
    ZhuliApi.checkMsg(root);
    const data: Object | undefined = root['data'];
    return decodeData ? ZhuliApi.decode(data) : (data === undefined ? null : data);
  }

  // ── 图形验证码 ──
  // 返回 base64 PNG（不带 data: 前缀），拿不到就抛错
  static async captcha(phone: string): Promise<string> {
    const params: RawMap = {};
    params['phone'] = phone;
    const data: Object | null = await ZhuliApi.platformGet('/webapi/users/get_login_code', params);
    if (data === null) {
      throw new Error('平台没有返回验证码，请重试');
    }
    if (typeof data === 'string') {
      return data as string;
    }
    const m: RawMap = data as RawMap;
    const img: Object | undefined = m['codeImg'];
    if (typeof img !== 'string' || (img as string).length === 0) {
      throw new Error('验证码格式无法识别');
    }
    return img as string;
  }

  // ── 登录 ──
  static async login(ctx: Context, phone: string, pwd: string, code: string): Promise<ZhuliSession> {
    const params: RawMap = {};
    params['phone'] = phone;
    params['pwd'] = pwd;
    params['code'] = code;
    params['appVersion'] = APP_VERSION;
    params['systemType'] = 'android';
    params['systemVersion'] = '14';
    params['deviceModel'] = 'HarmonyOS';
    params['deviceToken'] = ZhuliApi.deviceToken.length > 0 ? ZhuliApi.deviceToken : ZhuliApi.random(16);
    const data: Object | null = await ZhuliApi.platformGet('/webapi/users/login', params);
    if (data === null) {
      throw new Error('登录返回格式无法识别');
    }
    const root: RawMap = data as RawMap;
    const userInfo: Object | undefined = root['user_info'];
    const serverInfo: Object | undefined = root['server_info'];
    if (userInfo === undefined || userInfo === null) {
      throw new Error('请先在住理生活完成学校绑定');
    }
    if (serverInfo === undefined || serverInfo === null) {
      throw new Error('请先在住理生活完成学校绑定');
    }
    const u: RawMap = userInfo as RawMap;
    const sv: RawMap = serverInfo as RawMap;
    const isPwd: Object | undefined = u['is_pwd'];
    if (isPwd !== undefined && isPwd !== null && isPwd.toString() === '0') {
      throw new Error('请先在住理生活设置密码');
    }
    let addr: string = ZhuliApi.str(sv, ['server_addr']);
    while (addr.endsWith('/')) {
      addr = addr.substring(0, addr.length - 1);
    }
    if (!addr.startsWith('https://')) {
      throw new Error('项目服务器地址不可用');
    }
    let secret: string = ZhuliApi.str(sv, ['session_secret']);
    if (secret.length === 0) {
      secret = ZhuliApi.str(sv, ['appsecret']);
    }
    const token: string = ZhuliApi.str(root, ['platform_token']);
    const userId: string = ZhuliApi.str(u, ['id']);
    const identity: string = ZhuliApi.str(u, ['identity_code']);
    const s: ZhuliSession = {
      userId: userId,
      identityCode: identity,
      serverAddr: addr,
      sessionSecret: secret,
      serverAppId: ZhuliApi.str(sv, ['server_appid']),
      serverId: ZhuliApi.str(sv, ['server_id']),
      platformToken: token,
      phone: phone,
      balance: ZhuliApi.str(u, ['total_balance', 'balance'])
    };
    await ZhuliApi.save(ctx, s);
    DiagLog.add('饮水', '登录成功 user_id=' + userId + ' server=' + addr);
    return s;
  }

  private static str(m: RawMap, keys: string[]): string {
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

  private static businessGet(path: string, params: RawMap): Promise<Object | null> {
    const s: ZhuliSession | null = ZhuliApi.session;
    if (s === null) {
      return Promise.reject(new Error('住理登录已失效，请重新登录'));
    }
    const m: RawMap = {};
    const keys: string[] = Object.keys(params);
    for (let i: number = 0; i < keys.length; i++) {
      m[keys[i]] = params[keys[i]];
    }
    m['oauth_type'] = 'android';
    m['timestamp'] = Math.floor(Date.now() / 1000).toString();
    m['noncestr'] = ZhuliApi.random(32);
    m['user_id'] = s.userId;
    m['identitycode'] = s.identityCode;
    m['pid'] = s.serverAppId;
    m['appid'] = s.serverId;
    m['sign'] = ZhuliApi.sign(m, s.sessionSecret);
    const url: string = s.serverAddr + API_PREFIX + path + '?' + ZhuliApi.query(m);
    return ZhuliApi.doPlatform(url, true);
  }

  static async balance(): Promise<string> {
    const s: ZhuliSession | null = ZhuliApi.session;
    if (s === null) {
      throw new Error('住理登录已失效，请重新登录');
    }
    const params: RawMap = {};
    params['id'] = s.userId;
    const data: Object | null = await ZhuliApi.businessGet('staff/get_user_detail_by_id', params);
    if (data === null) {
      throw new Error('账户信息为空');
    }
    const m: RawMap = data as RawMap;
    const total: string = ZhuliApi.str(m, ['total_balance']);
    if (total.length > 0) {
      s.balance = total;
      return total;
    }
    const bal: string = ZhuliApi.str(m, ['balance']);
    if (bal.length > 0) {
      s.balance = bal;
      return bal;
    }
    return s.balance;
  }

  // ── 设备 ──
  //   1) 纯数字 1..20 位直接返回；
  //   2) 只接受 whxinna.com / *.whxinna.com 的二维码；
  //   3) query 里找 device_id / deviceId / did / id / d，URL 解码后递归解析；
  //   4) 没有 query 设备号时，取 path 最后一段再解析。
  private static urlDecode(raw: string): string {
    let s: string = raw.replace(/\+/g, ' ');
    let out: string = '';
    for (let i: number = 0; i < s.length; i++) {
      const c: string = s.charAt(i);
      if (c === '%' && i + 2 < s.length) {
        const v: number = Number.parseInt(s.substring(i + 1, i + 3), 16);
        if (!isNaN(v)) {
          out += String.fromCharCode(v);
          i += 2;
          continue;
        }
      }
      out += c;
    }
    return out;
  }

  private static urlHost(input: string): string {
    const scheme: number = input.indexOf('://');
    if (scheme <= 0) {
      return '';
    }
    const rest: string = input.substring(scheme + 3);
    let end: number = rest.length;
    const stops: string[] = ['/', '?', '#'];
    for (let i: number = 0; i < stops.length; i++) {
      const p: number = rest.indexOf(stops[i]);
      if (p >= 0 && p < end) {
        end = p;
      }
    }
    let host: string = rest.substring(0, end);
    const at: number = host.lastIndexOf('@');
    if (at >= 0) {
      host = host.substring(at + 1);
    }
    const colon: number = host.lastIndexOf(':');
    if (colon >= 0) {
      host = host.substring(0, colon);
    }
    return host.toLowerCase();
  }

  static parseDeviceId(input: string): string {
    const text: string = input.trim();
    if (text.length === 0 || text.length > 2048) {
      throw new Error('请输入设备号或设备二维码');
    }
    if (/^[0-9]{1,20}$/.test(text)) {
      return text;
    }

    const host: string = ZhuliApi.urlHost(text);
    if (host.length === 0 || (host !== 'whxinna.com' && !host.endsWith('.whxinna.com'))) {
      throw new Error('这不是住理设备二维码，请手动输入数字设备号');
    }

    const qPos: number = text.indexOf('?');
    if (qPos >= 0) {
      let qEnd: number = text.length;
      const hash: number = text.indexOf('#', qPos);
      if (hash >= 0) {
        qEnd = hash;
      }
      const query: string = text.substring(qPos + 1, qEnd);
      const pairs: string[] = query.split('&');
      for (let i: number = 0; i < pairs.length; i++) {
        const eq: number = pairs[i].indexOf('=');
        if (eq <= 0) {
          continue;
        }
        const key: string = ZhuliApi.urlDecode(pairs[i].substring(0, eq));
        if (key !== 'device_id' && key !== 'deviceId' && key !== 'did' &&
          key !== 'id' && key !== 'd') {
          continue;
        }
        const val: string = ZhuliApi.urlDecode(pairs[i].substring(eq + 1)).trim();
        if (val.length > 0) {
          return ZhuliApi.parseDeviceId(val);
        }
      }
    }

    let path: string = text;
    if (qPos >= 0) {
      path = text.substring(0, qPos);
    }
    const hashPos: number = path.indexOf('#');
    if (hashPos >= 0) {
      path = path.substring(0, hashPos);
    }
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    const slash: number = path.lastIndexOf('/');
    const last: string = slash >= 0 ? path.substring(slash + 1).trim() : path.trim();
    if (last.length > 0) {
      return ZhuliApi.parseDeviceId(last);
    }
    throw new Error('这不是住理设备二维码，请手动输入数字设备号');
  }

  // device/get_by_id：二维码里/手动输入的都是这台设备的 id
  static async device(id: string): Promise<ZhuliDevice> {
    const cleanId: string = ZhuliApi.parseDeviceId(id);
    const params: RawMap = {};
    params['id'] = cleanId;
    const data: Object | null = await ZhuliApi.businessGet('device/get_by_id', params);
    if (data === null) {
      throw new Error('设备不存在或已下线');
    }
    const m: RawMap = data as RawMap;
    let devId: string = ZhuliApi.str(m, ['device_id']);
    if (devId.length === 0) {
      devId = ZhuliApi.str(m, ['id']);
    }
    if (devId.length === 0) {
      throw new Error('设备编号为空');
    }
    let name: string = ZhuliApi.str(m, ['device_name', 'name']);
    const parts: string[] = [
      ZhuliApi.str(m, ['building_name']).trim(),
      ZhuliApi.str(m, ['floor_name']).trim(),
      ZhuliApi.str(m, ['room_name']).trim()
    ];
    const loc: string = parts.filter((t: string): boolean => t.length > 0).join(' ');
    const out: ZhuliDevice = {
      id: devId,
      name: name,
      location: loc,
      deviceType: ZhuliApi.num(m, ['device_type'], -1),
      status: ZhuliApi.num(m, ['status'], -1),
      netType: ZhuliApi.num(m, ['net_type'], 0),
      primaryNetType: ZhuliApi.num(m, ['primary_consume_net_type'], 0),
      changeNetwork: m['change_network'] === true || (m['change_network'] !== undefined &&
        m['change_network'] !== null && (m['change_network'].toString() === 'true' ||
          m['change_network'].toString() === '1')),
      netModule: ZhuliApi.str(m, ['net_module']),
      raw: JSON.stringify(m)
    };
    return out;
  }

  private static num(m: RawMap, keys: string[], def: number): number {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = m[keys[i]];
      if (v !== undefined && v !== null) {
        const n: number = typeof v === 'number' ? (v as number) : Number(v.toString());
        if (!Number.isNaN(n)) {
          return n;
        }
      }
    }
    return def;
  }

  static selectNetType(d: ZhuliDevice): number {
    if (d.changeNetwork) {
      throw new Error('这台设备要求蓝牙切换，请在住理生活中使用');
    }
    const net: number = d.primaryNetType > 0 ? d.primaryNetType : d.netType;
    if (ZhuliApi.netOk(net)) {
      return net;
    }
    if (d.primaryNetType > 0) {
      throw new Error('设备要求的通信方式暂不支持，请使用住理生活');
    }
    const mods: string[] = d.netModule.split(',');
    for (let i: number = 0; i < mods.length; i++) {
      const n: number = Number(mods[i].trim());
      if (!Number.isNaN(n) && ZhuliApi.netOk(n)) {
        return n;
      }
    }
    throw new Error('此设备需要蓝牙或离线通信，App 暂不支持');
  }

  private static netOk(n: number): boolean {
    return n === 1 || n === 2 || n === 5 || n === 6 || n === 7;
  }

  private static orderParams(d: ZhuliDevice, netType: number): RawMap {
    const s: ZhuliSession | null = ZhuliApi.session;
    const m: RawMap = {};
    m['device_id'] = d.id;
    m['send_to_device'] = 1;
    m['staff_id'] = s === null ? '' : s.userId;
    m['act'] = 'consume';
    m['net_type'] = netType;
    m['port_name'] = 0;
    return m;
  }

  private static isDrinkingType(d: ZhuliDevice): boolean {
    return d.deviceType === 2 || d.deviceType === 4;
  }

  private static async collect(d: ZhuliDevice, netType: number): Promise<void> {
    await ZhuliApi.businessGet('device/collect_gprs_device_status', ZhuliApi.orderParams(d, netType));
  }

  static async prepare(deviceId: string): Promise<ZhuliPrepared> {
    const d: ZhuliDevice = await ZhuliApi.device(deviceId);
    if (!ZhuliApi.isDrinkingType(d)) {
      throw new Error('这不是饮水设备（device_type=' + d.deviceType.toString() + '）');
    }
    if (d.status === 6) {
      throw new Error('设备正在维护中');
    }
    const net: number = ZhuliApi.selectNetType(d);
    await ZhuliApi.collect(d, net);
    const s: ZhuliSession | null = ZhuliApi.session;
    return { device: d, netType: net, balance: s === null ? '' : s.balance };
  }

  // 避免平台已经建单时又发一次，造成重复订单/重复计费。
  static async startWater(d: ZhuliDevice): Promise<string> {
    const net: number = ZhuliApi.selectNetType(d);
    await ZhuliApi.collect(d, net);
    const data: Object | null = await ZhuliApi.businessGet('consume/create_order',
      ZhuliApi.orderParams(d, net));
    let orderId: string = '';
    if (typeof data === 'string') {
      orderId = data as string;
    } else if (data !== null) {
      orderId = ZhuliApi.str(data as RawMap, ['order_id', 'id']);
    }
    if (orderId.length === 0 || orderId === 'null') {
      throw new Error('平台未返回订单号，请刷新订单确认');
    }
    return orderId;
  }

  static async bill(orderId: string): Promise<ZhuliBill> {
    const params: RawMap = {};
    params['bill_id'] = orderId;
    params['use_type'] = 'consume';
    const data: Object | null = await ZhuliApi.businessGet('staff/get_bill_detail_by_id', params);
    if (data === null) {
      throw new Error('账单信息为空');
    }
    const m: RawMap = data as RawMap;
    const amount: string = ZhuliApi.str(m, ['consume_money']);
    const out: ZhuliBill = {
      orderId: orderId,
      status: ZhuliApi.str(m, ['status']),
      amount: amount
    };
    return out;
  }

  static isFinished(status: string): boolean {
    return status === 'finished' || status === 'refund' || status === 'cancel' ||
      status === 'cancelled' || status === 'canceled' || status === 'closed';
  }

  static async endOrder(orderId: string, deviceId: string): Promise<void> {
    const params: RawMap = {};
    params['order_id'] = orderId;
    params['device_id'] = deviceId;
    await ZhuliApi.businessGet('consume/remote_end_order', params);
  }

  static async activeDrinking(): Promise<ZhuliActiveOrder | null> {
    const params: RawMap = {};
    params['net_type'] = '[1,5,6,16,32,64,80]';
    const data: Object | null = await ZhuliApi.businessGet('consume/get_staff_consumeing', params);
    let arr: Object[] = [];
    if (data !== null) {
      if (Array.isArray(data)) {
        arr = data as Object[];
      } else {
        const inner: Object | undefined = (data as RawMap)['list'];
        if (Array.isArray(inner)) {
          arr = inner as Object[];
        }
      }
    }
    for (let i: number = 0; i < arr.length; i++) {
      const m: RawMap = arr[i] as RawMap;
      const type: string = ZhuliApi.str(m, ['consume_type', 'type']);
      const orderId: string = ZhuliApi.str(m, ['order_id', 'bill_id', 'id']);
      if (type !== 'drinking' || orderId.length === 0) {
        continue;
      }
      const out: ZhuliActiveOrder = {
        orderId: orderId,
        deviceId: ZhuliApi.str(m, ['device_id']),
        deviceName: ZhuliApi.str(m, ['device_name']),
        startedAt: ZhuliApi.str(m, ['create_at', 'start_time', 'started_at'])
      };
      return out;
    }
    return null;
  }

  static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, ms);
    });
  }

  // 消费记录（start/end 用 "YYYY-MM-DD HH:mm:ss"）
  static async records(start: string, end: string): Promise<ZhuliRecord[]> {
    const s: ZhuliSession | null = ZhuliApi.session;
    if (s === null) {
      return [];
    }
    const params: RawMap = {};
    params['staff_id'] = s.userId;
    params['start'] = start;
    params['end'] = end;
    const data: Object | null = await ZhuliApi.businessGet('consume/list_record_by_staffid', params);
    if (data === null) {
      return [];
    }
    let arr: Object[] = [];
    if (Array.isArray(data)) {
      arr = data as Object[];
    } else {
      const rec: Object | undefined = (data as RawMap)['records'];
      const inner: Object | undefined = (data as RawMap)['list'];
      if (Array.isArray(rec)) {
        arr = rec as Object[];
      } else if (Array.isArray(inner)) {
        arr = inner as Object[];
      }
    }
    const out: ZhuliRecord[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      const m: RawMap = arr[i] as RawMap;
      out.push({
        createAt: ZhuliApi.str(m, ['create_at', 'createAt', 'created_at', 'time']),
        amount: ZhuliApi.str(m, ['consume_money', 'amount', 'money']),
        deviceName: ZhuliApi.str(m, ['device_name', 'room_name', 'addr']),
        type: ZhuliApi.str(m, ['consume_type', 'type'])
      });
    }
    return out;
  }
}
