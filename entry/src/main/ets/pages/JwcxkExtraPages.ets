import { Theme, ThemeColors } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { AppState } from '../common/AppState';
import { AppConst } from '../common/AppConst';
import { DiagLog } from '../common/DiagLog';
import { StatePanel } from '../common/UiKit';
import { AuthSystem } from '../core/auth/AuthSystem';
import { HttpResponse, RequestOpt, defaultOpt, slowOpt } from '../core/net/HttpClient';
import { JwcxkApi } from '../core/jwcxk/JwcxkApi';
import { GlassPage } from '../common/GlassPage';

//   /student/for-student/adminclass-course-table/semester/<semesterId>/search
//   /student/for-std/lesson-search
//   /student/ws/room/get-buildings?campusId=
//   /student/ws/room/get-rooms?buildingId=
//   /student/ws/room-borrow/get-table-layout-campus?campusId=
//   /student/for-std/course-table（HTML，学期列表在 <option> 里）、/student/home/get-current-teach-week
// 复用工程网络层：session.require 确认会话 → client.get 带 Cookie 发请求；
// JSON 一律按 Record<string, Object> 宽松解析，取不到的字段留空；
// 结构无法可靠解析就展示「读取失败 + 原始返回摘要」，绝不编造课程数据。

// —— 仅用于宽松解析与展示的内部类型 ——
class KeyName {
  key: string = '';
  name: string = '';
  constructor(key: string, name: string) {
    this.key = key;
    this.name = name;
  }
}

class ClassRow {
  key: string = '';
  course: string = '';
  teacher: string = '';
  room: string = '';
  weeks: string = '';
  periods: string = '';
  adminClass: string = '';
}

//   班级列表 ← /student/for-student/adminclass-course-table/semester/{sem}/search
//   周课表   ← /student/for-std/lesson-search/semester/{sem}/search/{searchId}
//              ?bizTypeAssoc=2&queryPage__=1,8000&adminClassAssoc={classId}
//              &assembleFields=course.nameZh,course.code,teacherAssignmentList,scheduleText
class AdminClassInfo {
  id: string = '';
  name: string = '';
  code: string = '';
  grade: string = '';
  stdCount: string = '';
  campus: string = '';
  dept: string = '';
  major: string = '';
  cultivate: string = '';
  stdType: string = '';
  micro: boolean = false;
}

// scheduleText 里的一行 = 一段排课：周次 + 星期 + 节次 + 校区 + 教室 + 教师。
class ClassSession {
  key: string = '';
  course: string = '';
  teacher: string = '';
  teachers: string = '';
  room: string = '';
  day: number = 0;
  start: number = 1;
  span: number = 1;
  weeks: number[] = [];
  text: string = '';
}

class LessonInfo {
  key: string = '';
  id: string = '';
  course: string = '';
  courseCode: string = '';
  teachingClass: string = '';
  classCode: string = '';
  teachers: string = '';
  stdCount: string = '';
  credits: string = '';
  scheduleText: string = '';
  sessions: ClassSession[] = [];
  unscheduled: boolean = false;
}

class RoomCell {
  key: string = '';
  room: string = '';
  building: string = '';
  week: string = '';
  weekday: string = '';
  periods: string = '';
  course: string = '';
  teacher: string = '';
  status: string = '';
}

class JxNet {
  private static readonly ORIGIN: string = AppConst.JWCXK_ORIGIN;

  // 统一 GET：先确认课表系统会话（失效自动换票 / 抛错），再带工程 Cookie 请求。
  // 状态码与登录页正文都判一次，避免把「被踢回统一身份认证」当成正常数据。
  static async get(path: string, opt: RequestOpt): Promise<string> {
    await AppState.get().session.require(AuthSystem.JWCXK);
    // 课表系统的数据端点按 Accept 协商：默认（text/html 优先）会返回 Spring 的
    // <Map><data><id>…</id></data></Map> XML，只有明确要 JSON 才给真实结构
    // （嵌套 campus/department/teacherAssignmentList 都在 JSON 里；XML 会丢层级）。
    const o: RequestOpt = opt;
    o.headers.set('Accept', 'application/json');
    let resp: HttpResponse = await AppState.get().client.get(JxNet.ORIGIN + path, o);
    // 会话探测用的是浅层页面，跟数据端点不是一回事：探测说「可用」、数据端点却
    // 回登录页的情况真实存在。这里再补一次静默换票后重试，救回就继续，救不回才报错。
    if (resp.code >= 200 && resp.code < 400 && JxNet.looksLogin(resp.body)) {
      const ok: boolean = await AppState.get().session.silentSso(AuthSystem.JWCXK);
      if (ok) {
        resp = await AppState.get().client.get(JxNet.ORIGIN + path, o);
      }
    }
    if (resp.code === 302 || resp.code === 401) {
      throw new Error('课表系统会话已失效，请重新登录课表系统');
    }
    if (resp.code < 200 || resp.code >= 400) {
      throw new Error('课表系统请求失败 ' + resp.code);
    }
    if (JxNet.looksLogin(resp.body)) {
      throw new Error('课表系统会话已失效，请重新登录课表系统');
    }
    return resp.body;
  }

  private static looksLogin(body: string): boolean {
    return body.indexOf('/authserver/login') >= 0 ||
      body.indexOf('统一身份认证') >= 0 ||
      body.indexOf('pwdFromId') >= 0 ||
      body.indexOf('sso/login') >= 0;
  }

  // 页面内联中文是 \uXXXX 转义，照 RoomFreeApi.unescapeUnicode 解码后再显示。
  static unescapeUnicode(s: string): string {
    return s.replace(/\\u([0-9a-fA-F]{4})/g, (m: string, hex: string): string => {
      return String.fromCharCode(parseInt(hex, 16));
    });
  }

  // 把任意返回宽松抽成「行数组」：根是数组直接取；根是对象就按常见别名找第一个数组。
  // 不是 JSON / 找不到数组 → 空数组，由调用方如实展示原始摘要，不编造。
  static rows(text: string): Record<string, Object>[] {
    try {
      const root: Object = JSON.parse(text) as Object;
      if (Array.isArray(root)) {
        return JxNet.toRecords(root as Object[]);
      }
      if (root === null || typeof root !== 'object') {
        return [];
      }
      const m: Record<string, Object> = root as Record<string, Object>;
      const keys: string[] = ['data', 'list', 'rows', 'result', 'results', 'items',
        'roomList', 'lessons', 'activities', 'studentTableVms', 'cells', 'records',
        'content', 'semesters'];
      for (let i: number = 0; i < keys.length; i++) {
        const v: Object | undefined = m[keys[i]];
        if (Array.isArray(v)) {
          return JxNet.toRecords(v as Object[]);
        }
        // data 里可能再套一层 { list: [...] }
        if (v !== undefined && v !== null && typeof v === 'object') {
          const inner: Record<string, Object> = v as Record<string, Object>;
          const arr: Object | undefined = inner['list'];
          if (Array.isArray(arr)) {
            return JxNet.toRecords(arr as Object[]);
          }
        }
      }
      return [];
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      const head: string = text.length > 0 ? text.substring(0, 120) : '(空)';
      DiagLog.add('课表检索', '返回不是可解析的行数组：' + msg +
        ' · 长度 ' + text.length.toString() + ' · 开头 ' + head);
      return [];
    }
  }

  private static toRecords(arr: Object[]): Record<string, Object>[] {
    const out: Record<string, Object>[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      const v: Object = arr[i];
      if (v !== null && v !== undefined && typeof v === 'object') {
        out.push(v as Record<string, Object>);
      }
    }
    return out;
  }

  // 单个 JSON 值 → 显示文本：字符串解码 Unicode、数字转字符串、数组拼接、
  // 嵌套对象取名称别名。取不到一律返回空串，绝不填默认值。
  static text(v: Object | undefined): string {
    if (v === undefined || v === null) {
      return '';
    }
    if (typeof v === 'string') {
      return JxNet.unescapeUnicode(v as string);
    }
    if (typeof v === 'number') {
      return (v as number).toString();
    }
    if (Array.isArray(v)) {
      const parts: string[] = [];
      const arr: Object[] = v as Object[];
      for (let i: number = 0; i < arr.length; i++) {
        const t: string = JxNet.text(arr[i]);
        if (t.length > 0) {
          parts.push(t);
        }
      }
      return parts.join('、');
    }
    if (typeof v === 'object') {
      const o: Record<string, Object> = v as Record<string, Object>;
      const names: string[] = ['nameZh', 'name', 'courseName', 'fullName', 'title',
        'label', 'text', 'roomName', 'teacherName'];
      for (let j: number = 0; j < names.length; j++) {
        const nv: Object | undefined = o[names[j]];
        if (typeof nv === 'string') {
          return JxNet.unescapeUnicode(nv as string);
        }
        if (typeof nv === 'number') {
          return (nv as number).toString();
        }
      }
    }
    return '';
  }

  // 按多种别名从一行里取字符串。
  static str(o: Record<string, Object>, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const t: string = JxNet.text(o[keys[i]]);
      if (t.length > 0) {
        return t;
      }
    }
    return '';
  }

  // 原始返回摘要：解码 Unicode、压空白、截断，如实展示、不加工成课程数据。
  static sample(text: string): string {
    const clean: string = JxNet.unescapeUnicode(text).replace(/\s+/g, ' ').trim();
    return clean.length > 220 ? clean.substring(0, 220) + '…' : clean;
  }

  // 列表接口（get-buildings / get-rooms）解析成「id + 名称」，照 RoomFreeApi.buildings。
  static toKeyNames(list: Record<string, Object>[]): KeyName[] {
    const out: KeyName[] = [];
    for (let i: number = 0; i < list.length; i++) {
      const id: string = JxNet.str(list[i], ['id', 'value', 'code']);
      const name: string = JxNet.str(list[i], ['nameZh', 'name', 'nameCn', 'label', 'title']);
      if (id.length > 0 || name.length > 0) {
        out.push(new KeyName(id, name.length > 0 ? name : id));
      }
    }
    return out;
  }

  // 树维的 /search 端点在部分学期会退回 XStream 的 XML（`<Map><data><id>…`），
  static xmlBlocks(xml: string, tag: string): string[] {
    const out: string[] = [];
    const parts: string[] = xml.split('<' + tag + '>');
    for (let i: number = 1; i < parts.length; i++) {
      const closed: string[] = parts[i].split('</' + tag + '>');
      if (closed.length > 1) {
        out.push(closed[0]);
      }
    }
    return out;
  }

  static xmlField(block: string, name: string): string {
    if (block.indexOf('<' + name + '/>') >= 0) {
      return '';
    }
    const open: string = '<' + name + '>';
    const at: number = block.indexOf(open);
    if (at < 0) {
      return '';
    }
    const start: number = at + open.length;
    const end: number = block.indexOf('</' + name + '>', start);
    if (end < 0) {
      return '';
    }
    return block.substring(start, end).trim();
  }

  // 列表接口一次取全：JSON（含 _page_ 分页壳）优先，XML 兜底。
  static rowsLoose(text: string): Record<string, Object>[] {
    const json: Record<string, Object>[] = JxNet.rows(text);
    if (json.length > 0) {
      return json;
    }
    const out: Record<string, Object>[] = [];
    const blocks: string[] = JxNet.xmlBlocks(text, 'data');
    for (let i: number = 0; i < blocks.length; i++) {
      const m: Record<string, Object> = {};
      const names: string[] = ['id', 'code', 'nameZh', 'nameEn', 'grade', 'stdCount',
        'planCount', 'enabled', 'campusName', 'departmentName', 'majorName',
        'cultivateTypeName', 'stdTypeName', 'abbrZh'];
      for (let j: number = 0; j < names.length; j++) {
        m[names[j]] = JxNet.xmlField(blocks[i], names[j]);
      }
      out.push(m);
    }
    return out;
  }

  // 班级列表（AdminClass）：campus / department / major / cultivateType / stdType
  // 在真实返回里都是嵌套对象，取它们的 nameZh。
  static toAdminClasses(list: Record<string, Object>[]): AdminClassInfo[] {
    const out: AdminClassInfo[] = [];
    const seen: Record<string, boolean> = {};
    for (let i: number = 0; i < list.length; i++) {
      const o: Record<string, Object> = list[i];
      const c: AdminClassInfo = new AdminClassInfo();
      c.id = JxNet.str(o, ['id', 'classId']);
      c.name = JxNet.str(o, ['nameZh', 'name', 'className', 'adminClassName']);
      c.code = JxNet.str(o, ['code', 'classCode']);
      c.grade = JxNet.str(o, ['grade', 'gradeName']);
      c.stdCount = JxNet.str(o, ['stdCount', 'studentCount', 'stdNum']);
      c.campus = JxNet.text(o['campus']);
      if (c.campus.length === 0) {
        c.campus = JxNet.str(o, ['campusName']);
      }
      c.dept = JxNet.text(o['department']);
      if (c.dept.length === 0) {
        c.dept = JxNet.text(o['mngtDepart']);
      }
      if (c.dept.length === 0) {
        c.dept = JxNet.str(o, ['departmentName']);
      }
      c.major = JxNet.text(o['major']);
      if (c.major.length === 0) {
        c.major = JxNet.str(o, ['majorName']);
      }
      c.cultivate = JxNet.text(o['cultivateType']);
      c.stdType = JxNet.text(o['stdType']);
      // 两个条件取并，XML 兜底（没有 campus 层级）时靠 stdType 不误标。
      c.micro = c.campus.length === 0 || c.stdType.indexOf('微专业') >= 0;
      const key: string = c.id.length > 0 ? c.id : c.code + '#' + c.name;
      if (c.name.length === 0 || seen[key] === true) {
        continue;
      }
      seen[key] = true;
      out.push(c);
    }
    return out;
  }

  // _page_ 分页壳：[rowsInPage, totalRows, totalPages]
  static pageInfo(text: string): number[] {
    const none: number[] = [0, 0, 0];
    try {
      const root: Object = JSON.parse(text) as Object;
      if (root === null || typeof root !== 'object') {
        return none;
      }
      const o: Record<string, Object> = root as Record<string, Object>;
      const p: Object | undefined = o['_page_'];
      if (p === undefined || p === null || typeof p !== 'object') {
        return none;
      }
      const po: Record<string, Object> = p as Record<string, Object>;
      return [JxNet.num(po['rowsInPage']), JxNet.num(po['totalRows']), JxNet.num(po['totalPages'])];
    } catch (e) {
      return none;
    }
  }

  static num(v: Object | undefined): number {
    if (typeof v === 'number') {
      return v as number;
    }
    if (typeof v === 'string') {
      const n: number = Number(v as string);
      return Number.isNaN(n) ? 0 : n;
    }
    return 0;
  }

  // 课表行：course.nameZh / course.code / teacherAssignmentList[].person / scheduleText
  // （assembleFields 决定的形状；scheduleText 是多行纯文本，原样展示不加猜测）。
  // teacherAssignmentList 之类常常是对象数组，取里面的 nameZh / name 拼成人名。
  static people(o: Record<string, Object>, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = o[keys[i]];
      if (v === undefined || v === null) {
        continue;
      }
      if (typeof v === 'string') {
        const s: string = (v as string).trim();
        if (s.length > 0 && s.indexOf('{') < 0) {
          return s;
        }
      }
      if (Array.isArray(v)) {
        const arr: Object[] = v as Object[];
        const names: string[] = [];
        for (let j: number = 0; j < arr.length; j++) {
          const it: Object = arr[j];
          if (typeof it === 'string') {
            names.push(it as string);
          } else if (it !== null && typeof it === 'object') {
            const io2: Record<string, Object> = it as Record<string, Object>;
            const sub: Object | undefined = io2['teacher'];
            let nm: string = '';
            if (sub !== undefined && sub !== null && typeof sub === 'object') {
              nm = JxNet.str(sub as Record<string, Object>, ['nameZh', 'name']);
            }
            if (nm.length === 0) {
              const so: Object | undefined = io2['person'];
              if (so !== undefined && so !== null && typeof so === 'object') {
                nm = JxNet.str(so as Record<string, Object>, ['nameZh', 'name']);
              }
            }
            if (nm.length === 0) {
              nm = JxNet.str(io2, ['nameZh', 'name', 'teacherName']);
            }
            names.push(nm);
          }
        }
        const joined: string = names.filter((x: string): boolean => x.length > 0).join('、');
        if (joined.length > 0) {
          return joined;
        }
      }
    }
    return '';
  }

  //   course: { code, nameZh, credits }              → 课程名/课程代码
  //   nameZh / code: 教学班名（「微专业,微2026-涉外法治」）/ 教学班代码（wzy02001.001）
  //   teacherAssignmentList: [{ person: { nameZh } }] → 教师
  //   scheduleText.dateTimePlaceText.text             → 「7~9周 星期六 1~4节 狮子山校区 07101」
  static toLessons(list: Record<string, Object>[]): LessonInfo[] {
    const out: LessonInfo[] = [];
    for (let i: number = 0; i < list.length; i++) {
      const o: Record<string, Object> = list[i];
      const l: LessonInfo = new LessonInfo();
      l.key = 'ls' + i.toString();
      l.id = JxNet.str(o, ['id']);
      const course: Object | undefined = o['course'];
      if (course !== undefined && course !== null && typeof course === 'object') {
        const co: Record<string, Object> = course as Record<string, Object>;
        l.course = JxNet.str(co, ['nameZh', 'name', 'displayName']);
        l.courseCode = JxNet.str(co, ['code', 'displayCode']);
        l.credits = JxNet.str(co, ['credits']);
      }
      l.teachingClass = JxNet.str(o, ['nameZh', 'teachingClassName']);
      l.classCode = JxNet.str(o, ['code']);
      l.stdCount = JxNet.str(o, ['stdCount']);
      l.teachers = JxNet.people(o, ['teacherAssignmentList', 'teachers', 'teacher', 'person']);
      if (l.teachers.length === 0) {
        l.teachers = JxNet.str(o, ['instructorsString', 'teacherName']);
      }
      l.scheduleText = JxNet.scheduleTextOf(o);
      l.sessions = JxNet.parseSessions(l.key, l.scheduleText);
      // 网格要显示课程名/教师，这里把教学班级别的信息回填到每一段排课。
      for (let s: number = 0; s < l.sessions.length; s++) {
        l.sessions[s].course = l.course.length > 0 ? l.course : l.teachingClass;
        l.sessions[s].teachers = l.teachers;
      }
      let placed: boolean = false;
      for (let s: number = 0; s < l.sessions.length; s++) {
        if (l.sessions[s].day > 0) {
          placed = true;
          break;
        }
      }
      l.unscheduled = !placed;
      if (l.course.length === 0 && l.teachingClass.length === 0) {
        continue;
      }
      out.push(l);
    }
    return out;
  }

  // scheduleText 是对象：dateTimePlaceText.text / dateTimePlacePersonText.text /
  static scheduleTextOf(o: Record<string, Object>): string {
    const st: Object | undefined = o['scheduleText'];
    if (typeof st === 'string') {
      return (st as string).trim();
    }
    if (st !== undefined && st !== null && typeof st === 'object') {
      const so: Record<string, Object> = st as Record<string, Object>;
      const names: string[] = ['dateTimePlaceText', 'dateTimePlacePersonText', 'dateTimeText'];
      for (let i: number = 0; i < names.length; i++) {
        const v: Object | undefined = so[names[i]];
        if (v === undefined || v === null) {
          continue;
        }
        if (typeof v === 'string') {
          const s: string = (v as string).trim();
          if (s.length > 0) {
            return s;
          }
        }
        if (typeof v === 'object') {
          const vo: Record<string, Object> = v as Record<string, Object>;
          const t: string = JxNet.str(vo, ['text', 'textZh', 'value']);
          if (t.length > 0) {
            return t;
          }
        }
      }
      const flat: string = JxNet.str(so, ['text', 'textZh']);
      if (flat.length > 0) {
        return flat;
      }
    }
    return '';
  }

  // 一段排课文本 → ClassSession：周次（含单双）、星期、节次、教室。
  // 真实文本形如「7~9周 星期六 1~4节 狮子山校区 07101; 10~14周 星期六 1~4节 …」，
  // 周次里会出现「6~8(双),10~12周」这种带括号单双和逗号列表的写法。
  // 教师不在 scheduleText 里，由 teacherAssignmentList 补齐（toLessons 里回填）。
  static parseSessions(lessonKey: string, text: string): ClassSession[] {
    const out: ClassSession[] = [];
    if (text.length === 0) {
      return out;
    }
    const segs: string[] = text.split(/[;；\n\r]+/);
    for (let i: number = 0; i < segs.length; i++) {
      const seg: string = segs[i].replace(/\s+/g, ' ').trim();
      if (seg.length === 0) {
        continue;
      }
      const s: ClassSession = new ClassSession();
      s.key = lessonKey + '#s' + i.toString();
      s.text = seg;
      const dHit: RegExpMatchArray | null = seg.match(/星期\s*([一二三四五六日天])/);
      const head: string = dHit !== null ? seg.substring(0, seg.indexOf(dHit[0])) : seg;
      let oe: string = '';
      if (head.indexOf('单') >= 0) {
        oe = '单';
      } else if (head.indexOf('双') >= 0) {
        oe = '双';
      }
      // 周次：把 head 里所有数字/区间抓出来，括号、逗号、顿号都只当分隔符
      const nums: RegExpMatchArray | null = head.match(/\d+(?:\s*[~～\-—–至]\s*\d+)?/g);
      if (nums !== null) {
        for (let k: number = 0; k < nums.length; k++) {
          const ws: number[] = JxNet.weeksOf(nums[k], oe);
          for (let m: number = 0; m < ws.length; m++) {
            if (s.weeks.indexOf(ws[m]) < 0) {
              s.weeks.push(ws[m]);
            }
          }
        }
      }
      if (dHit !== null) {
        s.day = JxNet.dayOf(dHit[1]);
      }
      const spanHit: RegExpMatchArray | null = seg.match(/第?(\d+)\s*[~～\-—–至]\s*(\d+)\s*节/);
      if (spanHit !== null) {
        s.start = Number(spanHit[1]);
        const end: number = Number(spanHit[2]);
        s.span = end >= s.start ? end - s.start + 1 : 1;
      } else {
        const oneHit: RegExpMatchArray | null = seg.match(/第?(\d+)\s*节/);
        if (oneHit !== null) {
          s.start = Number(oneHit[1]);
        }
      }
      // 教室：去掉星期、周次、节次、校区之后剩下的第一个词（「07101」「1-A112」这类）。
      let rest: string = seg;
      if (dHit !== null) {
        rest = rest.replace(dHit[0], ' ');
      }
      if (spanHit !== null) {
        rest = rest.replace(spanHit[0], ' ');
      } else {
        rest = rest.replace(/第?(\d+)\s*节/g, ' ');
      }
      rest = rest.replace(/\d+[~～\-—–至]\d+\s*(?:周)?/g, ' ')
        .replace(/\d+\s*周/g, ' ')
        .replace(/[（(]\s*[单双]\s*(?:周)?\s*[）)]/g, ' ')
        .replace(/[单双]周/g, ' ')
        .replace(/[，,、;；]/g, ' ')
        .replace(/\s+/g, ' ')
        .trim();
      const tokens: string[] = rest.split(' ').filter((t: string): boolean => t.length > 0);
      for (let t: number = 0; t < tokens.length; t++) {
        const tk: string = tokens[t];
        if (tk === '狮子山' || tk === '成龙' || tk === '遂宁' || tk.indexOf('校区') >= 0) {
          continue;
        }
        s.room = tk;
        break;
      }
      out.push(s);
    }
    return out;
  }

  static weeksOf(spec: string, oe: string): number[] {
    const out: number[] = [];
    const parts: string[] = spec.split(/[,，、]/);
    for (let i: number = 0; i < parts.length; i++) {
      const part: string = parts[i].replace(/\s+/g, '');
      if (part.length === 0) {
        continue;
      }
      const range: RegExpMatchArray | null = part.match(/^(\d+)[~～\-—–至](\d+)$/);
      if (range !== null) {
        let a: number = Number(range[1]);
        let b: number = Number(range[2]);
        if (a > b) {
          const t: number = a;
          a = b;
          b = t;
        }
        for (let w: number = a; w <= b && w <= 30; w++) {
          if (JxNet.oddEvenOk(w, oe)) {
            out.push(w);
          }
        }
        continue;
      }
      const one: RegExpMatchArray | null = part.match(/^(\d+)$/);
      if (one !== null) {
        const w: number = Number(one[1]);
        if (JxNet.oddEvenOk(w, oe)) {
          out.push(w);
        }
      }
    }
    return out;
  }

  static oddEvenOk(w: number, oe: string): boolean {
    if (oe === '单') {
      return w % 2 === 1;
    }
    if (oe === '双') {
      return w % 2 === 0;
    }
    return true;
  }

  static dayOf(ch: string): number {
    if (ch === '一') {
      return 1;
    }
    if (ch === '二') {
      return 2;
    }
    if (ch === '三') {
      return 3;
    }
    if (ch === '四') {
      return 4;
    }
    if (ch === '五') {
      return 5;
    }
    if (ch === '六') {
      return 6;
    }
    return 7;
  }

  static searchIdOf(html: string): string {
    const at: number = html.indexOf('/lesson-search/index/');
    if (at < 0) {
      return '260392';
    }
    let end: number = at + '/lesson-search/index/'.length;
    let digits: string = '';
    while (end < html.length && html.charCodeAt(end) >= 48 && html.charCodeAt(end) <= 57) {
      digits += html.charAt(end);
      end++;
    }
    return digits.length > 0 ? digits : '260392';
  }

  static toClassRow(o: Record<string, Object>, idx: number): ClassRow {
    const r: ClassRow = new ClassRow();
    r.key = 'cr' + idx.toString();
    r.course = JxNet.str(o, ['courseName', 'lessonName', 'course', 'name', 'nameZh', 'kcmc']);
    r.teacher = JxNet.str(o, ['teachers', 'teacher', 'teacherName', 'jsxm', 'instructor']);
    r.room = JxNet.str(o, ['room', 'roomName', 'classroom', 'jsmc', 'location']);
    r.weeks = JxNet.str(o, ['weeksStr', 'weeks', 'weekIndexes', 'week', 'zc', 'weekText']);
    r.periods = JxNet.str(o, ['periods', 'units', 'startUnit', 'section', 'jc', 'timeText']);
    r.adminClass = JxNet.str(o, ['adminClassName', 'className', 'adminClass', 'bjmc']);
    return r;
  }

  static toRoomCell(o: Record<string, Object>, idx: number): RoomCell {
    const r: RoomCell = new RoomCell();
    r.key = 'oc' + idx.toString();
    r.room = JxNet.str(o, ['roomName', 'room', 'classroom', 'jsmc', 'name', 'nameZh']);
    r.building = JxNet.str(o, ['buildingName', 'building', 'jxlmc']);
    r.week = JxNet.str(o, ['week', 'weeks', 'weekIndex', 'zc', 'weekText']);
    r.weekday = JxNet.str(o, ['weekday', 'dayOfWeek', 'xq', 'day']);
    r.periods = JxNet.str(o, ['periods', 'units', 'startUnit', 'section', 'jc', 'timeText']);
    r.course = JxNet.str(o, ['courseName', 'lessonName', 'course', 'kcmc']);
    r.teacher = JxNet.str(o, ['teachers', 'teacher', 'teacherName']);
    r.status = JxNet.str(o, ['status', 'occupancy', 'state']);
    return r;
  }

  static isBlankRow(r: ClassRow): boolean {
    return r.course.length === 0 && r.teacher.length === 0 && r.room.length === 0 &&
      r.weeks.length === 0 && r.periods.length === 0 && r.adminClass.length === 0;
  }

  static isBlankCell(r: RoomCell): boolean {
    return r.room.length === 0 && r.building.length === 0 && r.course.length === 0 &&
      r.teacher.length === 0 && r.status.length === 0;
  }
}

// ───────────────────── 全校班级课表 ClassTablePage ─────────────────────
//   ① 班级列表：一学期全部教学班（分页拉全），可按校区 / 年级 / 学院 / 关键词筛，
//      行上写「教学班名 + 学院 · 年级 · 代码 · 人数」，微专业（无校区）打标；
//   ② 选中班级 → 该班的周课表：周次条（‹ 第 N 周 › + 回到本周）+ 周几×节次网格
//      + 未排课区块；不再把「课程清单」当课表。
const CT_ROW_H: number = 40;
const CT_RAIL_W: number = 24;
const CT_SECTIONS: number = 12;
const CT_DAYS: number[] = [1, 2, 3, 4, 5, 6, 7];

@Component
export struct ClassTablePage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  // 在「课表登录」页完成统一身份认证后，Index 会把路由弹回来；这里靠计数器重跑一次，
  // 不然页面停在「去登录课表」的错误态，用户还得手动退出再进来。
  @StorageLink('jwReload') @Watch('onJwReload') jwReload: number = 0;

  @State semesters: KeyName[] = [];
  @State semesterId: string = '';
  @State classes: AdminClassInfo[] = [];
  @State rows: AdminClassInfo[] = [];
  @State totalRows: number = 0;
  @State listLoading: boolean = false;
  @State listLoaded: boolean = false;
  @State listErr: string = '';
  @State keyword: string = '';
  @State chipCampus: string = '';
  @State chipGrade: string = '';
  @State chipDept: string = '';

  @State inWeek: boolean = false;
  @State selId: string = '';
  @State selName: string = '';
  @State selMeta: string = '';
  @State selMicro: boolean = false;
  @State lessons: LessonInfo[] = [];
  @State ttLoading: boolean = false;
  @State ttErr: string = '';
  @State week: number = 1;
  @State currentWeek: number = 1;
  @State detailOn: boolean = false;
  @State detail: ClassSession | null = null;

  aboutToAppear(): void {
    this.boot();
  }

  // 课表登录回来的重跑：会话刚建好，清掉旧错误，按当前状态重新取数。
  onJwReload(): void {
    this.listErr = '';
    this.ttErr = '';
    if (this.inWeek && this.selId.length > 0) {
      this.loadLessonsById(this.selId, this.selName);
      return;
    }
    this.boot();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private async boot(): Promise<void> {
    await this.fetchSemesters();
    await this.fetchCurrentWeek();
    await this.loadClasses();
  }

  private refresh(): void {
    if (this.inWeek && this.selId.length > 0) {
      this.loadLessonsById(this.selId, this.selName);
      return;
    }
    this.boot();
  }

  private async fetchSemesters(): Promise<void> {
    try {
      const list: string[][] = await JwcxkApi.semesterOptions();
      const out: KeyName[] = [];
      for (let i: number = 0; i < list.length; i++) {
        out.push(new KeyName(list[i][0], list[i][1]));
      }
      this.semesters = out;
      if (this.semesterId.length === 0 && out.length > 0) {
        this.semesterId = out[0].key;
      }
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      this.listErr = msg.length > 0 ? msg : '学期列表读取失败';
    }
  }

  // 当前教学周：/student/home/get-current-teach-week → {"weekIndex":10,…}
  private async fetchCurrentWeek(): Promise<void> {
    try {
      const body: string = await JxNet.get('/student/home/get-current-teach-week', defaultOpt());
      const o: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
      const w: number = JxNet.num(o['weekIndex']);
      this.currentWeek = w > 0 ? w : 1;
      this.week = this.currentWeek;
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      DiagLog.add('班级课表', '当前教学周读取失败：' + msg);
    }
  }

  // 班级列表：queryPage__=<页>,<每页> → 服务端 1019 个教学班，每页 500，最多 4 页。
  private async loadClasses(): Promise<void> {
    if (this.semesterId.length === 0) {
      this.listErr = '没有读到学期列表，先登录课表系统再试。';
      return;
    }
    this.listLoading = true;
    this.listLoaded = false;
    this.listErr = '';
    this.classes = [];
    this.rows = [];
    const base: string = '/student/for-student/adminclass-course-table/semester/' +
      encodeURIComponent(this.semesterId) + '/search';
    try {
      let page: number = 1;
      let all: AdminClassInfo[] = [];
      let total: number = 0;
      while (page <= 4) {
        const path: string = base + '?queryPage__=' + page.toString() + ',500&sort__=code,asc';
        const body: string = await JxNet.get(path, slowOpt());
        const pg: number[] = JxNet.pageInfo(body);
        if (pg[1] > 0) {
          total = pg[1];
        }
        const got: AdminClassInfo[] = JxNet.toAdminClasses(JxNet.rowsLoose(body));
        if (got.length === 0) {
          break;
        }
        all = all.concat(got);
        if (total > 0 && all.length >= total) {
          break;
        }
        page++;
      }
      if (all.length === 0) {
        // 兜底：不带分页参数的默认页（20 条）
        const body2: string = await JxNet.get(base, slowOpt());
        all = JxNet.toAdminClasses(JxNet.rowsLoose(body2));
        const pg2: number[] = JxNet.pageInfo(body2);
        total = pg2[1];
      }
      all.sort((a: AdminClassInfo, b: AdminClassInfo): number => {
        const ga: number = Number(a.grade);
        const gb: number = Number(b.grade);
        if (ga !== gb) {
          return gb - ga;
        }
        if (a.grade !== b.grade) {
          return a.grade < b.grade ? 1 : -1;
        }
        if (a.dept !== b.dept) {
          return a.dept < b.dept ? -1 : 1;
        }
        return a.code < b.code ? -1 : (a.code > b.code ? 1 : 0);
      });
      this.classes = all;
      this.totalRows = total > 0 ? total : all.length;
      this.listLoaded = true;
      this.applyFilter();
      DiagLog.add('班级课表', '班级列表 ' + all.length.toString() + ' 个 / 服务端总计 ' + total.toString());
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      this.listErr = msg.length > 0 ? msg : '班级列表读取失败';
      DiagLog.add('班级课表', '班级列表读取失败：' + this.listErr);
    }
    this.listLoading = false;
  }

  private campusOptions(): string[] {
    const out: string[] = ['成龙校区', '狮子山校区', '遂宁校区'];
    for (let i: number = 0; i < this.classes.length; i++) {
      const v: string = this.classes[i].campus;
      if (v.length > 0 && out.indexOf(v) < 0) {
        out.push(v);
      }
    }
    return out;
  }

  private gradeLabel(g: string): string {
    if (g.length === 0) {
      return '其他年级';
    }
    return g.indexOf('级') >= 0 ? g : g + '级';
  }

  private gradeOptions(): string[] {
    const out: string[] = [];
    for (let i: number = 0; i < this.classes.length; i++) {
      const v: string = this.classes[i].grade;
      if (v.length > 0 && out.indexOf(v) < 0) {
        out.push(v);
      }
    }
    out.sort((a: string, b: string): number => Number(b) - Number(a));
    return out;
  }

  private deptOptions(): string[] {
    const out: string[] = [];
    for (let i: number = 0; i < this.classes.length; i++) {
      const v: string = this.classes[i].dept;
      if (v.length > 0 && out.indexOf(v) < 0) {
        out.push(v);
      }
    }
    return out;
  }

  private applyFilter(): void {
    const kw: string = this.keyword.trim().toLowerCase();
    const out: AdminClassInfo[] = [];
    for (let i: number = 0; i < this.classes.length; i++) {
      const c: AdminClassInfo = this.classes[i];
      if (this.chipCampus.length > 0 && c.campus !== this.chipCampus) {
        continue;
      }
      if (this.chipGrade.length > 0 && c.grade !== this.chipGrade) {
        continue;
      }
      if (this.chipDept.length > 0 && c.dept !== this.chipDept) {
        continue;
      }
      if (kw.length > 0) {
        const hay: string = (c.name + ' ' + c.code + ' ' + c.major + ' ' + c.dept).toLowerCase();
        if (hay.indexOf(kw) < 0) {
          continue;
        }
      }
      out.push(c);
    }
    this.rows = out;
  }

  private metaOf(c: AdminClassInfo): string {
    const parts: string[] = [];
    if (c.dept.length > 0) {
      parts.push(c.dept);
    }
    if (c.grade.length > 0) {
      parts.push(c.grade + '级');
    }
    if (c.code.length > 0) {
      parts.push(c.code);
    }
    if (c.stdCount.length > 0) {
      parts.push(c.stdCount + ' 人');
    }
    if (c.campus.length > 0) {
      parts.push(c.campus);
    }
    return parts.join(' · ');
  }

  private selectClass(c: AdminClassInfo): void {
    this.selId = c.id;
    this.selName = c.name;
    this.selMeta = this.metaOf(c);
    this.selMicro = c.micro;
    this.inWeek = true;
    this.lessons = [];
    this.ttErr = '';
    this.ttLoading = false;
    this.week = this.currentWeek;
    this.loadLessonsById(c.id, c.name);
  }

  // 周课表：searchId 来自 /student/for-std/lesson-search 的跳转，
  private async loadLessonsById(id: string, name: string): Promise<void> {
    if (id.length === 0) {
      this.ttErr = '这个教学班没有 id，取不到课表（服务端返回缺主键）。';
      return;
    }
    this.ttLoading = true;
    this.ttErr = '';
    try {
      const entry: string = await JxNet.get('/student/for-std/lesson-search', defaultOpt());
      const searchId: string = JxNet.searchIdOf(entry);
      const path: string = '/student/for-std/lesson-search/semester/' +
        encodeURIComponent(this.semesterId) + '/search/' + searchId +
        '?bizTypeAssoc=2&queryPage__=1,8000&adminClassAssoc=' + encodeURIComponent(id) +
        '&assembleFields=course.nameZh,course.code,teacherAssignmentList,scheduleText';
      const body: string = await JxNet.get(path, slowOpt());
      const out: LessonInfo[] = JxNet.toLessons(JxNet.rowsLoose(body));
      this.lessons = out;
      const top: number = this.maxWeek();
      if (this.week > top) {
        this.week = top;
      }
      DiagLog.add('班级课表', name + ' 排课行 ' + out.length.toString() + ' 条');
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      this.ttErr = msg.length > 0 ? msg : '班级课表读取失败';
      DiagLog.add('班级课表', name + ' 课表读取失败：' + this.ttErr);
    }
    this.ttLoading = false;
  }

  private maxWeek(): number {
    let top: number = this.currentWeek > 0 ? this.currentWeek : 1;
    for (let i: number = 0; i < this.lessons.length; i++) {
      const ls: LessonInfo = this.lessons[i];
      for (let j: number = 0; j < ls.sessions.length; j++) {
        const ws: number[] = ls.sessions[j].weeks;
        for (let k: number = 0; k < ws.length; k++) {
          if (ws[k] > top) {
            top = ws[k];
          }
        }
      }
    }
    return top < 20 ? 20 : top;
  }

  private blocksOf(day: number): ClassSession[] {
    const out: ClassSession[] = [];
    for (let i: number = 0; i < this.lessons.length; i++) {
      const ls: LessonInfo = this.lessons[i];
      for (let j: number = 0; j < ls.sessions.length; j++) {
        const s: ClassSession = ls.sessions[j];
        if (s.day !== day || s.weeks.indexOf(this.week) < 0) {
          continue;
        }
        out.push(s);
      }
    }
    return out;
  }

  private unscheduled(): LessonInfo[] {
    const out: LessonInfo[] = [];
    for (let i: number = 0; i < this.lessons.length; i++) {
      if (this.lessons[i].unscheduled) {
        out.push(this.lessons[i]);
      }
    }
    return out;
  }

  private sections(): number[] {
    const out: number[] = [];
    for (let i: number = 1; i <= CT_SECTIONS; i++) {
      out.push(i);
    }
    return out;
  }

  private dayName(day: number): string {
    if (day === 1) {
      return '一';
    }
    if (day === 2) {
      return '二';
    }
    if (day === 3) {
      return '三';
    }
    if (day === 4) {
      return '四';
    }
    if (day === 5) {
      return '五';
    }
    if (day === 6) {
      return '六';
    }
    return '日';
  }

  private sheetBg(): string {
    const v: boolean | undefined = AppStorage.get<boolean>('isDark');
    const dark: boolean = v !== undefined ? v : this.isDark;
    return Theme.of(dark).surface;
  }

  // —— 下拉与筛选 chip ——
  private isNewDept(i: number): boolean {
    if (i <= 0) {
      return true;
    }
    return this.rows[i].dept !== this.rows[i - 1].dept;
  }

  private isNewGrade(i: number): boolean {
    if (i <= 0) {
      return true;
    }
    return this.rows[i].grade !== this.rows[i - 1].grade;
  }

  private gradeCount(grade: string): number {
    let n: number = 0;
    for (let i: number = 0; i < this.rows.length; i++) {
      if (this.rows[i].grade === grade) {
        n++;
      }
    }
    return n;
  }

  private deptCount(dept: string): number {
    let n: number = 0;
    for (let i: number = 0; i < this.rows.length; i++) {
      if (this.rows[i].dept === dept) {
        n++;
      }
    }
    return n;
  }

  private menuOf(options: KeyName[], field: string): MenuElement[] {
    const out: MenuElement[] = [];
    for (let i: number = 0; i < options.length; i++) {
      const opt: KeyName = options[i];
      out.push({
        value: opt.name,
        action: (): void => { this.pickSemester(opt.key); }
      });
    }
    return out;
  }

  private pickSemester(key: string): void {
    if (this.semesterId === key) {
      return;
    }
    this.semesterId = key;
    this.inWeek = false;
    this.boot();
  }

  private textOf(options: KeyName[], key: string): string {
    for (let i: number = 0; i < options.length; i++) {
      if (options[i].key === key) {
        return options[i].name;
      }
    }
    return options.length > 0 ? options[0].name : '请选择学期';
  }

  private chipMenu(options: string[], field: string): MenuElement[] {
    const out: MenuElement[] = [];
    out.push({
      value: '全部',
      action: (): void => { this.pickChip(field, ''); }
    });
    for (let i: number = 0; i < options.length; i++) {
      const v: string = options[i];
      out.push({
        value: v,
        action: (): void => { this.pickChip(field, v); }
      });
    }
    return out;
  }

  private pickChip(field: string, value: string): void {
    if (field === 'campus') {
      this.chipCampus = value;
    } else if (field === 'grade') {
      this.chipGrade = value;
    } else {
      this.chipDept = value;
    }
    this.applyFilter();
  }

  private clearFilter(): void {
    this.keyword = '';
    this.chipCampus = '';
    this.chipGrade = '';
    this.chipDept = '';
    this.applyFilter();
  }

  // —— UI ——
  @Builder
  drop(label: string, value: string, options: KeyName[]) {
    Row() {
      Text(label)
        .fontSize(12.5)
        .fontColor(this.theme().textSecondary)
      Blank()
      Text(value + '  ▾')
        .fontSize(12.5)
        .fontColor(this.theme().textPrimary)
    }
    .width('100%')
    .height(40)
    .padding({ left: 2, right: 2 })
    .bindMenu(this.menuOf(options, 'semester'))
  }

  @Builder
  chip(label: string, value: string, options: string[], field: string) {
    Row({ space: 3 }) {
      Text(value.length > 0 ? value : label)
        .fontSize(12)
        .fontColor(value.length > 0 ? this.theme().primary : this.theme().textSecondary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text('▾')
        .fontSize(9)
        .fontColor(this.theme().textSecondary)
    }
    .layoutWeight(1)
    .height(34)
    .padding({ left: 10, right: 10 })
    .justifyContent(FlexAlign.Center)
    .borderRadius(10)
    .backgroundColor(value.length > 0 ? this.theme().primarySoft : this.theme().surfaceAlt)
    .bindMenu(this.chipMenu(options, field))
  }

  @Builder
  deptHeader(dept: string) {
    Row({ space: 6 }) {
      Text(dept.length > 0 ? dept : '其他')
        .fontSize(12)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme().textPrimary)
      Text(this.deptCount(dept).toString() + ' 个班')
        .fontSize(11)
        .fontColor(this.theme().textSecondary)
    }
    .width('100%')
    .padding({ left: 4, top: 6 })
  }

  @Builder
  gradeHeader(grade: string) {
    Row({ space: 6 }) {
      Text(this.gradeLabel(grade))
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme().textPrimary)
      Text(this.gradeCount(grade).toString() + ' 个班')
        .fontSize(11.5)
        .fontColor(this.theme().textSecondary)
    }
    .width('100%')
    .padding({ left: 4, top: 8, bottom: 2 })
  }

  // 年级 chip 条：全部年级 + 各年级（横滑，选中填充主色）
  @Builder
  gradeChips() {
    Scroll() {
      Row({ space: 8 }) {
        Text('全部年级')
          .fontSize(12.5)
          .fontColor(this.chipGrade.length === 0 ? '#FFFFFF' : this.theme().textPrimary)
          .backgroundColor(this.chipGrade.length === 0 ? this.theme().primary : this.theme().surfaceAlt)
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(15)
          .onClick((): void => { this.pickChip('grade', ''); })
        ForEach(this.gradeOptions(), (g: string): void => {
          Text(this.gradeLabel(g))
            .fontSize(12.5)
            .fontColor(this.chipGrade === g ? '#FFFFFF' : this.theme().textPrimary)
            .backgroundColor(this.chipGrade === g ? this.theme().primary : this.theme().surfaceAlt)
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(15)
            .onClick((): void => { this.pickChip('grade', g); })
        }, (g: string): string => 'g' + g)
      }
      .padding({ right: 4 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
    .onScrollEdge((side: Edge) => {
      if (side === Edge.End) {
        this.squash();
      }
    })
    .align(Alignment.Start)
    .width('100%')
  }

  @Builder
  campusChips() {
    Scroll() {
      Row({ space: 8 }) {
        Text('全部校区')
          .fontSize(12.5)
          .fontColor(this.chipCampus.length === 0 ? '#FFFFFF' : this.theme().textPrimary)
          .backgroundColor(this.chipCampus.length === 0 ? this.theme().primary : this.theme().surfaceAlt)
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(15)
          .onClick((): void => { this.pickChip('campus', ''); })
        ForEach(this.campusOptions(), (v: string): void => {
          Text(v)
            .fontSize(12.5)
            .fontColor(this.chipCampus === v ? '#FFFFFF' : this.theme().textPrimary)
            .backgroundColor(this.chipCampus === v ? this.theme().primary : this.theme().surfaceAlt)
            .padding({ left: 14, right: 14, top: 7, bottom: 7 })
            .borderRadius(15)
            .onClick((): void => { this.pickChip('campus', v); })
        }, (v: string): string => 'c' + v)
      }
      .padding({ right: 4 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.None)
    .onScrollEdge((side: Edge) => {
      if (side === Edge.End) {
        this.squash();
      }
    })
    .align(Alignment.Start)
    .width('100%')
  }

  private squash(): void {
    AppStorage.setOrCreate('edgeSquash', 0.962);
    animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
      AppStorage.setOrCreate('edgeSquash', 1);
    });
  }

  @Builder
  classRow(c: AdminClassInfo) {
    Row({ space: 10 }) {
      Column({ space: 4 }) {
        Row({ space: 6 }) {
          Text(c.name)
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .layoutWeight(1)
          if (c.micro) {
            Text('微专业')
              .fontSize(10)
              .fontColor(this.theme().primary)
              .padding({ left: 6, right: 6, top: 2, bottom: 2 })
              .borderRadius(6)
              .backgroundColor(this.theme().primarySoft)
          }
        }
        .width('100%')

        Text(c.dept + (c.stdCount.length > 0 ? ' · ' + c.stdCount + ' 人' : ''))
          .fontSize(11.5)
          .fontColor(this.theme().textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (c.campus.length > 0) {
        Text(c.campus)
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .maxLines(1)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor(this.theme().surfaceAlt)
      }
      Text('›')
        .fontSize(16)
        .fontColor(this.theme().textSecondary)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .backgroundColor(this.theme().surface)
    .borderRadius(12)
    .onClick((): void => { this.selectClass(c); })
  }

  @Builder
  listPane() {
    Column({ space: 12 }) {
      Column({ space: 10 }) {
        Row() {
          if (this.semesters.length > 0) {
            Text('学期：' + this.textOf(this.semesters, this.semesterId) + '  ▾')
              .fontSize(13)
              .fontColor(this.theme().textPrimary)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(14)
              .backgroundColor(this.theme().surfaceAlt)
              .bindMenu(this.menuOf(this.semesters, 'semester'))
          } else {
            Text('学期：未登录')
              .fontSize(13)
              .fontColor(this.theme().textSecondary)
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(14)
              .backgroundColor(this.theme().surfaceAlt)
          }
          Blank()
          Row({ space: 4 }) {
            Text('缓存')
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
            Text('↻')
              .fontSize(13)
              .fontColor(this.theme().primary)
          }
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .borderRadius(12)
          .backgroundColor(this.theme().surfaceAlt)
          .onClick((): void => { this.boot(); })
        }
        .width('100%')

        TextInput({ placeholder: '搜索班级名或班号', text: this.keyword })
          .height(40)
          .fontSize(13)
          .backgroundColor(this.theme().surfaceAlt)
          .borderRadius(10)
          .padding({ left: 12, right: 12 })
          .onChange((v: string): void => {
            this.keyword = v;
            this.applyFilter();
          })

        this.gradeChips()
        this.campusChips()

        Row() {
          Text('学院：' + (this.chipDept.length > 0 ? this.chipDept : '全部') + '  ▾')
            .fontSize(12.5)
            .fontColor(this.chipDept.length > 0 ? this.theme().primary : this.theme().textSecondary)
            .padding({ left: 12, right: 12, top: 7, bottom: 7 })
            .borderRadius(14)
            .backgroundColor(this.chipDept.length > 0 ? this.theme().primarySoft : this.theme().surfaceAlt)
            .bindMenu(this.chipMenu(this.deptOptions(), 'dept'))
          Blank()
          Text('共 ' + this.rows.length.toString() + ' 个班')
            .fontSize(11.5)
            .fontColor(this.theme().textSecondary)
        }
        .width('100%')
      }
      .width('100%')
      .padding(14)
      .backgroundColor(this.theme().surface)
      .borderRadius(14)
      .alignItems(HorizontalAlign.Start)

      if (this.listLoading) {
        StatePanel({ loading: true, title: '正在读取班级列表' })
      } else if (this.listErr.length > 0) {
        StatePanel({
          title: '需要先登录课表系统',
          body: (this.listErr.indexOf('登录') >= 0 || this.listErr.indexOf('失效') >= 0)
            ? '登录后自动加载班级列表。' : this.listErr,
          isError: true,
          actionLabel: '去登录课表',
          onAction: (): void => { Router.push('jwcxk_login'); }
        })
      } else if (this.classes.length === 0) {
        StatePanel({ title: '本学期暂无班级数据', body: '换个学期再试。' })
      } else {
        if (this.rows.length === 0) {
          StatePanel({
            title: '没有符合条件的班级',
            body: '换个年级、校区或关键词。',
            actionLabel: '清空条件',
            onAction: (): void => { this.clearFilter(); }
          })
        }
        ForEach(this.rows, (c: AdminClassInfo, i: number): void => {
          if (this.isNewGrade(i)) {
            this.gradeHeader(c.grade)
          }
          this.classRow(c)
        }, (c: AdminClassInfo): string => c.id)
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  weekPane() {
    Column({ space: 12 }) {
      Row() {
        Text('‹ 返回班级列表')
          .fontSize(12.5)
          .fontColor(this.theme().primary)
          .onClick((): void => { this.inWeek = false; })
        Blank()
        if (this.selMicro) {
          Text('微专业')
            .fontSize(10)
            .fontColor(this.theme().primary)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(6)
            .backgroundColor(this.theme().primarySoft)
        }
      }
      .width('100%')

      Column({ space: 4 }) {
        Text(this.selName)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
          .width('100%')
        Text(this.selMeta)
          .fontSize(11.5)
          .fontColor(this.theme().textSecondary)
          .width('100%')
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)

      if (this.ttLoading) {
        StatePanel({ loading: true, title: '正在读取班级课表', body: '正在获取排课信息' })
      } else if (this.ttErr.length > 0) {
        StatePanel({
          title: '课表读取失败',
          body: this.ttErr,
          isError: true,
          actionLabel: '重试',
          onAction: (): void => { this.loadLessonsById(this.selId, this.selName); }
        })
      } else {
        Row({ space: 8 }) {
          Text('‹')
            .fontSize(18)
            .fontColor(this.theme().textSecondary)
            .width(32)
            .textAlign(TextAlign.Center)
            .onClick((): void => { this.prevWeek(); })
          Blank()
          Text('第 ' + this.week.toString() + ' 周')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
          Blank()
          Text('›')
            .fontSize(18)
            .fontColor(this.theme().textSecondary)
            .width(32)
            .textAlign(TextAlign.Center)
            .onClick((): void => { this.nextWeek(); })
        }
        .width('100%')

        if (this.week !== this.currentWeek) {
          Row({ space: 4 }) {
            Text('↺ 回到本周')
              .fontSize(11.5)
              .fontColor(this.theme().primary)
          }
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .borderRadius(10)
          .backgroundColor(this.theme().primarySoft)
          .onClick((): void => { this.week = this.currentWeek; })
        }

        Column() {
          this.gridHeader()
          this.grid()
        }
        .width('100%')
        .borderRadius(10)
        .border({ width: 1, color: this.theme().divider })
        .clip(true)

        if (this.unscheduled().length > 0) {
          Column({ space: 6 }) {
            Text('未排课 · ' + this.unscheduled().length.toString() + ' 门')
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
              .width('100%')
            ForEach(this.unscheduled(), (l: LessonInfo): void => {
              Column({ space: 2 }) {
                Text(l.course.length > 0 ? l.course : l.teachingClass)
                  .fontSize(12.5)
                  .fontColor(this.theme().textPrimary)
                  .width('100%')
                Text((l.courseCode.length > 0 ? l.courseCode + ' · ' : '') +
                  (l.teachers.length > 0 ? l.teachers : '教师未标注') +
                  (l.classCode.length > 0 ? ' · ' + l.classCode : ''))
                  .fontSize(11)
                  .fontColor(this.theme().textSecondary)
                  .width('100%')
              }
              .width('100%')
              .padding(10)
              .backgroundColor(this.theme().surfaceAlt)
              .borderRadius(8)
              .alignItems(HorizontalAlign.Start)
            }, (l: LessonInfo): string => 'un' + l.key)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
      }
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.theme().surface)
    .borderRadius(14)
    .alignItems(HorizontalAlign.Start)
  }

  private prevWeek(): void {
    if (this.week > 1) {
      this.week = this.week - 1;
    }
  }

  private nextWeek(): void {
    const top: number = this.maxWeek();
    if (this.week < top) {
      this.week = this.week + 1;
    }
  }

  @Builder
  gridHeader() {
    Row() {
      Column()
        .width(CT_RAIL_W)
        .height(24)
      ForEach(CT_DAYS, (day: number): void => {
        Text(this.dayName(day))
          .fontSize(10)
          .fontColor(this.theme().textSecondary)
          .fontWeight(day === this.todayDow() ? FontWeight.Medium : FontWeight.Regular)
          .height(24)
          .textAlign(TextAlign.Center)
          .layoutWeight(1)
      }, (day: number): string => 'hd' + day)
    }
    .width('100%')
    .backgroundColor(this.theme().surfaceAlt)
  }

  private todayDow(): number {
    const d: number = new Date().getDay();
    return d === 0 ? 7 : d;
  }

  @Builder
  grid() {
    Row() {
      Column() {
        ForEach(this.sections(), (sec: number): void => {
          Text(sec.toString())
            .fontSize(9)
            .fontColor(this.theme().textSecondary)
            .width(CT_RAIL_W)
            .height(CT_ROW_H)
            .textAlign(TextAlign.Center)
            .border({ width: { bottom: 1 }, color: this.theme().divider })
        }, (sec: number): string => 'rail' + sec)
      }
      .width(CT_RAIL_W)

      ForEach(CT_DAYS, (day: number): void => {
        this.dayColumn(day)
      }, (day: number): string => 'col' + day)
    }
    .width('100%')
    .alignItems(VerticalAlign.Top)
  }

  @Builder
  dayColumn(day: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        ForEach(this.sections(), (sec: number): void => {
          Column()
            .width('100%')
            .height(CT_ROW_H)
            .border({ width: { bottom: 1 }, color: this.theme().divider })
        }, (sec: number): string => 'gl' + day + '-' + sec)
      }
      .width('100%')

      ForEach(this.blocksOf(day), (s: ClassSession): void => {
        Column({ space: 2 }) {
          Text(s.course)
            .fontSize(9)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().primary)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
          if (s.room.length > 0) {
            Text(s.room)
              .fontSize(7.5)
              .fontColor(this.theme().textSecondary)
              .maxLines(2)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
          }
        }        .width('96%')
        .height(s.span * CT_ROW_H - 3)
        .padding(3)
        .borderRadius(6)
        .backgroundColor(this.theme().primarySoft)
        .onClick((): void => {
          this.detail = s;
          this.detailOn = true;
        })
        .position({ x: 1, y: (s.start - 1) * CT_ROW_H + 1 })
      }, (s: ClassSession): string => s.key + '@' + this.week.toString())
    }
    .layoutWeight(1)
    .height(CT_SECTIONS * CT_ROW_H)
  }

  private detailCourse(): string {
    return this.detail !== null ? this.detail.course : '';
  }

  private detailWhen(): string {
    if (this.detail === null) {
      return '';
    }
    return this.detail.text;
  }

  private detailRoom(): string {
    if (this.detail === null) {
      return '';
    }
    const room: string = this.detail.room;
    const teacher: string = this.detail.teachers.length > 0 ? this.detail.teachers : this.detail.teacher;
    const parts: string[] = [];
    if (room.length > 0) {
      parts.push('教室 ' + room);
    }
    if (teacher.length > 0) {
      parts.push('教师 ' + teacher);
    }
    return parts.join(' · ');
  }

  @Builder
  detailSheet() {
    Column({ space: 10 }) {
      Row() {
        Text('课程安排')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
        Blank()
        Text('完成')
          .fontSize(14)
          .fontColor(this.theme().primary)
          .onClick((): void => { this.detailOn = false; })
      }
      .width('100%')

      Text(this.detailCourse())
        .fontSize(14)
        .fontColor(this.theme().textPrimary)
        .width('100%')
      Text(this.detailWhen())
        .fontSize(12)
        .fontColor(this.theme().textSecondary)
        .width('100%')
      if (this.detailRoom().length > 0) {
        Text(this.detailRoom())
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 16, bottom: 28 })
    .alignItems(HorizontalAlign.Start)
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '全校班级课表',
      actionLabel: '刷新',
      actionEnabled: !this.listLoading && !this.ttLoading,
      onAction: (): void => { this.refresh(); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        
        Column({ space: 12 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
          if (this.inWeek) {
            this.weekPane()
          } else {
            this.listPane()
          }
        }
        .width('100%')
        .padding({left: 16, right: 16, bottom: 24})
      }
      .edgeEffect(EdgeEffect.None)
      .onScrollEdge((side: Edge) => {
        if (side === Edge.End) {
          AppStorage.setOrCreate('edgeSquash', 0.962);
          animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
            AppStorage.setOrCreate('edgeSquash', 1);
          });
        }
      })
      .align(Alignment.Top)
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme().bg)
    .bindSheet(this.detailOn, this.detailSheet(), {
      height: SheetSize.FIT_CONTENT,
      dragBar: true,
      showClose: false,
      preferType: SheetType.BOTTOM,
      backgroundColor: this.sheetBg(),
      maskColor: '#66000000',
      onDisappear: (): void => { this.detailOn = false; }
    })
  }
}

// ───────────────────── 教室占用 RoomOccupancyPage ─────────────────────
// 把每一段排课落到「教室 × 星期 × 节次」，按周看某间教室被谁占用。
// 教师、教学班。」「仅按排课显示，不含考试与调课；空白不代表教室可用。」
//   /student/ws/room/get-buildings?campusId=<1|3|9>&hasDataPermission=false
//   /student/ws/room/get-rooms?buildingId=<id>&hasDataPermission=false&hasUsableDepartPermission=false
//   /student/for-std/lesson-search  → 正文里的 /lesson-search/index/<searchId>
//   /student/for-std/lesson-search/semester/<sem>/search/<searchId>
//        ?bizTypeAssoc=2&queryPage__=1,3000&buildingAssoc=<buildingId>
//        &assembleFields=course.nameZh,course.code,teacherAssignmentList,scheduleText
// 排课行的 scheduleText.dateTimePlacePersonText.textZh 形如
//   「1~16周 星期三 13~14节 狮子山 02101 巫惠学」，解析出周次/星期/节次/校区/教室/教师。
// 教室字典之外的空间（教室待定、别的楼）如实计入「未匹配」条数，不硬塞进网格。

class OccRoom {
  code: string = '';
  name: string = '';
  seats: string = '';
}

class OccSeg {
  key: string = '';
  room: string = '';
  course: string = '';
  courseCode: string = '';
  teachingClass: string = '';
  teacher: string = '';
  campus: string = '';
  day: number = 0;
  start: number = 1;
  span: number = 1;
  weeks: number[] = [];
  weekText: string = '';
  raw: string = '';
}

const RO_ROW_H: number = 34;
const RO_RAIL_W: number = 26;
const RO_DAYS: number[] = [1, 2, 3, 4, 5, 6, 7];
const RO_CAMPUS_IDS: string[] = ['1', '3', '9'];
const RO_CAMPUS_NAMES: string[] = ['狮子山', '成龙', '遂宁'];

@Component
export struct RoomOccupancyPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('jwReload') @Watch('onJwReload') jwReload: number = 0;

  @State semesterId: string = '';
  @State currentWeek: number = 0;
  @State week: number = 1;

  @State campusId: string = '1';
  @State buildings: KeyName[] = [];
  @State buildingId: string = '';
  // listMode=true 表示停在「全部教学楼」列表态，挑到一栋才去读本楼教室与排课。
  @State listMode: boolean = true;
  @State kwBuilding: string = '';

  @State rooms: OccRoom[] = [];
  @State segs: OccSeg[] = [];
  @State unmatched: number = 0;
  @State maxPeriod: number = 12;

  @State selRoom: string = '';
  @State keyword: string = '';
  @State selSeg: OccSeg | null = null;

  // 首进 / 切校区时，教学楼是自动挑的：有些楼（第八教学楼、第五教学楼、线上平台…）
  // 教务系统没给教室字典，自动挑时往下试几栋，避免一进来就是空白页。
  private autoPick: boolean = false;
  private triedIds: string[] = [];

  @State loading: boolean = false;
  @State loaded: boolean = false;
  @State err: string = '';
  @State notice: string = '';

  aboutToAppear(): void {
    this.boot();
  }

  // 从「课表登录」回来：会话已建立，清掉错误重新按当前状态取数。
  onJwReload(): void {
    this.err = '';
    this.notice = '';
    if (!this.listMode && this.buildingId.length > 0) {
      this.refresh();
      return;
    }
    this.boot();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private async boot(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    await this.fetchSemesters();
    await this.fetchCurrentWeek();
    this.autoPick = false;
    await this.fetchBuildings(true);
    this.buildingId = '';
    this.listMode = true;
    this.rooms = [];
    this.segs = [];
    this.loaded = false;
    this.loading = false;
  }

  // 刷新：保持当前校区/教学楼，重新拉本楼教室与排课。
  private async refresh(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    this.autoPick = false;
    await this.fetchSemesters();
    await this.fetchCurrentWeek();
    await this.fetchBuildings(false);
    if (!this.listMode) {
      await this.loadBuilding();
    }
    this.loading = false;
  }

  private async fetchSemesters(): Promise<void> {
    if (this.semesterId.length > 0) {
      return;
    }
    try {
      const list: string[][] = await JwcxkApi.semesterOptions();
      if (list.length > 0) {
        this.semesterId = list[0][0];
      }
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      DiagLog.add('教室占用', '学期列表读取失败：' + msg);
    }
  }

  // 当前教学周：/student/home/get-current-teach-week → {"weekIndex":10,…}
  private async fetchCurrentWeek(): Promise<void> {
    try {
      const body: string = await JxNet.get('/student/home/get-current-teach-week', defaultOpt());
      const o: Record<string, Object> = JSON.parse(body) as Record<string, Object>;
      const w: number = JxNet.num(o['weekIndex']);
      this.currentWeek = w > 0 ? w : 1;
      if (this.currentWeek > 0) {
        this.week = this.currentWeek;
      }
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      DiagLog.add('教室占用', '当前教学周读取失败：' + msg);
      if (this.currentWeek === 0) {
        this.currentWeek = 1;
        this.week = 1;
      }
    }
  }

  // 教学楼列表按校区取。first=true（首进/切校区）时把选中的楼重置成该校区第一栋「教学楼」，
  // 避开「大操场」这种没有教室字典的行。
  private async fetchBuildings(first: boolean): Promise<void> {
    if (this.semesterId.length === 0) {
      this.err = '没有读到学期列表，先登录课表系统再试。';
      return;
    }
    this.buildings = [];
    try {
      const body: string = await JxNet.get(
        '/student/ws/room/get-buildings?campusId=' + encodeURIComponent(this.campusId) +
          '&hasDataPermission=false', slowOpt());
      this.buildings = JxNet.toKeyNames(JxNet.rows(body));
      DiagLog.add('教室占用', '校区 ' + this.campusId + ' 教学楼 ' + this.buildings.length.toString() + ' 栋');
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      this.err = '教学楼列表读取失败：' + msg;
      DiagLog.add('教室占用', this.err);
      return;
    }
    if (first || this.buildingId.length === 0 || !this.hasBuilding(this.buildingId)) {
      this.buildingId = this.defaultBuildingId();
    }
  }

  private hasBuilding(id: string): boolean {
    for (let i: number = 0; i < this.buildings.length; i++) {
      if (this.buildings[i].key === id) {
        return true;
      }
    }
    return false;
  }

  private defaultBuildingId(): string {
    if (this.buildings.length === 0) {
      return '';
    }
    for (let i: number = 0; i < this.buildings.length; i++) {
      if (this.buildings[i].name.indexOf('教学楼') >= 0) {
        return this.buildings[i].key;
      }
    }
    return this.buildings[0].key;
  }

  private async pickCampus(id: string): Promise<void> {
    if (this.campusId === id) {
      return;
    }
    this.campusId = id;
    this.selRoom = '';
    this.selSeg = null;
    this.rooms = [];
    this.segs = [];
    this.unmatched = 0;
    this.loaded = false;
    this.loading = true;
    this.err = '';
    this.notice = '';
    this.autoPick = false;
    this.buildingId = '';
    this.listMode = true;
    this.kwBuilding = '';
    await this.fetchBuildings(true);
    this.loading = false;
  }

  private async pickBuilding(id: string): Promise<void> {
    if (this.buildingId === id && !this.listMode) {
      return;
    }
    this.buildingId = id;
    this.listMode = false;
    this.selRoom = '';
    this.selSeg = null;
    this.autoPick = false;
    this.loading = true;
    this.err = '';
    await this.loadBuilding();
    this.loading = false;
  }

  // 「全部教学楼」：回到选楼列表，把已读的教室/排课清掉，不残留上一栋的内容。
  private backToBuildingList(): void {
    if (this.listMode) {
      return;
    }
    this.listMode = true;
    this.buildingId = '';
    this.selRoom = '';
    this.selSeg = null;
    this.rooms = [];
    this.segs = [];
    this.unmatched = 0;
    this.loaded = false;
    this.notice = '';
    this.err = '';
  }

  private filteredBuildings(): KeyName[] {
    const kw: string = this.kwBuilding.trim().toLowerCase();
    if (kw.length === 0) {
      return this.buildings;
    }
    const out: KeyName[] = [];
    for (let i: number = 0; i < this.buildings.length; i++) {
      const b: KeyName = this.buildings[i];
      if (b.name.toLowerCase().indexOf(kw) >= 0 || b.key.toLowerCase().indexOf(kw) >= 0) {
        out.push(b);
      }
    }
    return out;
  }

  private nextTeachingBuilding(): string {
    for (let i: number = 0; i < this.buildings.length; i++) {
      const b: KeyName = this.buildings[i];
      if (b.name.indexOf('教学楼') < 0) {
        continue;
      }
      if (this.triedIds.indexOf(b.key) < 0) {
        return b.key;
      }
    }
    return '';
  }

  // 选中一栋楼：教室字典 + 该楼本学期排课，一起决定能不能落到具体教室。
  // 自动挑的那次，如果这栋楼没有教室字典，就按顺序再试下一栋（最多 4 栋）。
  private async loadBuilding(): Promise<void> {
    this.rooms = [];
    this.segs = [];
    this.unmatched = 0;
    this.maxPeriod = 12;
    this.loaded = false;
    this.notice = '';
    this.triedIds = [];
    if (this.buildingId.length === 0) {
      return;
    }
    let tries: number = 0;
    for (;;) {
      if (this.triedIds.indexOf(this.buildingId) < 0) {
        this.triedIds.push(this.buildingId);
      }
      await this.fetchRooms();
      if (this.rooms.length > 0) {
        await this.fetchLessons();
        this.loaded = true;
        return;
      }
      if (!this.autoPick || tries >= 3) {
        this.notice = '教务系统没有返回该楼的教室列表，无法把排课落到具体教室。';
        return;
      }
      const next: string = this.nextTeachingBuilding();
      if (next.length === 0) {
        this.notice = '教务系统没有返回该楼的教室列表，无法把排课落到具体教室。';
        return;
      }
      this.buildingId = next;
      tries++;
    }
  }

  private async fetchRooms(): Promise<void> {
    this.rooms = [];
    try {
      const body: string = await JxNet.get(
        '/student/ws/room/get-rooms?buildingId=' + encodeURIComponent(this.buildingId) +
          '&hasDataPermission=false&hasUsableDepartPermission=false', slowOpt());
      const list: Record<string, Object>[] = JxNet.rows(body);
      const out: OccRoom[] = [];
      for (let i: number = 0; i < list.length; i++) {
        const r: OccRoom = new OccRoom();
        r.code = JxNet.str(list[i], ['code', 'nameZh', 'name']);
        r.name = JxNet.str(list[i], ['nameZh', 'name', 'code']);
        r.seats = JxNet.str(list[i], ['seatsForLesson', 'seats', 'seatCount']);
        if (r.code.length > 0) {
          out.push(r);
        }
      }
      this.rooms = out;
      DiagLog.add('教室占用', '本楼教室 ' + out.length.toString() + ' 间');
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      this.notice = '正在读取本楼教室失败：' + msg;
      DiagLog.add('教室占用', this.notice);
    }
  }

  // 按楼取本学期全部排课（buildingAssoc 服务端就认，不用拉全校 7391 条）。
  private async fetchLessons(): Promise<void> {
    if (this.semesterId.length === 0) {
      return;
    }
    try {
      const entry: string = await JxNet.get('/student/for-std/lesson-search', defaultOpt());
      const searchId: string = JxNet.searchIdOf(entry);
      const path: string = '/student/for-std/lesson-search/semester/' +
        encodeURIComponent(this.semesterId) + '/search/' + searchId +
        '?bizTypeAssoc=2&queryPage__=1,3000&buildingAssoc=' + encodeURIComponent(this.buildingId) +
        '&assembleFields=course.nameZh,course.code,teacherAssignmentList,scheduleText';
      const body: string = await JxNet.get(path, slowOpt());
      const rows: Record<string, Object>[] = JxNet.rowsLoose(body);
      const all: OccSeg[] = [];
      for (let i: number = 0; i < rows.length; i++) {
        this.parseRow(rows[i], i, all);
      }
      const kept: OccSeg[] = [];
      let maxP: number = 12;
      for (let i: number = 0; i < all.length; i++) {
        if (this.isKnownRoom(all[i].room)) {
          kept.push(all[i]);
          if (all[i].start + all[i].span - 1 > maxP) {
            maxP = all[i].start + all[i].span - 1;
          }
        }
      }
      this.segs = kept;
      this.maxPeriod = maxP > 14 ? 14 : maxP;
      this.unmatched = all.length - kept.length;
      DiagLog.add('教室占用', '本楼排课 ' + rows.length.toString() + ' 行 · 落到 ' +
        kept.length.toString() + ' 段占用 · 未匹配 ' + this.unmatched.toString() + ' 段');
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '';
      this.err = msg.length > 0 ? msg : '排课读取失败';
      DiagLog.add('教室占用', this.err);
    }
  }

  private isKnownRoom(code: string): boolean {
    for (let i: number = 0; i < this.rooms.length; i++) {
      if (this.rooms[i].code === code) {
        return true;
      }
    }
    return false;
  }

  // 一行排课 → 若干段（一门课可能在多个时间/教室上）。解析不到星期或节次的不计入。
  private parseRow(row: Record<string, Object>, idx: number, out: OccSeg[]): void {
    let course: string = '';
    let courseCode: string = '';
    const cObj: Object | undefined = row['course'];
    if (cObj !== undefined && cObj !== null && typeof cObj === 'object') {
      const c: Record<string, Object> = cObj as Record<string, Object>;
      course = JxNet.text(c['nameZh']);
      courseCode = JxNet.text(c['code']);
    }
    if (course.length === 0) {
      course = JxNet.text(row['courseName']);
    }
    const teachingClass: string = JxNet.text(row['nameZh']);
    const teachers: string = this.teacherNames(row['teacherAssignmentList']);

    let place: string = '';
    const sObj: Object | undefined = row['scheduleText'];
    if (sObj !== undefined && sObj !== null && typeof sObj === 'object') {
      const s: Record<string, Object> = sObj as Record<string, Object>;
      const pObj: Object | undefined = s['dateTimePlacePersonText'];
      if (pObj !== undefined && pObj !== null && typeof pObj === 'object') {
        place = JxNet.text((pObj as Record<string, Object>)['textZh']);
      }
      if (place.length === 0) {
        place = JxNet.text(s['dateTimePlaceText']);
      }
    }
    if (place.length === 0) {
      return;
    }
    const parts: string[] = place.split(';');
    for (let i: number = 0; i < parts.length; i++) {
      const seg: OccSeg | null = this.parseSeg(parts[i], course, courseCode, teachingClass, teachers,
        's' + idx.toString() + '_' + i.toString());
      if (seg !== null) {
        out.push(seg);
      }
    }
  }

  private teacherNames(v: Object | undefined): string {
    if (v === undefined || v === null || !Array.isArray(v)) {
      return '';
    }
    const arr: Object[] = v as Object[];
    const names: string[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      const it: Object = arr[i];
      if (it === null || typeof it !== 'object') {
        continue;
      }
      const person: Object | undefined = (it as Record<string, Object>)['person'];
      if (person !== undefined && person !== null && typeof person === 'object') {
        const n: string = JxNet.text((person as Record<string, Object>)['nameZh']);
        if (n.length > 0) {
          names.push(n);
        }
      }
    }
    return names.join('、');
  }

  // 单段文本：「7~9周 星期六 1~4节 狮子山 07101 郭垚垚」
  private parseSeg(rawIn: string, course: string, courseCode: string, teachingClass: string,
                   teacher: string, key: string): OccSeg | null {
    const raw: string = rawIn.trim();
    if (raw.length === 0) {
      return null;
    }
    const dayM: RegExpMatchArray | null = raw.match(/星期([一二三四五六日天])/);
    if (dayM === null) {
      return null;
    }
    const unitFull: RegExpMatchArray | null = raw.match(/(\d+)\s*[~\-]\s*(\d+)\s*节/);
    const unitOne: RegExpMatchArray | null = raw.match(/(\d+)\s*节/);
    if (unitFull === null && unitOne === null) {
      return null;
    }
    const weekM: RegExpMatchArray | null = raw.match(/([\d,，、~()（）单双\-]+)周/);
    if (weekM === null) {
      return null;
    }
    const roomM: RegExpMatchArray | null = raw.match(/(\d{5})(?!\d)/);
    const seg: OccSeg = new OccSeg();
    seg.key = key;
    seg.course = course;
    seg.courseCode = courseCode;
    seg.teachingClass = teachingClass;
    seg.raw = raw;
    seg.day = this.dayOfChar(dayM[1]);
    if (unitFull !== null) {
      seg.start = parseInt(unitFull[1]);
      const end: number = parseInt(unitFull[2]);
      seg.span = end >= seg.start ? (end - seg.start + 1) : 1;
    } else if (unitOne !== null) {
      seg.start = parseInt(unitOne[1]);
      seg.span = 1;
    }
    seg.weekText = weekM[0].trim();
    seg.weeks = this.expandWeeks(weekM[1]);
    if (roomM !== null) {
      seg.room = roomM[0];
    }
    const campusM: RegExpMatchArray | null = raw.match(/(狮子山|成龙|遂宁)/);
    if (campusM !== null) {
      seg.campus = campusM[1];
    }
    seg.teacher = teacher.length > 0 ? teacher : this.teacherOf(raw, seg.room);
    return seg;
  }

  // 周次文本 → 周数集合。教务系统的写法有四种：
  //   「1~16」全周、「7,9」列举、「1~15(单)」单周、「2~18(双)」双周，
  //   还有「1~9(单),13~17(单)」这种多段带单双，逐段展开后取并集。
  private expandWeeks(text: string): number[] {
    const out: number[] = [];
    const norm: string = text.replace(/（/g, '(').replace(/）/g, ')').replace(/[，、]/g, ',');
    const parts: string[] = norm.split(',');
    for (let i: number = 0; i < parts.length; i++) {
      const t: string = parts[i].trim();
      if (t.length === 0) {
        continue;
      }
      const odd: boolean = t.indexOf('单') >= 0;
      const even: boolean = t.indexOf('双') >= 0;
      const rng: RegExpMatchArray | null = t.match(/(\d+)\s*[~\-]\s*(\d+)/);
      if (rng !== null) {
        const a: number = parseInt(rng[1]);
        const b: number = parseInt(rng[2]);
        const lo: number = a < b ? a : b;
        const hi: number = a < b ? b : a;
        for (let w: number = lo; w <= hi; w++) {
          if (odd && w % 2 === 0) {
            continue;
          }
          if (even && w % 2 === 1) {
            continue;
          }
          if (out.indexOf(w) < 0) {
            out.push(w);
          }
        }
      } else {
        const one: RegExpMatchArray | null = t.match(/(\d+)/);
        if (one !== null) {
          const w: number = parseInt(one[1]);
          if (odd && w % 2 === 0) {
            continue;
          }
          if (even && w % 2 === 1) {
            continue;
          }
          if (out.indexOf(w) < 0) {
            out.push(w);
          }
        }
      }
    }
    return out;
  }

  private dayOfChar(ch: string): number {
    if (ch === '一') {
      return 1;
    }
    if (ch === '二') {
      return 2;
    }
    if (ch === '三') {
      return 3;
    }
    if (ch === '四') {
      return 4;
    }
    if (ch === '五') {
      return 5;
    }
    if (ch === '六') {
      return 6;
    }
    return 7;
  }

  // 段内教室码之后剩下的就是教师（一行里可能多个教师，用「、」连）。
  private teacherOf(raw: string, room: string): string {
    if (room.length === 0) {
      return '';
    }
    const at: number = raw.indexOf(room);
    if (at < 0) {
      return '';
    }
    const rest: string = raw.substring(at + room.length).trim();
    return rest.replace(/[;；]+$/, '').trim();
  }

  private dayName(day: number): string {
    if (day === 1) {
      return '一';
    }
    if (day === 2) {
      return '二';
    }
    if (day === 3) {
      return '三';
    }
    if (day === 4) {
      return '四';
    }
    if (day === 5) {
      return '五';
    }
    if (day === 6) {
      return '六';
    }
    return '日';
  }

  private todayDow(): number {
    const d: number = new Date().getDay();
    return d === 0 ? 7 : d;
  }

  private buildingName(): string {
    for (let i: number = 0; i < this.buildings.length; i++) {
      if (this.buildings[i].key === this.buildingId) {
        return this.buildings[i].name;
      }
    }
    return '选择教学楼';
  }

  private campusName(): string {
    for (let i: number = 0; i < RO_CAMPUS_IDS.length; i++) {
      if (RO_CAMPUS_IDS[i] === this.campusId) {
        return RO_CAMPUS_NAMES[i];
      }
    }
    return '';
  }

  private seatsOf(code: string): string {
    for (let i: number = 0; i < this.rooms.length; i++) {
      if (this.rooms[i].code === code) {
        return this.rooms[i].seats;
      }
    }
    return '';
  }

  private roomList(): OccRoom[] {
    if (this.keyword.trim().length === 0) {
      return this.rooms;
    }
    const k: string = this.keyword.trim();
    const out: OccRoom[] = [];
    for (let i: number = 0; i < this.rooms.length; i++) {
      if (this.rooms[i].code.indexOf(k) >= 0 || this.rooms[i].name.indexOf(k) >= 0) {
        out.push(this.rooms[i]);
      }
    }
    return out;
  }

  // 某间教室在某周的所有占用段。
  private segsOfRoom(room: string, w: number): OccSeg[] {
    const out: OccSeg[] = [];
    for (let i: number = 0; i < this.segs.length; i++) {
      if (this.segs[i].room === room && this.segs[i].weeks.indexOf(w) >= 0) {
        out.push(this.segs[i]);
      }
    }
    return out;
  }

  private countInWeek(room: string, w: number): number {
    return this.segsOfRoom(room, w).length;
  }

  private freeRooms(): number {
    const w: number = this.week;
    let n: number = 0;
    for (let i: number = 0; i < this.rooms.length; i++) {
      if (this.countInWeek(this.rooms[i].code, w) === 0) {
        n++;
      }
    }
    return n;
  }

  private periods(): number[] {
    const out: number[] = [];
    for (let i: number = 1; i <= this.maxPeriod; i++) {
      out.push(i);
    }
    return out;
  }

  private selCourse(): string {
    return this.selSeg === null ? '' : this.selSeg.course;
  }

  private selTeacherLine(): string {
    if (this.selSeg === null) {
      return '';
    }
    const t: string = this.selSeg.teacher.length > 0 ? this.selSeg.teacher : '未标注';
    const c: string = this.selSeg.teachingClass;
    return '教师 ' + t + (c.length > 0 ? ' · 教学班 ' + c : '');
  }

  private selRawLine(): string {
    return this.selSeg === null ? '' : this.selSeg.raw;
  }

  private prevWeek(): void {
    if (this.week > 1) {
      this.week = this.week - 1;
      this.selSeg = null;
    }
  }

  private nextWeek(): void {
    if (this.week < 20) {
      this.week = this.week + 1;
      this.selSeg = null;
    }
  }

  private roomsWithSegs(): number {
    let n: number = 0;
    for (let i: number = 0; i < this.rooms.length; i++) {
      if (this.countInWeek(this.rooms[i].code, this.week) > 0) {
        n++;
      }
    }
    return n;
  }

  @Builder
  weekBar() {
    Row({ space: 6 }) {
      Text('‹')
        .fontSize(18)
        .fontColor(this.theme().textSecondary)
        .width(32)
        .textAlign(TextAlign.Center)
        .onClick((): void => { this.prevWeek(); })
      Text('第 ' + this.week.toString() + ' 周')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme().textPrimary)
        .layoutWeight(1)
        .textAlign(TextAlign.Center)
      Text('›')
        .fontSize(18)
        .fontColor(this.theme().textSecondary)
        .width(32)
        .textAlign(TextAlign.Center)
        .onClick((): void => { this.nextWeek(); })
      if (this.week !== this.currentWeek) {
        Text('本周')
          .fontSize(11.5)
          .fontColor(this.theme().primary)
          .padding({ left: 12, right: 12, top: 5, bottom: 5 })
          .borderRadius(10)
          .backgroundColor(this.theme().primarySoft)
          .onClick((): void => {
            this.week = this.currentWeek;
            this.selSeg = null;
          })
      }
    }
    .width('100%')
  }

  @Builder
  campusChips() {
    Row({ space: 8 }) {
      ForEach(RO_CAMPUS_IDS, (id: string): void => {
        Text(RO_CAMPUS_NAMES[RO_CAMPUS_IDS.indexOf(id)])
          .fontSize(13)
          .fontColor(this.campusId === id ? '#FFFFFF' : this.theme().textPrimary)
          .backgroundColor(this.campusId === id ? this.theme().primary : this.theme().surfaceAlt)
          .padding({ left: 14, right: 14, top: 7, bottom: 7 })
          .borderRadius(16)
          .onClick((): void => { this.pickCampus(id); })
      }, (id: string): string => 'cp' + id)
    }
    .width('100%')
  }

  @Builder
  buildingChips() {
    Scroll() {
      Row({ space: 8 }) {
        Text('全部教学楼')
          .fontSize(12)
          .fontColor(this.listMode ? '#FFFFFF' : this.theme().textPrimary)
          .backgroundColor(this.listMode ? this.theme().primary : this.theme().surfaceAlt)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .borderRadius(14)
          .onClick((): void => { this.backToBuildingList(); })
        ForEach(this.filteredBuildings(), (b: KeyName): void => {
          Text(b.name)
            .fontSize(12)
            .fontColor((!this.listMode && this.buildingId === b.key) ? '#FFFFFF' : this.theme().textPrimary)
            .backgroundColor((!this.listMode && this.buildingId === b.key) ? this.theme().primary : this.theme().surfaceAlt)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .borderRadius(14)
            .onClick((): void => { this.pickBuilding(b.key); })
        }, (b: KeyName): string => 'bc' + b.key)
      }
      .padding({ right: 4 })
    }
    .edgeEffect(EdgeEffect.None)
    .onScrollEdge((side: Edge) => {
      if (side === Edge.End) {
        AppStorage.setOrCreate('edgeSquash', 0.962);
        animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
          AppStorage.setOrCreate('edgeSquash', 1);
        });
      }
    })
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .align(Alignment.Start)
    .width('100%')
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '教室占用',
      actionLabel: this.loading ? '读取中' : '刷新',
      actionEnabled: !this.loading,
      onAction: (): void => { this.refresh(); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
          Column({ space: 8 }) {
            Text('校区与教学楼')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().textPrimary)
              .width('100%')
            this.campusChips()
            TextInput({ placeholder: '搜索教学楼名', text: this.kwBuilding })
              .height(36)
              .fontSize(12.5)
              .backgroundColor(this.theme().surfaceAlt)
              .borderRadius(10)
              .padding({ left: 12, right: 12 })
              .onChange((v: string): void => { this.kwBuilding = v; })
            this.buildingChips()
            Text('按楼读取本学期排课，只展示选中教室的课程、教师、教学班。')
              .fontSize(11.5)
              .fontColor(this.theme().textSecondary)
              .width('100%')
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 12, bottom: 12 })
          .backgroundColor(this.theme().surface)
          .borderRadius(14)
          .alignItems(HorizontalAlign.Start)

          if (this.loading) {
            StatePanel({ loading: true, title: '正在读取本楼教室', body: '首次选择教学楼需要从教务系统拉取该楼本学期排课，约需数秒。' })
          } else if (this.err.length > 0) {
            StatePanel({
              title: '需要先登录课表系统',
              body: (this.err.indexOf('登录') >= 0 || this.err.indexOf('失效') >= 0 ||
                this.err.indexOf('500') >= 0)
                ? '登录后自动加载教学楼与排课。' : this.err,
              isError: true,
              actionLabel: '去登录课表',
              onAction: (): void => { Router.push('jwcxk_login'); }
            })
          } else if (this.buildings.length === 0) {
            StatePanel({ title: '选择教学楼查看教室占用', body: '当前校区没有读到教学楼列表。' })
          } else if (this.listMode) {
            // 全部教学楼：把本校区（或搜索结果）里的楼列出来，挑一栋才读排课。
            Column({ space: 8 }) {
              Text('选择教学楼查看教室占用')
                .fontSize(13)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme().textPrimary)
                .width('100%')
              ForEach(this.filteredBuildings(), (b: KeyName): void => {
                Row() {
                  Column({ space: 3 }) {
                    Text(b.name)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.theme().textPrimary)
                    Text('编号 ' + b.key)
                      .fontSize(11.5)
                      .fontColor(this.theme().textSecondary)
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                  Text('›')
                    .fontSize(16)
                    .fontColor(this.theme().textSecondary)
                }
                .width('100%')
                .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                .backgroundColor(this.theme().surface)
                .borderRadius(12)
                .onClick((): void => { this.pickBuilding(b.key); })
              }, (b: KeyName): string => 'bl' + b.key)
              if (this.filteredBuildings().length === 0) {
                StatePanel({ title: '没有匹配的教学楼', body: '换个教学楼名再搜。' })
              }
            }
            .width('100%')
          } else if (this.notice.length > 0 && this.rooms.length === 0) {
            StatePanel({
              title: '该楼暂无教室字典',
              body: this.notice,
              actionLabel: '全部教学楼',
              onAction: (): void => { this.backToBuildingList(); }
            })
          } else if (this.loaded) {
            // 教室选择：周次条 + 搜索 + 横向教室条。
            Column({ space: 8 }) {
              this.weekBar()
              TextInput({ placeholder: '搜索教室名', text: this.keyword })
                .height(36)
                .fontSize(12.5)
                .backgroundColor(this.theme().surfaceAlt)
                .borderRadius(10)
                .padding({ left: 12, right: 12 })
                .onChange((v: string): void => { this.keyword = v; })
              Scroll() {
                Row({ space: 8 }) {
                  Text('全部教室')
                    .fontSize(12)
                    .fontColor(this.selRoom.length === 0 ? '#FFFFFF' : this.theme().textPrimary)
                    .backgroundColor(this.selRoom.length === 0 ? this.theme().primary : this.theme().surfaceAlt)
                    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .onClick((): void => {
                      this.selRoom = '';
                      this.selSeg = null;
                    })
                  ForEach(this.roomList(), (r: OccRoom): void => {
                    Text(r.code)
                      .fontSize(12)
                      .fontColor(this.selRoom === r.code ? '#FFFFFF' : this.theme().textPrimary)
                      .backgroundColor(this.selRoom === r.code ? this.theme().primary : this.theme().surfaceAlt)
                      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                      .borderRadius(14)
                      .onClick((): void => {
                        this.selRoom = r.code;
                        this.selSeg = null;
                      })
                  }, (r: OccRoom): string => 'rm' + r.code)
                }
                .padding({ right: 4 })
              }
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
              Text('选择教室 · 本楼 ' + this.rooms.length.toString() + ' 间，第 ' +
                this.week.toString() + ' 周 ' + this.roomsWithSegs().toString() + ' 间有排课')
                .fontSize(11)
                .fontColor(this.theme().textSecondary)
                .width('100%')
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .backgroundColor(this.theme().surface)
            .borderRadius(14)
            .alignItems(HorizontalAlign.Start)

            if (this.selRoom.length === 0) {
              // 全部教室：一间一行，写本周占用段数，点进去看这间的周网格。
              Column({ space: 8 }) {
                Text('第 ' + this.week.toString() + ' 周占用')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme().textPrimary)
                  .width('100%')
                ForEach(this.roomList(), (r: OccRoom): void => {
                  Row() {
                    Column({ space: 3 }) {
                      Text(r.code)
                        .fontSize(14)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.theme().textPrimary)
                      Text((r.seats.length > 0 ? r.seats + ' 座' : '座位未标注') + ' · ' +
                        (this.countInWeek(r.code, this.week) > 0
                          ? (this.countInWeek(r.code, this.week).toString() + ' 段占用')
                          : '本周空闲'))
                        .fontSize(11.5)
                        .fontColor(this.theme().textSecondary)
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                    Text('›')
                      .fontSize(16)
                      .fontColor(this.theme().textSecondary)
                  }
                  .width('100%')
                  .padding({ left: 14, right: 14, top: 10, bottom: 10 })
                  .backgroundColor(this.theme().surface)
                  .borderRadius(12)
                  .onClick((): void => {
                    this.selRoom = r.code;
                    this.selSeg = null;
                  })
                }, (r: OccRoom): string => 'row' + r.code)
                if (this.roomList().length === 0) {
                  StatePanel({ title: '没有匹配的教室', body: '换个教室名再搜。' })
                }
              }
              .width('100%')
            } else {
              // 单间教室：周次条 + 星期 × 节次网格（空白不代表可用）。
              Column({ space: 10 }) {
                Row() {
                  Text('‹ 全部教室')
                    .fontSize(12)
                    .fontColor(this.theme().primary)
                    .onClick((): void => {
                      this.selRoom = '';
                      this.selSeg = null;
                    })
                  Blank()
                  Text(this.selRoom + (this.seatsOf(this.selRoom).length > 0
                    ? ' · ' + this.seatsOf(this.selRoom) + ' 座' : ''))
                    .fontSize(13)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme().textPrimary)
                }
                .width('100%')

                Row({ space: 6 }) {
                  Text('‹')
                    .fontSize(18)
                    .fontColor(this.theme().textSecondary)
                    .width(30)
                    .textAlign(TextAlign.Center)
                    .onClick((): void => { this.prevWeek(); })
                  Text('第 ' + this.week.toString() + ' 周')
                    .fontSize(14)
                    .fontWeight(FontWeight.Medium)
                    .fontColor(this.theme().textPrimary)
                    .layoutWeight(1)
                    .textAlign(TextAlign.Center)
                  Text('›')
                    .fontSize(18)
                    .fontColor(this.theme().textSecondary)
                    .width(30)
                    .textAlign(TextAlign.Center)
                    .onClick((): void => { this.nextWeek(); })
                }
                .width('100%')

                if (this.week !== this.currentWeek) {
                  Row({ space: 4 }) {
                    Text('本周')
                      .fontSize(11.5)
                      .fontColor(this.theme().primary)
                  }
                  .padding({ left: 12, right: 12, top: 5, bottom: 5 })
                  .borderRadius(10)
                  .backgroundColor(this.theme().primarySoft)
                  .onClick((): void => {
                    this.week = this.currentWeek;
                    this.selSeg = null;
                  })
                }

                Column() {
                  Row() {
                    Column()
                      .width(RO_RAIL_W)
                      .height(22)
                    ForEach(RO_DAYS, (day: number): void => {
                      Text(this.dayName(day))
                        .fontSize(10)
                        .fontColor(day === this.todayDow() ? this.theme().primary : this.theme().textSecondary)
                        .fontWeight(day === this.todayDow() ? FontWeight.Medium : FontWeight.Regular)
                        .height(22)
                        .textAlign(TextAlign.Center)
                        .layoutWeight(1)
                    }, (day: number): string => 'rh' + day)
                  }
                  .width('100%')
                  .backgroundColor(this.theme().surfaceAlt)

                  Row() {
                    Column() {
                      ForEach(this.periods(), (sec: number): void => {
                        Text(sec.toString())
                          .fontSize(9)
                          .fontColor(this.theme().textSecondary)
                          .width(RO_RAIL_W)
                          .height(RO_ROW_H)
                          .textAlign(TextAlign.Center)
                          .border({ width: { bottom: 1 }, color: this.theme().divider })
                      }, (sec: number): string => 'rail' + sec)
                    }
                    .width(RO_RAIL_W)

                    ForEach(RO_DAYS, (day: number): void => {
                      Stack({ alignContent: Alignment.TopStart }) {
                        Column() {
                          ForEach(this.periods(), (sec: number): void => {
                            Column()
                              .width('100%')
                              .height(RO_ROW_H)
                              .border({ width: { bottom: 1 }, color: this.theme().divider })
                          }, (sec: number): string => 'gl' + day + '-' + sec)
                        }
                        .width('100%')

                        ForEach(this.segsOfRoom(this.selRoom, this.week).filter((s: OccSeg): boolean => {
                          return s.day === day;
                        }), (s: OccSeg): void => {
                          Column({ space: 1 }) {
                            Text(s.course.length > 0 ? s.course : '占用')
                              .fontSize(9)
                              .fontWeight(FontWeight.Medium)
                              .fontColor(this.theme().primary)
                              .maxLines(3)
                              .textOverflow({ overflow: TextOverflow.Ellipsis })
                              .width('100%')
                            if (s.teacher.length > 0) {
                              Text(s.teacher)
                                .fontSize(7.5)
                                .fontColor(this.theme().textSecondary)
                                .maxLines(1)
                                .textOverflow({ overflow: TextOverflow.Ellipsis })
                                .width('100%')
                            }
                          }
                          .width('96%')
                          .height(s.span * RO_ROW_H - 3)
                          .padding(3)
                          .borderRadius(6)
                          .backgroundColor(this.theme().primarySoft)
                          .onClick((): void => { this.selSeg = s; })
                          .position({ x: 1, y: (s.start - 1) * RO_ROW_H + 1 })
                        }, (s: OccSeg): string => s.key + '@' + this.week.toString())
                      }
                      .layoutWeight(1)
                      .height(this.maxPeriod * RO_ROW_H)
                    }, (day: number): string => 'rc' + day)
                  }
                  .width('100%')
                  .alignItems(VerticalAlign.Top)
                }
                .width('100%')
                .borderRadius(10)
                .border({ width: 1, color: this.theme().divider })
                .clip(true)

                if (this.selSeg !== null) {
                  Column({ space: 6 }) {
                    Row() {
                      Text('占用详情')
                        .fontSize(13)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.theme().textPrimary)
                      Blank()
                      Text('关闭')
                        .fontSize(12)
                        .fontColor(this.theme().primary)
                        .onClick((): void => { this.selSeg = null; })
                    }
                    .width('100%')
                    Text(this.selCourse())
                      .fontSize(14)
                      .fontColor(this.theme().textPrimary)
                      .width('100%')
                    Text(this.selTeacherLine())
                      .fontSize(12)
                      .fontColor(this.theme().textSecondary)
                      .width('100%')
                    Text('时间 ' + this.selRawLine())
                      .fontSize(11.5)
                      .fontColor(this.theme().textSecondary)
                      .width('100%')
                  }
                  .width('100%')
                  .padding(12)
                  .backgroundColor(this.theme().surfaceAlt)
                  .borderRadius(10)
                  .alignItems(HorizontalAlign.Start)
                }

                if (this.segsOfRoom(this.selRoom, this.week).length === 0) {
                  Text('第 ' + this.week.toString() +
                    ' 周这间教室没有排课，切换到其他周看看，或点「本周」回到当前周。')
                    .fontSize(11.5)
                    .fontColor(this.theme().textSecondary)
                    .width('100%')
                }
              }
              .width('100%')
              .padding(14)
              .backgroundColor(this.theme().surface)
              .borderRadius(14)
              .alignItems(HorizontalAlign.Start)
            }

            Column({ space: 4 }) {
              Text('仅按排课显示，不含考试与调课；空白不代表教室可用。')
                .fontSize(11)
                .fontColor(this.theme().textSecondary)
                .width('100%')
              Text('课表数据来自本学期全校开课查询（本楼 ' + this.buildingName() + '）。')
                .fontSize(11)
                .fontColor(this.theme().textSecondary)
                .width('100%')
              if (this.unmatched > 0) {
                Text(this.unmatched.toString() + ' 段排课未匹配到本楼教室字典，未显示。')
                  .fontSize(11)
                  .fontColor(this.theme().textSecondary)
                  .width('100%')
              }
            }
            .width('100%')
            .padding({ left: 4, right: 4 })
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .padding({left: 16, right: 16, bottom: 24})
      }.align(Alignment.Top)
      .edgeEffect(EdgeEffect.None)
      .onScrollEdge((side: Edge) => {
        if (side === Edge.End) {
          AppStorage.setOrCreate('edgeSquash', 0.962);
          animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
            AppStorage.setOrCreate('edgeSquash', 1);
          });
        }
      })
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme().bg)
  }
}
