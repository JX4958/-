import { HtmlDoc, HtmlNode } from '../parse/HtmlDom';
import { DomSelect } from '../parse/DomSelect';

// ── 子树立柱式辅助：DomSelect 只支持整文档 select，这里补节点子树查询 ──
export function descendantsWithTag(node: HtmlNode, tag: string): HtmlNode[] {
  const all: HtmlNode[] = [];
  HtmlDoc.descendants(node, all);
  const out: HtmlNode[] = [];
  for (let i: number = 0; i < all.length; i++) {
    if (all[i].tag === tag) {
      out.push(all[i]);
    }
  }
  return out;
}

export function firstDescendantTag(node: HtmlNode, tag: string): HtmlNode | null {
  const all: HtmlNode[] = [];
  HtmlDoc.descendants(node, all);
  for (let i: number = 0; i < all.length; i++) {
    if (all[i].tag === tag) {
      return all[i];
    }
  }
  return null;
}

function clean(s: string): string {
  return s.replace(/\u00A0/g, ' ').replace(/\s+/g, ' ').trim();
}

function toNum(s: string): number {
  const t: string = s.trim();
  if (t.length === 0) {
    return NaN;
  }
  return Number(t);
}

function cellText(cells: HtmlNode[], i: number): string {
  return i >= 0 && i < cells.length ? clean(cells[i].textContent()) : '';
}

// ═══════════════════════ 学习进度 ProgressParser ═══════════════════════
export interface LearnCourse {
  code: string;
  name: string;
  category: string;
  credit: number;
  hasCredit: boolean;
  score: string;
  term: string;
}

export interface CreditCategory {
  name: string;
  earned: number;
  required: number;
  hasRequired: boolean;
  note: string;
  courses: LearnCourse[];
  pageCount: number;
  hasPageCount: boolean;
}

export interface LearnProgress {
  categories: CreditCategory[];
  totalEarned: number;
  totalRequired: number;
  totalRatio: number;
}

const TERM_LABELS: string[] = [
  '第一学年一', '第一学年二',
  '第二学年一', '第二学年二',
  '第三学年一', '第三学年二',
  '小学期',
  '第四学年一', '第四学年二'
];

const REQUIRE_RE: RegExp = /最低学分要求\s*[：:]\s*([0-9]+(?:\.[0-9]+)?)/;
const FOOTER_COUNT_RE: RegExp = /^(\d+)\s*门$/;
const COURSE_ATTR_RE: RegExp = /属性\s*[：:]\s*([^（()）]+)/;

export class ProgressParser {
  static parse(html: string): LearnProgress {
    const doc: HtmlDoc = HtmlDoc.parse(html);
    const tables: HtmlNode[] = DomSelect.select(doc, 'table');
    const cats: CreditCategory[] = [];
    const seen: Map<string, boolean> = new Map<string, boolean>();
    for (let t: number = 0; t < tables.length; t++) {
      const list: CreditCategory[] = ProgressParser.parseModuleTable(tables[t]);
      for (let i: number = 0; i < list.length; i++) {
        if (!seen.has(list[i].name)) {
          seen.set(list[i].name, true);
          cats.push(list[i]);
        }
      }
    }
    let earned: number = 0;
    let required: number = 0;
    for (let i: number = 0; i < cats.length; i++) {
      earned += cats[i].earned;
      if (cats[i].hasRequired) {
        required += cats[i].required;
      }
    }
    const ratio: number = required > 0 ? Math.min(1, earned / required) : 0;
    return { categories: cats, totalEarned: earned, totalRequired: required, totalRatio: ratio };
  }

  private static parseModuleTable(table: HtmlNode): CreditCategory[] {
    const out: CreditCategory[] = [];
    const rows: HtmlNode[] = table.directRows();
    if (rows.length < 2) {
      return out;
    }
    let i: number = 0;
    while (i < rows.length - 1) {
      const tds: HtmlNode[] = rows[i].directCells();
      let inner: HtmlNode | null = null;
      if (tds.length === 2) {
        inner = firstDescendantTag(tds[1], 'table');
      }
      if (inner === null) {
        i++;
        continue;
      }
      const name: string = clean(tds[0].textContent());
      const nextCells: HtmlNode[] = rows[i + 1].directCells();
      const reqText: string = cellText(nextCells, 0);
      const m: RegExpExecArray | null = REQUIRE_RE.exec(reqText);
      if (name.length === 0 || !reqText.startsWith('最低学分要求') || m === null) {
        i++;
        continue;
      }
      const req: number = toNum(m[1]);
      // 正方把「最低学分要求」留成 999 之类的占位值时，真正的应修学分在课程表末行的小计里。
      const sub: number = ProgressParser.subtotalCredit(inner);
      let need: number = req;
      if (!isNaN(sub) && (isNaN(req) || req >= 500)) {
        need = sub;
      }
      const note: string = reqText.substring(m.index + m[0].length).trim();
      const courses: LearnCourse[] = ProgressParser.parseCourses(inner);
      const p: number = ProgressParser.pageCount(inner);
      out.push({
        name: name,
        earned: ProgressParser.earnedCredits(inner),
        required: isNaN(need) ? 0 : need,
        hasRequired: !isNaN(need),
        note: note,
        courses: courses,
        pageCount: isNaN(p) ? 0 : p,
        hasPageCount: !isNaN(p)
      });
      i += 2;
    }
    return out;
  }

  private static parseCourses(table: HtmlNode): LearnCourse[] {
    const out: LearnCourse[] = [];
    const rows: HtmlNode[] = table.directRows();
    for (let r: number = 0; r < rows.length; r++) {
      const cells: HtmlNode[] = rows[r].directCells();
      if (cells.length < 10) {
        continue;
      }
      if (isNaN(parseInt(cellText(cells, 0), 10))) {
        continue;
      }
      const name: string = cellText(cells, 2);
      if (name.length === 0) {
        continue;
      }
      // 末行是「小计 33.50 / 432 学时」这类汇总行：第 1 格是小数，没有课程名，不能当成课程。
      const code: string = cellText(cells, 1);
      if (code.indexOf('.') >= 0 || code.length === 0) {
        continue;
      }
      let score: string = '';
      let term: string = '';
      const termEnd: number = Math.min(cells.length - 3, 7 + TERM_LABELS.length - 1);
      for (let k: number = 7; k <= termEnd; k++) {
        const v: string = cellText(cells, k);
        if (v.length > 0) {
          score = v;
          term = (k - 7) < TERM_LABELS.length ? TERM_LABELS[k - 7] : '';
          break;
        }
      }
      const creditText: string = cellText(cells, 3);
      const credit: number = toNum(creditText);
      const am: RegExpExecArray | null = COURSE_ATTR_RE.exec(name);
      out.push({
        code: cellText(cells, 1),
        name: name,
        category: am === null ? '' : am[1].trim(),
        credit: isNaN(credit) ? 0 : credit,
        hasCredit: !isNaN(credit),
        score: score,
        term: term
      });
    }
    return out;
  }

  // 课程表末行的小计学分（第 1 格是「33.50」这种小数，第 2 格空）。
  private static subtotalCredit(table: HtmlNode): number {
    const rows: HtmlNode[] = table.directRows();
    for (let r: number = rows.length - 1; r >= 0; r--) {
      const cells: HtmlNode[] = rows[r].directCells();
      if (cells.length < 2) {
        continue;
      }
      if (cellText(cells, 2).length > 0) {
        continue;
      }
      const t: string = cellText(cells, 1);
      if (t.indexOf('.') >= 0) {
        const v: number = toNum(t);
        if (!isNaN(v)) {
          return v;
        }
      }
    }
    return NaN;
  }

  private static pageCount(table: HtmlNode): number {
    const rows: HtmlNode[] = table.directRows();
    for (let r: number = rows.length - 1; r >= 0; r--) {
      const cells: HtmlNode[] = rows[r].directCells();
      const m: RegExpExecArray | null = FOOTER_COUNT_RE.exec(cellText(cells, 0));
      if (m !== null) {
        return parseInt(m[1], 10);
      }
    }
    return NaN;
  }

  private static earnedCredits(table: HtmlNode): number {
    const rows: HtmlNode[] = table.directRows();
    for (let r: number = rows.length - 1; r >= 0; r--) {
      const cells: HtmlNode[] = rows[r].directCells();
      if (cells.length === 0 || FOOTER_COUNT_RE.exec(cellText(cells, 0)) === null) {
        continue;
      }
      const v: number = toNum(cellText(cells, cells.length - 2));
      return isNaN(v) ? 0 : v;
    }
    let sum: number = 0;
    for (let r: number = 0; r < rows.length; r++) {
      const cells: HtmlNode[] = rows[r].directCells();
      if (cells.length < 17 || isNaN(parseInt(cellText(cells, 0), 10))) {
        continue;
      }
      const v: number = toNum(cellText(cells, cells.length - 2));
      if (!isNaN(v)) {
        sum += v;
      }
    }
    return sum;
  }
}

// ═══════════════════════ 平时成绩 UsualScoreParser ═══════════════════════
export interface UsualItem {
  name: string;
  full: string;
  score: string;
}

export interface UsualCourse {
  term: string;
  termLabel: string;
  source: string;
  college: string;
  category: string;
  code: string;
  name: string;
  teacher: string;
  items: UsualItem[];
}

export interface UsualPage {
  courses: UsualCourse[];
  termMap: Map<string, string>;
  selectedTerm: string;
}

const TITLE_KEYS: string[] = ['学期', '来源', '开课学院', '课程列表', '课程', '任课教师'];
const ITEM_RE: RegExp = /^(.*)[（(]([^（）()]+)[）)]\s*$/;

export class UsualScoreParser {
  static parse(html: string): UsualPage {
    const doc: HtmlDoc = HtmlDoc.parse(html);
    const termMap: Map<string, string> = new Map<string, string>();
    let selected: string = '';
    const selects: HtmlNode[] = DomSelect.select(doc, 'select');
    for (let s: number = 0; s < selects.length; s++) {
      if (selects[s].id().indexOf('wucXndXq') >= 0) {
        const opts: HtmlNode[] = descendantsWithTag(selects[s], 'option');
        for (let o: number = 0; o < opts.length; o++) {
          const v: string = opts[o].attr('value').trim();
          if (v.length > 0 && v !== '-1') {
            termMap.set(v, opts[o].textContent().trim());
          }
          if (v.length > 0 && selected.length === 0 && opts[o].hasAttr('selected')) {
            selected = v;
          }
        }
        break;
      }
    }
    const tables: HtmlNode[] = DomSelect.select(doc, 'table');
    const courses: UsualCourse[] = [];
    for (let t: number = 0; t < tables.length; t++) {
      const tb: HtmlNode = tables[t];
      if (!tb.hasClass('table4') || tb.attr('border') !== '1') {
        continue;
      }
      const firstTd: HtmlNode | null = firstDescendantTag(tb, 'td');
      const titleText: string = firstTd === null ? '' : clean(firstTd.textContent());
      if (!titleText.startsWith('学期：')) {
        continue;
      }
      courses.push(UsualScoreParser.parseCourse(tb, titleText, termMap));
    }
    return { courses: courses, termMap: termMap, selectedTerm: selected };
  }

  private static parseCourse(block: HtmlNode, titleText: string, termMap: Map<string, string>): UsualCourse {
    const fields: Map<string, string> = UsualScoreParser.parseTitle(titleText);
    const course: string = fields.get('课程') ?? '';
    const dash: number = course.indexOf('-');
    const code: string = dash > 0 ? course.substring(0, dash) : '';
    const name: string = dash > 0 ? course.substring(dash + 1) : course;

    let gv: HtmlNode | null = null;
    const innerTables: HtmlNode[] = descendantsWithTag(block, 'table');
    for (let i: number = 0; i < innerTables.length; i++) {
      if (innerTables[i].id().indexOf('gvXsug') >= 0) {
        gv = innerTables[i];
        break;
      }
    }
    const items: UsualItem[] = [];
    if (gv !== null) {
      const heads: HtmlNode[] = descendantsWithTag(gv, 'th');
      const scores: string[] = [];
      const rows: HtmlNode[] = descendantsWithTag(gv, 'tr');
      for (let r: number = 0; r < rows.length; r++) {
        const ths: HtmlNode[] = descendantsWithTag(rows[r], 'th');
        if (ths.length > 0) {
          continue;
        }
        const tds: HtmlNode[] = descendantsWithTag(rows[r], 'td');
        for (let d: number = 0; d < tds.length; d++) {
          scores.push(clean(tds[d].textContent()));
        }
      }
      for (let h: number = 0; h < heads.length; h++) {
        const ht: string = clean(heads[h].textContent());
        const m: RegExpExecArray | null = ITEM_RE.exec(ht);
        items.push({
          name: m === null ? ht : m[1].trim(),
          full: m === null ? '' : m[2].trim(),
          score: h < scores.length ? scores[h] : ''
        });
      }
    }
    const term: string = fields.get('学期') ?? '';
    const label: string | undefined = termMap.get(term);
    return {
      term: term,
      termLabel: label === undefined ? term : label,
      source: fields.get('来源') ?? '',
      college: fields.get('开课学院') ?? '',
      category: fields.get('课程列表') ?? '',
      code: code,
      name: name,
      teacher: fields.get('任课教师') ?? '',
      items: items
    };
  }

  private static parseTitle(t: string): Map<string, string> {
    const out: Map<string, string> = new Map<string, string>();
    let lastKey: string = '';
    const tokens: string[] = t.replace(/\u00A0/g, ' ').trim().split(/\s+/);
    for (let i: number = 0; i < tokens.length; i++) {
      const tok: string = tokens[i];
      if (tok.length === 0) {
        continue;
      }
      const p: number = tok.indexOf('：');
      const key: string = p > 0 ? tok.substring(0, p) : '';
      if (TITLE_KEYS.indexOf(key) >= 0) {
        out.set(key, tok.substring(p + 1).trim());
        lastKey = key;
      } else if (lastKey.length > 0) {
        out.set(lastKey, (out.get(lastKey) ?? '') + ' ' + tok);
      }
    }
    return out;
  }
}

// ═══════════════════════ 选课结果 ElectResultParser ═══════════════════════
export interface ElectRow {
  source: string;
  college: string;
  category: string;
  code: string;
  name: string;
  campus: string;
  timePlace: string;
  teacher: string;
  credit: number;
  hasStudents: boolean;
  students: number;
  status: string;
  zxjhdm: string;
  schedules: string[];
}

export interface ElectPage {
  courses: ElectRow[];
  termMap: Map<string, string>;
  sourceMap: Map<string, string>;
  selectedTerm: string;
  selectedSource: string;
  totalCount: number;
}

function norm(s: string): string {
  return s.replace(/\u00A0/g, ' ').replace(/\s+/g, '');
}

const ZXJH_RE: RegExp = /openWinZxjhDetails\(\s*['"]([^'"]+)['"]\s*\)/;
const ZG_RE: RegExp = /openWinZgDetails\(\s*['"]([^'"]+)['"]\s*\)/;

export class ElectResultParser {
  static parse(html: string): ElectPage {
    const doc: HtmlDoc = HtmlDoc.parse(html);
    const termMap: Map<string, string> = ElectResultParser.options(doc, 'wucXndXq');
    const sourceMap: Map<string, string> = ElectResultParser.options(doc, 'wucTaskSource');
    const selectedTerm: string = ElectResultParser.selected(doc, 'wucXndXq');
    const selectedSource: string = ElectResultParser.selected(doc, 'wucTaskSource');

    const tables: HtmlNode[] = DomSelect.select(doc, 'table');
    let table: HtmlNode | null = null;
    for (let t: number = 0; t < tables.length; t++) {
      const rows: HtmlNode[] = tables[t].directRows();
      let hasName: boolean = false;
      let hasTime: boolean = false;
      for (let r: number = 0; r < rows.length; r++) {
        const cells: HtmlNode[] = rows[r].directCells();
        for (let c: number = 0; c < cells.length; c++) {
          const tx: string = norm(cells[c].textContent());
          if (tx === '课程名称') {
            hasName = true;
          }
          if (tx === '上课时间地点') {
            hasTime = true;
          }
        }
      }
      if (hasName && hasTime) {
        table = tables[t];
        break;
      }
    }
    const courses: ElectRow[] = [];
    if (table !== null) {
      const cols: Map<string, number> = new Map<string, number>();
      let headerSeen: boolean = false;
      const rows: HtmlNode[] = table.directRows();
      for (let r: number = 0; r < rows.length; r++) {
        const cells: HtmlNode[] = rows[r].directCells();
        if (!headerSeen) {
          let isHeader: boolean = false;
          for (let c: number = 0; c < cells.length; c++) {
            if (norm(cells[c].textContent()) === '课程名称') {
              isHeader = true;
              break;
            }
          }
          if (isHeader) {
            headerSeen = true;
            for (let c: number = 0; c < cells.length; c++) {
              const key: string = norm(cells[c].textContent());
              if (!cols.has(key)) {
                cols.set(key, c);
              }
            }
          }
          continue;
        }
        const name: string = ElectResultParser.cell(cells, cols, '课程名称');
        if (name.length === 0) {
          continue;
        }
        const credit: number = toNum(ElectResultParser.cell(cells, cols, '总学分'));
        const stuText: string = ElectResultParser.cell(cells, cols, '选课人数');
        const stu: number = parseInt(stuText, 10);
        const zx: string = ElectResultParser.zxjhdmOf(rows[r]);
        const tp: string = ElectResultParser.cell(cells, cols, '上课时间地点');
        const sch: string[] = [];
        const parts: string[] = tp.split(';');
        for (let p: number = 0; p < parts.length; p++) {
          if (parts[p].trim().length > 0) {
            sch.push(parts[p].trim());
          }
        }
        courses.push({
          source: ElectResultParser.cell(cells, cols, '课程来源'),
          college: ElectResultParser.cell(cells, cols, '开课学院'),
          category: ElectResultParser.cell(cells, cols, '课程类别'),
          code: ElectResultParser.cell(cells, cols, '课程代码'),
          name: name,
          campus: ElectResultParser.cell(cells, cols, '上课校区'),
          timePlace: tp,
          teacher: ElectResultParser.cell(cells, cols, '上课教师'),
          credit: isNaN(credit) ? 0 : credit,
          hasStudents: !isNaN(stu),
          students: isNaN(stu) ? 0 : stu,
          status: ElectResultParser.cell(cells, cols, '状态'),
          zxjhdm: zx,
          schedules: sch
        });
      }
    }

    let total: number = courses.length;
    let current: number = 1;
    let pages: number = 1;
    const spans: HtmlNode[] = DomSelect.select(doc, 'span');
    for (let s: number = 0; s < spans.length; s++) {
      const id: string = spans[s].id();
      const v: number = parseInt(clean(spans[s].textContent()), 10);
      if (id.indexOf('lblTotalCount') >= 0 && !isNaN(v)) {
        total = v;
      } else if (id.indexOf('lblCurPageCount') >= 0 && !isNaN(v)) {
        current = v;
      } else if (id.indexOf('lblTotalPageCount') >= 0 && !isNaN(v)) {
        pages = v;
      }
    }
    return {
      courses: courses,
      termMap: termMap,
      sourceMap: sourceMap,
      selectedTerm: selectedTerm,
      selectedSource: selectedSource,
      totalCount: total
    };
  }

  private static cell(cells: HtmlNode[], cols: Map<string, number>, column: string): string {
    const idx: number | undefined = cols.get(column);
    if (idx === undefined) {
      return '';
    }
    return cellText(cells, idx);
  }

  private static zxjhdmOf(row: HtmlNode): string {
    const all: HtmlNode[] = [];
    HtmlDoc.descendants(row, all);
    for (let i: number = 0; i < all.length; i++) {
      const oc: string = all[i].attr('onclick');
      if (oc.length === 0) {
        continue;
      }
      const m: RegExpExecArray | null = ZXJH_RE.exec(oc);
      if (m !== null && m[1].trim().length > 0) {
        return m[1].trim();
      }
    }
    for (let i: number = 0; i < all.length; i++) {
      const oc: string = all[i].attr('onclick');
      if (oc.length === 0) {
        continue;
      }
      const m: RegExpExecArray | null = ZG_RE.exec(oc);
      if (m !== null && m[1].trim().length > 0) {
        return m[1].trim();
      }
    }
    return '';
  }

  private static options(doc: HtmlDoc, idPart: string): Map<string, string> {
    const out: Map<string, string> = new Map<string, string>();
    const selects: HtmlNode[] = DomSelect.select(doc, 'select');
    for (let s: number = 0; s < selects.length; s++) {
      if (selects[s].id().indexOf(idPart) >= 0) {
        const opts: HtmlNode[] = descendantsWithTag(selects[s], 'option');
        for (let o: number = 0; o < opts.length; o++) {
          const v: string = opts[o].attr('value').trim();
          if (v.length > 0 && v !== '-1') {
            out.set(v, opts[o].textContent().trim());
          }
        }
        break;
      }
    }
    return out;
  }

  private static selected(doc: HtmlDoc, idPart: string): string {
    const selects: HtmlNode[] = DomSelect.select(doc, 'select');
    for (let s: number = 0; s < selects.length; s++) {
      if (selects[s].id().indexOf(idPart) >= 0) {
        const opts: HtmlNode[] = descendantsWithTag(selects[s], 'option');
        let fallback: string = '';
        for (let o: number = 0; o < opts.length; o++) {
          const v: string = opts[o].attr('value').trim();
          if (fallback.length === 0) {
            fallback = v;
          }
          if (opts[o].hasAttr('selected')) {
            return v;
          }
        }
        return fallback;
      }
    }
    return '';
  }
}
