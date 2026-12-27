import { http } from '@kit.NetworkKit';
import { DiagLog } from '../../common/DiagLog';
import { WslApi, WslSession } from './WslApi';

// 服务监督（后勤服务大厅的「服务监督」原生实现）。
//   BASE = https://bus-appointment-wap.sicnu.edu.cn/webapi/api/wechat/
//   每个动作都是 POST 表单：action=<动作>&wxopenid=<openid>&wxuserid=<用户id>&其余字段
//   先 userauthlogin 拿 user_id，再 gettypes / getservices / getservicedetail / postservice

const BASE: string = 'https://bus-appointment-wap.sicnu.edu.cn/webapi/api/wechat/';

export interface SupType {
  id: number;
  name: string;
  children: SupType[];
}

export interface SupPost {
  id: number;
  addTime: string;
  addUserName: string;
  avatar: string;
  content: string;
  topTypeName: string;
  typeName: string;
  category: string;
  status: number;
  statusDesc: string;
  commentCount: number;
  files: string[];
}

export interface SupReply {
  id: number;
  content: string;
  name: string;
  isAdmin: boolean;
  time: string;
}

export interface SupDetail {
  post: SupPost;
  replies: SupReply[];
}

type RawMap = Record<string, Object>;

export class SupervisionApi {
  private static userId: number = 0;

  static reset(): void {
    SupervisionApi.userId = 0;
  }

  private static openId(): string {
    const s: WslSession | null = WslApi.current();
    return s === null ? '' : s.userCode;
  }

  private static async call(action: string, extra: RawMap): Promise<Object> {
    const open: string = SupervisionApi.openId();
    if (open.length === 0) {
      throw new Error('还没有绑定微生活身份');
    }
    const req: http.HttpRequest = http.createHttp();
    let form: string = 'action=' + encodeURIComponent(action) +
      '&wxopenid=' + encodeURIComponent(open);
    if (SupervisionApi.userId > 0) {
      form += '&wxuserid=' + SupervisionApi.userId.toString();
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
        connectTimeout: 15000,
        readTimeout: 20000
      });
      const body: string = typeof resp.result === 'string' ? resp.result : '';
      DiagLog.addPage('服务监督', action + ' → ' + resp.responseCode, body);
      if (resp.responseCode < 200 || resp.responseCode >= 400) {
        throw new Error('HTTP ' + resp.responseCode);
      }
      const root: RawMap = JSON.parse(body) as RawMap;
      const code: number = SupervisionApi.num(root, 'Code');
      if (code !== 0 && code !== 200) {
        throw new Error(SupervisionApi.str(root, 'Msg').length > 0
          ? SupervisionApi.str(root, 'Msg') : '服务返回异常');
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

  // 拿 user_id（服务端用它认人）。失败直接抛，页面上给一句「身份读取失败」。
  static async login(): Promise<number> {
    if (SupervisionApi.userId > 0) {
      return SupervisionApi.userId;
    }
    const open: string = SupervisionApi.openId();
    if (open.length === 0) {
      throw new Error('还没有绑定微生活身份');
    }
    const extra: RawMap = {};
    extra['userCode'] = open;
    extra['tenantCode'] = 'S10113';
    extra['ignoreUserID'] = '1';
    const r: Object = await SupervisionApi.call('userauthlogin', extra);
    const m: RawMap = r as RawMap;
    const uid: number = SupervisionApi.num(m, 'user_id');
    if (uid <= 0) {
      throw new Error('身份读取失败，请重新绑定微生活');
    }
    SupervisionApi.userId = uid;
    return uid;
  }

  // 分类树：返回里有 id=0 的「全部」，还有个别空名字的脏数据，直接过滤掉
  static async types(): Promise<SupType[]> {
    await SupervisionApi.login();
    const r: Object = await SupervisionApi.call('gettypes', {});
    if (!Array.isArray(r)) {
      return [];
    }
    const arr: Object[] = r as Object[];
    const out: SupType[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      const t: SupType = SupervisionApi.toType(arr[i] as RawMap);
      // id=0 是服务端塞的「全部」，不是真分类；name 为空的也是脏数据
      if (t.name.length === 0 || t.id <= 0) {
        continue;
      }
      out.push(t);
    }
    return out;
  }

  private static toType(m: RawMap): SupType {
    const kids: SupType[] = [];
    const raw: Object | undefined = m['children'];
    if (Array.isArray(raw)) {
      const a: Object[] = raw as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const c: SupType = SupervisionApi.toType(a[i] as RawMap);
        if (c.name.length > 0) {
          kids.push(c);
        }
      }
    }
    return {
      id: SupervisionApi.num(m, 'id'),
      name: SupervisionApi.str(m, 'name'),
      children: kids
    };
  }

  static async posts(typeId: number, page: number, pageSize: number, mine: boolean): Promise<SupPost[]> {
    await SupervisionApi.login();
    const extra: RawMap = {};
    extra['serviceTypeID'] = typeId.toString();
    extra['page'] = page.toString();
    extra['pageSize'] = pageSize.toString();
    if (mine) {
      extra['IsMyPublish'] = '1';
    }
    const r: Object = await SupervisionApi.call('getservices', extra);
    if (!Array.isArray(r)) {
      return [];
    }
    const arr: Object[] = r as Object[];
    const out: SupPost[] = [];
    for (let i: number = 0; i < arr.length; i++) {
      out.push(SupervisionApi.toPost(arr[i] as RawMap));
    }
    return out;
  }

  private static toPost(m: RawMap): SupPost {
    return {
      id: SupervisionApi.num(m, 'id'),
      addTime: SupervisionApi.str(m, 'addTime'),
      addUserName: SupervisionApi.str(m, 'addUserName'),
      avatar: SupervisionApi.str(m, 'avatar'),
      content: SupervisionApi.str(m, 'content'),
      topTypeName: SupervisionApi.str(m, 'topTypeName'),
      typeName: SupervisionApi.str(m, 'typeName'),
      category: SupervisionApi.str(m, 'TypeCategoryName'),
      status: SupervisionApi.num(m, 'status'),
      statusDesc: SupervisionApi.str(m, 'statusDesc'),
      commentCount: SupervisionApi.num(m, 'commentCount'),
      files: SupervisionApi.strArr(m, 'fileList', 'filePath')
    };
  }

  static async detail(id: number): Promise<SupDetail> {
    await SupervisionApi.login();
    const extra: RawMap = {};
    extra['id'] = id.toString();
    const r: Object = await SupervisionApi.call('getservicedetail', extra);
    const m: RawMap = r as RawMap;
    const replies: SupReply[] = [];
    const raw: Object | undefined = m['processList'];
    if (Array.isArray(raw)) {
      const a: Object[] = raw as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const p: RawMap = a[i] as RawMap;
        replies.push({
          id: SupervisionApi.num(p, 'id'),
          content: SupervisionApi.str(p, 'content'),
          name: SupervisionApi.str(p, 'name'),
          isAdmin: SupervisionApi.bool(p, 'isAdmin'),
          time: SupervisionApi.str(p, 'time')
        });
      }
    }
    return { post: SupervisionApi.toPost(m), replies: replies };
  }

  static async publish(categoryId: number, typeId: number, secondId: number,
    content: string, anonymous: boolean): Promise<void> {
    await SupervisionApi.login();
    const extra: RawMap = {};
    extra['id'] = '0';
    extra['CategoryID'] = categoryId.toString();
    extra['typeId'] = typeId.toString();
    extra['secondTypeId'] = secondId.toString();
    extra['content'] = content;
    extra['mediaids'] = '';
    extra['IsAnonymous'] = anonymous ? 'true' : 'false';
    await SupervisionApi.call('postservice', extra);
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
      return (v as string) === 'true';
    }
    return false;
  }

  // fileList: [{filePath:"http://..."}] → 换成 https（页面是按 https 提供的）
  private static strArr(m: RawMap, key: string, itemKey: string): string[] {
    const raw: Object | undefined = m[key];
    if (!Array.isArray(raw)) {
      return [];
    }
    const a: Object[] = raw as Object[];
    const out: string[] = [];
    for (let i: number = 0; i < a.length; i++) {
      const u: string = SupervisionApi.str(a[i] as RawMap, itemKey);
      if (u.length > 0) {
        out.push(u.startsWith('http://') ? 'https://' + u.substring(7) : u);
      }
    }
    return out;
  }
}
