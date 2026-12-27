import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { common, Want } from '@kit.AbilityKit';
import { http } from '@kit.NetworkKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppState } from '../common/AppState';
import { AppConst } from '../common/AppConst';
import { AuthSystem } from '../core/auth/AuthSystem';
import { CasSession } from '../core/auth/CasSession';
import { Theme } from '../common/ThemeModel';
import { DiagLog } from '../common/DiagLog';
import { topInset } from '../common/Insets';
import { CAPTCHA_SLIDER_FIX_JS } from '../common/CaptchaFix';

const TAG: string = 'ScnuJw';
const DOMAIN: number = 0x0000;
const LOAD_TIMEOUT_MS: number = 20000;
const PROBE_TIMEOUT_MS: number = 8000;

function casLoginUrl(): string {
  return CasSession.loginUrl(AuthSystem.ZF);
}

// 顶部让位统一由 common/Insets 提供

// CAS 与双因子认证页。只做 URL 拦截判定，不注入读取表单或页面原文的 JS。
@Component
export struct CasWebPage {
  @StorageLink('isDark') isDark: boolean = false;
  @State progress: number = 0;
  @State hint: string = '请在官方页面完成登录';
  // 顶部偏移由 Index 统一量好（见 Index.measureTop）
  @StorageLink('topPad') safeTop: number = 0;
  @State stage: 'loading' | 'ok' | 'error' = 'loading';
  @State errorText: string = '';
  @State lastUrl: string = casLoginUrl();
  controller: webview.WebviewController = new webview.WebviewController();
  onSuccess: () => void = () => {};
  onCancel: () => void = () => {};
  private watchdog: number = -1;
  private finishing: boolean = false;
  // 登录落地后还要在这个 WebView 里各走一次子系统的 SSO 落地：
  // 只同步 Cookie 是不够的 —— 统一认证只给 CAS 域签了票，课表(jwcxk)与学工(zhxg)
  // 各自还要拿一次 ticket 才会种下「已登录」的会话。不做这一步，登录后
  // 课表侧永远是那张 6923 字节的「登入页面」，三个功能集体失效。
  private needLand: boolean = false;
  private landQueue: string[] = [];
  private landPending: boolean = false;

  aboutToAppear(): void {
    // 调试开关是 WebviewController 的静态能力，不是 Web 组件属性。
    try {
      webview.WebviewController.setWebDebuggingAccess(true);
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'setWebDebuggingAccess failed');
    }
    // 顶部偏移由 Index 统一量好写进 AppStorage，这里不再自己读安全区
    this.startWatchdog();
    this.probe();
  }

  aboutToDisappear(): void {
    if (this.watchdog >= 0) {
      clearTimeout(this.watchdog);
      this.watchdog = -1;
    }
  }

  private startWatchdog(): void {
    if (this.watchdog >= 0) {
      clearTimeout(this.watchdog);
    }
    this.watchdog = setTimeout((): void => {
      if (this.stage === 'loading') {
        hilog.warn(DOMAIN, TAG, '%{public}s', 'CAS page load watchdog timed out');
        this.fail('页面加载超时（' + (LOAD_TIMEOUT_MS / 1000) + ' 秒无响应）。\n' +
          '多为无法连接校园网 / 学校 VPN，或认证服务器繁忙。请确认网络后重试。');
      }
    }, LOAD_TIMEOUT_MS);
  }

  // 轻量连通性自检：用 http 模块快速判断能否触达认证服务器，失败立即给出明确提示。
  private probe(): void {
    try {
      const req = http.createHttp();
      req.request(AppConst.CAS_ORIGIN + '/authserver/login', {
        method: http.RequestMethod.GET,
        connectTimeout: PROBE_TIMEOUT_MS,
        readTimeout: PROBE_TIMEOUT_MS,
        usingCache: false
      }).then((resp: http.HttpResponse): void => {
        hilog.info(DOMAIN, TAG, '%{public}s %{public}d', 'CAS probe code=', resp.responseCode);
        req.destroy();
      }).catch((err: BusinessError): void => {
        const msg: string = err.message.length > 0 ? err.message : ('错误码 ' + err.code);
        hilog.warn(DOMAIN, TAG, '%{public}s %{public}s', 'CAS probe failed:', msg);
        if (this.stage === 'loading') {
          this.fail('无法连接认证服务器（' + msg + '）。\n' +
            '请确认：① 手机已连接校园网或学校 VPN；② 系统时间正确（影响 HTTPS 证书）；③ 服务器当前可用。');
        }
        req.destroy();
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'CAS probe threw');
    }
  }

  // 登录完成：把 WebView 的 Cookie 罐整体回灌到应用侧（四个域各同步一次），
  // 再标记会话有效并回调。落地页刚回来时 Set-Cookie 可能还没落盘，故做两拍同步。
  // 登录落地后，再在这个 WebView 里各走一次子系统 SSO 落地，再统一回灌 Cookie。
  // 只同步 Cookie 是不够的：统一认证只给 CAS 域签了票，课表(jwcxk)与学工(zhxg)
  // 还要各拿一次 ticket 才会种下「已登录」会话 —— 少了这一步，登录之后
  // 课表侧依旧回 6923 字节的「登入页面」，教室占用 / 班级课表 / 空闲教室集体失效。
  private startLanding(): void {
    this.landQueue = [
      AppConst.JWCXK_ORIGIN + '/student/sso/login',
      AppConst.ZHXG_ORIGIN + '/callback/edu/'
    ];
    this.landNext();
  }

  private landNext(): void {
    if (this.landQueue.length === 0) {
      this.completeLogin();
      return;
    }
    const url: string = this.landQueue[0];
    this.landQueue = this.landQueue.slice(1);
    this.landPending = true;
    this.hint = '正在建立课表 / 学工会话…';
    DiagLog.add('CAS', '子系统落地 ' + url);
    try {
      this.controller.loadUrl(url);
    } catch (e) {
      this.completeLogin();
    }
  }

  private completeLogin(): void {
    if (this.finishing) {
      return;
    }
    this.finishing = true;
    this.stage = 'ok';
    this.hint = '登录成功，正在同步会话…';
    if (this.watchdog >= 0) {
      clearTimeout(this.watchdog);
      this.watchdog = -1;
    }
    const origins: string[] = [
      AppConst.CAS_ORIGIN,
      // 只按域名根路径 fetchCookieSync 取不到它（路径不匹配）。图书馆自动换票
      // 一直报「没有 CASTGC」就是这个漏的，必须按 /authserver/ 再取一次。
      AppConst.CAS_ORIGIN + '/authserver/',
      AppConst.ZF_ORIGIN, AppConst.JWCXK_ORIGIN, AppConst.ZHXG_ORIGIN,
      AppConst.JWCXK_ORIGIN + '/student/', AppConst.JWCXK_ORIGIN + '/student/home'
    ];
    setTimeout((): void => {
      this.syncCookies(origins).then((): void => {
        setTimeout((): void => {
          this.syncCookies(origins).then((): void => {
            AppState.get().session.markInteractiveSuccess();
            hilog.info(DOMAIN, TAG, '%{public}s', 'login complete, cookies synced');
            DiagLog.add('CAS', '统一身份认证落地，四域 Cookie 已同步');
            this.onSuccess();
          });
        }, 320);
      });
    }, 420);
  }

  private async syncCookies(origins: string[]): Promise<void> {
    for (let i: number = 0; i < origins.length; i++) {
      await AppState.get().webBridge.syncFromWeb(origins[i]);
    }
  }

  private fail(msg: string): void {
    if (this.finishing) {
      return;
    }
    this.stage = 'error';
    this.errorText = msg;
    this.hint = '加载失败';
    if (this.watchdog >= 0) {
      clearTimeout(this.watchdog);
      this.watchdog = -1;
    }
  }

  private reload(): void {
    this.stage = 'loading';
    this.errorText = '';
    this.progress = 0;
    this.hint = '正在重新连接认证服务器…';
    this.lastUrl = casLoginUrl();
    this.startWatchdog();
    try {
      this.controller.loadUrl(this.lastUrl);
    } catch (e) {
      this.controller.refresh();
    }
  }

  // 系统浏览器兜底：用于验证页面是否能在真实浏览器打开（诊断用，不会回写票据到 App）。
  private openInBrowser(): void {
    try {
      const ctx = getContext(this) as common.UIAbilityContext;
      const want: Want = {
        action: 'ohos.want.action.viewData',
        uri: this.lastUrl
      };
      ctx.startAbility(want).catch((): void => {
        hilog.warn(DOMAIN, TAG, '%{public}s', 'open browser failed');
      });
    } catch (e) {
      hilog.warn(DOMAIN, TAG, '%{public}s', 'open browser threw');
    }
  }

  build() {
    Column() {
      Row() {
        Text('取消')
          .fontSize(14)
          .fontColor(Theme.of(this.isDark).primary)
          .padding({ left: 16, right: 16, top: 12, bottom: 12 })
          .onClick((): void => { this.onCancel(); })
        Text('统一身份认证')
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
          .fontColor(Theme.of(this.isDark).textPrimary)
        Text(this.stage === 'error' ? '重试' : '')
          .fontSize(14)
          .fontColor(Theme.of(this.isDark).primary)
          .padding({ left: 16, right: 16, top: 12, bottom: 12 })
          .onClick((): void => { if (this.stage === 'error') { this.reload(); } })
      }
      .width('100%')
      .padding({ top: topInset(this.safeTop) })
      .backgroundColor(Theme.of(this.isDark).bg)

      Progress({ value: this.progress, total: 100, type: ProgressType.Linear })
        .width('100%')
        .height(2)
        .color(Theme.of(this.isDark).primary)
        .visibility(this.progress < 100 && this.stage !== 'error' ? Visibility.Visible : Visibility.None)

      Text(this.hint)
        .fontSize(12)
        .fontColor(Theme.of(this.isDark).textSecondary)
        .padding({ left: 16, right: 16, top: 8, bottom: 8 })

      Stack() {
        Web({
          src: casLoginUrl(),
          controller: this.controller
        })
          .width('100%')
          .height('100%')
          .javaScriptAccess(true)
          .domStorageAccess(true)
          .mixedMode(MixedMode.All)
          .userAgent(AppConst.UA_MOBILE)
          .onProgressChange((event: OnProgressChangeEvent): void => {
            this.progress = event.newProgress;
          })
          .onPageBegin((event: OnPageBeginEvent): void => {
            hilog.info(DOMAIN, TAG, '%{public}s %{public}s', 'CAS onPageBegin:', event.url);
            this.lastUrl = event.url;
            if (this.finishing) {
              return;
            }
            this.stage = 'loading';
            this.hint = '正在加载认证页面…';
            this.progress = 10;
          })
          .onPageEnd((event: OnPageEndEvent): void => {
            hilog.info(DOMAIN, TAG, '%{public}s %{public}s', 'CAS onPageEnd:', event.url);
            this.lastUrl = event.url;
            // 学校的滑块验证码只认 touchmove，鸿蒙 WebView 的触摸序列取不到 touches，
            // 补一层触摸→鼠标的桥，不然验证弹层永远拖不动、登录提交不了。
            this.controller.runJavaScript(CAPTCHA_SLIDER_FIX_JS).catch((): void => {});
            // 子系统落地这一跳：只在整条重定向链跑完之后再前进一格。
            if (this.landPending) {
              this.landPending = false;
              setTimeout((): void => { this.landNext(); }, 320);
              return;
            }
            // 正方落地页已加载完 → 开始串课表 / 学工落地。
            if (this.needLand && !this.finishing) {
              this.needLand = false;
              setTimeout((): void => { this.startLanding(); }, 420);
              return;
            }
            if (this.finishing) {
              return;
            }
            this.progress = 100;
            this.stage = 'ok';
            if (event.url.indexOf('reAuthCheck') >= 0) {
              // 账号密码通过后，非可信设备还要过多因子认证，登录并没有完成。
              this.hint = '需要二次验证：请完成短信或企业微信验证';
            } else {
              this.hint = '请在官方页面完成登录';
            }
          })
          .onErrorReceive((event: OnErrorReceiveEvent): void => {
            const info: string = event.error.getErrorInfo();
            const code: number = event.error.getErrorCode();
            hilog.error(DOMAIN, TAG, '%{public}s %{public}d %{public}s', 'CAS onErrorReceive code=', code, info);
            this.fail('页面加载出错（错误码 ' + code + '）：\n' + info +
              '\n\n多为网络不可达或证书问题。请确认已连接校园网 / 学校 VPN。');
          })
          .onHttpErrorReceive((event: OnHttpErrorReceiveEvent): void => {
            const code: number = event.response.getResponseCode();
            hilog.error(DOMAIN, TAG, '%{public}s %{public}d', 'CAS onHttpErrorReceive code=', code);
            if (code >= 500) {
              this.fail('认证服务器返回错误（HTTP ' + code + '），服务器可能暂时不可用，请稍后重试。');
            }
          })
          .onRenderExited((event: OnRenderExitedEvent): void => {
            hilog.error(DOMAIN, TAG, '%{public}s %{public}s', 'CAS onRenderExited reason=', String(event.renderExitReason));
            this.fail('页面渲染进程异常退出（reason=' + String(event.renderExitReason) + '）。请重试。');
          })
          .onSslErrorEvent((event: SslErrorEvent): void => {
            hilog.error(DOMAIN, TAG, '%{public}s', 'CAS onSslError');
            // 出于安全不自动放行；显式取消避免请求无限挂起。
            event.handler.handleCancel();
            if (this.stage === 'loading') {
              this.fail('SSL 证书校验失败。\n' +
                '请确认系统时间正确，且网络未被代理 / 中间人拦截。');
            }
          })
          .onLoadIntercept((event: OnLoadInterceptEvent): boolean => {
            const url: string = event.data.getRequestUrl();
            hilog.info(DOMAIN, TAG, '%{public}s %{public}s', 'CAS intercept:', url);
            if (CasSession.landed(url)) {
              const sid: string = CasSession.extractSid(url);
              if (sid.length > 0) {
                AppState.get().session.setZfSid(sid);
              }
              hilog.info(DOMAIN, TAG, '%{public}s %{public}s', 'CAS landed, sid=',
                sid.length > 0 ? 'captured' : 'none');
              // 放行落地页：这一跳的响应才把正方 ASP.NET_SessionId 写进 WebView Cookie 罐，
              // 拦掉它会导致后续所有 ?sid= 页面请求都判「登录已超时」。
              // 落地页自己加载完（onPageEnd）之后再串子系统落地，不能在这里直接跳走。
              this.needLand = true;
              this.hint = '登录成功，正在同步会话…';
              return false;
            }
            if (CasSession.needsMfa(url)) {
              this.hint = '请完成双因子验证';
            }
            return false;
          })

        if (this.stage === 'error') {
          Column({ space: 16 }) {
            Text('无法加载登录页')
              .fontSize(18)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.of(this.isDark).textPrimary)
            Text(this.errorText)
              .fontSize(13)
              .fontColor(Theme.of(this.isDark).textSecondary)
              .textAlign(TextAlign.Start)
            Button('重试', { type: ButtonType.Capsule })
              .width('80%')
              .backgroundColor(Theme.of(this.isDark).primary)
              .fontColor('#FFFFFF')
              .onClick((): void => { this.reload(); })
            Button('在系统浏览器打开', { type: ButtonType.Capsule })
              .width('80%')
              .backgroundColor(Theme.of(this.isDark).surfaceAlt)
              .fontColor(Theme.of(this.isDark).textPrimary)
              .onClick((): void => { this.openInBrowser(); })
            Button('取消', { type: ButtonType.Capsule })
              .width('80%')
              .backgroundColor(Theme.of(this.isDark).surfaceAlt)
              .fontColor(Theme.of(this.isDark).textSecondary)
              .onClick((): void => { this.onCancel(); })
          }
          .width('100%')
          .height('100%')
          .padding(24)
          .alignItems(HorizontalAlign.Center)
          .justifyContent(FlexAlign.Center)
          .backgroundColor(Theme.of(this.isDark).bg)
        }
      }
      .width('100%')
      .layoutWeight(1)
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.isDark).bg)
  }
}
