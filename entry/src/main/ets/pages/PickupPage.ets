import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { window } from '@kit.ArkUI';
import { common, Want, bundleManager, wantConstant } from '@kit.AbilityKit';
import { Theme, ThemeColors } from '../common/ThemeModel';
import { DiagLog } from '../common/DiagLog';
import { Prefs } from '../common/Prefs';
import { fmtAgo } from '../common/UiKit';
import { GlassPage } from '../common/GlassPage';
import { PickupCache, PickupKind, PickupLabeled, PickupSites, PickupTab, Parcel,
  pickupExtractScript, pickupIdentityUrl, pickupKinds, pickupLabel, pickupListUrl } from '../core/pickup/PickupCore';
import { SfApi, SfConst, SfParcelRow, sfErrText } from '../core/pickup/SfApi';
import { Code128 } from '../core/pickup/Code128';

//   身份码：菜鸟 / 京东 / 淘宝 / 顺丰 的官方身份码页，20 分钟内有效；可放大查看、横屏出示
// 页里的 WebView 只承载官方页面，登录一律由用户自己在网页里完成（不自造接口）。

const EXTRACT_TRY: number = 6;
const EXTRACT_GAP: number = 1500;

@Component
export struct PickupPage {
  @StorageLink('isDark') isDark: boolean = false;
  @State tab: string = PickupTab.CODE;
  @State kind: string = PickupKind.JD;
  @State url: string = '';
  @State webOn: boolean = false;
  @State loading: boolean = false;
  @State reading: boolean = false;
  @State tip: string = '';
  @State items: Parcel[] = [];
  @State stamp: number = 0;
  @State zoom: boolean = false;
  @State menuOn: boolean = false;
  @State loginHint: boolean = false;
  @State sfLogged: boolean = false;
  @State sfSeg: string = '';
  @State sfCode: string = '';
  @State sfBusy: boolean = false;
  @State sfErr: string = '';
  @State sfParcels: SfParcelRow[] = [];
  @State jdCode: string = '';
  @State tbCode: string = '';
  // 页面上真正要显示的那张卡：码值和它属于哪个平台一起存，
  // 切平台时两者一起换，避免出现「高亮淘宝、卡里却是京东码」
  @State shownCode: string = '';
  @State shownKind: string = '';
  // 京东 / 淘宝要先在后台页里把码读出来，这段时间页面本身不能露出来
  @State grabMode: boolean = false;
  // 卡面直接读这两个 @State：@Builder 的普通参数是按值传的，
  @State cardCode: string = '';
  @State cardErr: string = '';
  private sfCookie: string = '';
  private sfTimer: number = -1;
  controller: webview.WebviewController = new webview.WebviewController();
  private tick: number = 0;
  // 页面销毁后仍会到点的定时器（抓码重试、12 秒兜底）如果继续跑
  // controller.runJavaScript，会在已释放的 WebView 上调用 → 原生崩溃（闪退）。
  private dead: boolean = false;
  private timers: number[] = [];
  private openedAt: number = 0;
  private started: boolean = false;

  aboutToAppear(): void {
    this.dead = false;
    this.openedAt = Date.now();
    // 上次存下来的码先过一遍平台校验，避免把上一个平台的码当成这个平台的
    const jd: string = this.str(Prefs.getString('pickup_code_jd', ''));
    const tb: string = this.str(Prefs.getString('pickup_code_taobao', ''));
    this.jdCode = this.codeOkFor(PickupKind.JD, jd) ? jd : '';
    this.tbCode = this.codeOkFor(PickupKind.TAOBAO, tb) ? tb : '';
    DiagLog.add('身份码', '进入页面 · 缓存 jd=' + (this.jdCode.length > 0 ? this.jdCode : '无'));
    const want: string | undefined = AppStorage.get<string>('pickupKind');
    if (want !== undefined && want !== null && want.length > 0) {
      AppStorage.setOrCreate<string>('pickupKind', '');
      this.openIdentity(want);
    } else {
      this.openIdentity(PickupKind.JD);
    }
    this.started = true;
    this.sfRestore();
  }

  // 从首页某个平台圆标进来时，onPageShow 每次都会走；aboutToAppear 在页面复用时不会重复执行
  onPageShow(): void {
    if (this.dead) {
      return;
    }
    const want: string | undefined = AppStorage.get<string>('pickupKind');
    if (want !== undefined && want !== null && want.length > 0) {
      AppStorage.setOrCreate<string>('pickupKind', '');
      this.openIdentity(want);
      this.started = true;
      return;
    }
    if (!this.started) {
      this.openIdentity(PickupKind.JD);
      this.started = true;
    }
  }

  // 偏好里读出来的值可能是 null / undefined（升级后旧文件、被我手改过都算），
  // 直接 .length 会抛 TypeError —— 那正是「打开就闪退」这类整进程崩溃的来源
  private str(v: string | null | undefined): string {
    return (v === null || v === undefined) ? '' : v;
  }

  aboutToDisappear(): void {
    this.dead = true;
    this.clearTimers();
    this.sfStopTimer();
    this.webOn = false;
  }

  private clearTimers(): void {
    for (let i: number = 0; i < this.timers.length; i++) {
      clearTimeout(this.timers[i]);
    }
    this.timers = [];
  }

  // 延迟回调统一登记，页面销毁时一并清掉
  private later(ms: number, fn: () => void): void {
    const id: number = setTimeout((): void => {
      if (this.dead) {
        return;
      }
      fn();
    }, ms);
    this.timers.push(id);
  }

  private cost(): string {
    return (Date.now() - this.openedAt).toString() + 'ms';
  }

  // 当前平台的码：顺丰来自后台接口，京东 / 淘宝从官方页读出来。
  // 码值必须和平台对得上：京东的码是 JD 开头，淘宝的是 XNST 开头；
  // 对不上就当作没读到（否则切平台时会一直显示上一个平台的码）
  private codeOkFor(kind: string, code: string): boolean {
    if (code === null || code === undefined || code.length < 10) {
      return false;
    }
    if (kind === PickupKind.JD) {
      return code.indexOf('JD') === 0;
    }
    if (kind === PickupKind.TAOBAO) {
      return code.indexOf('JD') !== 0;
    }
    return true;
  }

  private nativeCode(kind: string): string {
    let code: string = '';
    if (kind === PickupKind.JD) {
      code = this.jdCode;
    } else if (kind === PickupKind.TAOBAO) {
      code = this.tbCode;
    } else if (kind === PickupKind.SF) {
      return this.sfCode;
    }
    return this.codeOkFor(kind, code) ? code : '';
  }

  // 把当前平台的码同步到「要显示的那张卡」上；切平台时先清空再取
  private syncCard(): void {
    this.shownKind = this.kind;
    this.shownCode = this.nativeCode(this.kind);
    this.applyCard();
  }

  // 把「当前平台该显示的码」推到卡面上
  private applyCard(): void {
    if (this.kind === PickupKind.SF && this.sfLogged) {
      this.cardCode = this.sfCode;
      this.cardErr = this.sfErr;
    } else {
      this.cardCode = this.shownCode;
      this.cardErr = '';
    }
  }

  // 京东 / 淘宝：官方页在 ArkWeb 里会切到「横屏出示」版式整块旋转，
  private async grabWebCode(kind: string): Promise<void> {
    if (this.dead) {
      return;
    }
    try {
      // 页面还在换平台的过程中，DOM 里可能还是上一个平台的码，读了会串台
      if (this.kind !== kind || !this.webOn || this.url !== pickupIdentityUrl(kind)) {
        return;
      }
      const raw: string = await this.controller.runJavaScript(
        '(function(){var s=(document.body&&document.body.innerText)||"";' +
          'var m=s.match(/[A-Z]{2,4}[A-Z0-9]{10,24}/);' +
          'if(!m){m=s.match(/[A-Z0-9]{14,24}/);}' +
          'return m?m[0]:"";})()');
      let code: string = this.str(raw);
      if (code.length >= 2 && code.charAt(0) === '"') {
        const real: string = JSON.parse(code) as string;
        code = real;
      }
      // 页面可能已经换掉，读回来再确认一次
      if (this.kind !== kind || !this.codeOkFor(kind, code)) {
        return;
      }
      if (kind === PickupKind.JD) {
        this.jdCode = code;
        Prefs.setString('pickup_code_jd', code);
      } else if (kind === PickupKind.TAOBAO) {
        this.tbCode = code;
        Prefs.setString('pickup_code_taobao', code);
      } else {
        return;
      }
      this.webOn = false;
      this.grabMode = false;
      this.tip = '';
      this.syncCard();
      DiagLog.add('身份码', pickupLabel(kind) + ' 码值 ' + code + ' · 用时 ' + this.cost());
    } catch (e) {
      // 读不到就保持网页
    }
  }

  // 之后拉长到 1~2 秒，最多试到 10 秒；页面真没码就露出官方页让人自己登录。
  private scheduleGrab(kind: string, delays: number[]): void {
    for (let i: number = 0; i < delays.length; i++) {
      this.later(delays[i], (): void => {
        if (!this.webOn || this.kind !== kind) {
          return;
        }
        this.grabWebCode(kind);
      });
    }
  }

  // 上次登录过顺丰就把 cookie / 静态段捞回来，直接走后台出码
  private sfRestore(): void {
    const cookie: string = SfApi.cachedCookie();
    const seg: string = SfApi.cachedSeg();
    if (cookie.length === 0 || !SfApi.hasSession(cookie)) {
      return;
    }
    this.sfCookie = cookie;
    this.sfSeg = seg;
    this.sfLogged = true;
    this.sfTickCode();
    this.sfStartTimer();
    if (seg.length !== 10) {
      this.sfRefreshIdentity();
    }
  }

  private sfStartTimer(): void {
    if (this.sfTimer >= 0) {
      return;
    }
    this.sfTimer = setInterval((): void => { this.sfTickCode(); }, 1000);
  }

  private sfStopTimer(): void {
    if (this.sfTimer >= 0) {
      clearInterval(this.sfTimer);
      this.sfTimer = -1;
    }
  }

  private sfTickCode(): void {
    if (this.sfSeg.length !== 10) {
      this.sfCode = '';
      if (this.kind === PickupKind.SF) {
        this.applyCard();
      }
      return;
    }
    const sec: number = Math.floor(Date.now() / 1000);
    this.sfCode = SfApi.currentCode(this.sfSeg, sec);
    if (this.kind === PickupKind.SF) {
      this.applyCard();
    }
  }

  private async sfRefreshIdentity(): Promise<void> {
    if (this.sfBusy || this.sfCookie.length === 0) {
      return;
    }
    this.sfBusy = true;
    this.sfErr = '';
    try {
      const raw: string = await SfApi.createIdentityCode(this.sfCookie);
      const seg: string = SfApi.staticSegment(raw);
      if (seg.length !== 10) {
        throw new Error('身份码结构异常：缺少 10 位静态段');
      }
      this.sfSeg = seg;
      SfApi.saveSession(this.sfCookie, seg);
      this.sfLogged = true;
      this.sfTickCode();
      this.sfStartTimer();
      this.sfLoadParcels();
    } catch (e) {
      this.sfErr = sfErrText(e);
      if (this.kind === PickupKind.SF) {
        this.applyCard();
      }
      DiagLog.add('顺丰身份码', '失败：' + this.sfErr);
    } finally {
      this.sfBusy = false;
    }
  }

  private async sfLoadParcels(): Promise<void> {
    if (this.sfCookie.length === 0) {
      return;
    }
    try {
      const rows: SfParcelRow[] = await SfApi.waitingParcels(this.sfCookie);
      this.sfParcels = rows;
      if (rows.length > 0) {
        const out: Parcel[] = [];
        for (let i: number = 0; i < rows.length; i++) {
          out.push({
            company: '顺丰',
            code: rows[i].pickUpCode,
            station: rows[i].storeName,
            shelf: '',
            waybill: rows[i].pickType,
            arrival: ''
          });
        }
        this.items = out;
        PickupCache.save(PickupKind.SF, out);
        AppStorage.setOrCreate<number>('pickupRev', (AppStorage.get<number>('pickupRev') ?? 0) + 1);
      }
    } catch (e) {
      DiagLog.add('顺丰待取件', '失败：' + sfErrText(e));
    }
  }

  private sfGrabCookie(): void {
    try {
      const cookie: string = webview.WebCookieManager.getCookie(SfConst.BASE);
      if (SfApi.hasSession(cookie)) {
        this.sfCookie = cookie;
        SfApi.saveSession(cookie, '');
        this.webOn = false;
        this.grabMode = false;
        this.loading = false;
        this.sfLogged = true;
        this.sfRefreshIdentity();
        DiagLog.add('顺丰身份码', '已取到登录 cookie（' + SfApi.mobileFromCookie(cookie) + '）');
      }
    } catch (e) {
      // cookie 取不到就等用户再刷新一次
    }
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
    } catch (e) {
      // 提示失败不影响主流程
    }
  }

  private switchTab(t: string): void {
    if (this.tab === t) {
      return;
    }
    this.tab = t;
    this.items = [];
    this.stamp = 0;
    this.tip = '';
    if (t === PickupTab.CODE) {
      this.openIdentity(this.kind);
    } else {
      this.openList(this.kind);
    }
  }

  private openIdentity(kind: string): void {
    this.kind = kind;
    this.items = [];
    this.stamp = 0;
    // 先清空卡面，再按新平台决定是出原生卡还是开官方页
    this.shownKind = kind;
    this.shownCode = '';
    if (kind === PickupKind.PDD) {
      this.webOn = false;
      this.tip = '';
      // 拼多多的码只在其 App 内出示，应用里不放任何码卡
      this.cardCode = '';
      this.cardErr = '';
      this.pddJump();
      return;
    }
    if (kind === PickupKind.SF && this.sfLogged) {
      this.kind = PickupKind.SF;
      this.webOn = false;
      this.tip = '';
      this.sfTickCode();
      return;
    }
    if (this.nativeCode(kind).length > 0) {
      this.webOn = false;
      this.tip = '';
      this.syncCard();
      return;
    }
    this.url = kind === PickupKind.SF ? SfConst.LOGIN_URL : pickupIdentityUrl(kind);
    this.grabMode = (kind === PickupKind.JD || kind === PickupKind.TAOBAO);
    this.loading = true;
    this.tip = '';
    this.loginHint = false;
    // 换平台时重建一个干净的 WebView：同一个 Web 反复换地址会留下黑屏 surface
    this.mountWeb(this.url);
    // 八秒还没读到码，就把官方页露出来（京东 / 淘宝要登录时必须让人能操作）
    if (this.grabMode) {
      this.later(8000, (): void => {
        if (this.webOn && this.grabMode && this.kind === kind) {
          this.grabMode = false;
        }
      });
    }
    DiagLog.add('快递', '身份码 · ' + pickupLabel(kind) + ' → ' + this.url);
  }

  private loadInto(u: string): void {
    try {
      this.controller.loadUrl(u);
    } catch (e) {
      // controller 还没就绪时由 Web 的 src 首帧兜底
    }
  }

  // 每次开新平台都卸掉旧 Web、换一个 controller 再挂新的，
  // 否则同一个 Web 连续换好几个官方页之后会只剩一块黑 surface
  private mountWeb(u: string): void {
    this.url = u;
    this.webOn = false;
    this.later(60, (): void => {
      if (this.dead) {
        return;
      }
      try {
        this.controller = new webview.WebviewController();
      } catch (e) {
        // 重建失败就沿用旧 controller，再用 loadUrl 兜底
      }
      this.webOn = true;
    });
  }

  private openList(kind: string): void {
    this.kind = kind;
    this.items = PickupCache.load(kind);
    this.stamp = PickupCache.stamp(kind);
    this.url = pickupListUrl(kind);
    this.grabMode = false;
    this.loading = true;
    this.mountWeb(this.url);
    this.tip = this.items.length > 0
      ? ('已缓存 ' + this.items.length.toString() + ' 件，更新时间 ' + fmtAgo(this.stamp) + '；点「读取」重新抓一次')
      : '打开官方页后先登录，再点「读取」。取件码只在官方页面里读，不上传。';
    DiagLog.add('快递', '待取件 · ' + pickupLabel(kind) + ' → ' + this.url);
  }

  private reload(): void {
    if (!this.webOn) {
      if (this.tab === PickupTab.CODE) {
        this.openIdentity(this.kind);
      } else {
        this.openList(this.kind);
      }
      return;
    }
    try {
      this.controller.loadUrl(this.url);
      this.tip = '';
    } catch (e) {
      this.tip = '页面刷新失败，请重试';
    }
  }

  private static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, ms);
    });
  }

  private async readPage(): Promise<void> {
    if (!this.webOn || this.reading) {
      return;
    }
    this.reading = true;
    const script: string = pickupExtractScript();
    let got: string = '';
    for (let i: number = 0; i < EXTRACT_TRY; i++) {
      if (this.dead || !this.webOn) {
        break;
      }
      try {
        await this.controller.runJavaScript(script);
        const r: string = await this.controller.runJavaScript('window.__pickupProbe || ""');
        got = r;
      } catch (e) {
        got = '';
      }
      if (got.length > 2) {
        break;
      }
      await PickupPage.sleep(EXTRACT_GAP);
    }
    this.reading = false;
    if (got.length === 0) {
      this.tip = '没读到取件码：请确认已登录，且页面停在「待取件」列表上';
      DiagLog.add('快递', '抓取为空');
      return;
    }
    const parsed: PickupParsed = PickupParsed.of(got);
    if (parsed.items.length === 0) {
      this.tip = parsed.loginVisible
        ? '页面还在登录状态，登录完成后回到待取件列表再点一次「读取」'
        : '这一页没有取件码（已取件 / 无包裹时是正常的）';
      DiagLog.add('快递', '抓取 0 条 · ' + parsed.head());
      return;
    }
    const out: Parcel[] = [];
    for (let i: number = 0; i < parsed.items.length; i++) {
      const it: PickupParsedItem = parsed.items[i];
      out.push({
        company: pickupLabel(this.kind),
        code: it.code,
        station: it.station,
        shelf: it.shelf,
        waybill: it.waybill,
        arrival: it.arrival
      });
    }
    this.items = out;
    PickupCache.save(this.kind, out);
    this.stamp = PickupCache.stamp(this.kind);
    AppStorage.setOrCreate<number>('pickupRev', (AppStorage.get<number>('pickupRev') ?? 0) + 1);
    this.tip = '读到 ' + out.length.toString() + ' 件，更新时间 ' + fmtAgo(this.stamp);
    DiagLog.add('快递', '抓取成功 ' + out.length.toString() + ' 件 · ' + pickupLabel(this.kind));
  }

  private copyCode(code: string): void {
    try {
      const data: pasteboard.PasteData =
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, code);
      pasteboard.getSystemPasteboard().setDataSync(data);
      this.toast('已复制取件码');
    } catch (e) {
      this.toast('复制失败');
    }
  }

  private async rotateLandscape(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const win: window.Window = await window.getLastWindow(ctx);
      await win.setPreferredOrientation(window.Orientation.LANDSCAPE);
      this.toast('已横屏出示，点「竖屏」转回');
      this.tip = '横屏中';
    } catch (e) {
      this.toast('当前设备不支持转屏');
    }
  }

  private async rotateBack(): Promise<void> {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      const win: window.Window = await window.getLastWindow(ctx);
      await win.setPreferredOrientation(window.Orientation.PORTRAIT);
    } catch (e) {
      // 忽略
    }
  }

  // 所以这里不再预检，直接按候选包名去拉，拉不起来再按失败文案告诉用户。
  private pddBundleNames(): string[] {
    return ['com.xunmeng.pinduoduo.hos', 'com.xunmeng.pinduoduo'];
  }

  // 鸿蒙拉三方的正路是「应用链接」：openLink(link)，系统按目标应用 module.json5 里声明的 uris 匹配。
  // 匹配不上再退回「显式拉起 App 主体」。
  private pddLinks(): string[] {
    return [
      'pinduoduo://com.xunmeng.pinduoduo/mdkd/package?tab=ID_CODE',
      'pinduoduo://com.xunmeng.pinduoduo/mdkd/package',
      'pinduoduo://com.xunmeng.pinduoduo',
      'pinduoduo://',
      'pdd://'
    ];
  }

  private async pddTryLinks(): Promise<boolean> {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    for (const link of this.pddLinks()) {
      try {
        const can: boolean = await bundleManager.canOpenLink(link);
        DiagLog.add('身份码', '拼多多 应用链接 ' + link + ' 可打开=' + can);
        if (!can) {
          continue;
        }
        await ctx.openLink(link, { appLinkingOnly: false });
        DiagLog.add('身份码', '拼多多 已通过应用链接拉起 · ' + link);
        return true;
      } catch (e) {
        DiagLog.add('身份码', '拼多多 应用链接失败 ' + link + ' · ' + JSON.stringify(e));
      }
    }
    return false;
  }

  // 兜底：显式 want 拉起 App。鸿蒙上 bundleName + 入口 ability 名最稳（绝大多数应用都叫 EntryAbility），
  // 再退到 bundleName + ohos.want.action.home 让系统自己解析入口。
  private async pddLaunchApp(): Promise<boolean> {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    for (const b of this.pddBundleNames()) {
      const wants: Want[] = [
        { bundleName: b, abilityName: 'EntryAbility', flags: wantConstant.Flags.FLAG_START_WITHOUT_TIPS },
        { bundleName: b, action: 'ohos.want.action.home', entities: ['entity.system.home'],
          flags: wantConstant.Flags.FLAG_START_WITHOUT_TIPS },
        { bundleName: b, abilityName: 'MainAbility', flags: wantConstant.Flags.FLAG_START_WITHOUT_TIPS }
      ];
      for (const w of wants) {
        try {
          await ctx.startAbility(w);
          DiagLog.add('身份码', '拼多多 已显式拉起 · ' + JSON.stringify(w));
          return true;
        } catch (e) {
          DiagLog.add('身份码', '拼多多 显式拉起失败 · ' + JSON.stringify(w) + ' · ' + JSON.stringify(e));
        }
      }
    }
    return false;
  }

  private async pddJump(): Promise<void> {
    if (await this.pddTryLinks()) {
      return;
    }
    if (await this.pddLaunchApp()) {
      this.toast('已打开拼多多，请在 App 内出示身份码');
      return;
    }
    this.toast('打开拼多多失败，请确认已安装拼多多');
  }

  @Builder
  seg(label: string, t: string) {
    Text(label)
      .fontSize(13)
      .fontColor(this.tab === t ? '#FFFFFF' : this.theme().textPrimary)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(34)
      .backgroundColor(this.tab === t ? this.theme().primary : Color.Transparent)
      .borderRadius(17)
      .onClick((): void => { this.switchTab(t); })
  }

  // 格与格之间一条细竖线
  @Builder
  platformSegment(kindKey: string) {
    Row({ space: 4 }) {
      if (this.kind === kindKey) {
        Text('✓')
          .fontSize(14)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme().primary)
      }
      Text(pickupLabel(kindKey))
        .fontSize(14.5)
        .fontWeight(this.kind === kindKey ? FontWeight.Medium : FontWeight.Normal)
        .fontColor(this.kind === kindKey ? this.theme().primary : this.theme().textSecondary)
    }
    .layoutWeight(1)
    .height(40)
    .justifyContent(FlexAlign.Center)
    .borderRadius(20)
    .backgroundColor(this.kind === kindKey ? this.theme().primarySoft : Color.Transparent)
    .onClick((): void => { this.tapPlatform(kindKey); })
  }

  private tapPlatform(kindKey: string): void {
    if (kindKey === PickupKind.SF && this.sfLogged) {
      this.kind = PickupKind.SF;
      this.webOn = false;
      this.sfTickCode();
      return;
    }
    if (kindKey === PickupKind.PDD) {
      this.openIdentity(PickupKind.PDD);
      return;
    }
    this.openIdentity(kindKey);
  }

  // 标题栏第一个动作：全屏放大出示
  private toggleZoom(): void {
    this.zoom = !this.zoom;
  }

  // 标题栏第二个动作：刷新（网页重载 / 顺丰重新取静态段）
  private refreshAll(): void {
    if (this.kind === PickupKind.SF && this.sfLogged) {
      this.sfRefreshIdentity();
      return;
    }
    if (!this.webOn && this.nativeCode(this.kind).length > 0) {
      // 京东 / 淘宝的码 20 分钟就会换，刷新要回官方页重新取一次
      if (this.kind === PickupKind.JD) {
        this.jdCode = '';
        Prefs.setString('pickup_code_jd', '');
      } else if (this.kind === PickupKind.TAOBAO) {
        this.tbCode = '';
        Prefs.setString('pickup_code_taobao', '');
      }
      this.openIdentity(this.kind);
      return;
    }
    if (this.webOn) {
      try {
        this.controller.refresh();
      } catch (e) {
        this.openIdentity(this.kind);
      }
      this.tip = '';
      return;
    }
    this.openIdentity(this.kind);
  }

  // 标题栏第三个动作：分享码值（鸿蒙无系统分享面板时退化为复制）
  private shareCurrent(): void {
    const code: string = this.currentCode();
    if (code.length === 0) {
      this.toast('还没有可取件码');
      return;
    }
    this.copyCode(code);
  }

  private currentCode(): string {
    const native: string = this.nativeCode(this.kind);
    if (native.length > 0) {
      return native;
    }
    if (this.items.length > 0 && this.items[0].code.length > 0) {
      return this.items[0].code;
    }
    return '';
  }

  @Builder
  chip(kindKey: string) {
    Text(pickupLabel(kindKey))
      .fontSize(12)
      .fontColor(this.kind === kindKey ? this.theme().primary : this.theme().textSecondary)
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .backgroundColor(this.kind === kindKey ? this.theme().primarySoft : this.theme().surface)
      .borderRadius(14)
      .margin({ right: 8 })
      .onClick((): void => {
        if (kindKey === PickupKind.SF && this.sfLogged) {
          this.kind = PickupKind.SF;
          this.webOn = false;
          this.sfTickCode();
          return;
        }
        if (this.tab === PickupTab.CODE) {
          this.openIdentity(kindKey);
        } else if (kindKey === PickupKind.TAOBAO || kindKey === PickupKind.PDD) {
          this.toast('待取件只做菜鸟 / 京东 / 顺丰 三家');
        } else {
          this.openList(kindKey);
        }
      })
  }

  @Builder
  parcelCard(p: Parcel) {
    Column({ space: 6 }) {
      Row() {
        Text(p.company)
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .layoutWeight(1)
        if (p.arrival.length > 0) {
          Text(p.arrival)
            .fontSize(10.5)
            .fontColor(this.theme().textSecondary)
        }
      }
      .width('100%')

      Row({ space: 10 }) {
        Text(p.code)
          .fontSize(26)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme().primary)
        Text('取件码')
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .margin({ top: 8 })
        Blank()
        Text('复制码')
          .fontSize(12)
          .fontColor(this.theme().primary)
          .padding({ left: 10, right: 10, top: 5, bottom: 5 })
          .border({ width: 1, color: this.theme().primary })
          .borderRadius(13)
          .onClick((): void => { this.copyCode(p.code); })
      }
      .width('100%')
      .alignItems(VerticalAlign.Bottom)

      if (p.station.length > 0) {
        Text('驿站：' + p.station)
          .fontSize(11.5)
          .fontColor(this.theme().textPrimary)
          .width('100%')
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      Row({ space: 12 }) {
        if (p.shelf.length > 0) {
          Text('货架：' + p.shelf).fontSize(11).fontColor(this.theme().textSecondary)
        }
        if (p.waybill.length > 0) {
          Text('运单：' + p.waybill)
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .backgroundColor(this.theme().surface)
    .borderRadius(16)
  }

  private barWidths(code: string): number[] {
    const runs: number[] = Code128.runs(code);
    const total: number = Code128.totalModules(runs);
    const out: number[] = [];
    out.push(-10);
    for (let i: number = 0; i < runs.length; i++) {
      out.push(i % 2 === 0 ? runs[i] : -runs[i]);
    }
    out.push(-10);
    const pct: number[] = [];
    for (let i: number = 0; i < out.length; i++) {
      pct.push(out[i] * 100 / total);
    }
    return pct;
  }

  @Builder
  barcodeBar() {
    Row() {
      ForEach(this.barWidths(this.cardCode), (w: number): void => {
        Column()
          .width(Math.abs(w).toString() + '%')
          .height('100%')
          .backgroundColor(w > 0 ? '#000000' : '#FFFFFF')
      }, (w: number, i: number): string => i.toString() + '_' + w.toString())
    }
    .width('100%')
    .height(54)
    .backgroundColor('#FFFFFF')
    .clip(true)
  }

  @Builder
  codeCard() {
    Column({ space: 10 }) {
      Text('身份码')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme().textPrimary)
      if (this.cardCode.length > 0) {
        this.barcodeBar()
        Text(this.cardCode)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
          .letterSpacing(1)
          .maxLines(2)
          .textAlign(TextAlign.Center)
      } else {
        Column({ space: 6 }) {
          LoadingProgress()
            .width(28)
            .height(28)
            .color(this.theme().primary)
          Text(this.cardErr.length > 0 ? ('获取失败：' + this.cardErr) : '正在获取身份码…')
            .fontSize(12.5)
            .fontColor(this.cardErr.length > 0 ? '#B3261E' : this.theme().textSecondary)
        }
      }
      Text('20 分钟内有效，请勿分享')
        .fontSize(12.5)
        .fontColor(this.theme().textSecondary)
    }
    .width('90%')
    .padding({ left: 22, right: 22, top: 22, bottom: 24 })
    .backgroundColor(this.theme().surface)
    .borderRadius(20)
    .alignItems(HorizontalAlign.Center)
  }

  @Builder
  sfCard() {
    this.codeCard()
  }

  @Builder
  moreMenu() {
    Column() {
      this.menuRow('刷新身份码', (): void => {
        this.menuOn = false;
        this.refreshAll();
      })
      this.divider()
      this.menuRow('复制码值', (): void => {
        this.menuOn = false;
        this.shareCurrent();
      })
      this.divider()
      this.menuRow('打开官方页', (): void => {
        this.menuOn = false;
        this.openIdentity(this.kind);
      })
      if (this.kind === PickupKind.SF && this.sfLogged) {
        this.divider()
        this.menuRow('退出顺丰登录', (): void => {
          this.menuOn = false;
          SfApi.clear();
          this.sfLogged = false;
          this.sfSeg = '';
          this.sfCode = '';
          this.sfCookie = '';
          this.sfStopTimer();
          this.openIdentity(PickupKind.SF);
        })
      }
    }
    .width(168)
    .padding({ top: 6, bottom: 6 })
    .backgroundColor(this.theme().surface)
    .borderRadius(14)
    .shadow({ radius: 18, color: '#22000000', offsetY: 6 })
  }

  @Builder
  menuRow(label: string, tap: () => void) {
    Text(label)
      .fontSize(14)
      .fontColor(this.theme().textPrimary)
      .width('100%')
      .padding({ left: 16, right: 16, top: 11, bottom: 11 })
      .onClick((): void => { tap(); })
  }

  @Builder
  divider() {
    Divider()
      .strokeWidth(0.5)
      .color(this.theme().divider)
      .margin({ left: 16, right: 16 })
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      fixedHead: true,
      underBar: false,
      title: '身份码',
      secondGlyph: '⛶',
      actionIcon: 'refresh',
      thirdGlyph: '⧉',
      fourthGlyph: '⋮',
      pullEnabled: true,
      pull: (done: () => void): void => { this.reload(); setTimeout((): void => { done(); }, 900); },
      onSecond: (): void => { this.toggleZoom(); },
      onAction: (): void => { this.refreshAll(); },
      onThird: (): void => { this.shareCurrent(); },
      onFourth: (): void => { this.menuOn = !this.menuOn; }
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Stack({ alignContent: Alignment.Top }) {
      Column() {
        Row() {
          ForEach(pickupKinds(), (k: PickupLabeled): void => {
            this.platformSegment(k.key)
          }, (k: PickupLabeled): string => k.key)
        }
        .width('calc(100% - 32vp)')
        .height(44)
        .padding(2)
        .margin({ top: 10 })
        .backgroundColor(this.theme().surface)
        .borderRadius(22)
        .border({ width: 1, color: this.theme().divider })

        if (this.webOn) {
          if (this.grabMode) {
            Stack({ alignContent: Alignment.Center }) {
              this.webArea()
              Column({ space: 14 }) {
                LoadingProgress()
                  .width(36)
                  .height(36)
                  .color(this.theme().primary)
                Text('正在获取身份码…')
                  .fontSize(14)
                  .fontColor(this.theme().textSecondary)
              }
              .width('100%')
              .height('100%')
              .justifyContent(FlexAlign.Center)
              .backgroundColor(this.theme().bg)
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ top: 14 })
          } else {
            // 没登录 / 顺丰登录页：整块给官方页，底部不放「待取件」
            Stack({ alignContent: Alignment.Center }) {
              this.webArea()
            }
            .width('100%')
            .layoutWeight(1)
            .padding({ top: 14 })
          }
        } else {
          Stack({ alignContent: Alignment.Center }) {
            if (this.kind === PickupKind.SF && this.sfLogged) {
              this.sfCard()
            } else if (this.cardCode.length > 0) {
              this.codeCard()
            } else {
              this.pddArea()
            }
          }
          .width('100%')
          .padding({ top: 22, bottom: 20 })

          this.pickupPanel()

          Blank()
            .layoutWeight(1)
            .backgroundColor(this.theme().bg)
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.theme().bg)

      if (this.menuOn) {
        Stack({ alignContent: Alignment.TopEnd }) {
          this.moreMenu()
        }
        .width('100%')
        .height('100%')
        .padding({ top: 92, right: 14 })
        .onClick((): void => {
          this.menuOn = false;
        })
      }

      if (this.zoom) {
        this.zoomLayer()
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  webArea() {
    Stack({ alignContent: Alignment.Center }) {
      Web({ src: this.url, controller: this.controller })
        .width('100%')
        .height('100%')
        .domStorageAccess(true)
        .javaScriptAccess(true)
        .mixedMode(MixedMode.All)
        .fileAccess(false)
        .metaViewport(true)
        .zoomAccess(false)
        .userAgent('Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) ' +
          'Chrome/114.0.0.0 Mobile Safari/537.36')
        .onPageEnd((): void => {
          this.loading = false;
          this.tick++;
          if (this.dead) {
            return;
          }
          if (this.kind === PickupKind.SF) {
            this.sfGrabCookie();
          } else {
            // 京东 / 淘宝页里的码值要等 SSR 渲染：头 4 秒密一点，拿到就换原生卡
            this.scheduleGrab(this.kind,
              [240, 640, 1000, 1400, 1800, 2200, 2600, 3000, 3400, 3800,
               4500, 5500, 6500, 8000, 10000]);
            DiagLog.add('身份码', pickupLabel(this.kind) + ' 页面渲染完成 · 用时 ' + this.cost());
          }
          if (this.tab === PickupTab.PARCEL && this.tick >= 1) {
            this.readPage();
          }
        })
        .onProgressChange((e: OnProgressChangeEvent): void => {
          this.loading = e.newProgress < 100;
        })
        .onErrorReceive((e: OnErrorReceiveEvent): void => {
          if (e.request.isMainFrame()) {
            this.tip = '页面没打开（HTTP ' + e.error.getErrorCode() + '），点刷新重试';
            DiagLog.add('快递失败', this.url + ' ' + e.error.getErrorCode());
          }
        })

      if (this.loading) {
        Column() {
          LoadingProgress()
            .width(30)
            .height(30)
            .color(this.theme().primary)
        }
        .width('100%')
        .height('100%')
        .justifyContent(FlexAlign.Center)
        .hitTestBehavior(HitTestMode.None)
      }
    }
    .width('100%')
    .layoutWeight(1)
  }

  @Builder
  pddArea() {
    Column({ space: 14 }) {
      Text('拼多多身份码')
        .fontSize(18)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme().textPrimary)
      Text('拼多多 App 与网页不能同时登录，身份码只在 App 内出示')
        .fontSize(12.5)
        .fontColor(this.theme().textSecondary)
        .textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24 })
      Text('没自动跳到身份码时，在拼多多里点「我的 → 身份码」出示即可')
        .fontSize(11.5)
        .fontColor(this.theme().textSecondary)
        .textAlign(TextAlign.Center)
        .padding({ left: 24, right: 24 })
      Button('打开拼多多身份码', { type: ButtonType.Capsule })
        .height(40)
        .fontSize(13)
        .backgroundColor(this.theme().primary)
        .fontColor('#FFFFFF')
        .onClick((): void => { this.pddJump(); })
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding(24)
  }

  @Builder
  pickupPanel() {
    Column({ space: 10 }) {
      Row() {
        Text('待取件')
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
        Text(' ▾')
          .fontSize(13)
          .fontColor(this.theme().textSecondary)
        Blank()
        Text(this.items.length.toString() + ' 件')
          .fontSize(12.5)
          .fontColor(this.theme().textSecondary)
      }
      .width('100%')

      if (this.items.length === 0) {
        Text('暂无待取件')
          .fontSize(12.5)
          .fontColor(this.theme().textSecondary)
          .width('100%')
      } else {
        Scroll() {
          Column({ space: 8 }) {
            ForEach(this.items, (p: Parcel): void => {
              this.parcelCard(p)
            }, (p: Parcel): string => p.code + p.waybill)
          }
          .width('100%')
        }
        .edgeEffect(EdgeEffect.None)
        .onScrollEdge((side: Edge) => {
          if (side === Edge.End) {
            AppStorage.setOrCreate('edgeSquash', 0.962);
            animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
              AppStorage.setOrCreate('edgeSquash', 1);
            });
          }
        })
        .scrollBar(BarState.Off)
        .constraintSize({ maxHeight: 200 })
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 14, bottom: 18 })
    .backgroundColor(this.theme().surface)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  zoomLayer() {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column() {
        if (this.kind === PickupKind.SF && this.sfLogged) {
          this.codeCard()
        } else if (this.cardCode.length > 0) {
          this.codeCard()
        } else {
          Column({ space: 8 }) {
            Text('该平台的身份码只在官方页内出示')
              .fontSize(15)
              .fontColor(this.theme().textPrimary)
            Text('登录后回到本页，即可用原生身份码全屏出示')
              .fontSize(12.5)
              .fontColor(this.theme().textSecondary)
          }
        }
      }
      .width('100%')
      .height('100%')
      .justifyContent(FlexAlign.Center)
      .backgroundColor(this.theme().bg)

      Text('退出全屏')
        .fontSize(12.5)
        .fontColor(this.theme().textPrimary)
        .padding({ left: 14, right: 14, top: 7, bottom: 7 })
        .backgroundColor(this.theme().surface)
        .borderRadius(15)
        .margin({ top: 54, right: 16 })
        .onClick((): void => { this.zoom = false; })
    }
    .width('100%')
    .height('100%')
  }
}

interface PickupParsedItem {
  code: string;
  station: string;
  shelf: string;
  waybill: string;
  arrival: string;
  raw: string;
}

class PickupParsed {
  items: PickupParsedItem[] = [];
  station: string = '';
  loginVisible: boolean = false;
  raw: string = '';

  static of(text: string): PickupParsed {
    const out: PickupParsed = new PickupParsed();
    out.raw = text;
    try {
      // JS 里 return 的是 JSON.stringify(...)，runJavaScript 会再包一层引号，
      // 所以先按字符串还原再解析。
      let body: string = text;
      if (body.length >= 2 && body.charAt(0) === '"') {
        const real: string = JSON.parse(body) as string;
        body = real;
      }
      const obj: PickupJson = JSON.parse(body) as PickupJson;
      out.station = obj.station === undefined ? '' : obj.station;
      out.loginVisible = obj.loginVisible === true;
      const arr: PickupJsonItem[] | undefined = obj.items;
      if (arr !== undefined && arr !== null) {
        for (let i: number = 0; i < arr.length; i++) {
          const a: PickupJsonItem = arr[i];
          out.items.push({
            code: a.code ?? '',
            station: a.station ?? '',
            shelf: a.shelf ?? '',
            waybill: a.waybill ?? '',
            arrival: a.arrival ?? '',
            raw: a.raw ?? ''
          });
        }
      }
    } catch (e) {
      out.items = [];
    }
    return out;
  }

  head(): string {
    return 'len=' + this.raw.length + ' head=' + this.raw.substring(0, 80);
  }
}

interface PickupJsonItem {
  code?: string;
  station?: string;
  shelf?: string;
  waybill?: string;
  arrival?: string;
  raw?: string;
}

interface PickupJson {
  items?: PickupJsonItem[];
  station?: string;
  loginVisible?: boolean;
}
