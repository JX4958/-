/**
 * 趣智校园（凯路水控）v3 API 客户端。
 * 统一处理登录态、公共查询参数、签名与 BaseResponse。
 */

import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { QzxyStore, QzxyAuth } from './QzxyStore';
import { QzxyMd5 } from './QzxyCrypto';
import { DiagLog } from '../../common/DiagLog';

const BASE: string = 'https://v3-api.china-qzxy.cn';
const VERSION: string = '6.5.28';
const CONFIG_KEYS: string =
  'module_list,advertise_type,question_list,service_phone_list,banner_list_app,activity_list_app,aliCard_popup_config';

export interface QzxyUserAccount {
  accountId?: number;
  projectId?: number;
  name?: string;
  accountRealMoney?: string | number;
}

export interface QzxyLoginData {
  loginCode?: string;
  userId?: number;
  userAccount?: QzxyUserAccount;
}

export interface QzxyWallet {
  money?: string | number;
  accountRealMoney?: string | number;
  accountGivenMoney?: string | number;
}

export interface QzxyCampusUser {
  studentName?: string;
  studentNumber?: string;
  amount?: string | number;
  signStatus?: number;
}

export interface QzxyDeviceInfo {
  deviceId?: number;
  deviceName?: string;
  snCode?: string;
  macAddress?: string;
  realMac?: string;
  bigTypeId?: number;
  smallTypeId?: number;
  bigTypeName?: string;
  smallTypeName?: string;
  isBle?: boolean;
  withholdMoney?: string | number;
  onlineStatusId?: number;
  communicationTypeId?: number;
}

export interface QzxyBill {
  orderId?: string | number;
  orderNo?: string;
  description?: string;
  consumeDate?: string;
  consumeMoney?: string | number;
}

export interface QzxyBillItem {
  consumeBillDTO?: QzxyBill;
}

export interface QzxyBillDetail {
  orderId?: string | number;
  orderNo?: string;
  description?: string;
  consumeDate?: string;
  consumeMoney?: string | number;
  preDeductMoney?: string | number;
  deviceSnCode?: string;
}

export interface QzxyDownRate {
  autoDisConTime?: number;
  orderNo?: string;
  preDeductMoney?: string | number;
  preDeductMoneySend?: string | number;
  rate?: string | number;
  result?: string;
  state?: number;
  snCode?: string;
  downData?: string;
  consumeDate?: string;
  liquidOrderNo?: string;
  perMoney?: string | number;
}

export interface QzxyUploadData {
  clData?: string;
  upMoney?: number;
  upLeadMoney?: number;
  perMoney?: number;
  fishTime?: string;
  consumeMoney?: number;
  consumeTime?: string;
}

export interface QzxyCloseResult {
  consumeMoney?: string | number;
  consumeMoneyStr?: string;
  consumeTime?: string | number;
  deviceSnCode?: string;
  orderNo?: string;
  result?: string;
  state?: number;
  status?: number;
}

interface BaseResp {
  success?: boolean;
  msg?: string;
  errorCode?: number;
  errorMessage?: string;
  data?: Object;
}

export interface QzxyResp {
  ok: boolean;
  msg: string;
  data: Object | null;
  errorCode?: number;
}

// 服务端很多可选字段直接返回 null（不是缺省），赋给 string 后取 .length 会抛
// TypeError: Cannot read property length of null，所以字符串一律过这一层。
export function txt(v: string | undefined): string {
  if (v === undefined || v === null) {
    return '';
  }
  return v;
}

export function numText(v: string | number | undefined, def: string): string {
  if (v === undefined || v === null) {
    return def;
  }
  if (typeof v === 'string') {
    return (v as string).length === 0 ? def : (v as string);
  }
  return (v as number).toString();
}

export function moneyText(v: string | number | undefined): string {
  const s: string = numText(v, '');
  if (s.length === 0) {
    return '';
  }
  const n: number = Number.parseFloat(s);
  if (!isFinite(n)) {
    return s;
  }
  return n.toFixed(2);
}

export class QzxyApi {
  // 静态登录态缓存（与 QzxyStore 同步），请求拼参数时直接读，避免每个请求都读盘
  private static auth: QzxyAuth | null = null;

  static syncAuth(): void {
    QzxyApi.auth = QzxyStore.current();
  }

  private static authFields(): Map<string, string> {
    const m: Map<string, string> = new Map<string, string>();
    const a: QzxyAuth | null = QzxyApi.auth === null ? QzxyStore.current() : QzxyApi.auth;
    if (a === null) {
      return m;
    }
    m.set('loginCode', a.loginCode);
    m.set('userId', a.userId);
    m.set('accountId', a.accountId);
    m.set('projectId', a.projectId);
    m.set('telephone', a.telephone);
    m.set('telPhone', a.telephone);
    m.set('phoneSystem', 'android');
    m.set('version', VERSION);
    return m;
  }

  private static encode(params: Map<string, string>): string {
    const parts: string[] = [];
    params.forEach((v: string, k: string): void => {
      if (v.length > 0) {
        parts.push(encodeURIComponent(k) + '=' + encodeURIComponent(v));
      }
    });
    return parts.join('&');
  }

  private static async send(method: 'GET' | 'POST', path: string,
                            query: Map<string, string>, form: Map<string, string>): Promise<QzxyResp> {
    let url: string = BASE + path;
    let body: string = '';
    if (method === 'GET') {
      const q: Map<string, string> = new Map<string, string>(query);
      if (path.indexOf('verification') < 0) {
        QzxyApi.authFields().forEach((v: string, k: string): void => {
          q.set(k, v);
        });
      }
      const qs: string = QzxyApi.encode(q);
      if (qs.length > 0) {
        url += '?' + qs;
      }
    } else {
      const f: Map<string, string> = new Map<string, string>(form);
      QzxyApi.authFields().forEach((v: string, k: string): void => {
        f.set(k, v);
      });
      body = QzxyApi.encode(f);
    }
    const headers: Record<string, string> = {};
    headers['Accept'] = 'application/json';
    headers['Content-Type'] = 'application/x-www-form-urlencoded; charset=utf-8';
    const a: QzxyAuth | null = QzxyApi.auth === null ? QzxyStore.current() : QzxyApi.auth;
    if (a !== null && a.projectId.length > 0 && a.projectId !== '0') {
      headers['Config-Project'] = a.projectId;
    }
    headers['Config-Keys'] = CONFIG_KEYS;
    const req = http.createHttp();
    try {
      const resp = await req.request(url, {
        method: method === 'GET' ? http.RequestMethod.GET : http.RequestMethod.POST,
        header: headers,
        extraData: method === 'POST' ? body : undefined,
        connectTimeout: 15000,
        readTimeout: 15000,
        expectDataType: http.HttpDataType.STRING
      } as http.HttpRequestOptions);
      const text: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.add('淋浴', method + ' ' + path + ' → ' + resp.responseCode.toString());
      if (text.length === 0) {
        return { ok: false, msg: '服务端无响应（HTTP ' + resp.responseCode.toString() + '）', data: null };
      }
      let parsed: BaseResp;
      try {
        parsed = JSON.parse(text) as BaseResp;
      } catch (e) {
        return { ok: false, msg: '服务端返回的不是 JSON', data: null };
      }
      const ok: boolean = parsed.success !== undefined && parsed.success === true;
      const msg: string = parsed.msg !== undefined ? parsed.msg
        : (parsed.errorMessage !== undefined ? parsed.errorMessage : '');
      const data: Object | undefined = parsed.data;
      const errorCode: number = parsed.errorCode === undefined ? -1 : parsed.errorCode;
      if (!ok) {
        DiagLog.add('淋浴', path + ' 失败：' +
          (msg.length > 0 ? msg : 'success=false') + ' code=' + errorCode.toString());
      }
      return { ok: ok, msg: msg, data: data === undefined ? null : data, errorCode: errorCode };
    } catch (e) {
      const err = e as BusinessError;
      const msg: string = (err.message === undefined ? '' : err.message);
      DiagLog.add('淋浴', path + ' 异常：' + msg + ' code=' + (err.code === undefined ? 0 : err.code).toString());
      return { ok: false, msg: msg.length > 0 ? msg : '网络请求失败', data: null };
    } finally {
      req.destroy();
    }
  }

  private static m(pairs: string[][]): Map<string, string> {
    const out: Map<string, string> = new Map<string, string>();
    for (let i: number = 0; i < pairs.length; i++) {
      out.set(pairs[i][0], pairs[i][1]);
    }
    return out;
  }

  // ── 登录（密码）──
  // QzxyService: POST /user/login  (telephone, password, phoneSystem, type, version)
  // password 必须是 MD5Utils.encryptPassword 的结果，不是明文。
  static async login(telephone: string, password: string): Promise<QzxyResp> {
    const form: Map<string, string> = QzxyApi.m([
      ['telephone', telephone],
      ['password', password],
      ['phoneSystem', 'android'],
      ['type', '0'],
      ['version', VERSION]
    ]);
    return await QzxyApi.send('POST', '/user/login', QzxyApi.m([]), form);
  }

  // ── 登录（手机验证码）──
  // QzxyService: GET /user/verification/code/get
  //   telephone, secret(=SignUtils.smsSecret), typeId 默认 3, platform 默认 1
  static async sendSmsCode(telephone: string): Promise<QzxyResp> {
    let secret: string = '';
    try {
      secret = QzxyMd5.smsSecret(telephone);
    } catch (e) {
      return { ok: false, msg: '请输入 11 位手机号', data: null };
    }
    return await QzxyApi.send('GET', '/user/verification/code/get',
      QzxyApi.m([['telephone', telephone], ['secret', secret], ['typeId', '3'], ['platform', '1']]),
      QzxyApi.m([]));
  }

  // POST /user/registerAndLogin (telephone, smsCode, type 默认 5, phoneSystem, version)
  static async loginBySms(telephone: string, smsCode: string): Promise<QzxyResp> {
    const form: Map<string, string> = QzxyApi.m([
      ['telephone', telephone],
      ['smsCode', smsCode],
      ['type', '5'],
      ['phoneSystem', 'android'],
      ['version', VERSION]
    ]);
    return await QzxyApi.send('POST', '/user/registerAndLogin', QzxyApi.m([]), form);
  }

  // ── 钱包 / 账户 ──
  static async wallet(): Promise<QzxyResp> {
    return await QzxyApi.send('GET', '/account/wallet', QzxyApi.m([]), QzxyApi.m([]));
  }

  static async campusUserInfo(): Promise<QzxyResp> {
    return await QzxyApi.send('GET', '/settlement/campus/userInfo', QzxyApi.m([]), QzxyApi.m([]));
  }

  static async projectInfo(): Promise<QzxyResp> {
    return await QzxyApi.send('GET', '/project/info/triple', QzxyApi.m([]), QzxyApi.m([]));
  }

  // ── 设备 ──
  // QzxyService: GET /device/info/mac (macAddress)
  static async deviceByMac(mac: string): Promise<QzxyResp> {
    return await QzxyApi.send('GET', '/device/info/mac', QzxyApi.m([['macAddress', mac]]), QzxyApi.m([]));
  }

  // ── 账单 ──
  // GET /order/query/account/bill/list (month=yyyy-MM, billRequestType)
  static async billList(month: string, billRequestType: number): Promise<QzxyResp> {
    return await QzxyApi.send('GET', '/order/query/account/bill/list',
      QzxyApi.m([['month', month], ['billRequestType', billRequestType.toString()]]), QzxyApi.m([]));
  }

  static async billDetail(orderId: string, consumeDate: string): Promise<QzxyResp> {
    return await QzxyApi.send('GET', '/order/query/account/bill/detail',
      QzxyApi.m([['orderId', orderId], ['consumeDate', consumeDate]]), QzxyApi.m([]));
  }

  // ── 蓝牙开阀：取费率包 ──
  // POST /order/downRate/bluetooth/rateOrder
  //   deviceId, macAddress, macType, bigTypeId, smallTypeId, protocolType,
  //   randomNumber, xfModel, signature
  static async bluetoothRate(deviceId: string, macAddress: string, macType: string,
                             bigTypeId: string, smallTypeId: string, protocolType: string,
                             randomNumber: string, xfModel: string, signature: string): Promise<QzxyResp> {
    const form: Map<string, string> = QzxyApi.m([
      ['deviceId', deviceId],
      ['macAddress', macAddress],
      ['macType', macType],
      ['bigTypeId', bigTypeId],
      ['smallTypeId', smallTypeId],
      ['protocolType', protocolType],
      ['randomNumber', randomNumber],
      ['xfModel', xfModel],
      ['signature', signature]
    ]);
    return await QzxyApi.send('POST', '/order/downRate/bluetooth/rateOrder', QzxyApi.m([]), form);
  }

  // 蓝牙用量上传：POST /order/upload/bluetooth/data
  //   protocolType, randomNumber, xfData, signature
  static async bluetoothUpload(protocolType: string, randomNumber: string,
                               xfData: string, signature: string): Promise<QzxyResp> {
    const form: Map<string, string> = QzxyApi.m([
      ['protocolType', protocolType],
      ['randomNumber', randomNumber],
      ['xfData', xfData],
      ['signature', signature]
    ]);
    return await QzxyApi.send('POST', '/order/upload/bluetooth/data', QzxyApi.m([]), form);
  }

  static async bluetoothFail(consumeDate: string, signature: string): Promise<QzxyResp> {
    const form: Map<string, string> = QzxyApi.m([
      ['consumeDate', consumeDate],
      ['signature', signature]
    ]);
    return await QzxyApi.send('POST', '/order/upload/bluetooth/fail', QzxyApi.m([]), form);
  }

  // ── 关单 ──
  // POST /order/tcpDevice/closeOrder (snCode, orderNo)
  static async closeOrder(snCode: string, orderNo: string): Promise<QzxyResp> {
    return await QzxyApi.send('POST', '/order/tcpDevice/closeOrder', QzxyApi.m([]),
      QzxyApi.m([['snCode', snCode], ['orderNo', orderNo]]));
  }

  static async closeOrderResult(snCode: string, orderNo: string): Promise<QzxyResp> {
    return await QzxyApi.send('POST', '/order/tcpDevice/closeOrder/result/query', QzxyApi.m([]),
      QzxyApi.m([['snCode', snCode], ['orderNo', orderNo]]));
  }

  static async consumeOrderResult(snCode: string, orderNo: string): Promise<QzxyResp> {
    return await QzxyApi.send('POST', '/order/consumeOrder/result/query', QzxyApi.m([]),
      QzxyApi.m([['snCode', snCode], ['orderNo', orderNo]]));
  }

  static async usingOrder(snCode: string, xfModel: string): Promise<QzxyResp> {
    return await QzxyApi.send('POST', '/order/tcpDevice/query/rateOrder/using', QzxyApi.m([]),
      QzxyApi.m([['xfModel', xfModel], ['snCode', snCode]]));
  }
}
