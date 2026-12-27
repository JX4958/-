/**
 * 趣智校园签名与密码处理。
 * 包含同步 MD5、请求参数签名、设备帧签名与密码摘要。
 */

export class QzxyMd5 {
  private static readonly K: number[] = [
    0xd76aa478, 0xe8c7b756, 0x242070db, 0xc1bdceee,
    0xf57c0faf, 0x4787c62a, 0xa8304613, 0xfd469501,
    0x698098d8, 0x8b44f7af, 0xffff5bb1, 0x895cd7be,
    0x6b901122, 0xfd987193, 0xa679438e, 0x49b40821,
    0xf61e2562, 0xc040b340, 0x265e5a51, 0xe9b6c7aa,
    0xd62f105d, 0x02441453, 0xd8a1e681, 0xe7d3fbc8,
    0x21e1cde6, 0xc33707d6, 0xf4d50d87, 0x455a14ed,
    0xa9e3e905, 0xfcefa3f8, 0x676f02d9, 0x8d2a4c8a,
    0xfffa3942, 0x8771f681, 0x6d9d6122, 0xfde5380c,
    0xa4beea44, 0x4bdecfa9, 0xf6bb4b60, 0xbebfbc70,
    0x289b7ec6, 0xeaa127fa, 0xd4ef3085, 0x04881d05,
    0xd9d4d039, 0xe6db99e5, 0x1fa27cf8, 0xc4ac5665,
    0xf4292244, 0x432aff97, 0xab9423a7, 0xfc93a039,
    0x655b59c3, 0x8f0ccc92, 0xffeff47d, 0x85845dd1,
    0x6fa87e4f, 0xfe2ce6e0, 0xa3014314, 0x4e0811a1,
    0xf7537e82, 0xbd3af235, 0x2ad7d2bb, 0xeb86d391
  ];

  private static readonly S: number[] = [
    7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22, 7, 12, 17, 22,
    5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20, 5, 9, 14, 20,
    4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23, 4, 11, 16, 23,
    6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21, 6, 10, 15, 21
  ];

  private static rotl(x: number, n: number): number {
    return (((x << n) | (x >>> (32 - n))) & 0xFFFFFFFF) >>> 0;
  }

  private static u32(x: number): number {
    return x >>> 0;
  }

  static utf8Bytes(text: string): number[] {
    const out: number[] = [];
    for (let i: number = 0; i < text.length; i++) {
      let code: number = text.charCodeAt(i);
      // 代理对（emoji 等）：合成完整码点再按四字节编码
      if (code >= 0xD800 && code <= 0xDBFF && i + 1 < text.length) {
        const low: number = text.charCodeAt(i + 1);
        if (low >= 0xDC00 && low <= 0xDFFF) {
          code = 0x10000 + ((code - 0xD800) << 10) + (low - 0xDC00);
          i++;
        }
      }
      if (code < 0x80) {
        out.push(code);
      } else if (code < 0x800) {
        out.push(0xC0 | (code >> 6));
        out.push(0x80 | (code & 0x3F));
      } else if (code < 0x10000) {
        out.push(0xE0 | (code >> 12));
        out.push(0x80 | ((code >> 6) & 0x3F));
        out.push(0x80 | (code & 0x3F));
      } else {
        out.push(0xF0 | (code >> 18));
        out.push(0x80 | ((code >> 12) & 0x3F));
        out.push(0x80 | ((code >> 6) & 0x3F));
        out.push(0x80 | (code & 0x3F));
      }
    }
    return out;
  }

  private static toHexList(bytes: number[]): string {
    let s: string = '';
    for (let i: number = 0; i < bytes.length; i++) {
      const b: number = bytes[i] & 0xFF;
      s += (b < 16 ? '0' : '') + b.toString(16);
    }
    return s;
  }

  // md5Hex：标准 MD5，小写十六进制。
  static hex(text: string): string {
    const msg: number[] = QzxyMd5.utf8Bytes(text);
    const len: number = msg.length;
    // padding：补 1 个 0x80，再补到 len%64==56，末尾 8 字节写长度（小端）
    const withPad: number[] = [];
    for (let i: number = 0; i < len; i++) {
      withPad.push(msg[i]);
    }
    withPad.push(0x80);
    while ((withPad.length % 64) !== 56) {
      withPad.push(0);
    }
    const bitLen: number = len * 8;
    const low: number = bitLen & 0xFFFFFFFF;
    const high: number = Math.floor(bitLen / 4294967296) & 0xFFFFFFFF;
    withPad.push(low & 0xFF, (low >>> 8) & 0xFF, (low >>> 16) & 0xFF, (low >>> 24) & 0xFF);
    withPad.push(high & 0xFF, (high >>> 8) & 0xFF, (high >>> 16) & 0xFF, (high >>> 24) & 0xFF);

    let a0: number = 0x67452301;
    let b0: number = 0xefcdab89;
    let c0: number = 0x98badcfe;
    let d0: number = 0x10325476;

    const words: number[] = [];
    for (let chunk: number = 0; chunk < withPad.length; chunk += 64) {
      words.length = 0;
      for (let j: number = 0; j < 16; j++) {
        const off: number = chunk + j * 4;
        const w: number = (withPad[off] | (withPad[off + 1] << 8) |
          (withPad[off + 2] << 16) | (withPad[off + 3] << 24)) >>> 0;
        words.push(w);
      }
      let A: number = a0;
      let B: number = b0;
      let C: number = c0;
      let D: number = d0;
      for (let i: number = 0; i < 64; i++) {
        let F: number = 0;
        let g: number = 0;
        if (i < 16) {
          F = (B & C) | ((~B) & D);
          g = i;
        } else if (i < 32) {
          F = (D & B) | ((~D) & C);
          g = (5 * i + 1) % 16;
        } else if (i < 48) {
          F = B ^ C ^ D;
          g = (3 * i + 5) % 16;
        } else {
          F = C ^ (B | (~D));
          g = (7 * i) % 16;
        }
        F = F >>> 0;
        const sum: number = (A + F + QzxyMd5.K[i] + words[g]) >>> 0;
        const rotated: number = QzxyMd5.rotl(sum, QzxyMd5.S[i]);
        const newB: number = QzxyMd5.u32(B + rotated);
        A = D;
        D = C;
        C = B;
        B = newB;
      }
      a0 = QzxyMd5.u32(a0 + A);
      b0 = QzxyMd5.u32(b0 + B);
      c0 = QzxyMd5.u32(c0 + C);
      d0 = QzxyMd5.u32(d0 + D);
    }
    const digest: number[] = [];
    const parts: number[] = [a0, b0, c0, d0];
    for (let i: number = 0; i < 4; i++) {
      const v: number = parts[i];
      digest.push(v & 0xFF);
      digest.push((v >>> 8) & 0xFF);
      digest.push((v >>> 16) & 0xFF);
      digest.push((v >>> 24) & 0xFF);
    }
    return QzxyMd5.toHexList(digest);
  }

  // MD5Utils.encryptPassword：后 10 位大写
  static encryptPassword(password: string): string {
    const h: string = QzxyMd5.hex(password);
    const tail: string = h.length >= 10 ? h.substring(h.length - 10) : h;
    return tail.toUpperCase();
  }

  // SignUtils.smsSecret：11 位手机号前 3 + 后 4 + klcx 的 md5
  static smsSecret(phone: string): string {
    if (phone.length !== 11) {
      throw new Error('请输入 11 位手机号');
    }
    return QzxyMd5.hex(phone.substring(0, 3) + phone.substring(phone.length - 4) + 'klcx');
  }
}

const SIGN_APP_KEY: string = 'sign-kailu-855c74a88b8b494187c99b08b8c9a744';

export class QzxySign {
  // KlcxkjSigner.signParams
  static signParams(sessionKey: string, raw: string): string {
    if (sessionKey.length === 0) {
      return '';
    }
    const first: string = QzxyMd5.hex(raw + '&key=' + sessionKey);
    return QzxyMd5.hex(first + '&key=' + SIGN_APP_KEY);
  }

  // BleSignBuilder.rawOf：key 升序，key 与 value 直接相连（无分隔符）
  static rawOf(fields: Map<string, string>): string {
    const keys: string[] = [];
    fields.forEach((_v: string, k: string): void => {
      keys.push(k);
    });
    keys.sort((x: string, y: string): number => {
      if (x < y) {
        return -1;
      }
      return 1;
    });
    let raw: string = '';
    for (let i: number = 0; i < keys.length; i++) {
      const k: string = keys[i];
      const v: string | undefined = fields.get(k);
      raw += k + (v === undefined ? '' : v);
    }
    return raw;
  }

  // 开阀费率签名：只签 telephone / deviceId / xfModel / randomNumber；
  static signRateOrder(loginCode: string, telephone: string, deviceId: string,
                       xfModel: string, randomNumber: string): string {
    const m: Map<string, string> = new Map<string, string>();
    m.set('deviceId', deviceId);
    m.set('randomNumber', randomNumber.toLowerCase());
    m.set('telephone', telephone);
    m.set('xfModel', xfModel);
    return QzxySign.signParams(loginCode, QzxySign.rawOf(m));
  }

  // 用量上传签名：loginCode / telephone / xfData
  static signUpload(loginCode: string, telephone: string, xfData: string): string {
    const m: Map<string, string> = new Map<string, string>();
    m.set('loginCode', loginCode);
    m.set('telephone', telephone);
    m.set('xfData', xfData.toLowerCase());
    return QzxySign.signParams(loginCode, QzxySign.rawOf(m));
  }

  // 失败上报签名：consumeDate / loginCode / telephone
  static signFail(loginCode: string, telephone: string, consumeDate: string): string {
    const m: Map<string, string> = new Map<string, string>();
    m.set('consumeDate', consumeDate);
    m.set('loginCode', loginCode);
    m.set('telephone', telephone);
    return QzxySign.signParams(loginCode, QzxySign.rawOf(m));
  }

  // BleSignBuilder.macType：devType / a1 两个字节拼成 "%02x%02x"
  static macType(devType: number, a1: number): string {
    const hi: number = devType & 0xFF;
    const lo: number = a1 & 0xFF;
    return (hi < 16 ? '0' : '') + hi.toString(16) + (lo < 16 ? '0' : '') + lo.toString(16);
  }
}
