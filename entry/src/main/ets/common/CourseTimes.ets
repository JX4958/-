// 川师作息时间轴：
//   1  08:10-08:55    2  09:00-09:45    3  10:10-10:55   4  11:00-11:45   5  11:50-12:35
//   6  12:40-13:25    7  13:25-14:10    8  14:10-14:55   9  15:00-15:45  10  16:10-16:55
//   11 17:00-17:45   12  17:50-18:30   13  19:10-19:55  14  20:00-20:45  15  20:50-21:35
// 第 7 节实际是 6 节下课后到 8 节上课前的空档。
// 课表接口给的 timeText（如「19:10-20:45」）优先于这张表。

export class CourseTimes {
  static readonly START: string[] = [
    '08:10', '09:00', '10:10', '11:00', '11:50', '12:40', '13:25', '14:10',
    '15:00', '16:10', '17:00', '17:50', '19:10', '20:00', '20:50'
  ];
  static readonly END: string[] = [
    '08:55', '09:45', '10:55', '11:45', '12:35', '13:25', '14:10', '14:55',
    '15:45', '16:55', '17:45', '18:30', '19:55', '20:45', '21:35'
  ];

  static count(): number {
    return CourseTimes.START.length;
  }

  static startOf(section: number): string {
    if (section < 1 || section > CourseTimes.START.length) {
      return '';
    }
    return CourseTimes.START[section - 1];
  }

  static endOf(section: number): string {
    if (section < 1 || section > CourseTimes.END.length) {
      return '';
    }
    return CourseTimes.END[section - 1];
  }

  // 8:10 → 08:10；不是 HH:mm 就原样返回
  static pad(t: string): string {
    const s: string = t.trim();
    if (s.length === 4 && s.indexOf(':') === 1) {
      return '0' + s;
    }
    return s;
  }

  // 教务给的时间串「19:10-20:45」→ ['19:10', '20:45']；解析不出来返回空数组
  static splitRange(text: string): string[] {
    const out: string[] = [];
    const s: string = text.replace(' ', '');
    const parts: string[] = s.split('-');
    if (parts.length !== 2) {
      return out;
    }
    const a: string = CourseTimes.pad(parts[0]);
    const b: string = CourseTimes.pad(parts[1]);
    if (!CourseTimes.isTime(a) || !CourseTimes.isTime(b)) {
      return out;
    }
    out.push(a);
    out.push(b);
    return out;
  }

  static isTime(t: string): boolean {
    return /^\d{1,2}:\d{2}$/.test(t);
  }

  // 一节课（用 startSection / sectionCount + timeText）
  static startOfBlock(startSection: number, sectionCount: number, timeText: string): string {
    const r: string[] = CourseTimes.splitRange(timeText);
    if (r.length === 2) {
      return r[0];
    }
    return CourseTimes.startOf(startSection);
  }

  static endOfBlock(startSection: number, sectionCount: number, timeText: string): string {
    const r: string[] = CourseTimes.splitRange(timeText);
    if (r.length === 2) {
      return r[1];
    }
    const last: number = startSection + Math.max(1, sectionCount) - 1;
    return CourseTimes.endOf(last);
  }

  // 「19:10-20:45」/「19:10 / 20:45」，timeText 坏掉时才按节次推算
  static rangeOf(startSection: number, sectionCount: number, timeText: string, sep: string): string {
    const a: string = CourseTimes.startOfBlock(startSection, sectionCount, timeText);
    const b: string = CourseTimes.endOfBlock(startSection, sectionCount, timeText);
    if (a.length === 0) {
      return '';
    }
    if (b.length === 0) {
      return a;
    }
    return a + sep + b;
  }
}
