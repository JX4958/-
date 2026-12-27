import { HtmlDoc, HtmlNode } from '../parse/HtmlDom';
import { DomSelect } from '../parse/DomSelect';
import { descendantsWithTag } from './ZfParsers';

// 正方教务是 ASP.NET WebForms：查询 = 下拉框回发 + VIEWSTATE 重放。
export interface SelectOption {
  value: string;
  label: string;
}

const HIDDEN_FIELDS: string[] = ['__VIEWSTATE', '__VIEWSTATEGENERATOR', '__EVENTVALIDATION'];

export class ZfForm {
  // 按 id 片段找下拉框（页面里是 wucXndXq1$ddlItem 这类自动生成的 id）。
  static findSelect(doc: HtmlDoc, idPart: string): HtmlNode | null {
    const selects: HtmlNode[] = DomSelect.select(doc, 'select');
    for (let i: number = 0; i < selects.length; i++) {
      if (selects[i].id().indexOf(idPart) >= 0) {
        return selects[i];
      }
    }
    return null;
  }

  // 按 id 片段找下拉框的 name（回发时 __EVENTTARGET 与字段名都用它）。
  static findSelectName(doc: HtmlDoc, idPart: string): string {
    const s: HtmlNode | null = ZfForm.findSelect(doc, idPart);
    return s === null ? '' : s.attr('name');
  }

  static options(sel: HtmlNode): SelectOption[] {
    const opts: HtmlNode[] = descendantsWithTag(sel, 'option');
    const out: SelectOption[] = [];
    for (let i: number = 0; i < opts.length; i++) {
      const v: string = opts[i].attr('value').trim();
      if (v.length === 0 || v === '-1') {
        continue;
      }
      out.push({ value: v, label: opts[i].textContent().trim() });
    }
    return out;
  }

  static selectedValue(sel: HtmlNode): string {
    const opts: HtmlNode[] = descendantsWithTag(sel, 'option');
    let fallback: string = '';
    for (let i: number = 0; i < opts.length; i++) {
      const v: string = opts[i].attr('value').trim();
      if (fallback.length === 0 && v.length > 0) {
        fallback = v;
      }
      if (opts[i].hasAttr('selected')) {
        return v;
      }
    }
    return fallback;
  }

  // 收集页面里的隐藏字段 + __doPostBack 参数，组成 application/x-www-form-urlencoded 表单。
  static formBody(pageHtml: string, eventTarget: string, eventArgument: string,
                  extra: Map<string, string>): Map<string, string> {
    const out: Map<string, string> = new Map<string, string>();
    const doc: HtmlDoc = HtmlDoc.parse(pageHtml);
    const inputs: HtmlNode[] = DomSelect.select(doc, 'input');
    for (let i: number = 0; i < inputs.length; i++) {
      const name: string = inputs[i].attr('name');
      if (HIDDEN_FIELDS.indexOf(name) >= 0) {
        out.set(name, inputs[i].attr('value'));
      }
    }
    // ASP.NET 不校验缺省控件参数，但缺了 __VIEWSTATE 会直接回错误页，缺失即提前失败更省一次请求。
    out.set('__EVENTTARGET', eventTarget);
    out.set('__EVENTARGUMENT', eventArgument);
    extra.forEach((v: string, k: string): void => {
      out.set(k, v);
    });
    return out;
  }

  static hasViewState(body: Map<string, string>): boolean {
    const v: string | undefined = body.get('__VIEWSTATE');
    return v !== undefined && v.length > 0;
  }
}
