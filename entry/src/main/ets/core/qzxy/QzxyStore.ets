// 趣智校园登录态与已绑定水控设备的本地存储。
//
// 登录成功后服务端给 loginCode / userId / accountId / projectId / telephone，
// 之后每个请求都要带回这五个字段（见 QzxyApi 的 authFields），所以必须跨进程存活。
//
// 扫码 / 附近扫描拿到 MAC 后调 /device/info/mac 换取 DeviceInfo，再落到本地。

import { FileUtil } from '../../util/FileUtil';
import { DiagLog } from '../../common/DiagLog';

const SESSION_FILE: string = '/qzxy_session.json';

export interface QzxyAuth {
  loginCode: string;
  userId: string;
  accountId: string;
  projectId: string;
  telephone: string;
  // 服务端 userAccount.name，用于界面显示
  name: string;
}

export interface QzxyDevice {
  deviceId: number;
  snCode: string;
  macAddress: string;
  realMac: string;
  deviceName: string;
  bigTypeId: number;
  smallTypeId: number;
  bigTypeName: string;
  smallTypeName: string;
  isBle: boolean;
}

interface QzxySaved {
  auth?: QzxyAuth;
  devices?: QzxyDevice[];
}

export class QzxyStore {
  private static auth: QzxyAuth | null = null;
  private static devices: QzxyDevice[] = [];
  private static filePath: string = '';

  static attach(ctx: Context): void {
    QzxyStore.filePath = ctx.filesDir + SESSION_FILE;
    const text: string = FileUtil.syncPeek(QzxyStore.filePath);
    if (text.length === 0) {
      return;
    }
    try {
      const saved: QzxySaved = JSON.parse(text) as QzxySaved;
      const a: QzxyAuth | undefined = saved.auth;
      if (a !== undefined && a.loginCode !== undefined && a.loginCode.length > 0) {
        QzxyStore.auth = a;
      }
      const d: QzxyDevice[] | undefined = saved.devices;
      QzxyStore.devices = d === undefined ? [] : d;
      DiagLog.add('淋浴', '已载入趣智登录态：' + (QzxyStore.auth === null ? '无' : '手机号 ' + QzxyStore.auth.telephone)
        + '，设备 ' + QzxyStore.devices.length.toString() + ' 台');
    } catch (e) {
      QzxyStore.auth = null;
      QzxyStore.devices = [];
    }
  }

  static current(): QzxyAuth | null {
    return QzxyStore.auth;
  }

  static isLoggedIn(): boolean {
    return QzxyStore.auth !== null && QzxyStore.auth.loginCode.length > 0;
  }

  static async setAuth(ctx: Context, a: QzxyAuth): Promise<void> {
    QzxyStore.auth = a;
    await QzxyStore.flush(ctx);
    DiagLog.add('淋浴', '趣智登录成功：' + a.telephone + ' / ' + a.name);
  }

  static async logout(ctx: Context): Promise<void> {
    QzxyStore.auth = null;
    QzxyStore.devices = [];
    if (QzxyStore.filePath.length > 0) {
      await FileUtil.remove(QzxyStore.filePath);
    }
    DiagLog.add('淋浴', '已退出趣智账号并清空本地设备');
  }

  static deviceList(): QzxyDevice[] {
    return QzxyStore.devices;
  }

  static async upsertDevice(ctx: Context, d: QzxyDevice): Promise<void> {
    const out: QzxyDevice[] = [];
    let replaced: boolean = false;
    for (let i: number = 0; i < QzxyStore.devices.length; i++) {
      const old: QzxyDevice = QzxyStore.devices[i];
      if (old.snCode === d.snCode || old.deviceId === d.deviceId) {
        out.push(d);
        replaced = true;
      } else {
        out.push(old);
      }
    }
    if (!replaced) {
      out.push(d);
    }
    QzxyStore.devices = out;
    await QzxyStore.flush(ctx);
    DiagLog.add('淋浴', '已绑定水控设备：' + d.deviceName + ' / ' + d.snCode);
  }

  static async removeDevice(ctx: Context, snCode: string): Promise<void> {
    const out: QzxyDevice[] = [];
    for (let i: number = 0; i < QzxyStore.devices.length; i++) {
      if (QzxyStore.devices[i].snCode !== snCode) {
        out.push(QzxyStore.devices[i]);
      }
    }
    QzxyStore.devices = out;
    await QzxyStore.flush(ctx);
  }

  private static async flush(ctx: Context): Promise<void> {
    if (QzxyStore.filePath.length === 0) {
      QzxyStore.filePath = ctx.filesDir + SESSION_FILE;
    }
    const saved: QzxySaved = { auth: QzxyStore.auth === null ? undefined : QzxyStore.auth, devices: QzxyStore.devices };
    await FileUtil.writeText(QzxyStore.filePath, JSON.stringify(saved));
  }
}
