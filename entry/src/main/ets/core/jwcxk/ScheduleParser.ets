import { HtmlDoc, HtmlNode } from '../parse/HtmlDom';
import { DomSelect } from '../parse/DomSelect';
import { DateUtil } from '../../common/DateUtil';

export interface CourseBlock {
  weekday: number;
  startSection: number;
  sectionCount: number;
  courseName: string;
  teacher: string;
  room: string;
  weeks: string;
  timeText: string;
  // 精确周次集合（接口的 weekIndexes 原样保留）。没有这个字段的是旧缓存，
  // 只能靠 weeks 文本兜底 —— 那正是「非本周课显示成彩色」的根因。
  weekList?: number[];
  // 以下字段只给手动添加的课程 / 临时任务使用，教务课表缓存里没有。
  uid?: string;         // 同一次课的唯一标识（周内固定，用于按周记录「不上」）
  manual?: boolean;     // true = 用户手动添加的课程 / 任务
  temp?: boolean;       // true = 临时课（只在所选周显示），false = 长期课
  manualId?: string;    // 手动课程在 ScheduleExtraData.manual 里的 id
}

export interface ScheduleResult {
  blocks: CourseBlock[];
  term: string;
  semesterLabel: string;
  weekIndex: number;
  termStart: string;
}

// 学期开始日期 + 今天 → 第几周（1 起算）。拿不到开始日期返回 0。
// 用本地零点算整周差，和校历（CalendarParser.weekOf）同一套算法。
export function weekFromTermStart(start: string, now: Date = new Date()): number {
  if (start.length < 10) {
    return 0;
  }
  const y: number = Number(start.substring(0, 4));
  const m: number = Number(start.substring(5, 7));
  const d: number = Number(start.substring(8, 10));
  if (Number.isNaN(y) || Number.isNaN(m) || Number.isNaN(d) || y < 2000) {
    return 0;
  }
  const begin: number = new Date(y, m - 1, d).getTime();
  const diff: number = now.getTime() - begin;
  if (diff < 0) {
    return 0;
  }
  return Math.floor(diff / (7 * 86400000)) + 1;
}

// 「现在第几周」的唯一口径：优先按学期开始日期推算（WebView 抓取那条路拿不到
// 服务端周次，weekIndex 会被写成兜底的 1，于是整学期都显示「第 1 周」）；
// 没有开始日期时才退回服务端周次，再退回 1。
export function currentWeekOf(s: ScheduleResult | null, now: Date = new Date()): number {
  if (s === null) {
    return 1;
  }
  const byDate: number = weekFromTermStart(s.termStart, now);
  if (byDate > 0) {
    return byDate;
  }
  if (s.weekIndex > 0) {
    return s.weekIndex;
  }
  return 1;
}

// 课表解析：周视图所需的最小结构（星期 / 节次 / 课程 / 教师 / 教室 / 周次）。
export class ScheduleParser {
  static parse(html: string): ScheduleResult {
    const doc: HtmlDoc = HtmlDoc.parse(html);
    const out: CourseBlock[] = [];
    const tables: HtmlNode[] = DomSelect.select(doc, 'table');
    let best: HtmlNode | null = null;
    let bestRows: number = 0;
    for (let i: number = 0; i < tables.length; i++) {
      const n: number = tables[i].directRows().length;
      if (n > bestRows) {
        bestRows = n;
        best = tables[i];
      }
    }
    if (best !== null) {
      const rows: HtmlNode[] = best.directRows();
      for (let r: number = 1; r < rows.length; r++) {
        const cells: HtmlNode[] = rows[r].directCells();
        if (cells.length < 2) {
          continue;
        }
        const section: number = ScheduleParser.toInt(cells[0].textContent());
        for (let c: number = 1; c < cells.length && c <= 7; c++) {
          const text: string = cells[c].textContent();
          if (text.length < 2) {
            continue;
          }
          const parts: string[] = text.split(/\s{2,}|<br>/);
          const b: CourseBlock = {
            weekday: c,
            startSection: section > 0 ? section : r,
            sectionCount: ScheduleParser.spanOf(cells[c]),
            courseName: parts.length > 0 ? parts[0] : text,
            teacher: parts.length > 1 ? parts[1] : '',
            room: parts.length > 2 ? parts[2] : '',
            weeks: ScheduleParser.findWeeks(text),
            timeText: cells[0].textContent()
          };
          out.push(b);
        }
      }
    }
    // 树维课表可能是 JSON 接口，退回从 script 文本中按 courseName 抓取。
    if (out.length === 0) {
      ScheduleParser.parseLoose(html, out);
    }
    return { blocks: out, term: ScheduleParser.findTerm(doc), semesterLabel: '', weekIndex: 0, termStart: '' };
  }

  private static spanOf(cell: HtmlNode): number {
    const s: string = cell.attr('rowspan');
    const n: number = parseInt(s, 10);
    return isNaN(n) || n < 1 ? 1 : n;
  }

  private static toInt(s: string): number {
    const m: RegExpMatchArray | null = s.match(/\d+/);
    return m === null ? 0 : Number(m[0]);
  }

  private static findWeeks(text: string): string {
    const m: RegExpMatchArray | null = text.match(/\d+\s*[-~至]\s*\d+\s*周/);
    return m === null ? '' : m[0];
  }

  private static findTerm(doc: HtmlDoc): string {
    const opts: HtmlNode[] = DomSelect.select(doc, 'option[selected], select[id*=Xnd] option');
    for (let i: number = 0; i < opts.length; i++) {
      const t: string = opts[i].textContent();
      if (/\d{4}/.test(t)) {
        return t;
      }
    }
    return '';
  }

  private static parseLoose(html: string, out: CourseBlock[]): void {
    const re: RegExp = /"courseName"\s*:\s*"([^"]+)"/g;
    let m: RegExpExecArray | null = re.exec(html);
    let idx: number = 0;
    while (m !== null && idx < 200) {
      out.push({
        weekday: (idx % 7) + 1,
        startSection: Math.floor(idx / 7) + 1,
        sectionCount: 2,
        courseName: m[1],
        teacher: '', room: '', weeks: '', timeText: ''
      });
      idx++;
      m = re.exec(html);
    }
  }

  static todayBlocks(blocks: CourseBlock[]): CourseBlock[] {
    const wd: number = new Date().getDay() === 0 ? 7 : new Date().getDay();
    const out: CourseBlock[] = [];
    for (let i: number = 0; i < blocks.length; i++) {
      if (blocks[i].weekday === wd) {
        out.push(blocks[i]);
      }
    }
    out.sort((a: CourseBlock, b: CourseBlock): number => a.startSection - b.startSection);
    return out;
  }

  static cacheLabel(ts: number): string {
    return DateUtil.cacheLabel(ts);
  }
}
