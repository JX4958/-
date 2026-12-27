import { AppState } from '../../common/AppState';
import { AppConst } from '../../common/AppConst';
import { DiagLog } from '../../common/DiagLog';
import { AuthSystem } from '../auth/AuthSystem';
import { HttpResponse, slowOpt, RequestOpt, SessionBodyGuard } from '../net/HttpClient';

// 空闲教室查询（jwcxk /student/for-std/room-free 背后的树维 EAMS 接口）。
//   GET  /student/for-std/room-free                           → 渲染页，内嵌 _campusList / _roomTypeList
//   GET  /student/ws/room/get-buildings?campusId=&hasDataPermission=false
//   GET  /student/ws/room/get-rooms?buildingId=&hasDataPermission=false&hasUsableDepartPermission=false
//   GET  /student/ws/room-borrow/get-unit-campus?campusId=
//   GET  /student/ws/room-borrow/get-table-layout-campus?campusId=
//   POST /student/ws/room-borrow/free-list                    → { roomList: [...] }

export interface Campus {
  id: string;
  nameZh: string;
}

export interface Building {
  id: string;
  nameZh: string;
}

export interface RoomSimple {
  id: string;
  nameZh: string;
}

export interface RoomType {
  id: number;
  nameZh: string;
}

// 节次：上午1/上午2/…，带时间段与分段
export interface TimeUnit {
  value: string;
  name: string;
  time: string;
  changeTime: string;
  dayPart: string;
}

export interface FreeRoom {
  id: number;
  nameZh: string;
  campusName: string;
  buildingName: string;
  floor: number;
  seatsForLesson: number;
  roomTypeName: string;
  remark: string;
}

// —— 只用于 JSON.parse 类型化，字段全可选，缺了不炸 ——
interface RawName {
  nameZh?: string;
  id?: string;
}

interface RawIdName {
  id?: string;
  nameZh?: string;
  campus?: RawIdName;
}

interface RawRoomType {
  id?: number;
  nameZh?: string;
}

interface RawUnit {
  value?: string;
  name?: string;
  time?: string;
  changeTime?: string;
  dayPart?: string;
}

interface RawRoom {
  id?: number;
  nameZh?: string;
  floor?: number;
  seatsForLesson?: number;
  remark?: string;
  building?: RawIdName;
  roomType?: RawIdName;
}
interface RawRoomList {
  roomList?: RawRoom[];
}

// 查询参数。字段名与前端 room-free.js 提交体严格一致，改名服务端就查不到。
export interface FreeListParam {
  campusId: string;
  buildingId: string;
  roomId: string;
  roomType: number;
  seatsForLessonGte: number;
  byWeek: boolean;
  byTime: boolean;
  weeks: string[];
  startDateTime: string;
  endDateTime: string;
  units: string[];
  startTime: string;
  endTime: string;
  weekdays: string[];
}

export function emptyFreeParam(campusId: string): FreeListParam {
  return {
    campusId: campusId, buildingId: '', roomId: '', roomType: -1, seatsForLessonGte: -1,
    byWeek: false, byTime: false, weeks: [], startDateTime: '', endDateTime: '',
    units: [], startTime: '', endTime: '', weekdays: []
  };
}

// _campusList 页面上有多组同形数组（_roomTypeList/_units），必须按变量名分段再解析。
// 页面模板不是固定的：有时 key 带单引号（{'text':'…','value':1}），有时是标准 JSON
// （{"text":"…","value":1}），两种都要认，否则校区会解析成 0 个然后退到写死的常量。
const CAMPUS_RE: RegExp = /_campusList\s*=\s*\[([\s\S]*?)\]\s*;/;
const ROOMTYPE_RE: RegExp = /_roomTypeList\s*=\s*\[([\s\S]*?)\]\s*;/;
const ITEM_RE: RegExp = /['"]?text['"]?\s*:\s*['"]([^'"]+)['"]\s*,\s*['"]?value['"]?\s*:\s*(\d+)/g;

export class RoomFreeApi {
  private static readonly ORIGIN: string = AppConst.JWCXK_ORIGIN;

  private static async get(path: string, opt: RequestOpt, stage: number = 0): Promise<string> {
    await RoomFreeApi.ensure();
    const resp: HttpResponse = await AppState.get().client.get(RoomFreeApi.ORIGIN + path, opt);
    if (resp.code === 302 || resp.code === 401) {
      throw new Error('课表系统会话已失效，请重新登录课表系统');
    }
    if (resp.code < 200 || resp.code >= 400) {
      throw new Error('课表系统请求失败 ' + resp.code);
    }
    // 会话失效时不是 401，而是回一张「登入页面」HTML（6923 字节）。
    // 拿去 JSON.parse 会抛 "Unexpected Text in JSON: Invalid Token"，看着像接口坏了。
    const looksLogin: boolean = SessionBodyGuard.isJwcxkLoginPage(resp.body);
    DiagLog.add('空闲教室', 'GET ' + path + ' → ' + resp.code + ' len=' + resp.body.length +
      (looksLogin ? ' · 登录页' : '') + (stage > 0 ? ' · 恢复' + stage : ''));
    if (!looksLogin) {
      return resp.body;
    }
    if (stage === 0) {
      await RoomFreeApi.recoverFromWeb();
      return await RoomFreeApi.get(path, opt, 1);
    }
    if (stage === 1) {
      const ok: boolean = await AppState.get().session.silentSso(AuthSystem.JWCXK);
      if (ok) {
        return await RoomFreeApi.get(path, opt, 2);
      }
    }
    throw new Error('课表系统会话已失效，请重新打开课表页登录一次');
  }

  // require() 在没有可换的票据时会直接抛「会话已失效」，那样连一次请求都发不出去，
  // 也就拿不到 WebView 里那份还活着的会话。这里先回灌再判断，仍然失败就放行，
  // 由请求本身的登录页判定去处理（该报错时照样报错）。
  private static async ensure(): Promise<void> {
    try {
      await AppState.get().session.require(AuthSystem.JWCXK);
      return;
    } catch (e) {
      await RoomFreeApi.recoverFromWeb();
      try {
        await AppState.get().session.require(AuthSystem.JWCXK);
      } catch (e2) {
        // 放行，交给下面的请求与登录页判定。
      }
    }
  }

  private static async recoverFromWeb(): Promise<void> {
    try {
      const bridge = AppState.get().webBridge;
      await bridge.syncFromWeb(AppConst.JWCXK_ORIGIN + '/student/');
      await bridge.syncFromWeb(AppConst.JWCXK_ORIGIN + '/student/home');
      await bridge.syncFromWeb(AppConst.JWCXK_ORIGIN);
    } catch (e) {
      // 回灌失败就交给下一档静默换票。
    }
  }

  // 页面内联的中文是 \uXXXX 转义，取出来要解码，否则校区名会显示成 \u72ee\u5b50…
  private static unescapeUnicode(s: string): string {
    return s.replace(/\\u([0-9a-fA-F]{4})/g, (m: string, hex: string): string => {
      return String.fromCharCode(parseInt(hex, 16));
    });
  }

  private static pickList(html: string, re: RegExp): string[][] {
    const m: RegExpExecArray | null = re.exec(html);
    if (m === null || m.length < 2) {
      return [];
    }
    const out: string[][] = [];
    ITEM_RE.lastIndex = 0;
    let it: RegExpExecArray | null = ITEM_RE.exec(m[1]);
    while (it !== null) {
      out.push([it[2], RoomFreeApi.unescapeUnicode(it[1])]);
      it = ITEM_RE.exec(m[1]);
    }
    return out;
  }

  static async campuses(): Promise<Campus[]> {
    const out: Campus[] = [];
    try {
      const html: string = await RoomFreeApi.get('/student/for-std/room-free', slowOpt());
      const list: string[][] = RoomFreeApi.pickList(html, CAMPUS_RE);
      for (let i: number = 0; i < list.length; i++) {
        out.push({ id: list[i][0], nameZh: list[i][1] });
      }
      DiagLog.add('空闲教室', 'room-free 页取到校区 ' + out.length + ' 个');
    } catch (e) {
      DiagLog.add('空闲教室', '渲染页取校区失败：' + ((e instanceof Error) ? e.message : '未知'));
    }
    if (out.length === 0) {
      out.push({ id: '1', nameZh: '狮子山校区' });
      out.push({ id: '3', nameZh: '成龙校区' });
      out.push({ id: '9', nameZh: '遂宁校区' });
    }
    return out;
  }

  static async roomTypes(): Promise<RoomType[]> {
    const out: RoomType[] = [];
    try {
      const html: string = await RoomFreeApi.get('/student/for-std/room-free', slowOpt());
      const list: string[][] = RoomFreeApi.pickList(html, ROOMTYPE_RE);
      for (let i: number = 0; i < list.length; i++) {
        out.push({ id: Number(list[i][0]), nameZh: list[i][1] });
      }
    } catch (e) {
      // 教室类型只是筛选条件，取不到就不筛。
    }
    return out;
  }

  static async buildings(campusId: string): Promise<Building[]> {
    const json: string = await RoomFreeApi.get(
      '/student/ws/room/get-buildings?campusId=' + encodeURIComponent(campusId) +
      '&hasDataPermission=false', slowOpt());
    const raw: RawIdName[] = JSON.parse(json) as RawIdName[];
    const out: Building[] = [];
    for (let i: number = 0; i < raw.length; i++) {
      out.push({ id: raw[i].id ?? '', nameZh: raw[i].nameZh ?? '' });
    }
    return out;
  }

  static async rooms(buildingId: string): Promise<RoomSimple[]> {
    const json: string = await RoomFreeApi.get(
      '/student/ws/room/get-rooms?buildingId=' + encodeURIComponent(buildingId) +
      '&hasDataPermission=false&hasUsableDepartPermission=false', slowOpt());
    const raw: RawIdName[] = JSON.parse(json) as RawIdName[];
    const out: RoomSimple[] = [];
    for (let i: number = 0; i < raw.length; i++) {
      out.push({ id: raw[i].id ?? '', nameZh: raw[i].nameZh ?? '' });
    }
    return out;
  }

  static async units(campusId: string): Promise<TimeUnit[]> {
    const json: string = await RoomFreeApi.get(
      '/student/ws/room-borrow/get-unit-campus?campusId=' + encodeURIComponent(campusId), slowOpt());
    const raw: RawUnit[] = JSON.parse(json) as RawUnit[];
    const out: TimeUnit[] = [];
    for (let i: number = 0; i < raw.length; i++) {
      out.push({
        value: raw[i].value ?? '', name: raw[i].name ?? '',
        time: raw[i].time ?? '', changeTime: raw[i].changeTime ?? '', dayPart: raw[i].dayPart ?? ''
      });
    }
    return out;
  }

  // 学期起始日期（按教学周查询时要靠它把周次换算成日期）。
  static async semesterStart(campusId: string): Promise<string> {
    try {
      const json: string = await RoomFreeApi.get(
        '/student/ws/room-borrow/get-table-layout-campus?campusId=' + encodeURIComponent(campusId), slowOpt());
      const obj: Record<string, string> = JSON.parse(json) as Record<string, string>;
      return obj.startDate ?? '';
    } catch (e) {
      return '';
    }
  }

  //   {"buildingId":"","campusId":"1","roomId":"","roomType":?,"seatsForLessonGte":?,
  //    "hasDataPermission":false,"dateTimeSegmentCmd":{...}}
  //   · roomType / seatsForLessonGte 为「不筛选」时是整个字段不发，不是发 -1；
  //   · weeks / units / weekdays 三个数组的元素是**字符串**；
  //   · 按日期模式发 startDateTime/endDateTime，日期格式就是 yyyy-MM-dd，不带时分秒。
  static async query(p: FreeListParam, stage: number = 0): Promise<FreeRoom[]> {
    await RoomFreeApi.ensure();
    const body: string = RoomFreeApi.body(p);
    const resp: HttpResponse = await AppState.get().client.postJson(
      RoomFreeApi.ORIGIN + '/student/ws/room-borrow/free-list', body, slowOpt());
    if (resp.code === 302 || resp.code === 401) {
      throw new Error('课表系统会话已失效，请重新登录课表系统');
    }
    // 未登录时这个接口不一定给 401/登录页：常见的是 500 + 一张「错误页面」，
    // 或 200 + 登入页面。两种都说明会话没建立，先回灌 / 换票再重试。
    const looksLogin: boolean = SessionBodyGuard.isJwcxkLoginPage(resp.body);
    if ((resp.code < 200 || resp.code >= 400) || looksLogin) {
      if (stage === 0) {
        await RoomFreeApi.recoverFromWeb();
        return await RoomFreeApi.query(p, 1);
      }
      if (stage === 1) {
        const ok: boolean = await AppState.get().session.silentSso(AuthSystem.JWCXK);
        if (ok) {
          return await RoomFreeApi.query(p, 2);
        }
      }
      DiagLog.addPage('空闲教室', 'free-list → ' + resp.code + ' body=' + body, resp.body);
      throw new Error(looksLogin
        ? '课表系统会话已失效，请重新打开课表页登录一次'
        : '空闲教室查询失败 ' + resp.code);
    }
    DiagLog.addPage('空闲教室', 'free-list', resp.body);
    return RoomFreeApi.parseRooms(resp.body);
  }

  private static parseRooms(body: string): FreeRoom[] {
    const out: FreeRoom[] = [];
    let arr: RawRoom[] = [];
    try {
      const root: RawRoomList = JSON.parse(body) as RawRoomList;
      arr = root.roomList ?? [];
    } catch (e) {
      DiagLog.add('空闲教室', '返回不是预期 JSON');
      return out;
    }
    for (let i: number = 0; i < arr.length; i++) {
      const o: RawRoom = arr[i];
      out.push({
        id: o.id ?? 0,
        nameZh: o.nameZh ?? '',
        campusName: RoomFreeApi.text(o.building === undefined ? undefined : o.building.campus),
        buildingName: RoomFreeApi.text(o.building),
        floor: o.floor ?? 0,
        seatsForLesson: o.seatsForLesson ?? 0,
        roomTypeName: RoomFreeApi.text(o.roomType),
        remark: o.remark === undefined ? '' : o.remark
      });
    }
    out.sort((a: FreeRoom, b: FreeRoom): number => a.nameZh < b.nameZh ? -1 : (a.nameZh > b.nameZh ? 1 : 0));
    return out;
  }

  private static text(o: RawIdName | undefined): string {
    return o === undefined ? '' : (o.nameZh ?? '');
  }

  private static body(p: FreeListParam): string {
    const seg: string[] = [];
    if (!p.byWeek) {
      if (p.startDateTime.length > 0) {
        seg.push('"startDateTime":"' + p.startDateTime + '"');
      }
      if (p.endDateTime.length > 0) {
        seg.push('"endDateTime":"' + p.endDateTime + '"');
      }
    } else if (p.weeks.length > 0) {
      seg.push('"weeks":[' + RoomFreeApi.quoted(p.weeks) + ']');
    }
    if (!p.byTime) {
      if (p.units.length > 0) {
        seg.push('"units":[' + RoomFreeApi.quoted(p.units) + ']');
      }
    } else {
      if (p.startTime.length > 0) {
        seg.push('"startTime":"' + p.startTime + '"');
      }
      if (p.endTime.length > 0) {
        seg.push('"endTime":"' + p.endTime + '"');
      }
    }
    if (p.weekdays.length > 0) {
      seg.push('"weekdays":[' + RoomFreeApi.quoted(p.weekdays) + ']');
    }

    const head: string[] = [];
    head.push('"buildingId":"' + p.buildingId + '"');
    head.push('"campusId":"' + p.campusId + '"');
    head.push('"roomId":"' + p.roomId + '"');
    if (p.roomType >= 0) {
      head.push('"roomType":' + p.roomType);
    }
    if (p.seatsForLessonGte > 0) {
      head.push('"seatsForLessonGte":' + p.seatsForLessonGte);
    }
    head.push('"hasDataPermission":false');
    head.push('"dateTimeSegmentCmd":{' + seg.join(',') + '}');
    return '{' + head.join(',') + '}';
  }

  private static quoted(arr: string[]): string {
    const out: string[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      out.push('"' + arr[i] + '"');
    }
    return out.join(',');
  }
}
