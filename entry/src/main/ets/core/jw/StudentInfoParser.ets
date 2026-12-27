import { HtmlDoc, HtmlNode } from '../parse/HtmlDom';
import { DomSelect } from '../parse/DomSelect';
import { descendantsWithTag } from './ZfParsers';

// 学生信息卡（正方 wucStudentDetails1 用户控件，服务端直出）。
// td 成对出现——左格标签、右格值；第一行末 td[rowspan] 嵌证件照 img[id*=imgphoto]。
// wp_StudentIndex.aspx（学生首页-快速）本身没有这张卡。
export interface StudentInfo {
  sno: string;        // 学号
  name: string;       // 姓名
  gender: string;     // 性别
  grade: string;      // 年级
  college: string;    // 学院
  major: string;      // 专业
  clazz: string;      // 班级
  eduLength: string;  // 学制
  type: string;       // 类型
  photoUrl: string;   // 证件照（可能为空）
}

// 标签白名单：值本身也可能是短中文词（如「普通类」），不能靠「短中文即标签」去猜。
const LABELS: string[] = [
  '学号', '姓名', '性别', '年级', '学院', '专业', '班级', '学制', '类型',
  '考生号', '联系电话', '学生状态', '身份证号', '教学计划'
];

const SNO_RE: RegExp = /\d{6,}/;

function cleanOwn(n: HtmlNode): string {
  return n.ownText().replace(/\u00A0/g, ' ').trim();
}

export class StudentInfoParser {
  static parse(html: string): StudentInfo | null {
    const doc: HtmlDoc = HtmlDoc.parse(html);
    const table: HtmlNode | null = StudentInfoParser.findInfoTable(doc);
    if (table === null) {
      return null;
    }
    const tds: HtmlNode[] = descendantsWithTag(table, 'td');
    const map: Map<string, string> = new Map<string, string>();
    for (let i: number = 0; i < tds.length; i++) {
      const label: string = cleanOwn(tds[i]);
      if (LABELS.indexOf(label) < 0) {
        continue;
      }
      const value: string = (i + 1 < tds.length) ? cleanOwn(tds[i + 1]) : '';
      if (value.length > 0 && !map.has(label)) {
        map.set(label, value);
      }
    }
    const sno: string = map.get('学号') ?? '';
    if (sno.length === 0) {
      return null;
    }
    return {
      sno: sno,
      name: map.get('姓名') ?? '',
      gender: map.get('性别') ?? '',
      grade: map.get('年级') ?? '',
      college: map.get('学院') ?? '',
      major: map.get('专业') ?? '',
      clazz: map.get('班级') ?? '',
      eduLength: map.get('学制') ?? '',
      type: map.get('类型') ?? '',
      photoUrl: StudentInfoParser.photoOf(table)
    };
  }

  // 候选 = 含证件照的表，或含「学号」标签且右邻格是纯数字的表。
  // 取 td 最少者（最内层），防止外层布局大表把整页 td 卷进来造成跨行误配。
  static findInfoTable(doc: HtmlDoc): HtmlNode | null {
    const tables: HtmlNode[] = DomSelect.select(doc, 'table');
    let best: HtmlNode | null = null;
    let bestCount: number = -1;
    for (let t: number = 0; t < tables.length; t++) {
      const tb: HtmlNode = tables[t];
      if (!StudentInfoParser.hasPhoto(tb) && !StudentInfoParser.hasSnoCell(tb)) {
        continue;
      }
      const n: number = descendantsWithTag(tb, 'td').length;
      if (bestCount < 0 || n < bestCount) {
        best = tb;
        bestCount = n;
      }
    }
    return best;
  }

  private static hasPhoto(table: HtmlNode): boolean {
    const imgs: HtmlNode[] = descendantsWithTag(table, 'img');
    for (let i: number = 0; i < imgs.length; i++) {
      if (imgs[i].id().indexOf('imgphoto') >= 0) {
        return true;
      }
    }
    return false;
  }

  private static hasSnoCell(table: HtmlNode): boolean {
    const tds: HtmlNode[] = descendantsWithTag(table, 'td');
    for (let i: number = 0; i < tds.length - 1; i++) {
      if (cleanOwn(tds[i]) === '学号' && SNO_RE.test(cleanOwn(tds[i + 1]))) {
        return true;
      }
    }
    return false;
  }

  private static photoOf(table: HtmlNode): string {
    const imgs: HtmlNode[] = descendantsWithTag(table, 'img');
    for (let i: number = 0; i < imgs.length; i++) {
      if (imgs[i].id().indexOf('imgphoto') >= 0) {
        return imgs[i].attr('src').trim();
      }
    }
    return '';
  }
}
