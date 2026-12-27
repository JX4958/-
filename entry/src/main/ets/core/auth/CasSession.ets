import { AppConst } from '../../common/AppConst';
import { AuthSystem, TicketResult, TicketState, serviceFor } from './AuthSystem';

export class CasSession {
  static loginUrl(system: AuthSystem): string {
    return AppConst.CAS_ORIGIN + '/authserver/login?service=' +
      encodeURIComponent(serviceFor(system));
  }

  // 交互式登录成功：Web 组件 onUrlLoadIntercept 拿到每跳 URL，用 URL 判定即可。
  static landed(url: string): boolean {
    if (url.indexOf('Index.aspx?sid=') >= 0 || url.indexOf('index.aspx?sid=') >= 0) {
      return /[Ii]ndex\.aspx\?sid=([0-9A-Fa-f]+)/.test(url);
    }
    if (url.indexOf('jwcxk.sicnu.edu.cn') >= 0) {
      return CasSession.pathOf(url) === '/student/home' ||
        CasSession.pathOf(url) === '/student/home/';
    }
    if (url.indexOf(AppConst.BLOCKED_HOST) >= 0) {
      const p: string = CasSession.pathOf(url);
      return p.startsWith('/edu/') && !p.startsWith('/edu/api/');
    }
    return false;
  }

  static extractSid(url: string): string {
    const m: RegExpMatchArray | null = url.match(/[Ii]ndex\.aspx\?sid=([0-9A-Fa-f]+)/);
    return m === null ? '' : m[1];
  }

  private static pathOf(url: string): string {
    const s: string = url.replace(/^[a-zA-Z]+:\/\//, '');
    const slash: number = s.indexOf('/');
    if (slash < 0) {
      return '/';
    }
    const q: number = s.indexOf('?', slash);
    return q < 0 ? s.substring(slash) : s.substring(slash, q);
  }

  static isCasLoginPage(url: string): boolean {
    return url.indexOf('/authserver/login') >= 0;
  }

  static needsMfa(bodyOrUrl: string): boolean {
    return bodyOrUrl.indexOf('mfa') >= 0 || bodyOrUrl.indexOf('二次验证') >= 0 ||
      bodyOrUrl.indexOf('动态口令') >= 0;
  }

  static classify(url: string, hasCastgc: boolean): TicketResult {
    if (CasSession.landed(url)) {
      return { state: TicketState.Ticket, ticket: CasSession.extractSid(url), detail: '' };
    }
    if (CasSession.needsMfa(url)) {
      return { state: TicketState.NeedMfa, ticket: '', detail: '需要完成双因子验证' };
    }
    if (CasSession.isCasLoginPage(url) || !hasCastgc) {
      return { state: TicketState.NeedPassword, ticket: '', detail: '需要重新登录' };
    }
    return { state: TicketState.Transient, ticket: '', detail: '暂时无法换取票据' };
  }
}
