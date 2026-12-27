import { http } from '@kit.NetworkKit';
import { WslApi, WslSession } from './WslApi';
import { DiagLog } from '../../common/DiagLog';

//   POST /api/wap/vcard/user-info   → balance / total_balance / one_card_status
//   POST /api/wap/vcard/record      → 表单 date=YYYY-MM-DD & type=0 的当日流水
//   POST /api/wap/vcard/pay-code    → 付款码字符串（页面上画成二维码）
// 三个接口都只认 tenantCode / userCode 两个请求头，不需要额外 token。

const SAAS_API: string = 'https://saas-api.sicnu.edu.cn';
const PATH_USER_INFO: string = '/api/wap/vcard/user-info';
const PATH_RECORD: string = '/api/wap/vcard/record';
const PATH_PAY_CODE: string = '/api/wap/vcard/pay-code';

type RawMap = Record<string, Object>;

export interface VcardWallet {
  balance: string;        // 电子钱包余额
  totalBalance: string;   // 一卡通总余额（含实体卡）
  bound: boolean;         // one_card_status = 1 表示已绑实体卡
}

export interface VcardEntry {
  money: string;      // 金额（原样，可能是 "-1.20"）
  time: string;       // 时间串（原样，常见 "2026-11-18 12:03:11"）
  desc: string;       // 摘要（类型名 / 备注 / 商户）
}

export class VcardApi {
  private static async post(path: string, form: string): Promise<string> {
    const s: WslSession | null = WslApi.current();
    if (s === null) {
      throw new Error('先绑定川师微生活');
    }
    const url: string = SAAS_API + path + '?tenantCode=' + encodeURIComponent(s.tenantCode) +
      '&userCode=' + encodeURIComponent(s.userCode);
    const req: http.HttpRequest = http.createHttp();
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/json';
    headers['tenantCode'] = s.tenantCode;
    headers['userCode'] = s.userCode;
    headers['Content-Type'] = 'application/x-www-form-urlencoded';
    try {
      const resp: http.HttpResponse = await req.request(url, {
        method: http.RequestMethod.POST,
        header: headers,
        extraData: form.length > 0 ? form : ('tenantCode=' + encodeURIComponent(s.tenantCode) +
          '&userCode=' + encodeURIComponent(s.userCode)),
        connectTimeout: 15000,
        readTimeout: 20000
      });
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('一卡通', path + ' → ' + resp.responseCode, body);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      return body;
    } finally {
      req.destroy();
    }
  }

  private static pick(m: RawMap, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = m[keys[i]];
      if (typeof v === 'string' && (v as string).length > 0) {
        return v as string;
      }
      if (typeof v === 'number') {
        return (v as number).toString();
      }
    }
    return '';
  }

  // 余额：user-info 的 data 里 balance 是电子钱包，total_balance 是含实体卡的总余额
  static async wallet(): Promise<VcardWallet> {
    const body: string = await VcardApi.post(PATH_USER_INFO, '');
    const root: RawMap = JSON.parse(body) as RawMap;
    const d: Object | undefined = root['data'];
    if (d === undefined || d === null) {
      throw new Error('服务没有返回一卡通数据');
    }
    const m: RawMap = (typeof d === 'string' ? {} : d) as RawMap;
    const oneCard: string = VcardApi.pick(m, ['one_card_status']);
    return {
      balance: VcardApi.pick(m, ['balance']),
      totalBalance: VcardApi.pick(m, ['total_balance']),
      bound: oneCard === '1'
    };
  }

  static async records(date: string): Promise<VcardEntry[]> {
    const form: string = 'date=' + encodeURIComponent(date) + '&type=0';
    const body: string = await VcardApi.post(PATH_RECORD, form);
    const root: RawMap = JSON.parse(body) as RawMap;
    let arr: Object[] = [];
    const d: Object | undefined = root['data'];
    if (Array.isArray(d)) {
      arr = d as Object[];
    } else if (d !== undefined && d !== null) {
      const inner: Object | undefined = (d as RawMap)['data'];
      if (Array.isArray(inner)) {
        arr = inner as Object[];
      }
    }
    if (arr.length === 0) {
      const top: Object | undefined = root['data'];
      if (Array.isArray(top)) {
        arr = top as Object[];
      }
    }
    const out: VcardEntry[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      const m: RawMap = arr[i] as RawMap;
      out.push({
        money: VcardApi.pick(m, ['money', 'amount', 'pay_money', 'trade_money']),
        time: VcardApi.pick(m, ['created_at', 'createdAt', 'create_time', 'time', 'date']),
        desc: VcardApi.pick(m, ['desc', 'remark', 'type_name', 'title', 'name'])
      });
    }
    return out;
  }

  // 用 POST 会被服务端回 405「访问方式不正确」。data 可能是字符串、
  // {code|pay_code}，也可能直接是数字。
  static async payCode(): Promise<string> {
    const body: string = await VcardApi.get(PATH_PAY_CODE, '');
    const root: RawMap = JSON.parse(body) as RawMap;
    const d: Object | undefined = root['data'];
    if (typeof d === 'string') {
      return (d as string).trim();
    }
    if (typeof d === 'number') {
      return (d as number).toString();
    }
    if (d !== undefined && d !== null) {
      return VcardApi.pick(d as RawMap, ['code', 'pay_code', 'payCode']);
    }
    return '';
  }

  static async get(path: string, query: string): Promise<string> {
    const s: WslSession | null = WslApi.current();
    if (s === null) {
      throw new Error('先绑定川师微生活');
    }
    let url: string = SAAS_API + path + '?tenantCode=' + encodeURIComponent(s.tenantCode) +
      '&userCode=' + encodeURIComponent(s.userCode);
    if (query.length > 0) {
      url = url + '&' + query;
    }
    const req: http.HttpRequest = http.createHttp();
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/json';
    headers['tenantCode'] = s.tenantCode;
    headers['userCode'] = s.userCode;
    try {
      const resp: http.HttpResponse = await req.request(url, {
        method: http.RequestMethod.GET,
        header: headers,
        connectTimeout: 15000,
        readTimeout: 20000
      });
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('一卡通', path + ' → ' + resp.responseCode, body);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      return body;
    } finally {
      req.destroy();
    }
  }
}
