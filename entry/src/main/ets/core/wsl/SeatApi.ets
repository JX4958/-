import { http } from '@kit.NetworkKit';
import { DiagLog } from '../../common/DiagLog';
import { WslApi, WslSession } from './WslApi';

//   POST https://library-reservation.sicnu.edu.cn/AjaxService.ashx
//   请求体 {"TransCode":"…","Content":{…}}，响应 {"Status":0,"Data":{…}}
//   登录：User_authentication（Condition.OpenID=微生活 openid）→ Data.Record.Token，之后放请求头 userToken
//   楼栋 ResBuilding_selectlist → 自习室 ResClassRoom_enabledlist → 座位矩阵 ResSeat_listinfo
//   → 座位可约时段 ResSeat_enabletime → 下单 ResOrder_add → 我的预约 ResOrder_minelist / 取消 ResOrder_cancel

const URL: string = 'https://library-reservation.sicnu.edu.cn/AjaxService.ashx';

export interface SeatNode {
  id: number;
  name: string;
  level: string;
  children: SeatNode[];
}

export interface SeatRoom {
  id: number;
  name: string;
  buildingName: string;
  openTime: string;
  closeTime: string;
  seatNum: number;
  remark: string;
}

export interface SeatCell {
  id: string;
  no: string;
  busy: boolean;
}

export interface SeatRow {
  rowNo: number;
  seats: SeatCell[];
}

export interface SeatSlots {
  starts: string[];
  endsByStart: Map<string, string[]>;
  notice: string;
  blacklist: string;
}

export interface SeatOrder {
  id: string;
  building: string;
  room: string;
  seatNo: string;
  start: string;
  end: string;
  status: string;
  canSignIn: boolean;
  canSignOut: boolean;
}

type RawMap = Record<string, Object>;

// 请求体 {"TransCode":…,"Content":…}，ArkTS 不允许无类型字面量，用这个类拼
class SeatReq {
  TransCode: string = '';
  Content: Record<string, Object> = {};
}

export class SeatApi {
  private static token: string = '';

  static reset(): void {
    SeatApi.token = '';
  }

  private static openId(): string {
    const s: WslSession | null = WslApi.current();
    return s === null ? '' : s.userCode;
  }

  private static async post(transCode: string, content: RawMap, withToken: boolean): Promise<RawMap> {
    const req0: SeatReq = new SeatReq();
    req0.TransCode = transCode;
    req0.Content = content;
    const body: string = JSON.stringify(req0);
    const req: http.HttpRequest = http.createHttp();
    const header: Record<string, string> = { 'Accept': 'application/json', 'Content-Type': 'application/json; charset=utf-8' };
    if (withToken && SeatApi.token.length > 0) {
      header['userToken'] = SeatApi.token;
    }
    try {
      const resp: http.HttpResponse = await req.request(URL, {
        method: http.RequestMethod.POST,
        header: header,
        extraData: body,
        connectTimeout: 10000,
        readTimeout: 15000
      });
      const text: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('座位预约', transCode + ' → ' + resp.responseCode, text);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      const root: RawMap = JSON.parse(text) as RawMap;
      const status: number = SeatApi.num(root, 'Status');
      if (status !== 0) {
        const msg: string = SeatApi.str(root, 'Msg');
        throw new Error(msg.length > 0 ? msg : '服务返回 ' + status.toString());
      }
      const data: Object | undefined = root['Data'];
      if (data === undefined || data === null) {
        const empty: RawMap = {};
        return empty;
      }
      return data as RawMap;
    } finally {
      req.destroy();
    }
  }

  static async auth(): Promise<void> {
    if (SeatApi.token.length > 0) {
      return;
    }
    const open: string = SeatApi.openId();
    if (open.length === 0) {
      throw new Error('还没有绑定微生活身份');
    }
    const cond: RawMap = {};
    cond['OpenID'] = open;
    const content: RawMap = {};
    content['Condition'] = cond;
    const data: RawMap = await SeatApi.post('User_authentication', content, false);
    const rec: Object | undefined = data['Record'];
    if (rec === undefined || rec === null) {
      throw new Error('身份读取失败，请重新绑定微生活');
    }
    const tk: string = SeatApi.str(rec as RawMap, 'Token');
    if (tk.length === 0) {
      throw new Error('身份读取失败，请重新绑定微生活');
    }
    SeatApi.token = tk;
  }

  static async buildings(): Promise<SeatNode[]> {
    await SeatApi.auth();
    const data: RawMap = await SeatApi.post('ResBuilding_selectlist', {}, true);
    return SeatApi.toNodes(data['Record']);
  }

  // 自习室列表：按楼栋层级（level）取当天开放的房间
  static async rooms(level: string, date: string): Promise<SeatRoom[]> {
    await SeatApi.auth();
    const cond: RawMap = {};
    cond['Key'] = '';
    cond['Date'] = date;
    cond['BuidingLev'] = level;
    const content: RawMap = {};
    content['Condition'] = cond;
    const page: RawMap = {};
    page['PageNo'] = 1;
    page['PageSize'] = 50;
    content['Page'] = page;
    const data: RawMap = await SeatApi.post('ResClassRoom_enabledlist', content, true);
    const out: SeatRoom[] = [];
    const raw: Object | undefined = data['Record'];
    if (Array.isArray(raw)) {
      const a: Object[] = raw as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const m: RawMap = a[i] as RawMap;
        out.push({
          id: SeatApi.num(m, 'ID'),
          name: SeatApi.str(m, 'RoomCode'),
          buildingName: SeatApi.str(m, 'BuildingName'),
          openTime: SeatApi.str(m, 'OpenTime'),
          closeTime: SeatApi.str(m, 'CloseTime'),
          seatNum: SeatApi.num(m, 'SeatNum'),
          remark: SeatApi.str(m, 'Remark')
        });
      }
    }
    return out;
  }

  // 座位矩阵（按 RowNo 分排）
  static async seats(roomId: number, date: string): Promise<SeatRow[]> {
    await SeatApi.auth();
    const cond: RawMap = {};
    cond['Date'] = date;
    cond['ClassRoomID'] = roomId;
    const content: RawMap = {};
    content['Condition'] = cond;
    content['PageNo'] = 1;
    content['PageSize'] = 60;
    const data: RawMap = await SeatApi.post('ResSeat_listinfo', content, true);
    const out: SeatRow[] = [];
    const raw: Object | undefined = data['Record'];
    if (Array.isArray(raw)) {
      const a: Object[] = raw as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const m: RawMap = a[i] as RawMap;
        const seats: SeatCell[] = [];
        const list: Object | undefined = m['List'];
        if (Array.isArray(list)) {
          const l: Object[] = list as Object[];
          for (let j: number = 0; j < l.length; j++) {
            const s: RawMap = l[j] as RawMap;
            const info: Object | undefined = s['OrderInfo'];
            seats.push({
              id: SeatApi.str(s, 'ID'),
              no: SeatApi.str(s, 'SeatNo'),
              busy: info !== undefined && info !== null
            });
          }
        }
        out.push({ rowNo: SeatApi.num(m, 'RowNo'), seats: seats });
      }
    }
    return out;
  }

  // 某个座位某天可约的起/止时间
  static async slots(roomId: number, seatId: string, date: string): Promise<SeatSlots> {
    await SeatApi.auth();
    const cond: RawMap = {};
    cond['Date'] = date;
    cond['RoomID'] = roomId;
    cond['SeatID'] = seatId;
    const content: RawMap = {};
    content['Condition'] = cond;
    const data: RawMap = await SeatApi.post('ResSeat_enabletime', content, true);
    const rec: Object | undefined = data['Record'];
    const starts: string[] = [];
    const ends: Map<string, string[]> = new Map<string, string[]>();
    let blacklist: string = '';
    let notice: string = SeatApi.str(data, 'NoticeNoSign');
    if (rec !== undefined && rec !== null) {
      const m: RawMap = rec as RawMap;
      blacklist = SeatApi.str(m, 'BlackListDate');
      const lt: Object | undefined = m['ListTime'];
      if (lt !== undefined && lt !== null) {
        const map: RawMap = lt as RawMap;
        const keys: string[] = Object.keys(map);
        for (let i: number = 0; i < keys.length; i++) {
          starts.push(keys[i]);
          const arr: string[] = [];
          const raw: Object = map[keys[i]];
          if (Array.isArray(raw)) {
            const a: Object[] = raw as Object[];
            for (let j: number = 0; j < a.length; j++) {
              arr.push(a[j].toString());
            }
          }
          ends.set(keys[i], arr);
        }
      }
    }
    return { starts: starts, endsByStart: ends, notice: notice, blacklist: blacklist };
  }

  // 下单（不自动测试，页面上用户自己点确认）
  static async reserve(seatId: string, date: string, start: string, end: string): Promise<void> {
    await SeatApi.auth();
    const cond: RawMap = {};
    cond['Date'] = date;
    cond['SeatID'] = seatId;
    cond['StartTime'] = start;
    cond['EndTime'] = end;
    const content: RawMap = {};
    content['Condition'] = cond;
    await SeatApi.post('ResOrder_add', content, true);
  }

  static async myOrders(startDate: string, endDate: string): Promise<SeatOrder[]> {
    await SeatApi.auth();
    const cond: RawMap = {};
    cond['StartTime'] = startDate;
    cond['EndTime'] = endDate;
    const content: RawMap = {};
    content['Condition'] = cond;
    content['PageNo'] = 1;
    content['PageSize'] = 30;
    const data: RawMap = await SeatApi.post('ResOrder_minelist', content, true);
    const out: SeatOrder[] = [];
    const raw: Object | undefined = data['Record'];
    if (Array.isArray(raw)) {
      const a: Object[] = raw as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const m: RawMap = a[i] as RawMap;
        out.push({
          id: SeatApi.str(m, 'ID'),
          building: SeatApi.str(m, 'BuildingName'),
          room: SeatApi.str(m, 'RoomCode'),
          seatNo: SeatApi.str(m, 'SeatNo'),
          start: SeatApi.str(m, 'StartTime'),
          end: SeatApi.str(m, 'EndTime'),
          status: SeatApi.str(m, 'StatusName'),
          canSignIn: SeatApi.bool(m, 'CanSignIn'),
          canSignOut: SeatApi.bool(m, 'CanSignOut')
        });
      }
    }
    return out;
  }

  static async cancel(orderId: string): Promise<void> {
    await SeatApi.auth();
    const cond: RawMap = {};
    cond['ID'] = orderId;
    const content: RawMap = {};
    content['Condition'] = cond;
    await SeatApi.post('ResOrder_cancel', content, true);
  }

  private static toNodes(raw: Object | undefined): SeatNode[] {
    const out: SeatNode[] = [];
    if (!Array.isArray(raw)) {
      return out;
    }
    const a: Object[] = raw as Object[];
    for (let i: number = 0; i < a.length; i++) {
      const m: RawMap = a[i] as RawMap;
      out.push({
        id: SeatApi.num(m, 'ID'),
        name: SeatApi.str(m, 'BuildingName'),
        level: SeatApi.str(m, 'Level'),
        children: SeatApi.toNodes(m['Children'])
      });
    }
    return out;
  }

  private static str(m: RawMap, k: string): string {
    const v: Object | undefined = m[k];
    if (typeof v === 'string') {
      return v as string;
    }
    if (typeof v === 'number') {
      return (v as number).toString();
    }
    return '';
  }

  private static num(m: RawMap, k: string): number {
    const v: Object | undefined = m[k];
    if (typeof v === 'number') {
      return v as number;
    }
    if (typeof v === 'string') {
      const n: number = parseInt(v as string);
      return isNaN(n) ? 0 : n;
    }
    return 0;
  }

  private static bool(m: RawMap, k: string): boolean {
    const v: Object | undefined = m[k];
    if (typeof v === 'boolean') {
      return v as boolean;
    }
    if (typeof v === 'string') {
      return (v as string) === 'true' || (v as string) === '1';
    }
    if (typeof v === 'number') {
      return (v as number) === 1;
    }
    return false;
  }
}
