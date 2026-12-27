// 缓存角标、学期裁剪、倒计时共用的时间工具。
export class DateUtil {
  static now(): number {
    return Date.now();
  }

  static pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  static formatStamp(ts: number): string {
    const d: Date = new Date(ts);
    return DateUtil.pad2(d.getMonth() + 1) + '-' + DateUtil.pad2(d.getDate()) +
      ' ' + DateUtil.pad2(d.getHours()) + ':' + DateUtil.pad2(d.getMinutes());
  }

  static formatClock(ts: number): string {
    const d: Date = new Date(ts);
    return DateUtil.formatStamp(ts) + ':' + DateUtil.pad2(d.getSeconds());
  }

  static cacheLabel(ts: number): string {
    return '缓存 ' + DateUtil.formatStamp(ts);
  }

  // 课表刷新要让人一眼看出“确实更新了”：同一分钟内连续刷新也能看到秒数变化。
  static cacheLabelSec(ts: number): string {
    return '缓存 ' + DateUtil.formatClock(ts);
  }

  static isSameDay(a: number, b: number): boolean {
    const da: Date = new Date(a);
    const db: Date = new Date(b);
    return da.getFullYear() === db.getFullYear() &&
      da.getMonth() === db.getMonth() && da.getDate() === db.getDate();
  }

  static daysBetween(fromTs: number, toTs: number): number {
    return Math.floor((toTs - fromTs) / 86400000);
  }

  // 学期口径与成绩/考试一致：按入学年份裁剪，返回 yyyy-yyyyz-x 形式的候选学期。
  static termCandidates(enrollYear: number, current: Date): string[] {
    const out: string[] = [];
    const curYear: number = current.getFullYear();
    const curMonth: number = current.getMonth() + 1;
    const endYear: number = curMonth >= 9 ? curYear + 1 : curYear;
    for (let y: number = enrollYear; y <= endYear; y++) {
      out.push(y.toString() + '-' + (y + 1).toString() + '-1');
      out.push(y.toString() + '-' + (y + 1).toString() + '-2');
    }
    return out;
  }

  static parseIsoDate(text: string): number {
    const t: number = Date.parse(text.replace(/-/g, '/'));
    return isNaN(t) ? 0 : t;
  }

  static countdownText(targetTs: number, nowTs: number): string {
    const diff: number = targetTs - nowTs;
    if (diff <= 0) {
      return '已结束';
    }
    const days: number = Math.floor(diff / 86400000);
    if (days > 0) {
      return '还有 ' + days.toString() + ' 天';
    }
    const hours: number = Math.floor(diff / 3600000);
    return hours > 0 ? '还有 ' + hours.toString() + ' 小时' : '即将开始';
  }
}
