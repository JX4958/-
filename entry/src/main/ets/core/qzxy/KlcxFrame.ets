//
// native 帧：[0x60, 0x00, payloadLen + 3, 0x80, cmd, 0x00, payload..., checksum, 0x16]
//   · frame[2] = payloadLen + 3
//   · checksum = (0x80 + cmd + sum(payload)) & 0xFF
//   · 总长度 = frame[2] + 5
// 写 FF01 的形态是文本：'#' + 大写十六进制(native 帧) + '\n'
// 读 FF02 收到的也是同一形态（可带 '#'，末字节 0x0A）
//
// 命令码（BleController 各方法里的常量）：
//   0x21(33)  writeRate  下发费率包（开阀），payload = 服务端 downData 的字节
//   0x22(34)  closeValve 关阀，payload = [0x00]
//   0x23(35)  query      查询设备状态，payload = [0x00]
//   0x85(133) collect    抄表 / 取用量数据，payload = [0x00]
//   0x86(134) writeBack  结算回写，payload = 服务端下发的结算字节
// 应答成功判定：应答 payload 首字节 == 0x80（closeValve / writeRate / writeBack 一致）

export interface KlcxFrameParts {
  cmd: number;
  payload: number[];
  // 整帧（含 0x60 帧头、0x81/0x80 标志、校验和、0x16 帧尾）。
  frame: number[];
}

// DeviceQueryParser.parse 的结果（DeviceQueryState）
export interface KlcxQueryState {
  protocolType: string;
  randomNumber: string;
  state: number;
  devType: number;
  a1: number;
}

export class KlcxFrame {
  static toHex(bytes: number[]): string {
    let s: string = '';
    for (let i: number = 0; i < bytes.length; i++) {
      const b: number = bytes[i] & 0xFF;
      s += (b < 16 ? '0' : '') + b.toString(16);
    }
    return s.toUpperCase();
  }

  // 服务端下发的 downData 是十六进制串；奇数字节或非十六进制字符一律判无效
  static fromHex(text: string): number[] | null {
    let clean: string = text.trim();
    if (clean.indexOf('#') === 0) {
      clean = clean.substring(1);
    }
    clean = clean.replace(/[\r\n\t ]/g, '');
    if (clean.length === 0 || (clean.length % 2) !== 0) {
      return null;
    }
    const out: number[] = [];
    for (let i: number = 0; i < clean.length; i += 2) {
      const v: number = Number.parseInt(clean.substring(i, i + 2), 16);
      if (isNaN(v)) {
        return null;
      }
      out.push(v & 0xFF);
    }
    return out;
  }

  static build(cmd: number, payload: number[]): number[] {
    const frame: number[] = [];
    frame.push(0x60);
    frame.push(0x00);
    frame.push((payload.length + 3) & 0xFF);
    frame.push(0x80);
    frame.push(cmd & 0xFF);
    frame.push(0x00);
    let sum: number = 0x80 + (cmd & 0xFF);
    for (let i: number = 0; i < payload.length; i++) {
      frame.push(payload[i] & 0xFF);
      sum += payload[i] & 0xFF;
    }
    frame.push(sum & 0xFF);
    frame.push(0x16);
    return frame;
  }

  // 写 FF01 的文本：'#' + 大写 HEX + '\n'
  static buildWire(cmd: number, payload: number[]): string {
    return '#' + KlcxFrame.toHex(KlcxFrame.build(cmd, payload)) + '\n';
  }

  static parseWire(text: string): KlcxFrameParts | null {
    const bytes: number[] | null = KlcxFrame.fromHex(text);
    if (bytes === null) {
      return null;
    }
    return KlcxFrame.parse(bytes);
  }

  static parse(frame: number[]): KlcxFrameParts | null {
    if (frame.length < 8) {
      return null;
    }
    if ((frame[0] & 0xFF) !== 0x60) {
      return null;
    }
    if (frame.length !== (frame[2] & 0xFF) + 5) {
      return null;
    }
    if ((frame[frame.length - 1] & 0xFF) !== 0x16) {
      return null;
    }
    const payload: number[] = [];
    for (let i: number = 6; i < frame.length - 2; i++) {
      payload.push(frame[i] & 0xFF);
    }
    // 请求帧 frame[3]=0x80，设备应答常见 frame[3]=0x81（ACK 标志），
    let sum: number = (frame[3] & 0xFF) + (frame[4] & 0xFF);
    for (let i: number = 0; i < payload.length; i++) {
      sum += payload[i];
    }
    if ((sum & 0xFF) !== (frame[frame.length - 2] & 0xFF)) {
      return null;
    }
    return { cmd: frame[4] & 0xFF, payload: payload, frame: frame.slice() };
  }

  // DeviceQueryParser.parse：识别两代凯路设备的应答
  static parseQueryState(payload: number[]): KlcxQueryState | null {
    if (payload.length === 0 || payload[0] !== 0x80) {
      return null;
    }
    if (payload.length === 28) {
      // 老机型：不报 protocolType，随机数在 21..22，state 在 19
      const random: number[] = [payload[21], payload[22]];
      return {
        protocolType: '',
        randomNumber: KlcxFrame.toHex(random),
        state: payload[19],
        devType: payload[23],
        a1: payload[24]
      };
    }
    if (payload.length >= 31) {
      // 新机型：protocolType 在 19，随机数 24..27，state 28
      const proto: number = payload[19] & 0xFF;
      const random: number[] = [payload[24], payload[25], payload[26], payload[27]];
      return {
        protocolType: (proto < 16 ? '0' : '') + proto.toString(16).toUpperCase(),
        randomNumber: KlcxFrame.toHex(random),
        state: payload[28],
        devType: payload[29],
        a1: payload[30]
      };
    }
    return null;
  }

  // 设备应答是否「成功」：payload 首字节 0x80
  static isAckOk(payload: number[]): boolean {
    return payload.length > 0 && payload[0] === 0x80;
  }

  static normalizeMac(mac: string): string {
    return mac.replace(/:/g, '').replace(/-/g, '').toUpperCase();
  }

  // 连接地址：AA:BB:CC:DD:EE:FF
  // 实际可连的是把高两位置 1 的公网地址（例：047F0EDD0F1E → C47F0EDD0F1E）。
  static connectAddress(mac: string): string {
    let n: string = KlcxFrame.normalizeMac(mac);
    if (n.length !== 12) {
      return '';
    }
    const first: number = Number.parseInt(n.substring(0, 2), 16);
    if (!isNaN(first) && (first & 0xC0) === 0) {
      const hi: string = ((first | 0xC0) & 0xFF).toString(16).toUpperCase();
      n = (hi.length < 2 ? '0' + hi : hi) + n.substring(2);
    }
    const parts: string[] = [];
    for (let i: number = 0; i < 12; i += 2) {
      parts.push(n.substring(i, i + 2));
    }
    return parts.join(':');
  }
}
