// HTML 实体解码与文本归一化（教务 ASP.NET 页面大量使用 &nbsp; 和全角空格）。
export class HtmlEntities {
  static decode(text: string): string {
    let s: string = text;
    s = s.replace(/&nbsp;|&#160;/gi, ' ');
    s = s.replace(/&amp;/gi, '&');
    s = s.replace(/&lt;/gi, '<');
    s = s.replace(/&gt;/gi, '>');
    s = s.replace(/&quot;|&#34;/gi, '"');
    s = s.replace(/&apos;|&#39;/gi, "'");
    s = s.replace(/&times;/gi, '×');
    s = s.replace(/&ndash;/gi, '-');
    s = s.replace(/&#(\d+);/g, (_m: string, code: string): string => {
      const n: number = Number(code);
      return isNaN(n) ? '' : String.fromCharCode(n);
    });
    s = s.replace(/&#x([0-9a-f]+);/gi, (_m: string, code: string): string => {
      const n: number = parseInt(code, 16);
      return isNaN(n) ? '' : String.fromCharCode(n);
    });
    return s;
  }

  static normalize(text: string): string {
    const s: string = HtmlEntities.decode(text)
      .replace(/\u3000/g, ' ')
      .replace(/[\r\n\t]+/g, ' ')
      .replace(/\s+/g, ' ')
      .trim();
    return s;
  }
}
