import { FileUtil } from '../../util/FileUtil';
import { ElectricBill, ElectricMeter } from './ElectricityApi';

// 智能用电的本地缓存（files/cache/electric.json）。
//
// 为什么要它：electricity-api 每次进页面都要重新加密请求、等 getUserInfo → getAccountInfo
// → getUseLog 三连，网络一慢就是整页空白 + 账单区「读取中…」反复闪。
// 现在改成「先出缓存、后台自动更新」：
//   · 进入页面时同步读这份快照，先把余额、设备、当前 tab 的账单画出来；
//   · 随后照常发请求，成功就覆盖缓存并刷新界面；
//   · 请求失败时保留缓存（只提示「显示的是上次同步的数据」），不再退化成空白页。
// 账单按「用能 / 充值」分开存，切 tab 时也能立刻出内容。
export class ElectricSnapshot {
  // 归属账号（userCode + roomAccountId），换账号后不允许串数据
  userCode: string = '';
  accountId: string = '';
  accountName: string = '';
  balance: string = '';
  totalScale: string = '';
  meters: ElectricMeter[] = [];
  useLogs: ElectricBill[] = [];
  rechargeLogs: ElectricBill[] = [];
  infoTs: number = 0;
  useTs: number = 0;
  rechargeTs: number = 0;
}

interface RawBill {
  kind: string;
  amount: string;
  date: string;
  dose: string;
  address: string;
}

interface RawMeter {
  typeName: string;
  address: string;
  balance: string;
  totalPower: string;
  lastScale: string;
  readTime: string;
}

interface RawSnapshot {
  userCode: string;
  accountId: string;
  accountName: string;
  balance: string;
  totalScale: string;
  meters: RawMeter[];
  useLogs: RawBill[];
  rechargeLogs: RawBill[];
  infoTs: number;
  useTs: number;
  rechargeTs: number;
}

export class ElectricStore {
  private static cache: ElectricSnapshot | null = null;
  private static dir: string = '';

  static attach(ctx: Context): void {
    ElectricStore.dir = ctx.filesDir + '/cache';
    FileUtil.ensureDir(ElectricStore.dir);
    const raw: string = FileUtil.syncPeek(ElectricStore.dir + '/electric.json');
    if (raw.length === 0) {
      return;
    }
    try {
      ElectricStore.cache = ElectricStore.decode(raw);
    } catch (e) {
      ElectricStore.cache = null;
    }
  }

  // 只返回属于当前微生活账号的快照，避免换号后看到上一个人的余额。
  static get(userCode: string): ElectricSnapshot | null {
    const s: ElectricSnapshot | null = ElectricStore.cache;
    if (s === null || s.userCode !== userCode) {
      return null;
    }
    return s;
  }

  static ensure(userCode: string): ElectricSnapshot {
    const cur: ElectricSnapshot | null = ElectricStore.get(userCode);
    if (cur !== null) {
      return cur;
    }
    const snap: ElectricSnapshot = new ElectricSnapshot();
    snap.userCode = userCode;
    ElectricStore.cache = snap;
    return snap;
  }

  static saveInfo(userCode: string, accountId: string, accountName: string, balance: string,
                  totalScale: string, meters: ElectricMeter[]): void {
    const snap: ElectricSnapshot = ElectricStore.ensure(userCode);
    snap.accountId = accountId;
    snap.accountName = accountName;
    snap.balance = balance;
    snap.totalScale = totalScale;
    snap.meters = meters;
    snap.infoTs = Date.now();
    ElectricStore.flush(snap);
  }

  static saveBills(userCode: string, recharge: boolean, list: ElectricBill[]): void {
    const snap: ElectricSnapshot = ElectricStore.ensure(userCode);
    if (recharge) {
      snap.rechargeLogs = list;
      snap.rechargeTs = Date.now();
    } else {
      snap.useLogs = list;
      snap.useTs = Date.now();
    }
    ElectricStore.flush(snap);
  }

  static bills(userCode: string, recharge: boolean): ElectricBill[] {
    const snap: ElectricSnapshot | null = ElectricStore.get(userCode);
    if (snap === null) {
      return [];
    }
    return recharge ? snap.rechargeLogs : snap.useLogs;
  }

  static billsTs(userCode: string, recharge: boolean): number {
    const snap: ElectricSnapshot | null = ElectricStore.get(userCode);
    if (snap === null) {
      return 0;
    }
    return recharge ? snap.rechargeTs : snap.useTs;
  }

  static clear(): void {
    ElectricStore.cache = null;
    FileUtil.remove(ElectricStore.dir + '/electric.json');
  }

  private static flush(snap: ElectricSnapshot): void {
    if (ElectricStore.dir.length === 0) {
      return;
    }
    try {
      FileUtil.writeText(ElectricStore.dir + '/electric.json', ElectricStore.encode(snap));
    } catch (e) {
      // 写盘失败不影响本次界面展示，下次刷新会重写。
    }
  }

  // 用 JSON 存：字段多、结构两层，比自定义分隔符好维护；解析失败按无缓存处理。
  private static encode(s: ElectricSnapshot): string {
    const raw: RawSnapshot = {
      userCode: s.userCode,
      accountId: s.accountId,
      accountName: s.accountName,
      balance: s.balance,
      totalScale: s.totalScale,
      meters: [],
      useLogs: [],
      rechargeLogs: [],
      infoTs: s.infoTs,
      useTs: s.useTs,
      rechargeTs: s.rechargeTs
    };
    for (let i: number = 0; i < s.meters.length; i++) {
      const m: ElectricMeter = s.meters[i];
      raw.meters.push({
        typeName: m.typeName, address: m.address, balance: m.balance,
        totalPower: m.totalPower, lastScale: m.lastScale, readTime: m.readTime
      });
    }
    for (let i: number = 0; i < s.useLogs.length; i++) {
      const b: ElectricBill = s.useLogs[i];
      raw.useLogs.push({ kind: b.kind, amount: b.amount, date: b.date, dose: b.dose, address: b.address });
    }
    for (let i: number = 0; i < s.rechargeLogs.length; i++) {
      const b: ElectricBill = s.rechargeLogs[i];
      raw.rechargeLogs.push({ kind: b.kind, amount: b.amount, date: b.date, dose: b.dose, address: b.address });
    }
    return JSON.stringify(raw);
  }

  private static decode(text: string): ElectricSnapshot {
    const raw: RawSnapshot = JSON.parse(text) as RawSnapshot;
    const s: ElectricSnapshot = new ElectricSnapshot();
    s.userCode = ElectricStore.tt(raw.userCode);
    s.accountId = ElectricStore.tt(raw.accountId);
    s.accountName = ElectricStore.tt(raw.accountName);
    s.balance = ElectricStore.tt(raw.balance);
    s.totalScale = ElectricStore.tt(raw.totalScale);
    s.infoTs = ElectricStore.ttNum(raw.infoTs);
    s.useTs = ElectricStore.ttNum(raw.useTs);
    s.rechargeTs = ElectricStore.ttNum(raw.rechargeTs);
    if (raw.meters !== undefined && raw.meters !== null) {
      for (let i: number = 0; i < raw.meters.length; i++) {
        const m: RawMeter = raw.meters[i];
        s.meters.push({
          typeName: ElectricStore.tt(m.typeName), address: ElectricStore.tt(m.address),
          balance: ElectricStore.tt(m.balance), totalPower: ElectricStore.tt(m.totalPower),
          lastScale: ElectricStore.tt(m.lastScale), readTime: ElectricStore.tt(m.readTime)
        });
      }
    }
    if (raw.useLogs !== undefined && raw.useLogs !== null) {
      for (let i: number = 0; i < raw.useLogs.length; i++) {
        const b: RawBill = raw.useLogs[i];
        s.useLogs.push({
          kind: ElectricStore.tt(b.kind), amount: ElectricStore.tt(b.amount),
          date: ElectricStore.tt(b.date), dose: ElectricStore.tt(b.dose), address: ElectricStore.tt(b.address)
        });
      }
    }
    if (raw.rechargeLogs !== undefined && raw.rechargeLogs !== null) {
      for (let i: number = 0; i < raw.rechargeLogs.length; i++) {
        const b: RawBill = raw.rechargeLogs[i];
        s.rechargeLogs.push({
          kind: ElectricStore.tt(b.kind), amount: ElectricStore.tt(b.amount),
          date: ElectricStore.tt(b.date), dose: ElectricStore.tt(b.dose), address: ElectricStore.tt(b.address)
        });
      }
    }
    return s;
  }

  private static tt(v: string | undefined | null): string {
    if (v === undefined || v === null) {
      return '';
    }
    return v as string;
  }

  private static ttNum(v: number | undefined | null): number {
    if (v === undefined || v === null || isNaN(v as number)) {
      return 0;
    }
    return v as number;
  }
}
