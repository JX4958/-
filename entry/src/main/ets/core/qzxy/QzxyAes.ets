// 解密后形如 "xxx-<十六进制整帧>"，"-" 后面的 hex 才是 0x86 结算回写要下发的字节。
import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { KlcxFrame } from './KlcxFrame';
import { DiagLog } from '../../common/DiagLog';

const AES_KEY: string = '20210118klcx@002';
const B64: string = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/';

export class QzxyAes {
  private static decoder: util.TextDecoder = new util.TextDecoder();

  private static base64Decode(input: string): Uint8Array {
    const out: number[] = [];
    let buffer: number = 0;
    let bits: number = 0;
    for (let i: number = 0; i < input.length; i++) {
      const c: string = input.charAt(i);
      if (c === '=') {
        break;
      }
      const v: number = B64.indexOf(c);
      if (v < 0) {
        break;
      }
      buffer = (buffer << 6) | v;
      bits += 6;
      if (bits >= 8) {
        bits -= 8;
        out.push((buffer >> bits) & 0xFF);
      }
    }
    const bytes: Uint8Array = new Uint8Array(out.length);
    for (let i: number = 0; i < out.length; i++) {
      bytes[i] = out[i];
    }
    return bytes;
  }

  private static stripPadding(data: Uint8Array): Uint8Array {
    let len: number = data.length;
    if (len === 0) {
      return data;
    }
    const pad: number = data[len - 1];
    if (pad >= 1 && pad <= len) {
      let allPad: boolean = true;
      for (let i: number = len - pad; i < len; i++) {
        if (data[i] !== pad) {
          allPad = false;
          break;
        }
      }
      if (allPad) {
        len -= pad;
      }
    }
    for (let i: number = 0; i < len; i++) {
      if (data[i] === 0) {
        len = i;
        break;
      }
    }
    return data.slice(0, len);
  }

  private static async aesDecrypt(data: Uint8Array): Promise<Uint8Array | null> {
    try {
      const keyGen: cryptoFramework.SymKeyGenerator = cryptoFramework.createSymKeyGenerator('AES128');
      const keyBlob: cryptoFramework.DataBlob = {
        data: new util.TextEncoder().encodeInto(AES_KEY)
      };
      const key: cryptoFramework.SymKey = await keyGen.convertKey(keyBlob);
      const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('AES128|ECB|NoPadding');
      await cipher.init(cryptoFramework.CryptoMode.DECRYPT_MODE, key, null);
      const out: cryptoFramework.DataBlob = await cipher.doFinal({ data: data });
      return out.data;
    } catch (e) {
      DiagLog.add('淋浴', '结算数据 AES 解密失败：' +
        (e instanceof Error ? e.message : '未知'));
      return null;
    }
  }

  static async decryptByAes(cipherText: string): Promise<string | null> {
    const text: string = cipherText.trim();
    if (text.length === 0) {
      return null;
    }
    let bytes: Uint8Array = QzxyAes.base64Decode(text);
    if (bytes.length > 0 && (bytes.length % 16) === 0) {
      const plain: Uint8Array | null = await QzxyAes.aesDecrypt(bytes);
      if (plain !== null) {
        bytes = plain;
      }
    }
    const stripped: Uint8Array = QzxyAes.stripPadding(bytes);
    if (stripped.length === 0) {
      return null;
    }
    try {
      return QzxyAes.decoder.decodeToString(stripped);
    } catch (e) {
      // 明文是 ASCII，解码器异常时退回逐字节拼接
      let s: string = '';
      for (let i: number = 0; i < stripped.length; i++) {
        s += String.fromCharCode(stripped[i]);
      }
      return s;
    }
  }

  // 返回 0x86 需要下发的整帧字节；失败返回 null
  static async decryptWriteBack(clData: string): Promise<number[] | null> {
    const plain: string | null = await QzxyAes.decryptByAes(clData);
    if (plain === null) {
      return null;
    }
    const dash: number = plain.indexOf('-');
    const hex: string = dash >= 0 ? plain.substring(dash + 1) : plain;
    return KlcxFrame.fromHex(hex);
  }
}
