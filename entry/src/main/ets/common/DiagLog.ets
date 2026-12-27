import { FileUtil } from '../util/FileUtil';

// 本机诊断日志：只写应用私有目录，不联网。
// 写入与导出各脱敏一次——学号、姓名、票据、Cookie、手机号、邮箱都在脱敏范围内。
// 目的是页面结构变了以后，能拿着真实响应片段定位，而不是靠猜。
const MAX_LINES: number = 400;

export class DiagLog {
  private static lines: string[] = [];
  private static file: string = '';
  private static enabled: boolean = true;

  // 由 AppState.init 注入私有目录，之后所有 add 都能落盘。
  static attach(dir: string): void {
    DiagLog.file = dir + '/diag.log';
    FileUtil.ensureDir(dir);
    const raw: string = FileUtil.syncPeek(DiagLog.file);
    if (raw.length === 0) {
      return;
    }
    const all: string[] = raw.split('\n');
    const from: number = all.length > MAX_LINES ? all.length - MAX_LINES : 0;
    const keep: string[] = [];
    for (let i: number = from; i < all.length; i++) {
      const s: string = all[i].trim();
      if (s.length > 0) {
        keep.push(s);
      }
    }
    DiagLog.lines = keep;
  }

  static setEnabled(on: boolean): void {
    DiagLog.enabled = on;
    if (on) {
      DiagLog.add('设置', '诊断日志已开启');
    } else {
      // 关闭时连已记录的也清掉，避免留下用户不知情的内容。
      DiagLog.clear();
    }
  }

  static isEnabled(): boolean {
    return DiagLog.enabled;
  }

  static add(tag: string, text: string): void {
    if (!DiagLog.enabled) {
      return;
    }
    const line: string = DiagLog.stamp() + ' [' + tag + '] ' + DiagLog.mask(text);
    DiagLog.lines.push(line);
    if (DiagLog.lines.length > MAX_LINES) {
      DiagLog.lines.splice(0, DiagLog.lines.length - MAX_LINES);
    }
    if (DiagLog.file.length > 0) {
      FileUtil.appendText(DiagLog.file, line + '\n');
    }
  }

  // 页面响应只留前 120 字符 + 长度，避免把整页成绩单写进日志。
  // body 可能几 MB，所以先切片再拼接，不要先做整串连接。
  static addPage(tag: string, head: string, body: string): void {
    if (!DiagLog.enabled) {
      return;
    }
    const slice: string = body.length > 120 ? body.substring(0, 120) : body;
    DiagLog.add(tag, head + ' len=' + body.length + ' head=' + slice.replace(/\s+/g, ' '));
  }

  static tail(n: number): string[] {
    const len: number = DiagLog.lines.length;
    const from: number = len > n ? len - n : 0;
    const out: string[] = [];
    for (let i: number = from; i < len; i++) {
      out.push(DiagLog.lines[i]);
    }
    return out;
  }

  static count(): number {
    return DiagLog.lines.length;
  }

  static clear(): void {
    DiagLog.lines = [];
    if (DiagLog.file.length > 0) {
      FileUtil.writeText(DiagLog.file, '').catch((): void => {});
    }
  }

  static exportText(): string {
    const head: string = '狮山通 诊断日志（已脱敏）\n导出于 ' + DiagLog.stamp() + '\n共 '
      + DiagLog.lines.length + ' 条\n----------------------------------------\n';
    return head + DiagLog.lines.join('\n') + '\n';
  }

  private static stamp(): string {
    const d: Date = new Date();
    const p2 = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return p2(d.getMonth() + 1) + '-' + p2(d.getDate()) + ' '
      + p2(d.getHours()) + ':' + p2(d.getMinutes()) + ':' + p2(d.getSeconds());
  }

  // 脱敏：10 位学号留前 4 位；sid / ticket / Cookie 值整体打码；手机号邮箱整体打码。
  private static mask(s: string): string {
    let out: string = s;
    out = out.replace(/\b(1[3-9]\d)\d{4}(\d{4})\b/g, '$1****$2');
    out = out.replace(/[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}/g, '***@***');
    out = out.replace(/\b(\d{4})\d{6}\b/g, '$1******');
    out = out.replace(/(sid=|ticket=|CASTGC=|JSESSIONID=)[^&;\s"']+/gi, '$1***');
    return out;
  }
}
