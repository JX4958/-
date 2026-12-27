import { util } from '@kit.ArkTS';

// 校历：数据来自学校 2026—2027 学年校历（随包内置，rawfile/academic_calendar.json）。
// 不联网、不猜测——没更新的学年会明确显示「数据截止日期」。

export interface CalPhase {
  fromWeek: number;
  toWeek: number;
  label: string;
}

export interface CalSemester {
  id: string;
  name: string;
  fullName: string;
  startDate: string;
  weekCount: number;
  phases: CalPhase[];
  notes: string[];
}

export interface CalYear {
  label: string;
  semesters: CalSemester[];
}

export interface AcademicCalendar {
  source: string;
  updatedAt: string;
  notes: string[];
  years: CalYear[];
}

interface RawPhase {
  fromWeek?: number;
  toWeek?: number;
  label?: string;
}

interface RawSemester {
  id?: string;
  name?: string;
  fullName?: string;
  startDate?: string;
  weekCount?: number;
  phases?: RawPhase[];
  notes?: string[];
}

interface RawYear {
  label?: string;
  semesters?: RawSemester[];
}

interface RawCalendar {
  source?: string;
  updatedAt?: string;
  notes?: string[];
  years?: RawYear[];
}

export class CalendarParser {
  static parse(text: string): AcademicCalendar | null {
    try {
      const raw: RawCalendar = JSON.parse(text) as RawCalendar;
      const years: CalYear[] = [];
      const ry: RawYear[] = raw.years ?? [];
      for (let i: number = 0; i < ry.length; i++) {
        const sems: CalSemester[] = [];
        const rs: RawSemester[] = ry[i].semesters ?? [];
        for (let j: number = 0; j < rs.length; j++) {
          const phases: CalPhase[] = [];
          const rp: RawPhase[] = rs[j].phases ?? [];
          for (let k: number = 0; k < rp.length; k++) {
            phases.push({
              fromWeek: rp[k].fromWeek ?? 0,
              toWeek: rp[k].toWeek ?? 0,
              label: rp[k].label ?? ''
            });
          }
          sems.push({
            id: rs[j].id ?? '',
            name: rs[j].name ?? '',
            fullName: rs[j].fullName ?? '',
            startDate: rs[j].startDate ?? '',
            weekCount: rs[j].weekCount ?? 0,
            phases: phases,
            notes: rs[j].notes ?? []
          });
        }
        years.push({ label: ry[i].label ?? '', semesters: sems });
      }
      return {
        source: raw.source ?? '',
        updatedAt: raw.updatedAt ?? '',
        notes: raw.notes ?? [],
        years: years
      };
    } catch (e) {
      return null;
    }
  }

  // 从 rawfile 读并解析。读不到返回 null，页面据此显示「校历数据缺失」。
  static loadFromRawfile(ctx: Context): AcademicCalendar | null {
    try {
      const data: Uint8Array = ctx.resourceManager.getRawFileContentSync('academic_calendar.json');
      const decoder: util.TextDecoder = new util.TextDecoder('utf-8');
      return CalendarParser.parse(decoder.decodeToString(data));
    } catch (e) {
      return null;
    }
  }

  // 今天是该学期第几周；不在学期区间内返回 0。
  static weekOf(sem: CalSemester, now: Date): number {
    if (sem.startDate.length < 10) {
      return 0;
    }
    const y: number = Number(sem.startDate.substring(0, 4));
    const m: number = Number(sem.startDate.substring(5, 7));
    const d: number = Number(sem.startDate.substring(8, 10));
    const start: number = new Date(y, m - 1, d).getTime();
    const diff: number = now.getTime() - start;
    if (diff < 0) {
      return 0;
    }
    const w: number = Math.floor(diff / (7 * 86400000)) + 1;
    return w > sem.weekCount ? 0 : w;
  }

  // 补齐到「年-月-日」的展示串
  static prettyDate(s: string): string {
    if (s.length < 10) {
      return s;
    }
    return s.substring(0, 4) + '年' + Number(s.substring(5, 7)) + '月' + Number(s.substring(8, 10)) + '日';
  }
}
