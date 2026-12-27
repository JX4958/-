import { fileIo as fs } from '@kit.CoreFileKit';
import { formProvider, formBindingData } from '@kit.FormKit';
import { CourseTimes } from './CourseTimes';
import {
  ManualCourse,
  ManualSlot,
  ScheduleExtraData,
  ScheduleExtraStore,
  manualUid,
  occurrenceKey,
  officialUid
} from './ScheduleExtra';

// 桌面卡片的唯一数据源：应用自己缓存的课表 cache/schedule.json，
// 再合并本地的手动课程 / 临时任务与「本周不上」标记 cache/schedule_extra.json。
// 卡片不用登录、不用联网，应用刷过课表或改过课程后主动推一次即可。
// 一份 payload 同时给出「今日课程列表」（2*2 / 2*4 / 4*4 用）和「整周课表网格」（6*4 用）。

export interface CardCourse {
  a: string;       // 上课时间 HH:mm
  b: string;       // 下课时间 HH:mm
  name: string;
  room: string;
  sec: string;     // 第 1-2 节
  teacher: string;
  state: string;   // 进行中 / 即将开始 / 即将下课 / ''
  hot: boolean;    // 当前/即将上的这一节（卡片上要用主题色底突出）
  skipped: boolean; // 这一周这一次课标记了「本周不上」
}

interface CardDay {
  label: string;   // 周一
  date: string;    // 11/16
  today: boolean;
}

interface CardSec {
  n: number;
  a: string;
  b: string;
}

interface CardBlock {
  day: number;     // 1=周一 … 7=周日
  start: number;   // 第几节开始
  span: number;    // 占几节
  name: string;
  room: string;
  teacher: string;
  color: string;
  skipped: boolean;
}

interface CardPayload {
  week: string;
  range: string;
  day: string;
  date: string;
  count: number;
  courses: CardCourse[];
  empty: boolean;
  synced: boolean;
  dim: number;
  cap: number;
  days: CardDay[];
  secs: CardSec[];
  wblocks: CardBlock[];
  today: number;
  done: boolean;
  nextLabel: string;
  nextCount: number;
  nextCourses: CardCourse[];
}

interface CardEntry {
  id: string;
  dim: number;
}

interface CardRawBlock {
  weekday: number;
  startSection: number;
  sectionCount: number;
  courseName: string;
  teacher: string;
  room: string;
  weeks: string;
  timeText: string;
  weekList: number[] | null;
  uid: string;
  manual: boolean;
  temp: boolean;
}

type Raw = Record<string, Object>;

const WEEKDAY_CN: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
const DAY_CN: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
// 网格最多画 8 节：再往下每个格子只有几个像素，字就没法看了
const GRID_SECS: number = 8;
const PALETTE: string[] = ['#2F9E6E', '#3C7DC4', '#C8853A', '#8A5CC0', '#C1544C', '#3E8F8A', '#5B6EC0', '#7A8C3E'];

export class CardData {
  private static readonly SCHEDULE: string = '/cache/schedule.json';
  private static readonly IDS: string = '/card_forms.json';

  private static read(filesDir: string, name: string): string {
    const p: string = filesDir + name;
    try {
      if (!fs.accessSync(p)) {
        return '';
      }
      return fs.readTextSync(p);
    } catch (e) {
      return '';
    }
  }

  // 第 n 周：从学期开始日期按本地零点算整周差，和课表页同一套算法
  private static weekOf(termStart: string, now: Date): number {
    if (termStart.length < 10) {
      return 0;
    }
    const begin: number = CardData.dateOf(termStart).getTime();
    const today: number = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime();
    return Math.floor((today - begin) / (7 * 86400000)) + 1;
  }

  private static dateOf(s: string): Date {
    const y: number = Number.parseInt(s.substring(0, 4));
    const m: number = Number.parseInt(s.substring(5, 7));
    const d: number = Number.parseInt(s.substring(8, 10));
    return new Date(y, m - 1, d);
  }

  private static pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  private static min(s: string): number {
    const p: string[] = s.split(':');
    if (p.length < 2) {
      return -1;
    }
    return Number.parseInt(p[0]) * 60 + Number.parseInt(p[1]);
  }

  private static nameIdx(names: string[], name: string): number {
    let idx: number = names.indexOf(name);
    if (idx < 0) {
      names.push(name);
      idx = names.length - 1;
    }
    return idx;
  }

  private static strOf(o: Raw, key: string): string {
    const v: Object | undefined = o[key];
    return typeof v === 'string' ? (v as string) : '';
  }

  private static numOf(o: Raw, key: string, def: number): number {
    const v: Object | undefined = o[key];
    return typeof v === 'number' ? (v as number) : def;
  }

  // 把正式课表 + 手动课程展开成同一套课程块；手动课的每个上课时间是一条独立块
  private static collect(filesDir: string, blocks: Object[], extra: ScheduleExtraData): CardRawBlock[] {
    const out: CardRawBlock[] = [];
    for (let i: number = 0; i < blocks.length; i++) {
      const b: Raw = blocks[i] as Raw;
      const wd: number = CardData.numOf(b, 'weekday', 0);
      if (wd < 1 || wd > 7) {
        continue;
      }
      const startSec: number = CardData.numOf(b, 'startSection', 1);
      const cnt: number = CardData.numOf(b, 'sectionCount', 1);
      const name: string = CardData.strOf(b, 'courseName');
      let wl: number[] | null = null;
      const wlRaw: Object | undefined = b['weekList'];
      if (Array.isArray(wlRaw)) {
        const wa: Object[] = wlRaw as Object[];
        wl = [];
        for (let k: number = 0; k < wa.length; k++) {
          if (typeof wa[k] === 'number') {
            wl.push(wa[k] as number);
          }
        }
      }
      const entry: CardRawBlock = {
        weekday: wd,
        startSection: startSec,
        sectionCount: cnt,
        courseName: name,
        teacher: CardData.strOf(b, 'teacher'),
        room: CardData.strOf(b, 'room'),
        weeks: CardData.strOf(b, 'weeks'),
        timeText: CardData.strOf(b, 'timeText'),
        weekList: wl,
        uid: officialUid(wd, startSec, name),
        manual: false,
        temp: false
      };
      out.push(entry);
    }
    for (let i: number = 0; i < extra.manual.length; i++) {
      const m: ManualCourse = extra.manual[i];
      for (let k: number = 0; k < m.slots.length; k++) {
        const slot: ManualSlot = m.slots[k];
        const entry: CardRawBlock = {
          weekday: slot.weekday,
          startSection: slot.startSection,
          sectionCount: slot.sectionCount,
          courseName: m.name,
          teacher: m.teacher,
          room: m.room,
          weeks: m.weeks,
          timeText: slot.timeText,
          weekList: m.weekList,
          uid: manualUid(m.id, k),
          manual: true,
          temp: m.temp
        };
        out.push(entry);
      }
    }
    return out;
  }

  private static isSkipped(skipped: string[], week: number, b: CardRawBlock): boolean {
    if (week <= 0) {
      return false;
    }
    return skipped.indexOf(occurrenceKey(week, b.uid, b.weekday, b.startSection, b.courseName)) >= 0;
  }

  private static skipKey(week: number, b: CardRawBlock): string {
    return occurrenceKey(week, b.uid, b.weekday, b.startSection, b.courseName);
  }

  private static makeCourse(b: CardRawBlock, week: number, skipped: boolean): CardCourse {
    const endSec: number = b.startSection + (b.sectionCount > 0 ? b.sectionCount : 1) - 1;
    return {
      a: CourseTimes.startOfBlock(b.startSection, b.sectionCount, b.timeText),
      b: CourseTimes.endOfBlock(b.startSection, b.sectionCount, b.timeText),
      name: b.courseName,
      room: b.room,
      sec: endSec > b.startSection ? ('第' + b.startSection.toString() + '-' + endSec.toString() + '节')
        : ('第' + b.startSection.toString() + '节'),
      teacher: b.teacher,
      state: '',
      hot: false,
      skipped: skipped
    };
  }

  // 生成卡片要显示的 payload（JSON 字符串）
  static build(filesDir: string, now: Date, dim: number): string {
    const payload: CardPayload = {
      week: '',
      range: '',
      day: WEEKDAY_CN[now.getDay()],
      date: (now.getMonth() + 1).toString() + '月' + now.getDate().toString() + '日',
      count: 0,
      courses: [],
      empty: true,
      synced: false,
      dim: dim,
      cap: CardData.capOf(dim),
      days: [],
      secs: [],
      wblocks: [],
      today: now.getDay() === 0 ? 7 : now.getDay(),
      done: false,
      nextLabel: '明天',
      nextCount: 0,
      nextCourses: []
    };
    for (let i: number = 1; i <= GRID_SECS; i++) {
      const s: CardSec = { n: i, a: CourseTimes.startOf(i), b: CourseTimes.endOf(i) };
      payload.secs.push(s);
    }
    const raw: string = CardData.read(filesDir, CardData.SCHEDULE);
    if (raw.length === 0) {
      return JSON.stringify(payload);
    }
    let root: Raw = {};
    try {
      root = JSON.parse(raw) as Raw;
    } catch (e) {
      return JSON.stringify(payload);
    }
    const data: Object | undefined = root['data'];
    if (data === undefined || data === null) {
      return JSON.stringify(payload);
    }
    const d: Raw = data as Raw;
    const termStart: string = typeof d['termStart'] === 'string' ? (d['termStart'] as string) : '';
    const week: number = CardData.weekOf(termStart, now);
    payload.week = week > 0 ? ('第' + week.toString() + '周') : '';

    // 这一周的周一到周日日期（给网格表头用）
    if (termStart.length >= 10 && week > 0) {
      const monday: Date = new Date(CardData.dateOf(termStart).getTime() + (week - 1) * 7 * 86400000);
      for (let i: number = 0; i < 7; i++) {
        const t: Date = new Date(monday.getTime() + i * 86400000);
        const cd: CardDay = {
          label: DAY_CN[i],
          date: (t.getMonth() + 1).toString() + '/' + CardData.pad2(t.getDate()),
          today: t.getDate() === now.getDate() && t.getMonth() === now.getMonth()
        };
        payload.days.push(cd);
      }
      payload.range = payload.days[0].date + '-' + payload.days[6].date;
    }

    const blocks: Object | undefined = d['blocks'];
    if (!Array.isArray(blocks)) {
      return JSON.stringify(payload);
    }
    payload.synced = true;
    const extra: ScheduleExtraData = ScheduleExtraStore.load(filesDir);
    const list: CardRawBlock[] = CardData.collect(filesDir, blocks as Object[], extra);
    const weekday: number = payload.today;
    // 一门课一个颜色：按课程名首次出现的顺序分配，同一天的课互相错开
    const names: string[] = [];
    const mins: number = now.getHours() * 60 + now.getMinutes();

    for (let i: number = 0; i < list.length; i++) {
      const b: CardRawBlock = list[i];
      if (!CardData.inWeek(b.weekList, week)) {
        // 临时课不在所选周时也走这里，自然完全不显示（连非本周占位也没有）
        continue;
      }
      const skipped: boolean = CardData.isSkipped(extra.skipped, week, b);

      // 网格：只画前 8 节内能放下的课
      if (b.startSection <= GRID_SECS) {
        const span: number = Math.max(1, Math.min(b.sectionCount, GRID_SECS - b.startSection + 1));
        const gb: CardBlock = {
          day: b.weekday,
          start: b.startSection,
          span: span,
          name: b.courseName,
          room: b.room,
          teacher: b.teacher,
          color: PALETTE[CardData.nameIdx(names, b.courseName) % PALETTE.length],
          skipped: skipped
        };
        payload.wblocks.push(gb);
      }

      if (b.weekday !== weekday) {
        continue;
      }
      const c: CardCourse = CardData.makeCourse(b, week, skipped);
      const s: number = CardData.min(c.a);
      const e: number = CardData.min(c.b);
      if (!skipped && s >= 0 && e > s) {
        if (mins >= s && mins < e) {
          c.state = (e - mins <= 15) ? '即将下课' : '进行中';
        } else if (mins < s && s - mins <= 60) {
          c.state = '即将开始';
        }
      }
      payload.courses.push(c);
    }
    payload.courses.sort((x: CardCourse, y: CardCourse): number => CardData.min(x.a) - CardData.min(y.a));
    // 只突出「当前正在上 / 即将上的那一节」，并把它移到最顶部；标记了本周不上的不参与突出。
    // 其余课程（含上一节、本轮不上）保留在后面可下滑查看。
    let hotIdx: number = -1;
    for (let i: number = 0; i < payload.courses.length; i++) {
      const c: CardCourse = payload.courses[i];
      if (c.skipped) {
        continue;
      }
      const e: number = CardData.min(c.b);
      if (e < 0 || e > mins) {
        c.hot = true;
        hotIdx = i;
        break;
      }
    }
    if (hotIdx > 0) {
      const ordered: CardCourse[] = [payload.courses[hotIdx]];
      for (let i: number = 0; i < payload.courses.length; i++) {
        if (i !== hotIdx) {
          ordered.push(payload.courses[i]);
        }
      }
      payload.courses = ordered;
    }
    payload.count = payload.courses.length;
    payload.empty = payload.count === 0;

    // 今天的课全部下课后进入“今日课程已结束”状态
    let allDone: boolean = payload.count > 0;
    for (let i: number = 0; i < payload.courses.length; i++) {
      const e: number = CardData.min(payload.courses[i].b);
      if (e < 0 || e > mins) {
        allDone = false;
        break;
      }
    }
    payload.done = allDone;

    // 无论今天有没有课、是否已上完，都备好明天的课：今天没课时卡片就能直接展示明天的课，
    // 不用等到晚上；只有今明两天都没有课才由卡片显示「暂无课程」。
    const nextWd: number = weekday >= 7 ? 1 : weekday + 1;
    const nextWeek: number = week > 0 ? (weekday >= 7 ? week + 1 : week) : 0;
    for (let i: number = 0; i < list.length; i++) {
      const b: CardRawBlock = list[i];
      if (b.weekday !== nextWd) {
        continue;
      }
      if (!CardData.inWeek(b.weekList, nextWeek)) {
        continue;
      }
      const skipped: boolean = CardData.isSkipped(extra.skipped, nextWeek, b);
      const n: CardCourse = CardData.makeCourse(b, nextWeek, skipped);
      payload.nextCourses.push(n);
    }
    payload.nextCourses.sort((x: CardCourse, y: CardCourse): number => CardData.min(x.a) - CardData.min(y.a));
    payload.nextCount = payload.nextCourses.length;
    for (let i: number = 0; i < payload.nextCourses.length; i++) {
      if (!payload.nextCourses[i].skipped) {
        payload.nextCourses[i].hot = true;
        break;
      }
    }
    return JSON.stringify(payload);
  }

  private static inWeek(weekList: number[] | null, week: number): boolean {
    if (week <= 0) {
      return true;
    }
    if (weekList === null) {
      return true;
    }
    return weekList.indexOf(week) >= 0;
  }

  // 每种尺寸能放几行：2*2 两行（多了就在卡片里滑）、2*4 两行、4*4 四行、6*4 整周网格
  private static capOf(dim: number): number {
    if (dim === 2) {
      return 2;
    }
    if (dim === 3) {
      return 2;
    }
    if (dim === 4) {
      return 4;
    }
    return 8;
  }

  // 卡片 id（以及它是多大尺寸）记在应用沙箱里，应用刷新课表后拿它主动推一次新数据
  static addId(filesDir: string, formId: string, dim: number): void {
    const list: CardEntry[] = CardData.entries(filesDir);
    let found: boolean = false;
    for (let i: number = 0; i < list.length; i++) {
      if (list[i].id === formId) {
        list[i].dim = dim;
        found = true;
      }
    }
    if (!found) {
      const e: CardEntry = { id: formId, dim: dim };
      list.push(e);
    }
    CardData.saveEntries(filesDir, list);
  }

  static removeId(filesDir: string, formId: string): void {
    const list: CardEntry[] = CardData.entries(filesDir);
    const out: CardEntry[] = [];
    for (let i: number = 0; i < list.length; i++) {
      if (list[i].id !== formId) {
        out.push(list[i]);
      }
    }
    CardData.saveEntries(filesDir, out);
  }

  static entries(filesDir: string): CardEntry[] {
    const out: CardEntry[] = [];
    const raw: string = CardData.read(filesDir, CardData.IDS);
    if (raw.length === 0) {
      return out;
    }
    try {
      const a: Object = JSON.parse(raw) as Object;
      if (!Array.isArray(a)) {
        return out;
      }
      const l: Object[] = a as Object[];
      for (let i: number = 0; i < l.length; i++) {
        if (typeof l[i] === 'string') {
          const e0: CardEntry = { id: l[i] as string, dim: 3 };
          out.push(e0);
        } else {
          const o: Record<string, Object> = l[i] as Record<string, Object>;
          const id: Object | undefined = o['id'];
          const dim: Object | undefined = o['dim'];
          if (typeof id === 'string') {
            const e1: CardEntry = {
              id: id as string,
              dim: typeof dim === 'number' ? (dim as number) : 3
            };
            out.push(e1);
          }
        }
      }
    } catch (e) {
      return out;
    }
    return out;
  }

  private static saveEntries(filesDir: string, list: CardEntry[]): void {
    try {
      const p: string = filesDir + CardData.IDS;
      const f: fs.File = fs.openSync(p, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, JSON.stringify(list));
      fs.closeSync(f);
    } catch (e) {
      // 写不进去就只是少一次主动推送，卡片照样能靠定时刷新更新
    }
  }

  static binding(payload: string): formBindingData.FormBindingData {
    const o: Record<string, Object> = {};
    o['payload'] = payload;
    return formBindingData.createFormBindingData(o);
  }

  // 定时刷新 / onUpdateForm 用：只推这一张卡片
  static async updateOne(filesDir: string, formId: string): Promise<void> {
    let dim: number = 3;
    const list: CardEntry[] = CardData.entries(filesDir);
    for (let i: number = 0; i < list.length; i++) {
      if (list[i].id === formId) {
        dim = list[i].dim;
      }
    }
    try {
      const payload: string = CardData.build(filesDir, new Date(), dim);
      await formProvider.updateForm(formId, CardData.binding(payload));
    } catch (e) {
      // 卡片已被删除等情况，忽略
    }
  }

  // 应用启动 / 刷完课表 / 改完手动课程或不上标记后调用：按每张卡片自己的尺寸推一份最新数据
  static async push(filesDir: string): Promise<void> {
    const list: CardEntry[] = CardData.entries(filesDir);
    for (let i: number = 0; i < list.length; i++) {
      let payload: string = '';
      try {
        payload = CardData.build(filesDir, new Date(), list[i].dim);
      } catch (e) {
        continue;
      }
      try {
        await formProvider.updateForm(list[i].id, CardData.binding(payload));
      } catch (e) {
        // 卡片已被删除等情况，忽略
      }
    }
  }
}