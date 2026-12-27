import { AppConst } from '../../common/AppConst';

export enum AuthSystem {
  ZF = 'ZF',
  JWCXK = 'JWCXK',
  ZHXG = 'ZHXG'
}

export interface ProbeTarget {
  system: AuthSystem;
  url: string;
}

// 每个子系统只探一个「一定能区分登录态」的地址。
// 于是应用始终自认为「已登录」，实际所有数据请求拿到的都是登录页 —— 课表永远空着。
export function probeTargets(): ProbeTarget[] {
  const zf: string = AppConst.ZF_ORIGIN;
  const jw: string = AppConst.JWCXK_ORIGIN;
  const zh: string = AppConst.ZHXG_ORIGIN;
  const out: ProbeTarget[] = [];
  out.push({ system: AuthSystem.ZF, url: zf + '/' });
  out.push({ system: AuthSystem.JWCXK, url: jw + '/student/for-std/course-table' });
  out.push({ system: AuthSystem.ZHXG, url: zh + '/edu/' });
  return out;
}

export function serviceFor(system: AuthSystem): string {
  if (system === AuthSystem.ZF) {
    return AppConst.SERVICE_ZF;
  }
  if (system === AuthSystem.JWCXK) {
    return AppConst.SERVICE_JWCXK;
  }
  return AppConst.SERVICE_ZHXG;
}

export enum TicketState {
  Ticket = 'Ticket',
  NeedMfa = 'NeedMfa',
  NeedPassword = 'NeedPassword',
  Transient = 'Transient'
}

export interface TicketResult {
  state: TicketState;
  ticket: string;
  detail: string;
}
