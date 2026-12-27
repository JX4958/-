import { fileIo as fs } from '@kit.CoreFileKit';

// 手动添加的课程 / 临时任务
export interface ManualSlot {
  weekday: number;      // 1=周一 … 7=周日
  startSection: number;
  sectionCount: number;
  timeText: string;     // HH:mm-HH:mm
}

export interface ManualCourse {
  id: string;
  name: string;
  room: string;
  teacher: string;
  weeks: string;        // 展示用：第1-8周 / 第7、8周
  weekList: number[];
  slots: ManualSlot[];
  // true = 临时课：只在所选周显示，其他周完全不显示（也不显示“非本周”占位）
  // false = 长期课：按所选周循环，其他周像教务课一样可显示“非本周”占位
  temp: boolean;
}

// 某一周某节课“不上”（停课 / 请假）的标记
export interface ScheduleExtraData {
  manual: ManualCourse[];
  skipped: string[];
}

export function emptyExtra(): ScheduleExtraData {
  return { manual: [], skipped: [] };
}

export function manualUid(id: string, slotIndex: number): string {
  return 'm:' + id + ':' + slotIndex.toString();
}

export function officialUid(weekday: number, startSection: number, courseName: string): string {
  return 'o:' + weekday.toString() + ':' + startSection.toString() + ':' + courseName;
}

export function occurrenceKey(week: number, uid: string, weekday: number, startSection: number,
  courseName: string): string {
  return week.toString() + '|' + uid + '|' + weekday.toString() + '|' +
    startSection.toString() + '|' + courseName;
}

// 把周次数组排序去重后压缩成「第1-8、10、12-14周」
export function weeksText(weeks: number[]): string {
  const sorted: number[] = [];
  for (let i: number = 0; i < weeks.length; i++) {
    const w: number = weeks[i];
    if (w > 0 && sorted.indexOf(w) < 0) {
      sorted.push(w);
    }
  }
  sorted.sort((a: number, b: number): number => a - b);
  if (sorted.length === 0) {
    return '';
  }
  const parts: string[] = [];
  let start: number = sorted[0];
  let prev: number = sorted[0];
  for (let i: number = 1; i < sorted.length; i++) {
    const w: number = sorted[i];
    if (w === prev + 1) {
      prev = w;
      continue;
    }
    parts.push(prev > start ? (start.toString() + '-' + prev.toString()) : start.toString());
    start = w;
    prev = w;
  }
  parts.push(prev > start ? (start.toString() + '-' + prev.toString()) : start.toString());
  return '第' + parts.join('、') + '周';
}

function strOf(o: Record<string, Object>, key: string): string {
  const v: Object | undefined = o[key];
  return typeof v === 'string' ? (v as string) : '';
}

function numOf(o: Record<string, Object>, key: string, def: number): number {
  const v: Object | undefined = o[key];
  return typeof v === 'number' ? (v as number) : def;
}

function parseWeeks(v: Object | undefined): number[] {
  const out: number[] = [];
  if (!Array.isArray(v)) {
    return out;
  }
  const arr: Object[] = v as Object[];
  for (let i: number = 0; i < arr.length; i++) {
    if (typeof arr[i] === 'number') {
      const n: number = arr[i] as number;
      if (n > 0 && out.indexOf(n) < 0) {
        out.push(n);
      }
    }
  }
  out.sort((a: number, b: number): number => a - b);
  return out;
}

export function parseExtra(raw: string): ScheduleExtraData {
  if (raw.length === 0) {
    return emptyExtra();
  }
  let root: Record<string, Object> = {};
  try {
    root = JSON.parse(raw) as Record<string, Object>;
  } catch (e) {
    return emptyExtra();
  }
  const manualOut: ManualCourse[] = [];
  const mRaw: Object | undefined = root['manual'];
  if (Array.isArray(mRaw)) {
    const arr: Object[] = mRaw as Object[];
    for (let i: number = 0; i < arr.length; i++) {
      const o: Record<string, Object> = arr[i] as Record<string, Object>;
      const id: string = strOf(o, 'id');
      const name: string = strOf(o, 'name');
      if (id.length === 0 || name.length === 0) {
        continue;
      }
      const weeks: number[] = parseWeeks(o['weekList']);
      if (weeks.length === 0) {
        continue;
      }
      const slots: ManualSlot[] = [];
      const sRaw: Object | undefined = o['slots'];
      if (Array.isArray(sRaw)) {
        const sa: Object[] = sRaw as Object[];
        for (let k: number = 0; k < sa.length; k++) {
          const so: Record<string, Object> = sa[k] as Record<string, Object>;
          const wd: number = numOf(so, 'weekday', 0);
          const start: number = numOf(so, 'startSection', 0);
          const count: number = numOf(so, 'sectionCount', 1);
          if (wd < 1 || wd > 7 || start < 1 || count < 1) {
            continue;
          }
          const slot: ManualSlot = {
            weekday: wd,
            startSection: start,
            sectionCount: count,
            timeText: strOf(so, 'timeText')
          };
          slots.push(slot);
        }
      }
      if (slots.length === 0) {
        continue;
      }
      const m: ManualCourse = {
        id: id,
        name: name,
        room: strOf(o, 'room'),
        teacher: strOf(o, 'teacher'),
        weeks: strOf(o, 'weeks').length > 0 ? strOf(o, 'weeks') : weeksText(weeks),
        weekList: weeks,
        slots: slots,
        temp: typeof o['temp'] === 'boolean' ? (o['temp'] as boolean) : true
      };
      manualOut.push(m);
    }
  }
  const skippedOut: string[] = [];
  const kRaw: Object | undefined = root['skipped'];
  if (Array.isArray(kRaw)) {
    const ka: Object[] = kRaw as Object[];
    for (let i: number = 0; i < ka.length; i++) {
      if (typeof ka[i] === 'string') {
        const k: string = ka[i] as string;
        if (k.length > 0 && skippedOut.indexOf(k) < 0) {
          skippedOut.push(k);
        }
      }
    }
  }
  return { manual: manualOut, skipped: skippedOut };
}

export class ScheduleExtraStore {
  private static readonly NAME: string = '/cache/schedule_extra.json';
  // 进程内最近一次成功读写的手动课快照：仅当磁盘文件缺失/损坏（非用户主动删空）时兜底
  private static lastGood: ScheduleExtraData | null = null;

  static load(filesDir: string): ScheduleExtraData {
    const dir: string = filesDir + '/cache';
    const p: string = filesDir + ScheduleExtraStore.NAME;
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
      if (!fs.accessSync(p)) {
        if (ScheduleExtraStore.lastGood !== null) {
          return ScheduleExtraStore.lastGood;
        }
        return emptyExtra();
      }
      const raw: string = fs.readTextSync(p);
      // 校验 JSON 合法，半截文件或损坏不能当成「用户已删空」
      const probe = JSON.parse(raw) as Object;
      if (probe === null || typeof probe !== 'object') {
        throw new Error('bad extra json');
      }
      const parsed: ScheduleExtraData = parseExtra(raw);
      ScheduleExtraStore.lastGood = parsed;
      return parsed;
    } catch (e) {
      if (ScheduleExtraStore.lastGood !== null) {
        return ScheduleExtraStore.lastGood;
      }
      return emptyExtra();
    }
  }

  static save(filesDir: string, data: ScheduleExtraData): boolean {
    const dir: string = filesDir + '/cache';
    const p: string = filesDir + ScheduleExtraStore.NAME;
    const tmp: string = p + '.tmp';
    try {
      if (!fs.accessSync(dir)) {
        fs.mkdirSync(dir);
      }
      // 原子写：先写临时文件再替换正式文件，避免写入中断留下半截 JSON
      const f: fs.File = fs.openSync(tmp, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
      fs.writeSync(f.fd, JSON.stringify(data));
      fs.closeSync(f);
      try {
        if (fs.accessSync(p)) {
          fs.unlinkSync(p);
        }
        fs.renameSync(tmp, p);
      } catch (re) {
        // rename 失败时退回直接写正式文件
        const rf: fs.File = fs.openSync(p, fs.OpenMode.READ_WRITE | fs.OpenMode.CREATE | fs.OpenMode.TRUNC);
        fs.writeSync(rf.fd, JSON.stringify(data));
        fs.closeSync(rf);
        if (fs.accessSync(tmp)) {
          fs.unlinkSync(tmp);
        }
      }
      ScheduleExtraStore.lastGood = data;
      return true;
    } catch (e) {
      console.error('ScheduleExtraStore.save failed: ' + JSON.stringify(e));
      return false;
    }
  }
}