import { HtmlDoc, HtmlNode } from './HtmlDom';

// CSS 选择器白名单子集：覆盖源工程 12 个 Parser 实际用到的 Jsoup 语法。
// 支持: tag | tag#id | tag.class | .class | #id | [attr] | [attr=val]
//       [attr*=val] | [attr$=val] | [attr^=val] | 后代组合(a b) | 并集(逗号)
interface Simple {
  tag: string;
  id: string;
  classes: string[];
  attrKey: string;
  attrOp: string;
  attrVal: string;
}

export class DomSelect {
  static select(doc: HtmlDoc, selector: string): HtmlNode[] {
    const all: HtmlNode[] = [];
    HtmlDoc.descendants(doc.root, all);
    const groups: string[] = selector.split(',');
    const out: HtmlNode[] = [];
    for (let g: number = 0; g < groups.length; g++) {
      const chain: Simple[] = DomSelect.parseChain(groups[g].trim());
      if (chain.length === 0) {
        continue;
      }
      for (let i: number = 0; i < all.length; i++) {
        if (DomSelect.matchesChain(all[i], chain)) {
          if (out.indexOf(all[i]) < 0) {
            out.push(all[i]);
          }
        }
      }
    }
    return out;
  }

  static selectFirst(doc: HtmlDoc, selector: string): HtmlNode | null {
    const list: HtmlNode[] = DomSelect.select(doc, selector);
    return list.length === 0 ? null : list[0];
  }

  private static parseChain(input: string): Simple[] {
    const parts: string[] = input.trim().split(/\s+/);
    const out: Simple[] = [];
    for (let i: number = 0; i < parts.length; i++) {
      const s: Simple = DomSelect.parseSimple(parts[i]);
      if (s.tag.length > 0 || s.id.length > 0 || s.classes.length > 0 ||
          s.attrKey.length > 0) {
        out.push(s);
      }
    }
    return out;
  }

  private static parseSimple(token: string): Simple {
    const s: Simple = {
      tag: '', id: '', classes: [], attrKey: '', attrOp: '', attrVal: ''
    };
    let rest: string = token;
    const bracket: number = rest.indexOf('[');
    let attrExpr: string = '';
    if (bracket >= 0) {
      const close: number = rest.indexOf(']', bracket);
      if (close > bracket) {
        attrExpr = rest.substring(bracket + 1, close);
        rest = rest.substring(0, bracket);
      }
    }
    const hashParts: string[] = rest.split('#');
    const head: string = hashParts[0];
    const dotParts: string[] = head.split('.');
    if (dotParts[0].length > 0 && /^[a-z][a-z0-9]*$/i.test(dotParts[0])) {
      s.tag = dotParts[0].toLowerCase();
    }
    for (let d: number = 1; d < dotParts.length; d++) {
      if (dotParts[d].length > 0) {
        s.classes.push(dotParts[d]);
      }
    }
    for (let h: number = 1; h < hashParts.length; h++) {
      const segs: string[] = hashParts[h].split('.');
      if (segs[0].length > 0) {
        s.id = segs[0];
      }
      for (let d: number = 1; d < segs.length; d++) {
        if (segs[d].length > 0) {
          s.classes.push(segs[d]);
        }
      }
    }
    if (attrExpr.length > 0) {
      const ops: string[] = ['*=', '$=', '^=', '~=', '='];
      for (let o: number = 0; o < ops.length; o++) {
        const p: number = attrExpr.indexOf(ops[o]);
        if (p > 0) {
          s.attrKey = attrExpr.substring(0, p).trim().toLowerCase();
          s.attrOp = ops[o];
          let v: string = attrExpr.substring(p + ops[o].length).trim();
          if ((v.startsWith('"') && v.endsWith('"')) ||
              (v.startsWith("'") && v.endsWith("'"))) {
            v = v.substring(1, v.length - 1);
          }
          s.attrVal = v;
          break;
        }
      }
      if (s.attrKey.length === 0) {
        s.attrKey = attrExpr.trim().toLowerCase();
        s.attrOp = 'exists';
      }
    }
    return s;
  }

  private static matchesSimple(node: HtmlNode, s: Simple): boolean {
    if (s.tag.length > 0 && node.tag !== s.tag) {
      return false;
    }
    if (s.id.length > 0 && node.id() !== s.id) {
      return false;
    }
    for (let i: number = 0; i < s.classes.length; i++) {
      if (!node.hasClass(s.classes[i])) {
        return false;
      }
    }
    if (s.attrKey.length > 0) {
      if (s.attrOp === 'exists') {
        return node.hasAttr(s.attrKey);
      }
      const actual: string = node.attr(s.attrKey);
      if (s.attrOp === '=') {
        return actual === s.attrVal;
      }
      if (s.attrOp === '*=') {
        return actual.indexOf(s.attrVal) >= 0;
      }
      if (s.attrOp === '$=') {
        return actual.endsWith(s.attrVal);
      }
      if (s.attrOp === '^=') {
        return actual.startsWith(s.attrVal);
      }
      if (s.attrOp === '~=') {
        return actual.split(/\s+/).indexOf(s.attrVal) >= 0;
      }
    }
    return true;
  }

  private static matchesChain(node: HtmlNode, chain: Simple[]): boolean {
    if (!DomSelect.matchesSimple(node, chain[chain.length - 1])) {
      return false;
    }
    let cur: HtmlNode | null = node.parent;
    let idx: number = chain.length - 2;
    while (cur !== null && idx >= 0) {
      if (DomSelect.matchesSimple(cur, chain[idx])) {
        idx--;
      }
      cur = cur.parent;
    }
    return idx < 0;
  }
}
