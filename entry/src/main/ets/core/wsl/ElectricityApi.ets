import { cryptoFramework } from '@kit.CryptoArchitectureKit';
import { util } from '@kit.ArkTS';
import { AppState } from '../../common/AppState';
import { HttpResponse, slowOpt, RequestOpt } from '../net/HttpClient';
import { DiagLog } from '../../common/DiagLog';

// ───────────────────── 智能用电（electricity-api） ─────────────────────
// 接口全部来自它自己的前端 bundle（electricity-wap.sicnu.edu.cn/app.*.js）：
//   baseURL: https://electricity-api.sicnu.edu.cn
//   鉴权：POST /v1/wap/getUserInfo {tenantCode, userCode} → data.userId / data.applyId
//   账户：POST /v1/wap/getAccountInfo
//   账单：POST /v1/wap/getUseLog / getRechargeLog {page, limit, roomAccountId}
// 请求体是加密的：DES/CBC/PKCS7，key="PBfU7jGc"，iv="12345678"，
// 密文先转小写 hex，再对 hex 字符串做 base64，整体塞进 {"encrypt_data": "..."}。
// 响应是明文 JSON：{code, message, data}（200 为成功）。

const BASE: string = 'https://electricity-api.sicnu.edu.cn';
const DES_KEY: string = 'PBfU7jGc';
const DES_IV: string = '12345678';

export interface ElectricUser {
  userId: string;
  applyId: string;
  tenantCode: string;
  userCode: string;
  realName: string;
}

export interface ElectricMeter {
  typeName: string;
  address: string;
  balance: string;
  totalPower: string;
  lastScale: string;
  readTime: string;
}

export interface ElectricAccount {
  accountId: string;   // room_account_id，查用能/充值记录要用
  accountName: string;
  balance: string;
  totalScale: string;
  meterCount: string;
  meters: ElectricMeter[];
  applyId: string;
}

export interface ElectricBill {
  kind: string;      // 充值 / 用能
  amount: string;
  date: string;
  dose: string;
  address: string;
}

// 响应字段名兼容大小写/下划线变体
type Raw = Record<string, Object>;

const OPT: RegExp = /^$/;

export class ElectricityApi {
  private static encoder: util.TextEncoder = new util.TextEncoder();
  private static decoder: util.TextDecoder = util.TextDecoder.create('utf-8');
  private static b64: util.Base64Helper = new util.Base64Helper();

  static ready(): boolean {
    return true;
  }

  private static str(o: Raw, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = o[keys[i]];
      if (v === undefined || v === null) {
        continue;
      }
      if (typeof v === 'string') {
        const s: string = v as string;
        if (s.length > 0 && s !== 'null') {
          return s;
        }
      } else if (typeof v === 'number') {
        return (v as number).toString();
      }
    }
    return '';
  }

  // DES/CBC/PKCS7 加密 → hex → base64(hex)
  private static async encrypt(plain: string): Promise<string> {
    const keyGen: cryptoFramework.SymKeyGenerator =
      cryptoFramework.createSymKeyGenerator('DES64');
    const keyBlob: cryptoFramework.DataBlob = { data: ElectricityApi.encoder.encodeInto(DES_KEY) };
    const key: cryptoFramework.SymKey = await keyGen.convertKey(keyBlob);
    const cipher: cryptoFramework.Cipher = cryptoFramework.createCipher('DES64|CBC|PKCS7');
    const params: cryptoFramework.IvParamsSpec = {
      algName: 'IvParamsSpec',
      iv: { data: ElectricityApi.encoder.encodeInto(DES_IV) }
    };
    await cipher.init(cryptoFramework.CryptoMode.ENCRYPT_MODE, key, params);
    const out: cryptoFramework.DataBlob =
      await cipher.doFinal({ data: ElectricityApi.encoder.encodeInto(plain) });
    let hex: string = '';
    const bytes: Uint8Array = out.data;
    for (let i: number = 0; i < bytes.length; i++) {
      const b: number = bytes[i];
      hex += (b < 16 ? '0' : '') + b.toString(16);
    }
    return ElectricityApi.b64.encodeToStringSync(ElectricityApi.encoder.encodeInto(hex));
  }

  private static async post(path: string, body: string): Promise<Raw | null> {
    const opt: RequestOpt = slowOpt();
    opt.withCookies = false;
    try {
      const payload: string = '{"encrypt_data":"' + await ElectricityApi.encrypt(body) + '"}';
      const resp: HttpResponse = await AppState.get().client.postJson(BASE + path, payload, opt);
      DiagLog.addPage('智能用电', path + ' → ' + resp.code, resp.body);
      if (resp.code < 200 || resp.code >= 400) {
        return null;
      }
      const root: Object = JSON.parse(resp.body) as Object;
      return root as Raw;
    } catch (e) {
      DiagLog.add('智能用电', path + ' 失败：' + ((e instanceof Error) ? e.message : '未知'));
      return null;
    }
  }

  // data 可能是对象也可能是数组（getAccountInfo 回数组）
  private static dataAny(root: Raw | null): Object | null {
    if (root === null) {
      return null;
    }
    const code: Object | undefined = root['code'];
    if (code !== undefined && typeof code === 'number' && (code as number) !== 200) {
      return null;
    }
    const d: Object | undefined = root['data'];
    if (d === undefined || d === null) {
      return null;
    }
    return d;
  }

  private static data(root: Raw | null): Raw | null {
    if (root === null) {
      return null;
    }
    const code: Object | undefined = root['code'];
    if (code !== undefined && typeof code === 'number' && (code as number) !== 200) {
      return null;
    }
    const d: Object | undefined = root['data'];
    if (d === undefined || d === null) {
      return null;
    }
    return d as Raw;
  }

  static async login(tenantCode: string, userCode: string): Promise<ElectricUser | null> {
    const root: Raw | null = await ElectricityApi.post('/v1/wap/getUserInfo',
      '{"tenantCode":"' + tenantCode + '","userCode":"' + userCode + '"}');
    const d: Raw | null = ElectricityApi.data(root);
    if (d === null) {
      return null;
    }
    const u: ElectricUser = {
      // 一律回 501「用户无授权信息」，全楼余额都读不到。
      userId: ElectricityApi.str(d, ['userId', 'user_id', 'id']),
      applyId: ElectricityApi.str(d, ['applyId', 'apply_id']),
      tenantCode: tenantCode,
      userCode: userCode,
      realName: ElectricityApi.str(d, ['realName', 'real_name', 'username'])
    };
    return u.userId.length > 0 || u.applyId.length > 0 ? u : null;
  }

  static async account(u: ElectricUser): Promise<ElectricAccount | null> {
    //   POST /v1/wap/getAccountInfo {"userId":76690,"applyId":1,"type":1}
    // type 必须带（1 电表 / 2 水表 / 3 热水表），而且 data 是**数组**（按楼栋账户一条），
    // 就是把这两个弄反了 + 少了 type + 按对象解析。
    const body: string = '{"userId":' + ElectricityApi.numOrQuote(u.userId) +
      ',"applyId":' + ElectricityApi.numOrQuote(u.applyId) + ',"type":1}';
    const root: Raw | null = await ElectricityApi.post('/v1/wap/getAccountInfo', body);
    const d: Object | null = ElectricityApi.dataAny(root);
    if (d === null) {
      return null;
    }
    let acc: Raw = d as Raw;
    const list: Object | undefined = (d as Raw)['0'] === undefined ? undefined : undefined;
    // data 是数组：取第一条（学生通常只有一个宿舍账户）
    if (Array.isArray(d)) {
      const arr: Object[] = d as Object[];
      if (arr.length === 0) {
        return null;
      }
      acc = arr[0] as Raw;
    }
    const account: ElectricAccount = {
      accountId: ElectricityApi.str(acc, ['id']),
      accountName: ElectricityApi.str(acc, ['account_name', 'accountName', 'username', 'name']),
      balance: '',
      totalScale: ElectricityApi.str(acc, ['totalScale', 'total_scale']),
      meterCount: ElectricityApi.str(acc, ['meter_info_count', 'meterInfoCount']),
      meters: [],
      applyId: ElectricityApi.str(acc, ['applyId', 'apply_id'])
    };
    const meters: Object | undefined = acc['meter_info'];
    if (meters !== undefined && meters !== null && Array.isArray(meters as Object[])) {
      const arr: Object[] = meters as Object[];
      // 余额 = 电表余额之和（interface 上挂的是每块表的余额）
      let bal: number = 0;
      for (let i: number = 0; i < arr.length && i < 20; i++) {
        const m: Raw = arr[i] as Raw;
        const bs: string = ElectricityApi.str(m, ['balance']);
        const bv: number = Number(bs);
        if (!isNaN(bv)) {
          bal += bv;
        }
        account.meters.push({
          typeName: ElectricityApi.str(m, ['typeName', 'type_name', 'type']),
          address: ElectricityApi.str(m, ['bingingAddress', 'bindingAddress', 'meter_address', 'address']),
          balance: ElectricityApi.str(m, ['balance']),
          totalPower: ElectricityApi.str(m, ['total_power', 'totalPower']),
          lastScale: ElectricityApi.str(m, ['last_scale', 'lastScale']),
          readTime: ElectricityApi.str(m, ['read_time', 'readTime'])
        });
      }
      account.balance = bal.toFixed(2);
    }
    return account;
  }

  // kind: true=充值记录, false=用能记录
  // 用能记录：date / dose(kwh) / dose_amount(元) / last_scale / bingingAddress
  // 充值记录：order_amount(元) / paid_at / pay_type("微信" 字符串) / room_name
  // 返回 null 表示「这次没取到」（网络/权限失败），由调用方保留已有缓存；空数组才是「确实没有记录」。
  static async bills(applyId: string, roomAccountId: string, userId: string, recharge: boolean,
                     page: number): Promise<ElectricBill[] | null> {
    const path: string = recharge ? '/v1/wap/getRechargeLog' : '/v1/wap/getUseLog';
    const body: string = '{"page":' + page + ',"limit":20' +
      (roomAccountId.length > 0 ? ',"roomAccountId":' + ElectricityApi.numOrQuote(roomAccountId) : '') +
      (userId.length > 0 ? ',"userId":' + ElectricityApi.numOrQuote(userId) : '') +
      (applyId.length > 0 ? ',"applyId":' + ElectricityApi.numOrQuote(applyId) : '') + '}';
    const d: Raw | null = ElectricityApi.data(await ElectricityApi.post(path, body));
    if (d === null) {
      return null;
    }
    const arr: Object[] = [];
    const list: Object | undefined = d['list'];
    if (list !== undefined && list !== null && Array.isArray(list as Object[])) {
      const l: Object[] = list as Object[];
      for (let k: number = 0; k < l.length; k++) {
        arr.push(l[k]);
      }
    }
    const out: ElectricBill[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      const r: Raw = arr[i] as Raw;
      if (recharge) {
        out.push({
          kind: ElectricityApi.str(r, ['pay_type', 'payType']),
          amount: ElectricityApi.str(r, ['order_amount', 'orderAmount', 'amount']),
          date: ElectricityApi.str(r, ['paid_at', 'paidAt', 'created_at']),
          dose: '',
          address: ElectricityApi.str(r, ['bingingAddress', 'building_name', 'room_name', 'address'])
        });
      } else {
        out.push({
          kind: '电表',
          amount: ElectricityApi.str(r, ['dose_amount', 'doseAmount']),
          date: ElectricityApi.str(r, ['date', 'created_at']),
          dose: ElectricityApi.str(r, ['dose']),
          address: ElectricityApi.str(r, ['bingingAddress', 'address'])
        });
      }
    }
    return out;
  }

  private static numOrQuote(v: string): string {
    if (v.length === 0) {
      return '0';
    }
    return OPT.test(v) ? v : (/^\d+$/.test(v) ? v : '"' + v + '"');
  }
}
