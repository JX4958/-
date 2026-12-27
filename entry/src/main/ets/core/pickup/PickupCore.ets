import { Prefs } from '../../common/Prefs';

//   PickupSites：菜鸟身份码 / 京东身份码 / 淘宝身份码 / 顺丰登录与运单列表 / 拼多多 scheme
//   PickupCodeScreen：身份码页文案「20 分钟内有效，请勿分享」「放大查看」「横屏出示」
//   PickupCodeExtractor：取件码 / 驿站 / 货架 / 运单号的正则

export class PickupSites {
  static readonly CAINIAO_ID: string = 'https://page.cainiao.com/cn-app-web/identity-code/index.html';
  static readonly CAINIAO_HOME: string = 'https://page.cainiao.com/';
  static readonly JD_ID: string = 'https://convenient-h5.jd.com/identityCode?channel=xueshengjirukou';
  static readonly JD_SCANNED: string = 'https://kd.jd.com/express/scannedCopies?lang=zh-CN';
  static readonly TAOBAO_ID: string =
    'https://pages-fast.m.taobao.com/wow/z/uniapp/1100410/last-mile-fe/m-end-identity-code/home';
  static readonly TAOBAO_ID_ALT: string =
    'https://pages-fast.m.taobao.com/wow/z/uniapp/1011717/last-mile-fe/end-collect-platform/identity-code';
  static readonly TAOBAO_AUTH: string =
    'https://market.m.taobao.com/app/cn-yz/multi-activity/authCode.html?bizEntry=ALIPAY_GUOGUO';
  static readonly SF_HOME: string = 'https://mcs-mimp-web.sf-express.com';
  static readonly SF_LOGIN: string = 'https://mcs-mimp-web.sf-express.com/login';
  static readonly SF_WAYBILLS: string = 'https://www.sf-express.com/chn/sc/waybill/list';
  static readonly PDD_SCHEME: string = 'pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE';
  static readonly JD_SCHEME_HEAD: string = 'openapp.jdmobile://virtual?params=';
}

export class PickupTab {
  static readonly PARCEL: string = 'parcel';
  static readonly CODE: string = 'code';
}

export class PickupKind {
  static readonly CAINIAO: string = 'cainiao';
  static readonly JD: string = 'jd';
  static readonly TAOBAO: string = 'taobao';
  static readonly SF: string = 'sf';
  static readonly PDD: string = 'pdd';
}

export interface PickupLabeled {
  key: string;
  label: string;
}

export interface Parcel {
  company: string;
  code: string;
  station: string;
  shelf: string;
  waybill: string;
  arrival: string;
}

export function pickupKinds(): PickupLabeled[] {
  return [
    { key: PickupKind.JD, label: '京东' },
    { key: PickupKind.TAOBAO, label: '淘宝' },
    { key: PickupKind.SF, label: '顺丰' },
    { key: PickupKind.PDD, label: '拼多多' }
  ];
}

export function pickupLabel(kind: string): string {
  const list: PickupLabeled[] = pickupKinds();
  for (let i: number = 0; i < list.length; i++) {
    if (list[i].key === kind) {
      return list[i].label;
    }
  }
  return '快递';
}

export function pickupIdentityUrl(kind: string): string {
  if (kind === PickupKind.JD) {
    return PickupSites.JD_ID;
  }
  if (kind === PickupKind.TAOBAO) {
    return PickupSites.TAOBAO_ID;
  }
  if (kind === PickupKind.SF) {
    return PickupSites.SF_HOME;
  }
  return PickupSites.CAINIAO_ID;
}

export function pickupListUrl(kind: string): string {
  if (kind === PickupKind.JD) {
    return PickupSites.JD_SCANNED;
  }
  if (kind === PickupKind.SF) {
    return PickupSites.SF_WAYBILLS;
  }
  return PickupSites.CAINIAO_HOME;
}

//   取件码  (?:取件码|提货码|取货码|取件密码|开箱码|凭码)[:：\s]*([A-Za-z0-9-]{3,16})
//   驿站    [\u4e00-\u9fa5A-Za-z0-9（）()·\-]{2,24}(?:驿站|服务站|快递站|自提点)
//   货架    (?:货架|架位|号架)[:：]?\s*([A-Za-z0-9\-]{1,10})
//   运单    SF\d{10,15} / JD 前缀 / 纯 10 位以上数字
// 返回 JSON 文本，宿侧再解析（runJavaScript 返回的是 JSON 序列化值，这里统一给字符串）。
export function pickupExtractScript(): string {
  return '(function(){try{' +
    'var out=[];var seen={};' +
    'var body=(document.body?document.body.innerText:\'\')||\'\';' +
    'var text=body.replace(/\\u00a0/g,\' \');' +
    'var lines=text.split(/\\n+/);' +
    'var stationAll=text.match(/[\\u4e00-\\u9fa5A-Za-z0-9（）()·\\-]{2,24}(?:驿站|服务站|快递站|自提点)/);' +
    'var station=stationAll?stationAll[0]:\'\';' +
    'var codeRe=/(?:取件码|提货码|取货码|取件密码|开箱码|凭码)[:：\\s]*([A-Za-z0-9-]{3,16})/;' +
    'var shelfRe=/(?:货架|架位|号架)[:：]?\\s*([A-Za-z0-9\\-]{1,10})/;' +
    'var wayRe=/((?:SF|JD|YT|ZT|ST|YD|JT|EMS)[A-Z]{0,3}\\d{8,}|\\d{10,})/;' +
    'for(var i=0;i<lines.length;i++){' +
    '  var line=(lines[i]||\'\').trim();' +
    '  if(!line||line.length>160){continue;}' +
    '  var m=line.match(codeRe);' +
    '  if(!m){continue;}' +
    '  var code=m[1];' +
    '  if(seen[code]){continue;}' +
    '  seen[code]=1;' +
    '  var w=line.match(wayRe);' +
    '  var sh=line.match(shelfRe);' +
    '  var st=line.match(/[\\u4e00-\\u9fa5A-Za-z0-9（）()·\\-]{2,24}(?:驿站|服务站|快递站|自提点)/);' +
    '  var ar=line.match(/(?:今日|今天|昨日|昨天|\\d{1,2}月\\d{1,2}日)\\s*(?:\\d{1,2}[:：]\\d{2})?\\s*到站/);' +
    '  out.push({code:code,station:(st?st[0]:station),shelf:(sh?sh[1]:\'\'),waybill:(w?w[0]:\'\'),arrival:(ar?ar[0]:\'\'),raw:line.slice(0,140)});' +
    '}' +
    'var res=JSON.stringify({items:out.slice(0,20),station:station,hasCode:out.length>0,' +
    '  loginVisible:/登录|立即登录|扫码登录/.test(text)});' +
    'window.__pickupProbe=res;return "ok";' +
    '}catch(e){window.__pickupProbe=JSON.stringify({items:[],station:"",hasCode:false,' +
    '  loginVisible:false,err:String(e)});return "err";}})();';
}

// 这里保留同名字段，值存成一条 JSON 字符串（Prefs 只支持布尔/字符串）。
export class PickupCache {
  static readonly KEY_HEAD: string = 'pickup_cache_';

  static key(kind: string): string {
    return PickupCache.KEY_HEAD + kind;
  }

  static load(kind: string): Parcel[] {
    const raw: string = Prefs.getString(PickupCache.key(kind), '');
    if (raw.length === 0) {
      return [];
    }
    return PickupCache.decode(raw);
  }

  static stamp(kind: string): number {
    return Prefs.getNumber(PickupCache.key(kind) + '_at', 0);
  }

  static save(kind: string, items: Parcel[]): void {
    Prefs.setString(PickupCache.key(kind), PickupCache.encode(items));
    Prefs.setNumber(PickupCache.key(kind) + '_at', Date.now());
  }

  static clear(kind: string): void {
    Prefs.setString(PickupCache.key(kind), '');
    Prefs.setNumber(PickupCache.key(kind) + '_at', 0);
  }

  // 逐行存：字段用 \u0001 分隔，行用 \n。不做 JSON —— 字段里全是取件码/驿站名，
  // 走字符串拼接不会引入转义问题，也不用把 JsonUtil 撑成通用序列化器。
  static encode(items: Parcel[]): string {
    const lines: string[] = [];
    for (let i: number = 0; i < items.length; i++) {
      const p: Parcel = items[i];
      lines.push([p.company, p.code, p.station, p.shelf, p.waybill, p.arrival].join('\u0001'));
    }
    return lines.join('\n');
  }

  static decode(raw: string): Parcel[] {
    const out: Parcel[] = [];
    const lines: string[] = raw.split('\n');
    for (let i: number = 0; i < lines.length; i++) {
      const line: string = lines[i];
      if (line.length === 0) {
        continue;
      }
      const f: string[] = line.split('\u0001');
      if (f.length < 6) {
        continue;
      }
      out.push({
        company: f[0], code: f[1], station: f[2], shelf: f[3], waybill: f[4], arrival: f[5]
      });
    }
    return out;
  }

  // 首页「待取件 N」用的合计数
  static pendingCount(): number {
    let n: number = 0;
    const kinds: string[] = [PickupKind.CAINIAO, PickupKind.JD, PickupKind.SF];
    for (let i: number = 0; i < kinds.length; i++) {
      n += PickupCache.load(kinds[i]).length;
    }
    return n;
  }

  static anyStamp(): number {
    let at: number = 0;
    const kinds: string[] = [PickupKind.CAINIAO, PickupKind.JD, PickupKind.SF];
    for (let i: number = 0; i < kinds.length; i++) {
      const s: number = PickupCache.stamp(kinds[i]);
      if (s > at) {
        at = s;
      }
    }
    return at;
  }
}
