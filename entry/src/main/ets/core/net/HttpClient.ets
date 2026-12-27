import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppConst } from '../../common/AppConst';
import { NetworkException } from '../../common/ArkTypes';
import { NetError, NetErrorKind } from './NetError';
import { CookieStore } from './CookieStore';

export interface HttpResponse {
  code: number;
  body: string;
  finalUrl: string;
  setCookies: string[];
}

export interface RequestOpt {
  timeoutMs: number;
  withCookies: boolean;
  headers: Map<string, string>;
  ua: string;
}

export function defaultOpt(): RequestOpt {
  return {
    timeoutMs: 15000,
    withCookies: true,
    headers: new Map<string, string>(),
    ua: AppConst.UA_DESKTOP
  };
}

export function slowOpt(): RequestOpt {
  const o: RequestOpt = defaultOpt();
  o.timeoutMs = 45000;
  return o;
}

export function bulkOpt(): RequestOpt {
  const o: RequestOpt = defaultOpt();
  o.timeoutMs = 180000;
  return o;
}

export class JwHttpClient {
  private cookies: CookieStore;
  private onLog: ((event: string, url: string) => void) | null = null;

  constructor(cookies: CookieStore) {
    this.cookies = cookies;
  }

  setLogger(fn: (event: string, url: string) => void): void {
    this.onLog = fn;
  }

  async get(url: string, opt: RequestOpt): Promise<HttpResponse> {
    return await this.request('GET', url, '', opt);
  }

  async postForm(url: string, form: Map<string, string>, opt: RequestOpt): Promise<HttpResponse> {
    const parts: string[] = [];
    form.forEach((v: string, k: string): void => {
      parts.push(encodeURIComponent(k) + '=' + encodeURIComponent(v));
    });
    const body: string = parts.join('&');
    const o: RequestOpt = opt;
    o.headers.set('Content-Type', 'application/x-www-form-urlencoded');
    return await this.request('POST', url, body, o);
  }

  async postJson(url: string, body: string, opt: RequestOpt): Promise<HttpResponse> {
    opt.headers.set('Content-Type', 'application/json');
    return await this.request('POST', url, body, opt);
  }

  // 用 ARRAY_BUFFER 取回后交给 ImageKit 转 PixelMap 显示，绝不经过字符串解码。
  async getBytes(url: string, opt: RequestOpt): Promise<ArrayBuffer> {
    const req = http.createHttp();
    const headers: Record<string, string> = {};
    headers['User-Agent'] = opt.ua;
    opt.headers.forEach((v: string, k: string): void => {
      headers[k] = v;
    });
    if (opt.withCookies) {
      const cookie: string = this.cookies.loadForRequest(url);
      if (cookie.length > 0) {
        headers['Cookie'] = cookie;
      }
    }
    try {
      const resp = await req.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: opt.timeoutMs,
        readTimeout: opt.timeoutMs,
        expectDataType: http.HttpDataType.ARRAY_BUFFER
      } as http.HttpRequestOptions);
      const rawHeader: Record<string, string | string[]> = resp.header as Record<string, string | string[]>;
      const setCookies: string[] = JwHttpClient.extractSetCookie(rawHeader);
      if (opt.withCookies && setCookies.length > 0) {
        this.cookies.absorb(setCookies, url);
        await this.cookies.persist();
      }
      return resp.result as ArrayBuffer;
    } catch (e) {
      const err = e as BusinessError;
      throw NetError.fromCode(err.code ?? 0, err.message ?? '');
    } finally {
      req.destroy();
    }
  }

  private async request(method: 'GET' | 'POST', url: string, body: string,
                        opt: RequestOpt): Promise<HttpResponse> {
    const req = http.createHttp();
    const headers: Record<string, string> = {};
    headers['User-Agent'] = opt.ua;
    // 树维 / 正方这些服务端按 Accept 做内容协商：这里若把 html 排在前面，
    // 标注 @ResponseBody 的 JSON 接口也会被回成 Spring XML（<Map><data>…），
    // JSON.parse 直接崩、字段全丢。统一以 JSON 优先，浏览器语义的页面再各自覆盖。
    headers['Accept'] = 'application/json, text/plain, text/html, */*';
    headers['Accept-Language'] = 'zh-CN,zh;q=0.9';
    opt.headers.forEach((v: string, k: string): void => {
      headers[k] = v;
    });
    if (opt.withCookies) {
      const cookie: string = this.cookies.loadForRequest(url);
      if (cookie.length > 0) {
        headers['Cookie'] = cookie;
      }
    }
    try {
      const resp = await req.request(url, {
        method: method,
        header: headers,
        extraData: method === 'POST' ? body : undefined,
        connectTimeout: opt.timeoutMs,
        readTimeout: opt.timeoutMs,
        expectDataType: http.HttpDataType.STRING
      } as http.HttpRequestOptions);
      const text: string = typeof resp.result === 'string' ? resp.result : '';
      const rawHeader: Record<string, string | string[]> = resp.header as Record<string, string | string[]>;
      const setCookies: string[] = JwHttpClient.extractSetCookie(rawHeader);
      // @ohos.net.http 对一些响应（尤其是跨域 302 链）不把 Set-Cookie 放进 header，
      // 而是单独放在 resp.cookies 里；只读 header 会丢掉会话 Cookie，
      // 表现就是「SSO 明明落地了，下一个请求还是登录页」。
      const extraCookies: string[] = JwHttpClient.extractRespCookies(resp.cookies);
      for (let i: number = 0; i < extraCookies.length; i++) {
        setCookies.push(extraCookies[i]);
      }
      if (opt.withCookies && setCookies.length > 0) {
        this.cookies.absorb(setCookies, url);
        await this.cookies.persist();
      }
      if (this.onLog !== null) {
        this.onLog('http', url);
      }
      return {
        code: resp.responseCode,
        body: text,
        finalUrl: url,
        setCookies: setCookies
      };
    } catch (e) {
      const err = e as BusinessError;
      throw NetError.fromCode(err.code ?? 0, err.message ?? '');
    } finally {
      req.destroy();
    }
  }

  // resp.cookies 是平台单独暴露的 Set-Cookie 集合。格式可能是
  // "a=1; Path=/, b=2; Path=/" 或单条，这里按「属性尾部, 空格 + name=」切开。
  private static extractRespCookies(raw: string): string[] {
    if (raw === undefined || raw === null || raw.length === 0) {
      return [];
    }
    const out: string[] = [];
    const parts: string[] = raw.split(/,+ +/);
    for (let i: number = 0; i < parts.length; i++) {
      const p: string = parts[i].trim();
      if (p.length > 0) {
        out.push(p);
      }
    }
    return out;
  }

  // 不同 SDK 版本把 Set-Cookie 暴露为 set-cookie / cookies / Set-Cookie，这里做类型守卫。
  private static extractSetCookie(h: Record<string, string | string[]>): string[] {
    const out: string[] = [];
    const keys: string[] = Object.keys(h);
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      if (k.toLowerCase() !== 'set-cookie' && k.toLowerCase() !== 'cookies') {
        continue;
      }
      const v: string | string[] = h[k];
      if (typeof v === 'string') {
        out.push(v);
      } else if (Array.isArray(v)) {
        for (let j: number = 0; j < v.length; j++) {
          out.push(v[j]);
        }
      }
    }
    return out;
  }
}

// 关键平台差异：@ohos.net.http 自动跟随重定向，拿不到逐跳 Location。
// 因此会话失效一律以「最终响应 body 内容特征」判定，不再依赖 302。
export class SessionBodyGuard {
  static isZfLoginExpired(body: string): boolean {
    return body.indexOf('系统错误提示') >= 0 ||
      body.indexOf('登录已超时') >= 0 ||
      body.indexOf('Runtime Error') >= 0 ||
      body.indexOf('服务器错误') >= 0 ||
      body.indexOf('pwdFromId') >= 0 ||
      body.indexOf('/authserver/login') >= 0 ||
      body.indexOf('统一身份认证') >= 0;
  }

  // 课表系统失效后会被重定向到 CAS 登录页。只判 "sso/login"/"jwcxk"+"login"
  // 是判不出来的：真正的登录页正文是统一身份认证表单（含 pwdFromId）。
  // 还要再判一种：树维自己的「登入页面」（6923 字节，title=登入页面，
  // 页面里有 window.CONTEXT_PATH='/student' 和 authc-local 静态资源目录）。
  // 这张页既没有 authserver 也没有 pwdFromId —— 旧判定把它当成了正常页面，
  // 于是会话明明已失效却被记为「活着」，后续每个 JSON 接口都拿到 HTML，
  // JSON.parse 抛 "Unexpected Text in JSON: Invalid Token"。
  static isJwcxkLoginPage(body: string): boolean {
    return body.indexOf('pwdFromId') >= 0 ||
      body.indexOf('/authserver/login') >= 0 ||
      body.indexOf('统一身份认证') >= 0 ||
      body.indexOf('sso/login') >= 0 ||
      body.indexOf('登入页面') >= 0 ||
      body.indexOf('authc-local') >= 0 ||
      (body.indexOf('jwcxk') >= 0 && body.indexOf('login') >= 0);
  }

  static isZhxgUnauthorized(body: string): boolean {
    return body.indexOf('resultCode') >= 0 && body.indexOf('-200') >= 0 ||
      body.indexOf('用户未登录') >= 0;
  }

  static assertAlive(body: string, system: string): void {
    let expired: boolean = false;
    if (system === 'ZF') {
      expired = SessionBodyGuard.isZfLoginExpired(body);
    } else if (system === 'JWCXK') {
      expired = SessionBodyGuard.isJwcxkLoginPage(body);
    } else if (system === 'ZHXG') {
      expired = SessionBodyGuard.isZhxgUnauthorized(body);
    }
    if (expired) {
      throw new NetworkException(NetErrorKind.AUTH_EXPIRED, 401, '登录状态已失效，正在重新换取票据');
    }
  }
}
