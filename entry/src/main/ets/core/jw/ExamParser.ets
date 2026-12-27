import { HtmlDoc, HtmlNode } from '../parse/HtmlDom';
import { DomSelect } from '../parse/DomSelect';
import { DateUtil } from '../../common/DateUtil';

export interface ExamItem {
  courseName: string;
  examTimeText: string;
  examTs: number;
  room: string;
  seat: string;
  term: string;
}

export class ExamParser {
  static parse(html: string, allowedTerms: string[]): ExamItem[] {
    const doc: HtmlDoc = HtmlDoc.parse(html);
    const out: ExamItem[] = [];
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
    if (best === null) {
      return out;
    }
    const rows: HtmlNode[] = best.directRows();
    for (let r: number = 1; r < rows.length; r++) {
      const cells: HtmlNode[] = rows[r].directCells();
      if (cells.length < 3) {
        continue;
      }
      const texts: string[] = [];
      for (let c: number = 0; c < cells.length; c++) {
        texts.push(cells[c].textContent());
      }
      const timeText: string = ExamParser.findTime(texts);
      const item: ExamItem = {
        courseName: texts.length > 1 ? texts[1] : texts[0],
        examTimeText: timeText,
        examTs: DateUtil.parseIsoDate(timeText),
        room: ExamParser.findRoom(texts),
        seat: ExamParser.findSeat(texts),
        term: ExamParser.findTerm(texts, allowedTerms)
      };
      if (item.courseName.length > 0) {
        out.push(item);
      }
    }
    return out;
  }

  private static findTime(texts: string[]): string {
    for (let i: number = 0; i < texts.length; i++) {
      if (/\d{4}[-/]\d{1,2}[-/]\d{1,2}/.test(texts[i]) ||
          /\d{1,2}月\d{1,2}日/.test(texts[i])) {
        return texts[i];
      }
    }
    return '';
  }

  private static findRoom(texts: string[]): string {
    for (let i: number = 0; i < texts.length; i++) {
      if (/教室|楼|考场|[A-Z]\d{2,}/.test(texts[i])) {
        return texts[i];
      }
    }
    return '';
  }

  private static findSeat(texts: string[]): string {
    for (let i: number = 0; i < texts.length; i++) {
      if (/^\d{1,3}$/.test(texts[i]) || /座位/.test(texts[i])) {
        return texts[i];
      }
    }
    return '';
  }

  private static findTerm(texts: string[], allowed: string[]): string {
    for (let i: number = 0; i < texts.length; i++) {
      for (let j: number = 0; j < allowed.length; j++) {
        if (texts[i].indexOf(allowed[j].substring(0, 9)) >= 0) {
          return allowed[j];
        }
      }
    }
    return allowed.length > 0 ? allowed[allowed.length - 1] : '';
  }

  static countdown(item: ExamItem, now: number): string {
    return item.examTs === 0 ? '时间待公布' : DateUtil.countdownText(item.examTs, now);
  }
}
