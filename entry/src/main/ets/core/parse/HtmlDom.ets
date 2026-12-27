import { HtmlEntities } from '../../common/HtmlEntities';

// 轻量只读 DOM。手写 tokenizer + 标签栈，容错解析教务系统的松散 ASP.NET HTML。
export class HtmlNode {
  tag: string = '';
  attrs: Map<string, string> = new Map<string, string>();
  children: HtmlNode[] = [];
  parent: HtmlNode | null = null;
  text: string = '';

  attr(name: string): string {
    const v: string | undefined = this.attrs.get(name.toLowerCase());
    return v === undefined ? '' : v;
  }

  hasAttr(name: string): boolean {
    return this.attrs.has(name.toLowerCase());
  }

  id(): string {
    return this.attr('id');
  }

  classNames(): string[] {
    const c: string = this.attr('class');
    return c.length === 0 ? [] : c.split(/\s+/);
  }

  hasClass(name: string): boolean {
    const list: string[] = this.classNames();
    for (let i = 0; i < list.length; i++) {
      if (list[i] === name) {
        return true;
      }
    }
    return false;
  }

  ownText(): string {
    return HtmlEntities.normalize(this.text);
  }

  textContent(): string {
    let out: string = this.text;
    for (let i = 0; i < this.children.length; i++) {
      out += this.children[i].textContent();
    }
    return HtmlEntities.normalize(out);
  }

  directChildren(tag: string): HtmlNode[] {
    const out: HtmlNode[] = [];
    for (let i = 0; i < this.children.length; i++) {
      if (this.children[i].tag === tag) {
        out.push(this.children[i]);
      }
    }
    return out;
  }

  // Jsoup 的 table.rows() 语义：包含 thead/tbody 内的 tr。
  directRows(): HtmlNode[] {
    const out: HtmlNode[] = this.collectRows(this);
    return out;
  }

  private collectRows(node: HtmlNode): HtmlNode[] {
    const out: HtmlNode[] = [];
    for (let i = 0; i < node.children.length; i++) {
      const c: HtmlNode = node.children[i];
      if (c.tag === 'tr') {
        out.push(c);
      } else if (c.tag === 'thead' || c.tag === 'tbody' || c.tag === 'tfoot') {
        const nested: HtmlNode[] = this.collectRows(c);
        for (let j = 0; j < nested.length; j++) {
          out.push(nested[j]);
        }
      }
    }
    return out;
  }

  directCells(): HtmlNode[] {
    const out: HtmlNode[] = [];
    for (let i = 0; i < this.children.length; i++) {
      const c: HtmlNode = this.children[i];
      if (c.tag === 'td' || c.tag === 'th') {
        out.push(c);
      }
    }
    return out;
  }
}

const VOID_TAGS: string[] = [
  'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input',
  'link', 'meta', 'param', 'source', 'track', 'wbr'
];

export class HtmlDoc {
  readonly root: HtmlNode;

  constructor(root: HtmlNode) {
    this.root = root;
  }

  static parse(html: string): HtmlDoc {
    const root: HtmlNode = new HtmlNode();
    root.tag = '#document';
    const stack: HtmlNode[] = [root];
    let i: number = 0;
    const n: number = html.length;

    while (i < n) {
      const lt: number = html.indexOf('<', i);
      if (lt < 0) {
        HtmlDoc.appendText(stack[stack.length - 1], html.substring(i));
        break;
      }
      if (lt > i) {
        HtmlDoc.appendText(stack[stack.length - 1], html.substring(i, lt));
      }
      if (html.startsWith('<!--', lt)) {
        const end: number = html.indexOf('-->', lt + 4);
        i = end < 0 ? n : end + 3;
        continue;
      }
      if (html.startsWith('<!', lt) || html.startsWith('<?', lt)) {
        const end: number = html.indexOf('>', lt + 2);
        i = end < 0 ? n : end + 1;
        continue;
      }
      const gt: number = html.indexOf('>', lt + 1);
      if (gt < 0) {
        HtmlDoc.appendText(stack[stack.length - 1], html.substring(lt));
        break;
      }
      const raw: string = html.substring(lt + 1, gt).trim();
      i = gt + 1;
      if (raw.length === 0) {
        continue;
      }
      if (raw.charAt(0) === '/') {
        const closeTag: string = raw.substring(1).trim().toLowerCase();
        for (let k: number = stack.length - 1; k > 0; k--) {
          if (stack[k].tag === closeTag) {
            stack.length = k;
            break;
          }
        }
        continue;
      }
      const selfClose: boolean = raw.endsWith('/');
      const body: string = selfClose ? raw.substring(0, raw.length - 1).trim() : raw;
      const parsed: HtmlNode = HtmlDoc.parseOpenTag(body);
      if (parsed.tag.length === 0) {
        continue;
      }
      const parent: HtmlNode = stack[stack.length - 1];
      parsed.parent = parent;
      parent.children.push(parsed);
      const isVoid: boolean = VOID_TAGS.indexOf(parsed.tag) >= 0;
      if (!isVoid && !selfClose) {
        // 容错：未闭合的 tr/td/option 由新行/新单元格隐式关闭。
        HtmlDoc.implicitClose(stack, parsed.tag);
        stack.push(parsed);
      }
    }
    return new HtmlDoc(root);
  }

  private static appendText(node: HtmlNode, s: string): void {
    if (s.length > 0) {
      node.text += s;
    }
  }

  private static implicitClose(stack: HtmlNode[], incoming: string): void {
    const rules: string[][] = [
      ['tr', 'tr', 'td', 'th'],
      ['td', 'td', 'th'],
      ['th', 'td', 'th'],
      ['option', 'option'],
      ['li', 'li'],
      ['p', 'p']
    ];
    let top: string = stack[stack.length - 1].tag;
    if (incoming === 'tr' || incoming === 'td' || incoming === 'th') {
      while (top === 'td' || top === 'th') {
        stack.pop();
        top = stack[stack.length - 1].tag;
      }
      if (incoming === 'tr' && top === 'tr') {
        stack.pop();
      }
      return;
    }
    for (let r: number = 0; r < rules.length; r++) {
      if (rules[r][0] === incoming && rules[r].indexOf(top) > 0) {
        stack.pop();
        return;
      }
    }
  }

  private static parseOpenTag(body: string): HtmlNode {
    const node: HtmlNode = new HtmlNode();
    let p: number = 0;
    while (p < body.length && !HtmlDoc.isSpace(body.charAt(p))) {
      p++;
    }
    node.tag = body.substring(0, p).toLowerCase();
    const attrPart: string = body.substring(p);
    const re: RegExp = /([^\s=/>]+)(?:\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s>]+)))?/g;
    let m: RegExpExecArray | null = re.exec(attrPart);
    while (m !== null) {
      const key: string = m[1].toLowerCase();
      let value: string = '';
      if (m[2] !== undefined) {
        value = m[2];
      } else if (m[3] !== undefined) {
        value = m[3];
      } else if (m[4] !== undefined) {
        value = m[4];
      }
      node.attrs.set(key, HtmlEntities.decode(value));
      m = re.exec(attrPart);
    }
    return node;
  }

  private static isSpace(c: string): boolean {
    return c === ' ' || c === '\t' || c === '\r' || c === '\n';
  }

  // 深度优先收集，供 DomSelect 使用。
  static descendants(node: HtmlNode, out: HtmlNode[]): void {
    for (let i = 0; i < node.children.length; i++) {
      const c: HtmlNode = node.children[i];
      out.push(c);
      HtmlDoc.descendants(c, out);
    }
  }
}
