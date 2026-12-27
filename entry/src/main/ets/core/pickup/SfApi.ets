import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { Prefs } from '../../common/Prefs';

//   YishoufaProtocol：BASE / SECRET / SYS_CODE / IDENTITY_EPOCH_OFFSET、signature、staticSegment、buildIdentityCode
//   YishoufaApi：createIdentityCode、queryStudentWaittingWaybill 的路径与请求头
//   YishoufaRepository：拿 cookie 里的手机号、取码里的 10 位静态段、按秒拼身份码
// 这里存 Prefs；身份码的条码由本 App 自己画，不再开网页。

export class SfConst {
  static readonly BASE: string = 'https://mcs-mimp-web.sf-express.com';
  static readonly SECRET: string = 'wwesldfs29aniversaryvdld29';
  static readonly SYS: string = 'MCS-MIMP-CORE';
  static readonly EPOCH: number = 1640010000;
  static readonly ACS: string = 'ACS';
  static readonly REFERER: string = '/origin/a/mimp-member-right/campusZoneId';
  static readonly LOGIN_URL: string = 'https://mcs-mimp-web.sf-express.com/login';
  static readonly UA: string =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) ' +
      'Chrome/144.0.0.0 Safari/537.36';
  static readonly KEY_COOKIE: string = 'sf_mimp_cookie';
  static readonly KEY_SEG: string = 'sf_mimp_seg';
}

export interface SfParcelRow {
  storeName: string;
  pickUpCode: string;
  pickType: string;
}

export class SfApi {
  // 这里用纯 JS 实现，避免依赖 cryptoFramework 的版本差异。
  static md5(input: string): string {
    const bytes: number[] = SfApi.utf8Bytes(input);
    const msgLen: number = bytes.length;
    const words: number[] = [];
    for (let i: number = 0; i < msgLen; i++) {
      words[i >> 2] = (words[i >> 2] === undefined ? 0 : words[i >> 2]) | (bytes[i] << ((i % 4) * 8));
    }
    words[msgLen >> 2] = (words[msgLen >> 2] === undefined ? 0 : words[msgLen >> 2]) |
      (0x80 << ((msgLen % 4) * 8));
    const totalWords: number = (((msgLen + 8) >> 6) + 1) * 16;
    for (let i: number = 0; i < totalWords; i++) {
      if (words[i] === undefined) {
        words[i] = 0;
      }
    }
    words[(((msgLen + 8) >> 6) * 16) + 14] = msgLen * 8;
    let a: number = 0x67452301;
    let b: number = 0xEFCDAB89;
    let c: number = 0x98BADCFE;
    let d: number = 0x10325476;
    const S: number[] = [7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
      5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
      4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
      6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21];
    const K: number[] = [];
    for (let i: number = 0; i < 64; i++) {
      K[i] = Math.floor(Math.abs(Math.sin(i + 1)) * 4294967296) | 0;
    }
    for (let chunk: number = 0; chunk < totalWords; chunk += 16) {
      const oldA: number = a;
      const oldB: number = b;
      const oldC: number = c;
      const oldD: number = d;
      for (let i: number = 0; i < 64; i++) {
        let f: number = 0;
        let g: number = 0;
        if (i < 16) {
          f = (b & c) | ((~b) & d);
          g = i;
        } else if (i < 32) {
          f = (d & b) | ((~d) & c);
          g = (5 * i + 1) % 16;
        } else if (i < 48) {
          f = b ^ c ^ d;
          g = (3 * i + 5) % 16;
        } else {
          f = c ^ (b | (~d));
          g = (7 * i) % 16;
        }
        const tmp: number = d;
        d = c;
        c = b;
        const sum: number = (a + f + K[i] + (words[chunk + g] | 0)) | 0;
        b = (b + ((sum << S[i]) | (sum >>> (32 - S[i])))) | 0;
        a = tmp;
      }
      a = (a + oldA) | 0;
      b = (b + oldB) | 0;
      c = (c + oldC) | 0;
      d = (d + oldD) | 0;
    }
    return SfApi.hex(a) + SfApi.hex(b) + SfApi.hex(c) + SfApi.hex(d);
  }

  private static hex(n: number): string {
    let out: string = '';
    for (let i: number = 0; i < 4; i++) {
      const byte: number = (n >>> (i * 8)) & 0xFF;
      const s: string = byte.toString(16);
      out += s.length === 1 ? ('0' + s) : s;
    }
    return out;
  }

  private static utf8Bytes(s: string): number[] {
    const out: number[] = [];
    for (let i: number = 0; i < s.length; i++) {
      let c: number = s.charCodeAt(i);
      if (c < 0x80) {
        out.push(c);
      } else if (c < 0x800) {
        out.push(0xC0 | (c >> 6), 0x80 | (c & 0x3F));
      } else {
        out.push(0xE0 | (c >> 12), 0x80 | ((c >> 6) & 0x3F), 0x80 | (c & 0x3F));
      }
    }
    return out;
  }

  static signature(timestampMs: number): string {
    return SfApi.md5('token=' + SfConst.SECRET + '&timestamp=' + timestampMs.toString() +
      '&sysCode=' + SfConst.SYS);
  }

  static hasSession(cookie: string): boolean {
    const parts: string[] = cookie.split(';');
    for (let i: number = 0; i < parts.length; i++) {
      const name: string = parts[i].split('=')[0].trim();
      if (name === 'sessionId' || name === 'JSESSIONID' || name === '_login_user_id_') {
        return true;
      }
    }
    return false;
  }

  static mobileFromCookie(cookie: string): string {
    const wanted: string[] = ['_login_mobile_', 'login_mobile', 'mobile'];
    const parts: string[] = cookie.split(';');
    for (let i: number = 0; i < parts.length; i++) {
      const name: string = parts[i].split('=')[0].trim();
      if (wanted.indexOf(name) >= 0) {
        const raw: string = parts[i].substring(parts[i].indexOf('=') + 1);
        let digits: string = '';
        for (let j: number = 0; j < raw.length; j++) {
          const ch: string = raw.charAt(j);
          if (ch >= '0' && ch <= '9') {
            digits += ch;
          }
        }
        if (digits.length > 0) {
          return digits;
        }
      }
    }
    return '';
  }

  static staticSegment(code: string): string {
    const idx: number = code.indexOf(SfConst.ACS);
    if (idx < 0) {
      return '';
    }
    const seg: string = code.substring(idx + SfConst.ACS.length).trim();
    if (seg.length !== 10) {
      return '';
    }
    for (let i: number = 0; i < seg.length; i++) {
      const ch: string = seg.charAt(i);
      if (ch < '0' || ch > '9') {
        return '';
      }
    }
    return seg;
  }

  static currentCode(seg: string, timeSec: number): string {
    if (seg.length !== 10) {
      return '';
    }
    return (timeSec - SfConst.EPOCH).toString() + SfConst.ACS + seg;
  }

  static cachedCookie(): string {
    return Prefs.getString(SfConst.KEY_COOKIE, '');
  }

  static cachedSeg(): string {
    return Prefs.getString(SfConst.KEY_SEG, '');
  }

  static saveSession(cookie: string, seg: string): void {
    Prefs.setString(SfConst.KEY_COOKIE, cookie);
    Prefs.setString(SfConst.KEY_SEG, seg);
  }

  static clear(): void {
    Prefs.setString(SfConst.KEY_COOKIE, '');
    Prefs.setString(SfConst.KEY_SEG, '');
  }

  static async post(path: string, cookie: string): Promise<string> {
    const ts: number = Date.now();
    const headers: Record<string, string> = {
      'User-Agent': SfConst.UA,
      'Accept': 'application/json, text/plain, */*',
      'Content-Type': 'application/json;charset=UTF-8',
      'timestamp': ts.toString(),
      'signature': SfApi.signature(ts),
      'sysCode': SfConst.SYS,
      'channel': 'weixin',
      'platform': 'OTHER',
      'Origin': SfConst.BASE,
      'Referer': SfConst.BASE + SfConst.REFERER
    };
    if (cookie.length > 0) {
      headers['Cookie'] = cookie;
    }
    const req = http.createHttp();
    try {
      const resp = await req.request(SfConst.BASE + path, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: '{}',
        connectTimeout: 15000,
        readTimeout: 30000,
        expectDataType: http.HttpDataType.STRING
      } as http.HttpRequestOptions);
      if (resp.responseCode !== 200) {
        throw new Error('HTTP ' + resp.responseCode.toString());
      }
      return typeof resp.result === 'string' ? resp.result : '';
    } finally {
      req.destroy();
    }
  }

  // 返回服务端给的原始码（形如 <数列>ACS<10 位>），失败抛错
  static async createIdentityCode(cookie: string): Promise<string> {
    const body: string = await SfApi.post(
      '/mcs-mimp/commonPost/~memberManage~studentService~createIdentityCode', cookie);
    const json: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
    const err: Object | undefined = json['errorCode'];
    if (err !== undefined && err !== null) {
      const msg: Object | undefined = json['errorMessage'];
      throw new Error(msg !== undefined ? String(msg) : String(err));
    }
    const obj: string = json['obj'] === undefined || json['obj'] === null ? '' : String(json['obj']).trim();
    if (obj.length === 0 || obj === 'null') {
      throw new Error('身份码响应为空');
    }
    return obj;
  }

  static async waitingParcels(cookie: string): Promise<SfParcelRow[]> {
    const body: string = await SfApi.post(
      '/mcs-mimp/commonPost/~memberManage~studentService~queryStudentWaittingWaybill', cookie);
    const json: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
    const list: Object | undefined = json['obj'];
    const out: SfParcelRow[] = [];
    if (list === undefined || list === null || !Array.isArray(list)) {
      return out;
    }
    const arr: Object[] = list as Object[];
    for (let i: number = 0; i < arr.length; i++) {
      const item: Record<string, Object> = arr[i] as Record<string, Object>;
      out.push({
        storeName: SfApi.field(item, 'storeName'),
        pickUpCode: SfApi.field(item, 'pickUpCode'),
        pickType: SfApi.field(item, 'waitingPickType')
      });
    }
    return out;
  }

  private static field(obj: Record<string, Object>, key: string): string {
    const v: Object | undefined = obj[key];
    if (v === undefined || v === null) {
      return '';
    }
    return String(v).trim();
  }
}

// 统一把 @ohos.net.http 的错误翻译成人话，页面层直接拿去提示
export function sfErrText(e: Object): string {
  const be = e as BusinessError;
  if (be !== null && be !== undefined && be.code !== undefined) {
    return '网络错误（' + be.code.toString() + '）';
  }
  const err = e as Error;
  if (err !== null && err !== undefined && err.message !== undefined) {
    return err.message;
  }
  return '请求失败';
}
