import { webview } from '@kit.ArkWeb';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { util } from '@kit.ArkTS';
import { AppState } from '../common/AppState';
import { AppConst } from '../common/AppConst';
import { Theme } from '../common/ThemeModel';
import { JwRepository } from '../core/jw/JwRepository';
import { JwcxkApi } from '../core/jwcxk/JwcxkApi';
import { AuthSystem } from '../core/auth/AuthSystem';
import { ScheduleResult } from '../core/jwcxk/ScheduleParser';
import { DiagLog } from '../common/DiagLog';
import { topInset } from '../common/Insets';
import { CAPTCHA_SLIDER_FIX_JS } from '../common/CaptchaFix';

const TAG: string = 'ScnuJw';
const DOMAIN: number = 0x0000;

// 课表系统(jwcxk/树维 EAMS) 的 SSO 落地页。
// jwcxk 的会话只活在 WebView 里，必须让 WebView 真走完一次 SSO；随后不要再用
// 应用侧 HTTP 去取课表（重走 SSO 缺 authserver 票据，服务端一律弹回登录页 ——
// 这就是「未找到可用学期」的根因），而是直接在已认证的页面上下文里 fetch
// （rawfile/jwcxk_grab.js），把学期列表 / 当前周 / print-data 一次取齐。
@Component
export struct JwcxkWebPage {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('topPad') safeTop: number = 0;
  @State hint: string = '正在进入课表系统…';
  @State failed: boolean = false;
  // 只有静默复用失败（票据真过期）才把 WebView 指到登录页，避免已登录的人再看到一次登录表单。
  @State webSrc: string = '';
  controller: webview.WebviewController = new webview.WebviewController();
  onDone: () => void = (): void => {};
  onCancel: () => void = (): void => {};
  private finished: boolean = false;

  aboutToAppear(): void {
    this.reuseSession();
  }

  // 先拿应用侧已有的统一认证票据去静默换票并直取课表：
  // 用户在「我的」里认证过就不该在这里再登一次。
  private async reuseSession(): Promise<void> {
    this.hint = '正在复用统一身份认证会话…';
    this.failed = false;
    const session = AppState.get().session;
    try {
      const r0: ScheduleResult = await JwcxkApi.fetch();
      await JwRepository.applySchedule(r0);
      AppStorage.setOrCreate<number>('scheduleRev',
        (AppStorage.get<number>('scheduleRev') ?? 0) + 1);
      DiagLog.add('课表SSO', '会话仍有效，直接取到课表');
      this.notifyDone();
      return;
    } catch (e) {
      DiagLog.add('课表SSO', '直连未通过：' + ((e instanceof Error) ? e.message : ''));
    }
    // ② 拿应用侧已有的统一认证票据静默换票，再取一次
    try {
      const ok: boolean = await session.silentSso(AuthSystem.JWCXK);
      if (ok) {
        session.markSilentSuccess(AuthSystem.JWCXK);
        const r: ScheduleResult = await JwcxkApi.fetch();
        await JwRepository.applySchedule(r);
        AppStorage.setOrCreate<number>('scheduleRev',
          (AppStorage.get<number>('scheduleRev') ?? 0) + 1);
        DiagLog.add('课表SSO', '静默换票成功，直接复用统一认证会话');
        this.notifyDone();
        return;
      }
      DiagLog.add('课表SSO', '静默换票未通过，需要页内登录');
    } catch (e) {
      DiagLog.add('课表SSO', '静默复用失败：' + ((e instanceof Error) ? e.message : ''));
    }
    if (this.finished) {
      return;
    }
    this.hint = '请在此完成统一身份认证登录';
    this.webSrc = this.loginUrl();
  }

  private loginUrl(): string {
    return AppConst.JWCXK_ORIGIN + '/student/sso/login';
  }

  private static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, ms);
    });
  }

  // 抓取脚本放在 rawfile 里，改脚本不用动 ArkTS 字符串拼接。
  private grabScript(): string {
    try {
      const ctx: Context = getContext(this) as Context;
      const bytes: Uint8Array = ctx.resourceManager.getRawFileContentSync('jwcxk_grab.js');
      const dec: util.TextDecoder = util.TextDecoder.create('utf-8');
      return dec.decodeToString(bytes);
    } catch (e) {
      DiagLog.add('课表SSO', '抓取脚本读取失败：' + ((e instanceof Error) ? e.message : ''));
      return '';
    }
  }

  private async grab(): Promise<string> {
    const js: string = this.grabScript();
    if (js.length === 0) {
      return '';
    }
    try {
      await this.controller.runJavaScript(js);
    } catch (e) {
      DiagLog.add('课表SSO', '抓取脚本执行失败：' + ((e instanceof Error) ? e.message : ''));
      return '';
    }
    // 脚本内部有 4 次串行 fetch（最长的一次是 128KB 的 print-data），留足 20 秒。
    for (let i: number = 0; i < 40; i++) {
      await JwcxkWebPage.sleep(500);
      try {
        const r: string = await this.controller.runJavaScript('window.__jwGrab || ""');
        if (typeof r === 'string' && r.length > 2) {
          return r;
        }
      } catch (e) {
        // 页面正在跳转时会短暂报错，继续等下一次。
      }
    }
    return '';
  }

  // 登录完成后回到上层页面：先把「课表登录完成」的计数器 +1，
  // 三个依赖 jwcxk 的二级页会在 @Watch 里自动重取，不用用户退出重进。
  private notifyDone(): void {
    AppStorage.setOrCreate<number>('jwReload', (AppStorage.get<number>('jwReload') ?? 0) + 1);
    this.onDone();
  }

  private async finish(): Promise<void> {
    if (this.finished) {
      return;
    }
    this.finished = true;
    this.hint = '已登录，正在读取课表…';
    // Cookie 仍然回灌一次：成绩/考试等其它子系统还会用到这份会话。
    // 关键：jwcxk 的会话 Cookie（SESSION / __pstsid__）是 Path=/student/ 的，
    // 只按根路径取会一条都拿不到，必须再按 /student/ 取一次。
    await AppState.get().webBridge.syncFromWeb(AppConst.JWCXK_ORIGIN);
    await AppState.get().webBridge.syncFromWeb(AppConst.JWCXK_ORIGIN + '/student/');
    await AppState.get().webBridge.syncFromWeb(AppConst.JWCXK_ORIGIN + '/student/home');
    await AppState.get().webBridge.syncFromWeb(AppConst.CAS_ORIGIN);
    AppState.get().session.markInteractiveSuccess();
    hilog.info(DOMAIN, TAG, '%{public}s', 'jwcxk sso landed, grabbing schedule');
    DiagLog.add('课表SSO', 'jwcxk 落地成功，先试应用侧直连');

    // ① 先试应用侧直连：Cookie 刚灌好，这条路最快（纯 HTTP，不用跑 JS）
    try {
      const direct: ScheduleResult = await JwcxkApi.fetch();
      await JwRepository.applySchedule(direct);
      AppStorage.setOrCreate<number>('scheduleRev',
        (AppStorage.get<number>('scheduleRev') ?? 0) + 1);
      DiagLog.add('课表SSO', '应用侧直连成功');
      this.notifyDone();
      return;
    } catch (e) {
      DiagLog.add('课表SSO', '应用侧直连失败，改用页面内抓取：' +
        ((e instanceof Error) ? e.message : ''));
    }

    // ② 页面上下文抓取（已认证的 WebView 里 fetch）
    // 抓取脚本要在页面完全就绪后跑才有数据，偶发第一次拿到空/错误结果
    let raw: string = await this.grab();
    if (raw.length === 0) {
      DiagLog.add('课表SSO', '第一次抓取为空，2 秒后自动重试');
      await JwcxkWebPage.sleep(2000);
      raw = await this.grab();
    }
    if (raw.length === 0) {
      this.finished = false;
      this.failed = true;
      this.hint = '没读到课表数据（可能网络较慢），点重试再来一次';
      return;
    }
    try {
      const r: ScheduleResult = JwcxkApi.fromGrab(raw);
      await JwRepository.applySchedule(r);
      // 数据已经落库，这里只需要让课表页重绘，不要再触发一次应用侧拉取
      // （应用侧拉取必然又落到登录页，会把刚拿到的课表盖成红字报错）。
      AppStorage.setOrCreate<number>('scheduleRev',
        (AppStorage.get<number>('scheduleRev') ?? 0) + 1);
      this.notifyDone();
    } catch (e) {
      const msg: string = (e instanceof Error) ? e.message : '课表解析失败';
      DiagLog.add('课表SSO', '抓取结果不可用：' + msg + ' · len=' + raw.length +
        ' head=' + raw.substring(0, 100));
      // 解析失败也可能是抓早了（页面还没渲染完），同样自动重试一次
      await JwcxkWebPage.sleep(2000);
      const raw2: string = await this.grab();
      if (raw2.length > 0) {
        try {
          const r2: ScheduleResult = JwcxkApi.fromGrab(raw2);
          await JwRepository.applySchedule(r2);
          AppStorage.setOrCreate<number>('scheduleRev',
            (AppStorage.get<number>('scheduleRev') ?? 0) + 1);
          DiagLog.add('课表SSO', '重试抓取成功');
          this.notifyDone();
          return;
        } catch (e2) {
          DiagLog.add('课表SSO', '重试仍失败：' + ((e2 instanceof Error) ? e2.message : ''));
        }
      }
      this.finished = false;
      this.failed = true;
      this.hint = msg;
    }
  }

  build() {
    Column() {
      Row() {
        Text('‹')
          .fontSize(28)
          .fontColor(Theme.of(this.isDark).textPrimary)
          .width(44)
          .height(44)
          .textAlign(TextAlign.Center)
          .onClick((): void => { this.onCancel(); })
        Text('登录课表系统')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.of(this.isDark).textPrimary)
          .layoutWeight(1)
          .textAlign(TextAlign.Center)
        Blank().width(44)
      }
      .width('100%')
      .padding({ top: topInset(this.safeTop) + 6, bottom: 6 })

      Text(this.hint)
        .fontSize(12)
        .fontColor(Theme.of(this.isDark).textSecondary)
        .width('100%')
        .padding({ left: 16, bottom: 6 })

      Stack() {
        // 静默复用期间不创建 WebView；确认票据无效才按需创建，指到登录页。
        if (this.webSrc.length > 0) {
          Web({ src: this.webSrc, controller: this.controller })
            .width('100%')
            .height('100%')
            .javaScriptAccess(true)
            .domStorageAccess(true)
            .mixedMode(MixedMode.All)
            .userAgent(AppConst.UA_MOBILE)
            .onPageEnd((event: OnPageEndEvent): void => {
              const u: string = event.url;
              hilog.info(DOMAIN, TAG, '%{public}s %{public}s', 'jwcxk page end:', u);
              if (u.indexOf('/student/home') >= 0 || u.indexOf('/student/for-std') >= 0) {
                this.finish();
                return;
              }
              if (u.indexOf('/authserver/login') >= 0) {
                this.hint = '请在此完成统一身份认证登录';
                try {
                  const ck: string = webview.WebCookieManager.fetchCookieSync(AppConst.CAS_ORIGIN);
                  DiagLog.add('课表SSO', 'CAS页Cookie：' + (ck.length > 0 ? ck : '空'));
                } catch (e) {
                  DiagLog.add('课表SSO', 'CAS页Cookie读取失败');
                }
              } else if (u.indexOf('reAuthCheck') >= 0) {
                // 学校对非可信客户端要求多因子认证，账号密码对了也会停在这一页。
                this.hint = '需要二次验证：请完成短信或企业微信验证';
              }
              // 登录页可能弹滑块验证，补一层触摸→鼠标的桥，否则滑块拖不动。
              this.controller.runJavaScript(CAPTCHA_SLIDER_FIX_JS).catch((): void => {});
            })
            .onErrorReceive((event: OnErrorReceiveEvent): void => {
              if (!this.finished) {
                this.failed = true;
                this.hint = '课表系统加载失败（' + event.error.getErrorCode() + '），请检查校园网';
              }
            })
        } else {
          Column({ space: 10 }) {
            LoadingProgress().width(34).height(34).color(Theme.of(this.isDark).primary)
            Text(this.hint)
              .fontSize(13)
              .fontColor(Theme.of(this.isDark).textSecondary)
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        }

        if (this.failed) {
          Column({ space: 12 }) {
            Text(this.hint)
              .fontSize(13)
              .fontColor('#B23A3A')
              .textAlign(TextAlign.Center)
            Button('重试', { type: ButtonType.Capsule })
              .backgroundColor(Theme.of(this.isDark).primary)
              .fontColor('#FFFFFF')
              .onClick((): void => {
                this.failed = false;
                this.reuseSession();
              })
          }
          .width('100%')
          .padding(24)
          .backgroundColor(Theme.of(this.isDark).bg)
        }
      }
      .layoutWeight(1)
      .width('100%')
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.isDark).bg)
  }
}

