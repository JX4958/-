import { http } from '@kit.NetworkKit';
import { DiagLog } from '../../common/DiagLog';
import { WslApi, WslSession } from './WslApi';

// 报修服务（后勤服务大厅「报修服务」的原生实现）。
//   BASE = https://intelligent-maintenance.sicnu.edu.cn/api/wechat/
//   动作：userauthlogin / gettypetree / getareatree / getstuservicelist
//         / getservicedetail / saveservice，全是 POST 表单。
// 分类树、区域树第一次拿到后就缓存在内存里，再进「新报修」是秒开的。

const BASE: string = 'https://intelligent-maintenance.sicnu.edu.cn/api/wechat/';

export interface RepairNode {
  id: string;
  name: string;
  canSelect: boolean;
  children: RepairNode[];
}

export interface RepairOrder {
  id: number;
  number: string;
  status: string;
  statusDesc: string;
  typeName: string;
  areaName: string;
  address: string;
  content: string;
  fee: string;
  updateTime: string;
  closed: boolean;
}

export interface RepairStep {
  name: string;
  operator: string;
  time: string;
  content: string;
}

export interface RepairDetail {
  order: RepairOrder;
  steps: RepairStep[];
  images: string[];
  reporter: string;
  createTime: string;
  rated: boolean;
}

type RawMap = Record<string, Object>;

export class RepairApi {
  private static userId: number = 0;
  private static typeCache: RepairNode[] = [];
  private static areaCache: RepairNode[] = [];

  static reset(): void {
    RepairApi.userId = 0;
    RepairApi.typeCache = [];
    RepairApi.areaCache = [];
  }

  private static openId(): string {
    const s: WslSession | null = WslApi.current();
    return s === null ? '' : s.userCode;
  }

  private static async call(action: string, extra: RawMap): Promise<Object> {
    const open: string = RepairApi.openId();
    if (open.length === 0) {
      throw new Error('还没有绑定微生活身份');
    }
    const req: http.HttpRequest = http.createHttp();
    let form: string = 'action=' + encodeURIComponent(action) +
      '&wxopenid=' + encodeURIComponent(open);
    if (RepairApi.userId > 0) {
      form += '&wxuserid=' + RepairApi.userId.toString();
    }
    const keys: string[] = Object.keys(extra);
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object = extra[keys[i]];
      if (typeof v === 'string' && (v as string).length === 0) {
        continue;
      }
      form += '&' + keys[i] + '=' + encodeURIComponent(v.toString());
    }
    try {
      const resp: http.HttpResponse = await req.request(BASE + action, {
        method: http.RequestMethod.POST,
        header: {
          'Accept': 'application/json',
          'Content-Type': 'application/x-www-form-urlencoded'
        },
        extraData: form,
        connectTimeout: 10000,
        readTimeout: 15000
      });
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('报修', action + ' → ' + resp.responseCode, body);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      const root: RawMap = JSON.parse(body) as RawMap;
      const code: number = RepairApi.num(root, 'Code');
      if (code !== 0 && code !== 200) {
        throw new Error(RepairApi.str(root, 'Msg').length > 0
          ? RepairApi.str(root, 'Msg') : '服务返回异常');
      }
      const r: Object | undefined = root['Result'];
      if (r === undefined || r === null) {
        const empty: RawMap = {};
        return empty;
      }
      return r;
    } finally {
      req.destroy();
    }
  }

  static async login(): Promise<number> {
    if (RepairApi.userId > 0) {
      return RepairApi.userId;
    }
    const open: string = RepairApi.openId();
    if (open.length === 0) {
      throw new Error('还没有绑定微生活身份');
    }
    const extra: RawMap = {};
    extra['userCode'] = open;
    extra['tenantCode'] = 'S10113';
    extra['ignoreUserID'] = '1';
    const r: Object = await RepairApi.call('userauthlogin', extra);
    const m: RawMap = r as RawMap;
    const uid: number = RepairApi.num(m, 'user_id');
    if (uid <= 0) {
      throw new Error('身份读取失败，请重新绑定微生活');
    }
    RepairApi.userId = uid;
    return uid;
  }

  static cachedTypes(): RepairNode[] {
    return RepairApi.typeCache;
  }

  static cachedAreas(): RepairNode[] {
    return RepairApi.areaCache;
  }

  // 报修类别树（设备类故障 → 直饮水维修 / 学生区空调维修 …）
  static async types(): Promise<RepairNode[]> {
    if (RepairApi.typeCache.length > 0) {
      return RepairApi.typeCache;
    }
    await RepairApi.login();
    const extra: RawMap = {};
    extra['TypeCategoryID'] = '0';
    const r: Object = await RepairApi.call('gettypetree', extra);
    RepairApi.typeCache = RepairApi.toNodes(r);
    return RepairApi.typeCache;
  }

  // 区域树（狮子山校区 → 重德苑 → 重德苑1号）
  static async areas(): Promise<RepairNode[]> {
    if (RepairApi.areaCache.length > 0) {
      return RepairApi.areaCache;
    }
    await RepairApi.login();
    const r: Object = await RepairApi.call('getareatree', {});
    RepairApi.areaCache = RepairApi.toNodes(r);
    return RepairApi.areaCache;
  }

  static async orders(page: number, pageSize: number): Promise<RepairOrder[]> {
    await RepairApi.login();
    const extra: RawMap = {};
    extra['page'] = page.toString();
    extra['pageSize'] = pageSize.toString();
    const r: Object = await RepairApi.call('getstuservicelist', extra);
    if (!Array.isArray(r)) {
      return [];
    }
    const arr: Object[] = r as Object[];
    const out: RepairOrder[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      out.push(RepairApi.toOrder(arr[i] as RawMap));
    }
    return out;
  }

  static async detail(id: number): Promise<RepairDetail> {
    await RepairApi.login();
    const extra: RawMap = {};
    extra['ID'] = id.toString();
    extra['fromType'] = '1';
    const r: Object = await RepairApi.call('getservicedetail', extra);
    const m: RawMap = r as RawMap;
    const steps: RepairStep[] = [];
    const raw: Object | undefined = m['processList'];
    if (Array.isArray(raw)) {
      const a: Object[] = raw as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const p: RawMap = a[i] as RawMap;
        steps.push({
          name: RepairApi.str(p, 'name'),
          operator: RepairApi.str(p, 'operator'),
          time: RepairApi.str(p, 'time'),
          content: RepairApi.str(p, 'content')
        });
      }
    }
    const images: string[] = [];
    const imgs: Object | undefined = m['serviceImageList'];
    if (Array.isArray(imgs)) {
      const a: Object[] = imgs as Object[];
      for (let i: number = 0; i < a.length; i++) {
        let u: string = RepairApi.str(a[i] as RawMap, 'filePath');
        if (u.length === 0) {
          u = RepairApi.str(a[i] as RawMap, 'url');
        }
        if (u.length > 0) {
          images.push(u.startsWith('http://') ? 'https://' + u.substring(7) : u);
        }
      }
    }
    return {
      order: RepairApi.toOrder(m),
      steps: steps,
      images: images,
      reporter: RepairApi.str(m, 'addUserName'),
      createTime: RepairApi.str(m, 'createTime'),
      rated: RepairApi.bool(m, 'rated')
    };
  }

  // 现场照片上传：POST BASE+upload（multipart），字段 file / wxopenid / wxuserid / action=upload
  // 返回 {"Code":0,"Result":{"fileId":…,"filePath":…}}，fileId 拼进 saveservice 的 fileIds（逗号分隔）
  static async uploadPhoto(path: string, fileName: string): Promise<string> {
    await RepairApi.login();
    const open: string = RepairApi.openId();
    const req: http.HttpRequest = http.createHttp();
    const partFile: http.MultiFormData = {
      name: 'file',
      contentType: 'image/jpeg',
      remoteFileName: fileName,
      filePath: path
    };
    const parts: http.MultiFormData[] = [
      partFile,
      { name: 'wxopenid', contentType: 'text/plain', data: open },
      { name: 'wxuserid', contentType: 'text/plain', data: RepairApi.userId.toString() },
      { name: 'action', contentType: 'text/plain', data: 'upload' }
    ];
    try {
      const resp: http.HttpResponse = await req.request(BASE + 'upload', {
        method: http.RequestMethod.POST,
        header: { 'Accept': 'application/json' },
        multiFormDataList: parts,
        connectTimeout: 15000,
        readTimeout: 30000
      });
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('报修', 'upload → ' + resp.responseCode, body);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('图片上传失败（HTTP ' + resp.responseCode + '）');
      }
      const root: RawMap = JSON.parse(body) as RawMap;
      const code: number = RepairApi.num(root, 'Code');
      const r: Object | undefined = root['Result'];
      if (code !== 0 || r === undefined || r === null) {
        throw new Error('图片上传失败，换一张再试');
      }
      const fid: string = RepairApi.str(r as RawMap, 'fileId');
      if (fid.length === 0) {
        throw new Error('图片上传失败，换一张再试');
      }
      return fid;
    } finally {
      req.destroy();
    }
  }

  static async submit(typeId: string, typeName: string, typeCategoryId: string,
    areaId: string, areaName: string, address: string, content: string,
    name: string, phone: string, fileIds: string): Promise<void> {
    await RepairApi.login();
    const extra: RawMap = {};
    extra['TypeCategoryID'] = typeCategoryId;
    extra['ServiceTypeID'] = typeId;
    extra['ServiceTypeName'] = typeName;
    extra['RepairAreaID'] = areaId;
    extra['RepairAreaName'] = areaName;
    extra['AreaType'] = '1';
    extra['AreaTypeName'] = '';
    extra['Address'] = address;
    extra['ServiceContent'] = content;
    extra['AddCustomerName'] = name;
    extra['AddCustomerPhone'] = phone;
    extra['PayFeeAmount'] = '0';
    extra['PayFeeName'] = '';
    extra['PayCreateType'] = '0';
    extra['PaymentID'] = '0';
    extra['fileIds'] = fileIds;
    extra['mediaids'] = '';
    await RepairApi.call('saveservice', extra);
  }

  private static toNodes(r: Object): RepairNode[] {
    if (!Array.isArray(r)) {
      return [];
    }
    const arr: Object[] = r as Object[];
    const out: RepairNode[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      const n: RepairNode = RepairApi.toNode(arr[i] as RawMap);
      if (n.name.length > 0) {
        out.push(n);
      }
    }
    return out;
  }

  private static toNode(m: RawMap): RepairNode {
    const kids: RepairNode[] = [];
    const raw: Object | undefined = m['children'];
    if (Array.isArray(raw)) {
      const a: Object[] = raw as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const c: RepairNode = RepairApi.toNode(a[i] as RawMap);
        if (c.name.length > 0) {
          kids.push(c);
        }
      }
    }
    const id: string = RepairApi.str(m, 'id').length > 0
      ? RepairApi.str(m, 'id') : RepairApi.num(m, 'id').toString();
    return {
      id: id,
      name: RepairApi.str(m, 'name'),
      canSelect: RepairApi.bool(m, 'canSelect') || kids.length === 0,
      children: kids
    };
  }

  private static toOrder(m: RawMap): RepairOrder {
    const feeNum: number = RepairApi.num(m, 'fee');
    return {
      id: RepairApi.num(m, 'id'),
      number: RepairApi.str(m, 'number'),
      status: RepairApi.str(m, 'status'),
      statusDesc: RepairApi.str(m, 'statusDesc'),
      typeName: RepairApi.str(m, 'typeName'),
      areaName: RepairApi.str(m, 'areaName'),
      address: RepairApi.str(m, 'address'),
      content: RepairApi.str(m, 'content'),
      fee: feeNum > 0 ? feeNum.toString() : '',
      updateTime: RepairApi.str(m, 'updateTime'),
      closed: RepairApi.bool(m, 'closed')
    };
  }

  private static str(m: RawMap, k: string): string {
    const v: Object | undefined = m[k];
    if (typeof v === 'string') {
      return v as string;
    }
    if (typeof v === 'number') {
      return (v as number).toString();
    }
    return '';
  }

  private static num(m: RawMap, k: string): number {
    const v: Object | undefined = m[k];
    if (typeof v === 'number') {
      return v as number;
    }
    if (typeof v === 'string') {
      const n: number = parseInt(v as string);
      return isNaN(n) ? 0 : n;
    }
    return 0;
  }

  private static bool(m: RawMap, k: string): boolean {
    const v: Object | undefined = m[k];
    if (typeof v === 'boolean') {
      return v as boolean;
    }
    if (typeof v === 'string') {
      return (v as string) === 'true' || (v as string) === '1';
    }
    if (typeof v === 'number') {
      return (v as number) === 1;
    }
    return false;
  }
}
