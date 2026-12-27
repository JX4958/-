import { FileUtil } from '../../util/FileUtil';
import { DiagLog } from '../../common/DiagLog';

// 图书馆（libic，ic-web 那套空间预约系统）的本地状态。
//
// 为什么不在应用侧直接 HTTP：
//   ic-web 的鉴权是 CAS 换票 → `auth/token` → 之后每个请求带 token 头 + ic-cookie。
//   票只活在 WebView 里（和 jwcxk 一模一样），应用侧重走一遍 CAS 拿不到 CASTGC。
//   所以真正的抓取发生在 LibraryPage 的 WebView 上下文里（fetch 自带 cookie），
//   抓到后写回这里；首页卡片只读缓存，不做任何网络请求。
export class LibCampus {
  name: string = '';
  free: number = 0;
  total: number = 0;
  // 该馆下面的具体区域（自习室 / 阅览室 …），带各自的空位与总数
  areas: LibCampus[] = [];
}

export class LibraryStatus {
  freeTotal: number = 0;
  usedTotal: number = 0;
  campuses: LibCampus[] = [];
  // 当前登录读者（/account/info）
  readerName: string = '';
  readerNo: string = '';
  // 我的预约条数（/reserve/count）
  reserveCount: number = 0;
  // 「我的预约」一行摘要，没有预约就给空串
  reservationText: string = '';
  updatedAt: number = 0;
  // 是否已经成功拿到过数据（区分「没登录」和「登录了但今天没空位」）
  ok: boolean = false;
}

export class LibraryStore {
  private static cache: LibraryStatus | null = null;
  private static dir: string = '';

  static attach(ctx: Context): void {
    LibraryStore.dir = ctx.filesDir + '/session';
    FileUtil.ensureDir(LibraryStore.dir);
    const raw: string = FileUtil.syncPeek(LibraryStore.dir + '/libic.json');
    if (raw.length === 0) {
      return;
    }
    try {
      LibraryStore.cache = LibraryStore.decode(raw);
    } catch (e) {
      LibraryStore.cache = null;
    }
  }

  static status(): LibraryStatus | null {
    return LibraryStore.cache;
  }

  static set(s: LibraryStatus): void {
    LibraryStore.cache = s;
    // 通知首页卡片重绘
    AppStorage.setOrCreate('libTick', Date.now());
    FileUtil.writeText(LibraryStore.dir + '/libic.json', LibraryStore.encode(s));
  }

  static clear(): void {
    LibraryStore.cache = null;
    AppStorage.setOrCreate('libTick', Date.now());
    FileUtil.remove(LibraryStore.dir + '/libic.json');
  }

  // 首页卡片进来时调一下：没有缓存就什么都不做（真正拉取要有 WebView 上下文）
  static refreshIfStale(): void {
    const s: LibraryStatus | null = LibraryStore.cache;
    if (s === null) {
      return;
    }
    if (Date.now() - s.updatedAt > 15 * 60 * 1000) {
      DiagLog.add('图书馆', '缓存超过 15 分钟，进图书馆页时重新拉取');
    }
  }

  private static encode(s: LibraryStatus): string {
    const parts: string[] = [];
    parts.push(s.freeTotal.toString());
    parts.push(s.usedTotal.toString());
    parts.push(s.updatedAt.toString());
    parts.push(s.ok ? '1' : '0');
    parts.push(s.reservationText.replace(/[\r\n|]/g, ' '));
    parts.push(s.readerName.replace(/[\r\n|]/g, ' '));
    parts.push(s.readerNo.replace(/[\r\n|]/g, ' '));
    parts.push(s.reserveCount.toString());
    for (let i: number = 0; i < s.campuses.length; i++) {
      const c: LibCampus = s.campuses[i];
      const areas: string[] = [];
      for (let k: number = 0; k < c.areas.length; k++) {
        const a: LibCampus = c.areas[k];
        areas.push(a.name.replace(/[\r\n|]/g, ' ') + '\u0005' + a.free.toString() + '\u0005' + a.total.toString());
      }
      parts.push(c.name.replace(/[\r\n|]/g, ' ') + '\u0001' + c.free.toString() + '\u0001' + c.total.toString() +
        '\u0001' + areas.join('\u0004'));
    }
    return parts.join('\u0002');
  }

  private static decode(raw: string): LibraryStatus {
    const s: LibraryStatus = new LibraryStatus();
    const parts: string[] = raw.split('\u0002');
    if (parts.length < 8) {
      return s;
    }
    s.freeTotal = Number.parseInt(parts[0]);
    s.usedTotal = Number.parseInt(parts[1]);
    s.updatedAt = Number.parseInt(parts[2]);
    s.ok = parts[3] === '1';
    s.reservationText = parts[4];
    s.readerName = parts[5];
    s.readerNo = parts[6];
    s.reserveCount = Number.parseInt(parts[7]);
    for (let i: number = 8; i < parts.length; i++) {
      const f: string[] = parts[i].split('\u0001');
      if (f.length < 3) {
        continue;
      }
      const c: LibCampus = new LibCampus();
      c.name = f[0];
      c.free = Number.parseInt(f[1]);
      c.total = Number.parseInt(f[2]);
      if (f.length >= 4 && f[3].length > 0) {
        const areaParts: string[] = f[3].split('\u0004');
        for (let k: number = 0; k < areaParts.length; k++) {
          const af: string[] = areaParts[k].split('\u0005');
          if (af.length < 3) {
            continue;
          }
          const a: LibCampus = new LibCampus();
          a.name = af[0];
          a.free = Number.parseInt(af[1]);
          a.total = Number.parseInt(af[2]);
          if (isNaN(a.free)) { a.free = 0; }
          if (isNaN(a.total)) { a.total = 0; }
          c.areas.push(a);
        }
      }
      s.campuses.push(c);
    }
    if (isNaN(s.freeTotal)) { s.freeTotal = 0; }
    if (isNaN(s.usedTotal)) { s.usedTotal = 0; }
    if (isNaN(s.updatedAt)) { s.updatedAt = 0; }
    if (isNaN(s.reserveCount)) { s.reserveCount = 0; }
    return s;
  }
}
