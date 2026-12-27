import { HtmlDoc, HtmlNode } from '../parse/HtmlDom';
import { DomSelect } from '../parse/DomSelect';

export interface ScoreItem {
  term: string;
  courseName: string;
  courseId: string;
  credit: string;
  score: string;
  gradePoint: string;
  retake: boolean;
  category: string;
}

export interface ScoreResult {
  items: ScoreItem[];
  gpa: string;
}

//
// 行内固定 15 列：[0]复选框 [1]学期 [2]来源 [3]开课学院 [4]课程类别 [5]课程代码
// [6]课程名称 [7]上课教师 [8]学分 [9]计分制 [10]卷面比例 [11]缓考 [12]成绩 [13]绩点
export class ScoreParser {
  static parse(html: string, enrollYear: number): ScoreResult {
    const doc: HtmlDoc = HtmlDoc.parse(html);
    const items: ScoreItem[] = [];

    // 学期码 → 名称（ddlItem 下拉选项；-1=全部学期 不进映射）
    const termMap: Map<string, string> = new Map<string, string>();
    const selects: HtmlNode[] = DomSelect.select(doc, 'select');
    for (let s: number = 0; s < selects.length; s++) {
      if (selects[s].id().indexOf('ddlItem') < 0) {
        continue;
      }
      const opts: HtmlNode[] = selects[s].directChildren('option');
      for (let o: number = 0; o < opts.length; o++) {
        const v: string = opts[o].attr('value').trim();
        if (v.length > 0 && v !== '-1') {
          termMap.set(v, opts[o].textContent().trim());
        }
      }
    }

    const tables: HtmlNode[] = DomSelect.select(doc, 'table');
    let best: HtmlNode | null = null;
    const probe: HtmlNode[] = [];
    for (let t: number = 0; t < tables.length; t++) {
      probe.length = 0;
      HtmlDoc.descendants(tables[t], probe);
      let hit: boolean = false;
      for (let i: number = 0; i < probe.length; i++) {
        const nd: HtmlNode = probe[i];
        if ((nd.tag === 'td' || nd.tag === 'th') && nd.textContent().trim() === '课程名称') {
          hit = true;
          break;
        }
      }
      if (hit) {
        best = tables[t];
        break;
      }
    }
    if (best === null) {
      return { items: items, gpa: '' };
    }

    const rows: HtmlNode[] = best.directRows();
    for (let r: number = 0; r < rows.length; r++) {
      const cells: HtmlNode[] = rows[r].directCells();
      if (cells.length < 14) {
        continue;
      }
      const texts: string[] = [];
      for (let c: number = 0; c < cells.length; c++) {
        texts.push(cells[c].textContent().replace(/\u00a0/g, ' ').trim());
      }
      const name: string = texts[6];
      if (name.length === 0 || name === '课程名称') {
        continue;
      }
      const termCode: string = texts[1];
      let termLabel: string = termCode;
      const mapped: string | undefined = termMap.get(termCode);
      if (mapped !== undefined) {
        termLabel = mapped;
      }
      const item: ScoreItem = {
        term: termLabel,
        courseName: name,
        courseId: texts[5],
        credit: texts[8],
        score: texts[12],
        gradePoint: texts[13],
        retake: texts[2] === '重新学习' || texts[2] === '重修',
        category: texts[4]
      };
      items.push(item);
    }
    return { items: items, gpa: ScoreParser.computeGpa(items) };
  }

  // 重修课与原考并存于不同学期，同课程代码取绩点最高一条参与加权；
  // 绩点缺失（等级制）的记录不计入分子分母。代码缺失退化为按课程名去重。
  static computeGpa(items: ScoreItem[]): string {
    const best: Map<string, ScoreItem> = new Map<string, ScoreItem>();
    for (let i: number = 0; i < items.length; i++) {
      const it: ScoreItem = items[i];
      if (it.gradePoint.length === 0) {
        continue;
      }
      const gp: number = Number(it.gradePoint);
      const c: number = Number(it.credit);
      if (isNaN(gp) || isNaN(c) || c <= 0) {
        continue;
      }
      const key: string = it.courseId.length > 0 ? it.courseId : 'name:' + it.courseName;
      const prev: ScoreItem | undefined = best.get(key);
      if (prev === undefined || gp > Number(prev.gradePoint)) {
        best.set(key, it);
      }
    }
    let weighted: number = 0;
    let credits: number = 0;
    best.forEach((v: ScoreItem): void => {
      credits += Number(v.credit);
      weighted += Number(v.credit) * Number(v.gradePoint);
    });
    return credits > 0 ? (weighted / credits).toFixed(2) : '';
  }

  static filterByTerm(items: ScoreItem[], term: string): ScoreItem[] {
    if (term.length === 0) {
      return items;
    }
    const out: ScoreItem[] = [];
    for (let i: number = 0; i < items.length; i++) {
      if (items[i].term === term) {
        out.push(items[i]);
      }
    }
    return out;
  }

  static termList(items: ScoreItem[]): string[] {
    const out: string[] = [];
    for (let i: number = 0; i < items.length; i++) {
      if (items[i].term.length > 0 && out.indexOf(items[i].term) < 0) {
        out.push(items[i].term);
      }
    }
    return out;
  }
}
