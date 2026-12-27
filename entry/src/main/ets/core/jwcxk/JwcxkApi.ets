import { AppState } from '../../common/AppState';
import { AppConst } from '../../common/AppConst';
import { HttpResponse, defaultOpt, slowOpt, RequestOpt, SessionBodyGuard } from '../net/HttpClient';
import { DiagLog } from '../../common/DiagLog';
import { CourseBlock, ScheduleResult } from './ScheduleParser';
import { AuthSystem } from '../auth/AuthSystem';

//   GET /student/for-std/course-table                     → 学期 option 列表
//   GET /student/home/get-current-teach-week              → 当前教学周
//   GET /student/for-std/course-table/semester/{id}/print-data?semesterId={id}&hasExperiment=false
//   GET /student/ws/semester/get/{id}                     → 学期开始日期
// activities[].weekIndexes 是精确周次（可非连续），比 weeksStr 可靠。

export interface CourseSession {
  lessonId: string;
  name: string;
  dayOfWeek: number;
  startPeriod: number;
  spanPeriods: number;
  weekMin: number;
  weekMax: number;
  weeks: number[];
  startTime: string;
  endTime: string;
  campus: string;
  room: string;
  teacher: string;
}

// —— 以下 interface 只用于 JSON.parse 的类型化，字段全部可选，缺了不炸 ——
interface RawActivity {
  lessonId?: string;
  courseName?: string;
  lessonName?: string;
  weekday?: number;
  startUnit?: number;
  endUnit?: number;
  weekIndexes?: number[];
  weeksStr?: string;
  startTime?: string;
  endTime?: string;
  campus?: string;
  room?: string;
  teachers?: string[];
}

interface RawTableVm {
  activities?: RawActivity[];
}

interface RawPrintData {
  studentTableVms?: RawTableVm[];
}

interface RawCurWeek {
  currentSemester?: string;
  weekIndex?: number;
}

interface RawSemesterDate {
  startDate?: string;
}

// WebView 抓取脚本（rawfile/jwcxk_grab.js）回传的结构
interface RawGrabWeek {
  weekIndex?: number;
  currentSemester?: string;
}

interface RawGrab {
  ok?: boolean;
  err?: string;
  loginPage?: boolean;
  semesterCount?: number;
  semesterId?: string;
  label?: string;
  week?: RawGrabWeek;
  start?: string;
  data?: string;
}

const OPTION_RE: RegExp = /<option value="(\d+)"[^>]*>([^<]+)/g;
const WEEK_RANGE_RE: RegExp = /(\d+)\s*[~～\-—]\s*(\d+)/;

export class JwcxkApi {
  private static readonly ORIGIN: string = AppConst.JWCXK_ORIGIN;

  //      WebView 里那份还活着，页面内抓取能拿到 111033 字节真实课表）；
  //   ② WebView 也没有 → 静默换票（带 CASTGC 打 /student/sso/login）；
  //   ③ 都不行才报失效，让用户重新登录一次。
  private static async get(path: string, opt: RequestOpt, stage: number = 0): Promise<string> {
    const resp: HttpResponse = await AppState.get().client.get(JwcxkApi.ORIGIN + path, opt);
    if (resp.code === 302 || resp.code === 401) {
      throw new Error('课表系统会话已失效，请重新登录课表系统');
    }
    if (resp.code < 200 || resp.code >= 400) {
      throw new Error('课表系统请求失败 ' + resp.code);
    }
    // 会话失效时服务端不报错，而是回一张 6923 字节的「登入页面」（title=登入页面）。
    // 直接拿去 JSON.parse 会抛 "Unexpected Text in JSON: Invalid Token"，
    // 报出来的却是「页面结构可能已变化」，把排查方向带偏。
    const looksLogin: boolean = SessionBodyGuard.isJwcxkLoginPage(resp.body);
    DiagLog.add('课表API', path + ' → ' + resp.code + ' len=' + resp.body.length +
      (looksLogin ? ' · 登录页' : '') + (stage > 0 ? ' · 恢复' + stage : ''));
    if (!looksLogin) {
      return resp.body;
    }
    if (stage === 0) {
      await JwcxkApi.recoverFromWeb();
      return await JwcxkApi.get(path, opt, 1);
    }
    if (stage === 1) {
      const ok: boolean = await AppState.get().session.silentSso(AuthSystem.JWCXK);
      if (ok) {
        return await JwcxkApi.get(path, opt, 2);
      }
    }
    throw new Error('课表系统会话已失效，请重新打开课表页登录一次');
  }

  // WebView 罐里那份会话通常比应用侧活得久，回灌后多数情况能免登录恢复。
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

  // 拉整套课表。任一步失败都抛异常，由上层落到 scheduleError 上屏。
  static async fetch(): Promise<ScheduleResult> {
    const tableHtml: string = await JwcxkApi.get('/student/for-std/course-table', slowOpt());

    let weekIndex: number = 1;
    let currentSemester: string = '';
    try {
      const weekJson: string = await JwcxkApi.get('/student/home/get-current-teach-week', defaultOpt());
      const w: RawCurWeek = JSON.parse(weekJson) as RawCurWeek;
      currentSemester = w.currentSemester ?? '';
      const idx: number = w.weekIndex ?? 1;
      weekIndex = idx > 0 ? idx : 1;
    } catch (e) {
      // 拿不到当前周不算失败，用默认第 1 周。
    }

    const semesters: string[][] = JwcxkApi.parseSemesters(tableHtml);
    if (semesters.length === 0) {
      // 未登录时服务端给的是一张「登入页面」，里面没有学期下拉。
      const looksLogin: boolean = SessionBodyGuard.isJwcxkLoginPage(tableHtml);
      throw new Error(looksLogin
        ? '课表系统会话已失效，请重新登录课表系统'
        : '未找到可用学期（课表页面结构可能已变化），请重新登录课表系统再试');
    }
    let semesterId: string = semesters[0][0];
    let semesterLabel: string = semesters[0][1];
    for (let i: number = 0; i < semesters.length; i++) {
      if (semesters[i][1].trim() === currentSemester.trim()) {
        semesterId = semesters[i][0];
        semesterLabel = semesters[i][1];
        break;
      }
    }

    const printPath: string = '/student/for-std/course-table/semester/' + semesterId +
      '/print-data?semesterId=' + semesterId + '&hasExperiment=false';
    const printJson: string = await JwcxkApi.get(printPath, slowOpt());

    let termStart: string = '';
    try {
      const dateJson: string = await JwcxkApi.get('/student/ws/semester/get/' + semesterId, defaultOpt());
      const d: RawSemesterDate = JSON.parse(dateJson) as RawSemesterDate;
      termStart = d.startDate ?? '';
    } catch (e) {
      // 开始日期只影响周次推算，缺了不影响展示。
    }

    const sessions: CourseSession[] = JwcxkApi.parseActivities(printJson);
    const blocks: CourseBlock[] = [];
    for (let i: number = 0; i < sessions.length; i++) {
      blocks.push(JwcxkApi.toBlock(sessions[i]));
    }
    return {
      blocks: blocks,
      term: semesterLabel.trim(),
      semesterLabel: semesterLabel.trim(),
      weekIndex: weekIndex,
      termStart: termStart
    };
  }

  // WebView 抓取结果（rawfile/jwcxk_grab.js）→ 课表。
  // 这条路不依赖应用侧 Cookie：抓取发生在已认证的页面上下文里，一定拿得到真数据。
  static fromGrab(json: string): ScheduleResult {
    let parsed: Object;
    try {
      parsed = JSON.parse(json) as Object;
      // 于是取回来会多一层引号（"\"{\\\"ok\\\":true...}\""），这里要脱一层。
      if (typeof parsed === 'string') {
        parsed = JSON.parse(parsed as string) as Object;
      }
    } catch (e) {
      DiagLog.add('课表抓取', '结果不是 JSON：' + json.substring(0, 120));
      throw new Error('课表抓取结果解析失败');
    }
    const g: RawGrab = parsed as RawGrab;
    if (g.ok !== true) {
      throw new Error('课表抓取失败：' + (g.err ?? '未知原因'));
    }
    const count: number = g.semesterCount ?? 0;
    if (g.loginPage === true || count === 0) {
      throw new Error('课表系统会话已失效，请重新登录课表系统');
    }
    const w: RawGrabWeek | undefined = g.week;
    const idx: number = w === undefined ? 0 : (w.weekIndex ?? 0);
    const label: string = (g.label ?? '').trim();
    const data: string = g.data ?? '';
    if (data.length === 0) {
      throw new Error('课表数据为空（该学期可能没有排课）');
    }
    const sessions: CourseSession[] = JwcxkApi.parseActivities(data);
    const blocks: CourseBlock[] = [];
    for (let i: number = 0; i < sessions.length; i++) {
      blocks.push(JwcxkApi.toBlock(sessions[i]));
    }
    DiagLog.add('课表抓取', '学期「' + label + '」学期数=' + count + ' print-data=' + data.length +
      ' 字节 · 课程块=' + blocks.length);
    return {
      blocks: blocks,
      term: label,
      semesterLabel: label,
      weekIndex: idx > 0 ? idx : 1,
      termStart: g.start ?? ''
    };
  }

  // 学期下拉的唯一正确来源：/student/for-std/course-table 是**HTML 页面**，
  // 学期写在 <select> 的 <option value="153">26-27 第一学期</option> 里。
  // （曾误走 /student/home/menu 的 JSON 接口，那条路根本没有学期列表，
  // 于是「全校班级课表」永远拿不到学期、查询按钮一直不可用。）
  static async semesterOptions(): Promise<string[][]> {
    const html: string = await JwcxkApi.get('/student/for-std/course-table', slowOpt());
    const list: string[][] = JwcxkApi.parseSemesters(html);
    if (list.length === 0) {
      const looksLogin: boolean = SessionBodyGuard.isJwcxkLoginPage(html);
      throw new Error(looksLogin
        ? '课表系统会话已失效，请重新登录课表系统'
        : '未找到可用学期（课表页面结构可能已变化），请重新登录课表系统再试');
    }
    return list;
  }

  private static parseSemesters(html: string): string[][] {
    const out: string[][] = [];
    const seen: Map<string, boolean> = new Map<string, boolean>();
    OPTION_RE.lastIndex = 0;
    let m: RegExpExecArray | null = OPTION_RE.exec(html);
    while (m !== null) {
      const id: string = m[1];
      if (!seen.has(id)) {
        seen.set(id, true);
        out.push([id, m[2].trim()]);
      }
      m = OPTION_RE.exec(html);
    }
    return out;
  }

  private static parseActivities(json: string): CourseSession[] {
    const out: CourseSession[] = [];
    let root: RawPrintData;
    try {
      root = JSON.parse(json) as RawPrintData;
    } catch (e) {
      throw new Error('课表数据格式异常，无法解析');
    }
    const vms: RawTableVm[] = root.studentTableVms ?? [];
    if (vms.length === 0) {
      return out;
    }
    const acts: RawActivity[] = vms[0].activities ?? [];
    const seen: Map<string, boolean> = new Map<string, boolean>();
    for (let i: number = 0; i < acts.length; i++) {
      const a: RawActivity = acts[i];
      const name: string = JwcxkApi.pick(a.courseName, a.lessonName);
      if (name.length === 0) {
        continue;
      }
      const day: number = a.weekday ?? 0;
      const start: number = a.startUnit ?? 0;
      const end: number = a.endUnit ?? start;
      if (day < 1 || day > 7 || start <= 0) {
        continue;
      }
      const weeks: number[] = JwcxkApi.weeksOf(a);
      if (weeks.length === 0) {
        continue;
      }
      const lessonId: string = a.lessonId ?? '';
      const key: string = lessonId + ':' + day + ':' + start + ':' + end + ':' +
        weeks.length + ':' + weeks[0] + ':' + weeks[weeks.length - 1];
      if (seen.has(key)) {
        continue;
      }
      seen.set(key, true);
      out.push({
        lessonId: lessonId.length > 0 ? lessonId : name,
        name: name,
        dayOfWeek: day,
        startPeriod: start,
        spanPeriods: (end - start + 1) > 1 ? (end - start + 1) : 1,
        weekMin: weeks[0],
        weekMax: weeks[weeks.length - 1],
        weeks: weeks,
        startTime: a.startTime ?? '',
        endTime: a.endTime ?? '',
        campus: a.campus ?? '',
        room: a.room ?? '',
        teacher: JwcxkApi.joinArray(a.teachers)
      });
    }
    return out;
  }

  private static weeksOf(a: RawActivity): number[] {
    const idx: number[] = a.weekIndexes ?? [];
    const set: number[] = [];
    for (let i: number = 0; i < idx.length; i++) {
      const v: number = idx[i];
      if (v > 0 && set.indexOf(v) < 0) {
        set.push(v);
      }
    }
    if (set.length > 0) {
      set.sort((x: number, y: number): number => x - y);
      return set;
    }
    return JwcxkApi.parseWeeksStr(a.weeksStr ?? '');
  }

  // "1~4,6~13" / "1-16" / "5" 这类写法
  static parseWeeksStr(s: string): number[] {
    const out: number[] = [];
    if (s.length === 0) {
      return out;
    }
    const parts: string[] = s.split(/[,，、\s]+/);
    for (let i: number = 0; i < parts.length; i++) {
      const t: string = parts[i].trim();
      if (t.length === 0) {
        continue;
      }
      const m: RegExpExecArray | null = WEEK_RANGE_RE.exec(t);
      if (m !== null) {
        const a: number = parseInt(m[1], 10);
        const b: number = parseInt(m[2], 10);
        if (!isNaN(a) && !isNaN(b) && a <= b && b - a <= 40) {
          for (let w: number = a; w <= b; w++) {
            if (out.indexOf(w) < 0) {
              out.push(w);
            }
          }
        }
      } else {
        const one: number = parseInt(t, 10);
        if (!isNaN(one) && out.indexOf(one) < 0) {
          out.push(one);
        }
      }
    }
    out.sort((x: number, y: number): number => x - y);
    return out;
  }

  private static joinArray(arr: string[] | undefined): string {
    if (arr === undefined) {
      return '';
    }
    const names: string[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      const v: string = arr[i];
      if (v !== undefined && v !== null && v.trim().length > 0) {
        names.push(v.trim());
      }
    }
    return names.join('、');
  }

  private static pick(a: string | undefined, b: string | undefined): string {
    const x: string = a === undefined ? '' : a.trim();
    if (x.length > 0) {
      return x;
    }
    return b === undefined ? '' : b.trim();
  }

  private static toBlock(s: CourseSession): CourseBlock {
    let weeksText: string = '';
    if (s.weekMin > 0) {
      weeksText = s.weekMin === s.weekMax
        ? ('第' + s.weekMin + '周')
        : (s.weekMin + '-' + s.weekMax + '周');
    }
    let timeText: string = '';
    if (s.startTime.length > 0 && s.endTime.length > 0) {
      timeText = s.startTime + '-' + s.endTime;
    }
    const room: string = s.room.length > 0 ? s.room : s.campus;
    return {
      weekday: s.dayOfWeek,
      startSection: s.startPeriod,
      sectionCount: s.spanPeriods,
      courseName: s.name,
      teacher: s.teacher,
      room: room,
      weeks: weeksText,
      timeText: timeText,
      weekList: s.weeks
    };
  }
}
