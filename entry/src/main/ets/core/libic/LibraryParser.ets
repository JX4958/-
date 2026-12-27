import { LibraryStatus, LibCampus } from './LibraryStore';

// libic（Information Commons）返回结构的解析。
//
//   {"code":0,"data":[{"id":1,"name":"狮子山图书馆","totalCount":944,"remainCount":944,
//     "children":[{"name":"狮子山一楼","totalCount":36,"remainCount":36,
//       "children":[{"name":"一楼自习室","totalCount":36,"remainCount":36}]}]}]}
// 所以「剩余」= remainCount，「已用」= totalCount - remainCount，
// 汇总只取最细一层（有 children 就加 children），避免父子重复计。
//
// /homeMenu 恒空、/homeCampus 只有 id/name、/homeMenu/seatTree 要 roomIds+devIds
// （那是单房间座位图），都不是首页这块的取数口。

interface Metrics {
  free: number;
  total: number;
  used: number;
}

export class LibraryParser {
  private static readonly OPEN_KEYS: string[] = ['openNum'];
  private static readonly USED_KEYS: string[] = ['useNum', 'usedNum', 'usedCount', 'used', 'occupiedNum'];
  private static readonly TOTAL_KEYS: string[] = [
    'totalCount', 'seatNum', 'totalSeat', 'totalSeats', 'total', 'totalNum', 'deviceNum', 'devNum'
  ];
  private static readonly FREE_KEYS: string[] = [
    'remainCount', 'free', 'freeNum', 'freeCount', 'idle', 'idleNum', 'remain', 'remainNum',
    'surplus', 'surplusNum', 'emptyNum'
  ];
  private static readonly NAME_KEYS: string[] = [
    'campusName', 'name', 'label', 'title', 'areaName', 'buildName', 'buildingName'
  ];
  private static readonly CHILD_KEYS: string[] = [
    'children', 'childList', 'list', 'roomList', 'areaList', 'campusList', 'labs', 'rooms', 'areas'
  ];

  static parse(raw: string): LibraryStatus {
    const out: LibraryStatus = new LibraryStatus();
    const root: Record<string, Object> | null = LibraryParser.asObj(raw);
    if (root === null) {
      return out;
    }
    // seat = /seatMenu 的响应；seatTree 是历史键名，留着兼容缓存里的旧结构。
    const tree: Object | undefined = root['seat'] !== undefined ? root['seat'] : root['seatTree'];
    if (tree !== undefined && tree !== null) {
      const treeRec: Record<string, Object> | null = LibraryParser.asRec(tree);
      const data: Object | undefined = treeRec === null ? undefined : treeRec['data'];
      if (data !== undefined && data !== null) {
        LibraryParser.collectSeatData(data, out);
      }
    }
    // 我的预约条数：/reserve/count 的 data 是纯数字
    const cnt: Object | undefined = root['count'];
    if (cnt !== undefined && cnt !== null) {
      const cntRec: Record<string, Object> | null = LibraryParser.asRec(cnt);
      if (cntRec !== null) {
        const n: number = LibraryParser.num(cntRec, ['data']);
        if (n >= 0) {
          out.reserveCount = n;
        }
      }
    }
    // 当前读者：/account/info 的 data.trueName / logonName / accNo
    const acct: Object | undefined = root['acct'];
    if (acct !== undefined && acct !== null) {
      const acctRec: Record<string, Object> | null = LibraryParser.asRec(acct);
      const ad: Object | undefined = acctRec === null ? undefined : acctRec['data'];
      if (ad !== undefined && ad !== null) {
        const adRec: Record<string, Object> | null = LibraryParser.asRec(ad);
        if (adRec !== null) {
          out.readerName = LibraryParser.text(adRec, ['trueName', 'name', 'logonName', 'userName']);
          out.readerNo = LibraryParser.text(adRec, ['accNo', 'pid', 'logonName']);
        }
      }
    }
    LibraryParser.collectReservation(root, out);
    out.updatedAt = Date.now();
    out.ok = out.freeTotal > 0 || out.usedTotal > 0 || out.campuses.length > 0
      || out.reservationText.length > 0 || out.readerName.length > 0;
    return out;
  }

  // ── 座位树 ──
  // data 通常是「校区数组」，每个元素下面才是楼/层/房间。
  // 逐层汇总时只取最细一层（有子节点就用子节点），避免父级聚合和子级重复计一次。
  private static collectSeatData(data: Object, out: LibraryStatus): void {
    const list: Object[] | null = LibraryParser.asArray(data);
    if (list !== null) {
      for (let i: number = 0; i < list.length; i++) {
        const m: Metrics | null = LibraryParser.rollup(list[i], 0);
        if (m === null) {
          continue;
        }
        const rec: Record<string, Object> | null = LibraryParser.asRec(list[i]);
        const name: string = rec === null ? '' : LibraryParser.text(rec, LibraryParser.NAME_KEYS);
        if (name.length > 0 && out.campuses.length < 8) {
          const c: LibCampus = new LibCampus();
          c.name = name;
          c.free = m.free;
          c.total = m.total;
          if (rec !== null) {
            LibraryParser.collectAreas(rec, c);
          }
          out.campuses.push(c);
        }
        out.freeTotal += m.free;
        out.usedTotal += m.used;
      }
      return;
    }
    const whole: Metrics | null = LibraryParser.rollup(data, 0);
    if (whole !== null) {
      out.freeTotal = whole.free;
      out.usedTotal = whole.used;
    }
  }

  // 校区下面一层区域（自习室 / 阅览室 / 各楼层），展示成缩进小行
  private static collectAreas(rec: Record<string, Object>, c: LibCampus): void {
    for (let k: number = 0; k < LibraryParser.CHILD_KEYS.length; k++) {
      const child: Object | undefined = rec[LibraryParser.CHILD_KEYS[k]];
      const list: Object[] | null = LibraryParser.asArray(child);
      if (list === null) {
        continue;
      }
      for (let i: number = 0; i < list.length && c.areas.length < 10; i++) {
        const arec: Record<string, Object> | null = LibraryParser.asRec(list[i]);
        if (arec === null) {
          continue;
        }
        const m: Metrics | null = LibraryParser.rollup(list[i], 2);
        if (m === null || m.total <= 0) {
          continue;
        }
        const name: string = LibraryParser.text(arec, LibraryParser.NAME_KEYS);
        if (name.length === 0) {
          continue;
        }
        const a: LibCampus = new LibCampus();
        a.name = name;
        a.free = m.free;
        a.total = m.total;
        c.areas.push(a);
      }
      return;
    }
  }

  private static rollup(node: Object, depth: number): Metrics | null {
    if (depth > 7) {
      return null;
    }
    const list: Object[] | null = LibraryParser.asArray(node);
    if (list !== null) {
      return LibraryParser.sumList(list, depth);
    }
    const rec: Record<string, Object> | null = LibraryParser.asRec(node);
    if (rec === null) {
      return null;
    }
    // 先看子节点（更细一级），子节点没数字才用自己身上的
    const acc: Metrics | null = LibraryParser.sumChildren(rec, depth);
    if (acc !== null) {
      return acc;
    }
    return LibraryParser.metricsOf(rec);
  }

  private static sumChildren(rec: Record<string, Object>, depth: number): Metrics | null {
    let any: boolean = false;
    let free: number = 0;
    let total: number = 0;
    let used: number = 0;
    for (let k: number = 0; k < LibraryParser.CHILD_KEYS.length; k++) {
      const child: Object | undefined = rec[LibraryParser.CHILD_KEYS[k]];
      if (child === undefined || child === null) {
        continue;
      }
      const list: Object[] | null = LibraryParser.asArray(child);
      if (list === null) {
        continue;
      }
      const m: Metrics | null = LibraryParser.sumList(list, depth + 1);
      if (m !== null) {
        any = true;
        free += m.free;
        total += m.total;
        used += m.used;
      }
    }
    if (!any) {
      return null;
    }
    return { free: free, total: total, used: used };
  }

  private static sumList(list: Object[], depth: number): Metrics | null {
    let any: boolean = false;
    let free: number = 0;
    let total: number = 0;
    let used: number = 0;
    for (let i: number = 0; i < list.length; i++) {
      const m: Metrics | null = LibraryParser.rollup(list[i], depth + 1);
      if (m === null) {
        continue;
      }
      any = true;
      free += m.free;
      total += m.total;
      used += m.used;
    }
    return any ? { free: free, total: total, used: used } : null;
  }

  private static metricsOf(rec: Record<string, Object>): Metrics | null {
    const open: number = LibraryParser.num(rec, LibraryParser.OPEN_KEYS);
    const used: number = LibraryParser.num(rec, LibraryParser.USED_KEYS);
    let total: number = LibraryParser.num(rec, LibraryParser.TOTAL_KEYS);
    const freeAlias: number = LibraryParser.num(rec, LibraryParser.FREE_KEYS);
    if (open < 0 && used < 0 && total < 0 && freeAlias < 0) {
      return null;
    }
    if (total < 0 && open >= 0) {
      total = open;
    }
    let free: number = -1;
    if (open >= 0 && used >= 0) {
      free = open - used;
    } else if (freeAlias >= 0) {
      free = freeAlias;
    } else if (total >= 0 && used >= 0) {
      free = total - used;
    } else if (total >= 0) {
      free = total;
    }
    if (free < 0 && total <= 0) {
      return null;
    }
    const t: number = total < 0 ? free : total;
    const u: number = used >= 0 ? used : (t - (free < 0 ? 0 : free));
    return { free: free < 0 ? 0 : free, total: t, used: u < 0 ? 0 : u };
  }

  // ── 我的预约 ──
  private static collectReservation(root: Record<string, Object>, out: LibraryStatus): void {
    const own: Object | undefined = root['own'];
    if (own === undefined || own === null) {
      return;
    }
    const ownRec: Record<string, Object> | null = LibraryParser.asRec(own);
    if (ownRec === null) {
      return;
    }
    let data: Object | undefined = ownRec['data'];
    if (data === undefined || data === null) {
      return;
    }
    let list: Object[] | null = LibraryParser.asArray(data);
    if (list === null) {
      const dataRec: Record<string, Object> | null = LibraryParser.asRec(data);
      if (dataRec !== null) {
        list = LibraryParser.asArray(dataRec['records']);
        if (list === null) {
          list = LibraryParser.asArray(dataRec['list']);
        }
        if (list === null) {
          list = LibraryParser.asArray(dataRec['rows']);
        }
      }
    }
    if (list === null || list.length === 0) {
      return;
    }
    const first: Record<string, Object> | null = LibraryParser.asRec(list[0]);
    if (first === null) {
      return;
    }
    const room: string = LibraryParser.text(first,
      ['roomName', 'devName', 'deviceName', 'areaName', 'spaceName', 'labName']);
    const begin: string = LibraryParser.text(first,
      ['beginTime', 'beginDate', 'startTime', 'resvBeginTime']);
    const end: string = LibraryParser.text(first, ['endTime', 'endDate', 'resvEndTime']);
    const time: string = end.length > 0 ? (begin + ' - ' + end) : begin;
    if (room.length > 0) {
      out.reservationText = room + (time.length > 0 ? ' · ' + time : '');
    }
  }

  // ── 基础工具 ──
  private static asObj(text: string): Record<string, Object> | null {
    try {
      const v: Object = JSON.parse(text) as Object;
      if (typeof v === 'string') {
        return LibraryParser.asObj(v as string);
      }
      return v as Record<string, Object>;
    } catch (e) {
      return null;
    }
  }

  private static asRec(v: Object): Record<string, Object> | null {
    try {
      return v as Record<string, Object>;
    } catch (e) {
      return null;
    }
  }

  private static asArray(v: Object | undefined): Object[] | null {
    if (v === undefined || v === null) {
      return null;
    }
    try {
      const a: Object[] = v as Object[];
      if (Array.isArray(a)) {
        return a;
      }
    } catch (e) {
      return null;
    }
    return null;
  }

  private static num(o: Record<string, Object>, keys: string[]): number {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = o[keys[i]];
      if (v === undefined || v === null) {
        continue;
      }
      if (typeof v === 'number') {
        return v as number;
      }
      if (typeof v === 'string') {
        const n: number = Number.parseInt(v as string);
        if (!isNaN(n)) {
          return n;
        }
      }
    }
    return -1;
  }

  private static text(o: Record<string, Object>, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = o[keys[i]];
      if (v !== undefined && v !== null && typeof v === 'string') {
        const s: string = v as string;
        if (s.length > 0) {
          return s;
        }
      }
    }
    return '';
  }
}
