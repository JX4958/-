/**
 * 凯路水控 BLE 链路：扫描、连接、分包发送、等待应答。
 * 服务 FF00，notify 特征 FF01，write 特征 FF02。
 */

import { ble, access, constant } from '@kit.ConnectivityKit';
import { util } from '@kit.ArkTS';
import { BusinessError } from '@kit.BasicServicesKit';
import { KlcxFrame, KlcxQueryState, KlcxFrameParts } from './KlcxFrame';
import { DiagLog } from '../../common/DiagLog';

const SVC: string = '0000FF00-0000-1000-8000-00805F9B34FB';
const CH_NOTIFY: string = '0000FF01-0000-1000-8000-00805F9B34FB';
const CH_WRITE: string = '0000FF02-0000-1000-8000-00805F9B34FB';
const NAME_KEY: string = 'KLCXKJ';
const CHUNK: number = 20;
const CHUNK_GAP: number = 20;
const CONNECT_TIMEOUT: number = 15000;

export enum BleOpenError {
  None = 'none',
  NoAdapter = 'noadapter',
  NoService = 'noservice',
  ConnectFailed = 'connectfail',
  NoResponse = 'noresponse'
}

export interface BleConnectOutcome {
  ok: boolean;
  // ok 成功；fail 连不上；nlink 连上了但拿不到服务（链路不稳，可重试）；noservice 设备没水控协议
  code: string;
  reason: string;
}

export interface BleCallResult {
  ok: boolean;
  payload: number[];
  frame: number[];
  reason: string;
}

export class BleShowerLink {
  private device: ble.GattClientDevice | null = null;
  private writeChar: ble.BLECharacteristic | null = null;
  private notifyChar: ble.BLECharacteristic | null = null;
  private connected: boolean = false;
  private notifyReady: boolean = false;
  private mtu: number = 23;
  private waitCmd: number = -1;
  private waitResolve: ((v: KlcxFrameParts) => void) | null = null;
  private waitReject: ((e: Error) => void) | null = null;
  private timer: number = -1;
  // FF02 是文本帧，可能被拆成多条通知，这里做累积
  private rxBuf: string = '';
  private stateCb: ((st: ble.BLEConnectionChangeState) => void) | null = null;
  private changeCb: ((d: ble.BLECharacteristic) => void) | null = null;

  isConnected(): boolean {
    return this.connected;
  }

  static available(): boolean {
    try {
      return access.getState() === access.BluetoothState.STATE_ON;
    } catch (e) {
      return false;
    }
  }

  private static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout((): void => { resolve(); }, ms);
    });
  }

  // 附近扫描：返回 [deviceId, 名称, rssi] 列表。
  static async scan(ms: number): Promise<string[][]> {
    const out: string[][] = [];
    let listener: ((r: Array<ble.ScanResult>) => void) | null = null;
    try {
      listener = (results: Array<ble.ScanResult>): void => {
        for (let i: number = 0; i < results.length; i++) {
          const r: ble.ScanResult = results[i];
          out.push([r.deviceId, r.deviceName !== undefined ? r.deviceName : '',
            (r.rssi === undefined ? 0 : r.rssi).toString()]);
        }
      };
      ble.on('BLEDeviceFind', listener);
      // 带 service 过滤会漏掉「服务 UUID 只出现在广播数据里」的老水表；
      ble.startBLEScan(null);
      await BleShowerLink.sleep(ms);
      ble.stopBLEScan();
    } catch (e) {
      const err = e as BusinessError;
      DiagLog.add('淋浴', '蓝牙扫描失败：' + (err.message === undefined ? '' : err.message));
    }
    if (listener !== null) {
      try {
        ble.off('BLEDeviceFind', listener);
      } catch (e) {
        // 忽略
      }
    }
    return out;
  }

  // 兜底：鸿蒙的 deviceId 可能是系统分配的随机地址，和二维码上的 MAC 对不上，
  // 只能靠广播名字认出「这台是凯路水表」。
  private static async findDeviceId(addr: string, ms: number): Promise<string> {
    const list: string[][] = await BleShowerLink.scan(ms);
    const want: string = KlcxFrame.normalizeMac(addr);
    for (let i: number = 0; i < list.length; i++) {
      if (KlcxFrame.normalizeMac(list[i][0]) === want) {
        return list[i][0];
      }
    }
    for (let i: number = 0; i < list.length; i++) {
      const nm: string = list[i][1].toUpperCase();
      if (nm.indexOf(NAME_KEY) >= 0) {
        DiagLog.add('淋浴', '按名字认出凯路水表：' + list[i][1] + '（deviceId ' + list[i][0] + '）');
        return list[i][0];
      }
    }
    return '';
  }

  // 16-bit UUID 比较：'0000FF01-0000-…' 与 'FF01' 都认
  private static sameUuid(full: string, expected: string): boolean {
    const up: string = full.toUpperCase();
    if (up === expected) {
      return true;
    }
    const short: string = expected.substring(4, 8);
    if (up === short) {
      return true;
    }
    return up.indexOf(short) === 4 && up.endsWith('-0000-1000-8000-00805F9B34FB');
  }

  private static async writeCccd(dev: ble.GattClientDevice, n: ble.BLECharacteristic): Promise<boolean> {
    try {
      const raw: Uint8Array = new Uint8Array(2);
      raw[0] = 0x01;
      raw[1] = 0x00;
      const desc: ble.BLEDescriptor = {
        serviceUuid: n.serviceUuid,
        characteristicUuid: n.characteristicUuid,
        descriptorUuid: '00002902-0000-1000-8000-00805F9B34FB',
        descriptorValue: raw.buffer as ArrayBuffer
      };
      await dev.writeDescriptorValue(desc);
      return true;
    } catch (e) {
      DiagLog.add('淋浴', '写 CCCD 失败：' + (e as BusinessError).message);
      return false;
    }
  }

  // 连接并找到 FF01 / FF02；code=noservice 表示「这台设备不支持蓝牙控制」
  //          → discoverServices → onServicesDiscovered(拿到 FF00/FF01/FF02)
  //          → setCharacteristicNotification + 写 CCCD → onDescriptorWrite(ready)
  // 鸿蒙没有 discoverServices，getServices() 本身就带服务发现，所以必须在「连上之后」再取，
  async connect(macOrAddr: string): Promise<BleConnectOutcome> {
    const addr: string = KlcxFrame.connectAddress(macOrAddr);
    if (addr.length === 0) {
      return { ok: false, code: 'fail', reason: '设备地址无效' };
    }
    if (!BleShowerLink.available()) {
      return { ok: false, code: 'fail', reason: '蓝牙未开启（或本机没有蓝牙，模拟器连不了）' };
    }

    let r: BleConnectOutcome = await this.connectOnce(addr);
    if (r.ok) {
      return r;
    }

    // ② 鸿蒙上没扫到过的地址直连会报 2900099 Operation failed：先扫一圈拿到系统分配的
    //    deviceId，再用它连（同一个物理表，广播里的地址可能不是二维码上的 MAC）。
    if (r.code === 'fail' || r.code === 'nlink') {
      DiagLog.add('淋浴', '直连未成功（' + r.reason + '），扫描 5 秒后按扫到的 deviceId 重连');
      const scanned: string = await BleShowerLink.findDeviceId(addr, 5000);
      if (scanned.length > 0) {
        DiagLog.add('淋浴', '扫描命中 ' + scanned + '，改用它连接');
        r = await this.connectOnce(scanned);
        if (r.ok) {
          return r;
        }
      } else {
        DiagLog.add('淋浴', '扫描 5 秒没扫到 ' + addr + '（水表可能不在广播里）');
      }
    }

    if (r.code !== 'noservice') {
      await BleShowerLink.sleep(700);
      DiagLog.add('淋浴', '再直连一次 ' + addr);
      r = await this.connectOnce(addr);
    }
    return r;
  }

  // 释放一个 GattClientDevice：先摘监听，再断开、close。不摘监听直接 close 的话，
  // 同一地址下一次 createGattClientDevice + connect 会被系统判成重复句柄，回 2900099。
  private release(dev: ble.GattClientDevice | null): void {
    if (dev === null) {
      return;
    }
    const st: ((s: ble.BLEConnectionChangeState) => void) | null = this.stateCb;
    const ch: ((d: ble.BLECharacteristic) => void) | null = this.changeCb;
    this.stateCb = null;
    this.changeCb = null;
    if (st !== null) {
      try {
        dev.off('BLEConnectionStateChange', st);
      } catch (e) {
        // 忽略
      }
    }
    if (ch !== null) {
      try {
        dev.off('BLECharacteristicChange', ch);
      } catch (e) {
        // 忽略
      }
    }
    try {
      dev.disconnect();
    } catch (e) {
      // 已断开忽略
    }
    try {
      dev.close();
    } catch (e) {
      // 同上
    }
  }

  private async connectOnce(addr: string): Promise<BleConnectOutcome> {
    // 上一次的句柄必须先放干净，并留一点时间给系统回收
    this.release(this.device);
    this.device = null;
    this.writeChar = null;
    this.notifyChar = null;
    this.connected = false;
    this.notifyReady = false;
    this.rxBuf = '';
    await BleShowerLink.sleep(150);

    let dev: ble.GattClientDevice | null = null;
    try {
      dev = ble.createGattClientDevice(addr);
      this.device = dev;
      const self: BleShowerLink = this;
      this.changeCb = (data: ble.BLECharacteristic): void => {
        self.onNotify(data);
      };
      this.stateCb = (st: ble.BLEConnectionChangeState): void => {
        self.connected = st.state === constant.ProfileConnectionState.STATE_CONNECTED;
      };
      dev.on('BLECharacteristicChange', this.changeCb);
      dev.on('BLEConnectionStateChange', this.stateCb);

      dev.connect();
      const deadline: number = Date.now() + CONNECT_TIMEOUT;
      while (!this.connected && Date.now() < deadline) {
        await BleShowerLink.sleep(120);
      }
      if (!this.connected) {
        DiagLog.add('淋浴', '蓝牙连接超时 ' + (CONNECT_TIMEOUT / 1000).toString() + 's：' + addr);
        this.release(dev);
        this.device = null;
        return { ok: false, code: 'fail', reason: '连接超时，请靠近水表后重试' };
      }

      let services: Array<ble.GattService> = [];
      for (let round: number = 0; round < 8 && services.length === 0; round++) {
        try {
          services = await dev.getServices();
        } catch (e) {
          DiagLog.add('淋浴', 'getServices 第 ' + (round + 1).toString() + ' 次异常：' +
            ((e as BusinessError).message === undefined ? '' : (e as BusinessError).message));
        }
        if (services.length === 0) {
          await BleShowerLink.sleep(300);
        }
      }
      if (services.length === 0) {
        DiagLog.add('淋浴', '连上了但服务列表为空：' + addr);
        this.release(dev);
        this.device = null;
        return { ok: false, code: 'nlink', reason: '能连上但读不到服务列表，请靠近水表重试' };
      }

      let w: ble.BLECharacteristic | null = null;
      let n: ble.BLECharacteristic | null = null;
      for (let i: number = 0; i < services.length; i++) {
        const svc: ble.GattService = services[i];
        if (!BleShowerLink.sameUuid(svc.serviceUuid, SVC)) {
          continue;
        }
        const chars: ble.BLECharacteristic[] = svc.characteristics;
        for (let k: number = 0; k < chars.length; k++) {
          const u: string = chars[k].characteristicUuid;
          if (BleShowerLink.sameUuid(u, CH_WRITE)) {
            w = chars[k];
          } else if (BleShowerLink.sameUuid(u, CH_NOTIFY)) {
            n = chars[k];
          }
        }
      }
      if (w === null || n === null) {
        const uuids: string = services.map((s: ble.GattService): string => s.serviceUuid).join(',');
        DiagLog.add('淋浴', '未找到 FF00/FF01/FF02 特征——这台设备没有水控协议（服务 ' + uuids + '）');
        this.release(dev);
        this.device = null;
        return { ok: false, code: 'noservice', reason: '这台设备不支持蓝牙控制' };
      }
      this.writeChar = w;
      this.notifyChar = n;
      DiagLog.add('淋浴', '特征就绪：写 ' + w.characteristicUuid + '，收 ' + n.characteristicUuid);

      // 所以「打开通知」失败不直接判失败：重试一次，再手动写 CCCD，最后才放弃。
      let notifyOk: boolean = false;
      for (let round: number = 0; round < 2 && !notifyOk; round++) {
        try {
          await dev.setCharacteristicChangeNotification(n, true);
          notifyOk = true;
        } catch (e) {
          DiagLog.add('淋浴', '开启通知失败（第 ' + (round + 1).toString() + ' 次）：' +
            ((e as BusinessError).message === undefined ? '' : (e as BusinessError).message));
          await BleShowerLink.sleep(200);
        }
      }
      if (!notifyOk) {
        notifyOk = await BleShowerLink.writeCccd(dev, n);
      }
      if (!notifyOk) {
        DiagLog.add('淋浴', '无法开启 FF01 通知，链路未就绪');
        this.release(dev);
        this.device = null;
        this.connected = false;
        return { ok: false, code: 'nlink', reason: '无法开启设备通知，请靠近水表重试' };
      }
      this.notifyReady = true;

      // 这里也不动 MTU，避免个别表在 MTU 交换后状态机卡住。
      this.mtu = 23;

      DiagLog.add('淋浴', '蓝牙已连接 ' + addr + '（服务 ' + services.length.toString() +
        ' 个，MTU ' + this.mtu.toString() + '，通知已开）');
      return { ok: true, code: 'ok', reason: '' };
    } catch (e) {
      const err = e as BusinessError;
      const msg: string = err.message === undefined ? '蓝牙连接异常' : err.message;
      DiagLog.add('淋浴', '蓝牙连接异常：' + msg + (err.code === undefined ? '' : '（' + err.code.toString() + '）'));
      this.release(dev);
      this.device = null;
      this.connected = false;
      return { ok: false, code: 'fail', reason: msg };
    }
  }

  private onNotify(data: ble.BLECharacteristic): void {
    if (!BleShowerLink.sameUuid(data.characteristicUuid, CH_NOTIFY)) {
      return;
    }
    let text: string = '';
    try {
      const decoder: util.TextDecoder = new util.TextDecoder('utf-8');
      text = decoder.decode(new Uint8Array(data.characteristicValue));
    } catch (e) {
      return;
    }
    // 这里同样按行切，避免「完整帧 + 下一帧开头」粘在一起时整段校验失败。
    this.rxBuf += text;
    if (this.rxBuf.length > 4096) {
      this.rxBuf = '';
      return;
    }
    if (text.length > 0) {
      DiagLog.add('淋浴', 'BLE 通知 ' + text.length.toString() + ' 字符：' +
        text.replace(/\r/g, '').replace(/\n/g, '\\n').substring(0, 120));
    }
    while (this.rxBuf.indexOf('\n') >= 0) {
      const idx: number = this.rxBuf.indexOf('\n');
      const line: string = this.rxBuf.substring(0, idx + 1);
      this.rxBuf = this.rxBuf.substring(idx + 1);
      const parts = KlcxFrame.parseWire(line);
      if (parts === null) {
        DiagLog.add('淋浴', 'BLE 帧校验失败：' + line.replace(/\r/g, '').replace(/\n/g, '\\n').substring(0, 40));
        continue;
      }
      if (this.waitCmd === parts.cmd && this.waitResolve !== null) {
        const fn: ((v: KlcxFrameParts) => void) = this.waitResolve;
        this.waitResolve = null;
        this.waitReject = null;
        this.waitCmd = -1;
        if (this.timer >= 0) {
          clearTimeout(this.timer);
          this.timer = -1;
        }
        fn(parts);
      }
    }
  }

  async send(cmd: number, payload: number[], timeoutMs: number): Promise<BleCallResult> {
    if (!this.connected || !this.notifyReady || this.device === null || this.writeChar === null) {
      return { ok: false, payload: [], frame: [], reason: '蓝牙未连接' };
    }
    const wire: string = KlcxFrame.buildWire(cmd, payload);
    const bytes: Uint8Array = new Uint8Array(wire.length);
    for (let i: number = 0; i < wire.length; i++) {
      bytes[i] = wire.charCodeAt(i) & 0xFF;
    }
    this.waitCmd = cmd;
    this.rxBuf = '';
    const waited: Promise<KlcxFrameParts> = new Promise<KlcxFrameParts>((resolve: (v: KlcxFrameParts) => void,
      reject: (e: Error) => void): void => {
      this.waitResolve = resolve;
      this.waitReject = reject;
    });
    this.timer = setTimeout((): void => {
      const rej: ((e: Error) => void) | null = this.waitReject;
      this.waitResolve = null;
      this.waitReject = null;
      this.waitCmd = -1;
      this.timer = -1;
      if (rej !== null) {
        rej(new Error('noresponse'));
      }
    }, timeoutMs);
    // 每片都要等 onCharacteristicWrite(status=0) 才发下一片；鸿蒙对应 GattWriteType.WRITE(1)，
    try {
      DiagLog.add('淋浴', 'BLE 写入 cmd=0x' + cmd.toString(16) + ' 共 ' + bytes.length.toString() +
        ' 字节，分 ' + (Math.ceil(bytes.length / CHUNK)).toString() + ' 片');
      for (let off: number = 0; off < bytes.length; off += CHUNK) {
        const end: number = Math.min(off + CHUNK, bytes.length);
        const piece: Uint8Array = bytes.slice(off, end);
        const ch: ble.BLECharacteristic = {
          serviceUuid: this.writeChar.serviceUuid,
          characteristicUuid: this.writeChar.characteristicUuid,
          characteristicValue: piece.buffer as ArrayBuffer,
          descriptors: this.writeChar.descriptors,
          properties: this.writeChar.properties
        };
        await this.device.writeCharacteristicValue(ch, ble.GattWriteType.WRITE);
        if (end < bytes.length) {
          await BleShowerLink.sleep(CHUNK_GAP);
        }
      }
    } catch (e) {
      const err = e as BusinessError;
      DiagLog.add('淋浴', 'BLE 写入失败（cmd=0x' + cmd.toString(16) + '）：' +
        (err.message === undefined ? '' : err.message) +
        (err.code === undefined ? '' : '（' + err.code.toString() + '）'));
      if (this.timer >= 0) {
        clearTimeout(this.timer);
        this.timer = -1;
      }
      this.waitResolve = null;
      this.waitReject = null;
      this.waitCmd = -1;
      return { ok: false, payload: [], frame: [], reason: err.message === undefined ? '写入失败' : err.message };
    }
    let frameBack: number[] = [];
    let payloadBack: number[] = [];
    try {
      const parts: KlcxFrameParts = await waited;
      frameBack = parts.frame;
      payloadBack = parts.payload;
    } catch (e) {
      return { ok: false, payload: [], frame: [], reason: 'noresponse' };
    }
    return { ok: true, payload: payloadBack, frame: frameBack, reason: '' };
  }

  async query(): Promise<KlcxQueryState | null> {
    const r: BleCallResult = await this.send(0x23, [0x00], 8000);
    if (!r.ok) {
      DiagLog.add('淋浴', '查询状态无应答：' + r.reason);
      return null;
    }
    DiagLog.add('淋浴', '查询状态应答 payload=' + KlcxFrame.toHex(r.payload));
    return KlcxFrame.parseQueryState(r.payload);
  }

  // 0x21 下发费率包（开阀）
  async writeRate(downData: number[]): Promise<BleCallResult> {
    return await this.send(0x21, downData, 8000);
  }

  // 0x22 关阀
  async closeValve(): Promise<BleCallResult> {
    const r: BleCallResult = await this.send(0x22, [0x00], 8000);
    r.ok = r.ok && KlcxFrame.isAckOk(r.payload);
    return r;
  }

  // 0x85 抄表取用量
  async collect(): Promise<BleCallResult> {
    return await this.send(0x85, [0x00], 8000);
  }

  // 0x86 结算回写
  async writeBack(data: number[]): Promise<BleCallResult> {
    const r: BleCallResult = await this.send(0x86, data, 8000);
    r.ok = r.ok && KlcxFrame.isAckOk(r.payload);
    return r;
  }

  disconnect(): void {
    const dev: ble.GattClientDevice | null = this.device;
    this.device = null;
    this.writeChar = null;
    this.notifyChar = null;
    this.connected = false;
    this.notifyReady = false;
    this.rxBuf = '';
    if (this.timer >= 0) {
      clearTimeout(this.timer);
      this.timer = -1;
    }
    this.waitResolve = null;
    this.waitReject = null;
    this.waitCmd = -1;
    this.release(dev);
  }
}
