import { AppState } from '../common/AppState';
import { SessionManager } from '../core/auth/SessionManager';
import { MainTabs } from './MainTabs';
import { CasWebPage } from './CasWebPage';
import { JwcxkWebPage } from './JwcxkWebPage';
import { OfficialWebPage } from './OfficialWebPage';
import { WslHomePage, WslBindPage, WslWebPage } from './WslPages';
import { LibraryPage } from './LibraryPage';
import { LibraryReservePage } from './LibraryReservePage';
import { ProofPage } from './ProofPage';
import { FeaturesPage } from './FeaturesPage';
import { EditTabsPage } from './EditTabsPage';
import { ShowerPage } from './ShowerPage';
import { PickupPage } from './PickupPage';
import { ClassTablePage, RoomOccupancyPage } from './JwcxkExtraPages';
import { ElectricityPage } from './ElectricityPage';
import { SupListPage, SupDetailPage, SupComposePage } from './WslSupervision';
import { RepairListPage, RepairDetailPage, RepairNewPage } from './RepairPages';
import { SeatHomePage, SeatRoomPage, SeatMinePage } from './SeatPages';
import { VcardPage, VcardCodePage } from './VcardPage';
import { WaterPage } from './WaterPage';
import { Theme } from '../common/ThemeModel';
import { SafeAreaUtil } from '../common/SafeArea';
import { Router } from '../common/Router';
import { topInset } from '../common/Insets';
import { display } from '@kit.ArkUI';
import { webview } from '@kit.ArkWeb';
import {
  ProgressPage, UsualScorePage, ElectPage, RoomFreePage,
  DiagPage, ZhxgPage, HolidayPage, UpdatePage, CalendarPage, LoginStatusPage
} from './SubPages';

// 顶部让位统一由 common/Insets 提供（主 tab、子页叠加层、WebView 页都用同一个值），
// 不再各自写一套经验公式 —— 那正是「有的页面贴顶、有的页面空一大截」的来源。

@Entry
@Component
struct Index {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('navRoute') navRoute: string = '';
  @State loggedIn: boolean = false;
  @State ready: boolean = false;
  @State showCasWeb: boolean = false;
  // 沉浸模式（setWindowLayoutFullScreen）下子页不会自动避开状态栏，
  // 不补这一层的话页头会顶到状态栏里，状态栏那块还会露白。
  @State statusH: number = 0;
  // 真正要补的偏移。ArkUI 在部分版本上会把根节点自己让进安全区，
  // 这时候再补一个 statusH 就会在状态栏下面多出一条空白 —— 所以这里量一次：
  // 根节点的 globalPosition.y 是多少，就说明系统已经让掉了多少。
  @State topPad: number = 0;
  private measured: boolean = false;
  // ArkWeb 引擎是进程级、第一次创建 Web 组件时才开始初始化（1~2 秒）。
  // 这里在启动后偷偷起一个 1vp 的空页把引擎点着，5 秒后撤掉，只留引擎在内存里。
  @State warmWeb: boolean = false;
  private warmCtl: webview.WebviewController = new webview.WebviewController();

  async aboutToAppear(): Promise<void> {
    Router.init();
    const ctx: Context = getContext(this) as Context;
    await AppState.get().init(ctx);
    AppState.get().session.setObserver((v: boolean): void => {
      this.loggedIn = v;
      // 「我的」页是按登录状态决定显示「登录 / 退出登录」的，它常驻挂载、
      // 不能靠自身重新构建来感知登录结果，所以在这里广播一个计数让它重算。
      AppStorage.setOrCreate<number>('sessionTick', (AppStorage.get<number>('sessionTick') ?? 0) + 1);
      if (v) {
        this.showCasWeb = false;
      } else {
        // 掉登录时把二级页栈一起清空，否则返回键会被一个已经不可见的页面吃掉一层。
        Router.init();
      }
    });
    // 冷启动恢复：只要本机还有持久化凭据（CASTGC / 正方 sid / 会话 Cookie），
    // 就直接进主界面，不再每次弹登录页。会话是否真的有效由各页面首次取数时判定，
    // 失效会在页面上以「登录已失效」提示，而不是把用户挡在登录页外。
    const session: SessionManager = AppState.get().session;
    if (session.hasCredentials()) {
      session.markInteractiveSuccess();
      // 后台静默续期（CASTGC 还在就能自动换票），失败不打断界面。
      // warmUp 会依次给 ZF / jwcxk / zhxg 换票，把各子系统的会话 Cookie 建起来。
      session.warmUp();
      session.onForeground();
    }
    SafeAreaUtil.read(ctx, (statusH: number, navH: number): void => {
      this.statusH = statusH;
      if (!this.measured) {
        this.topPad = statusH;
      }
    });
    // 先把首屏画出来，再预热 ArkWeb，避免和首帧抢 CPU
    setTimeout((): void => {
      this.warmWeb = true;
      setTimeout((): void => {
        this.warmWeb = false;
      }, 5000);
    }, 1200);
    // UI_QA_START —— 本地界面验收用：强制进主界面并灌演示数据，交付前必须删掉这一段
    // UI_QA_END
    this.ready = true;
  }

  // 根节点实际被系统让开了多少：0 表示内容真的从屏幕顶端开始，
  // 那就要自己补状态栏高度；等于状态栏高度表示系统已经让过，补 0。
  private measureTop(area: Area): void {
    const y: number = area.globalPosition.y as number;
    const h: number = area.height as number;
    if (isNaN(y) || isNaN(h)) {
      return;
    }
    this.measured = true;
    let winH: number = 0;
    try {
      winH = px2vp(display.getDefaultDisplaySync().height);
    } catch (e) {
      winH = 0;
    }
    let pageTopOff: number = 0;
    if (winH > 0 && h > 0) {
      pageTopOff = winH - h;
      // 悬浮窗 / 分屏 / 折叠态会出现异常比例，超出合理范围就当作没让过
      if (pageTopOff < 0 || pageTopOff > 200) {
        pageTopOff = 0;
      }
    }
    const pad: number = Math.max(this.statusH - pageTopOff, 0);
    this.topPad = pad > 0 ? Math.round(pad) : 0;
    // 坐标基准：根节点 globalPosition 为 0 说明 ArkUI 用的是「页面坐标系」，
    // 还原成屏幕坐标要再加 pageTopOff；否则 globalPosition 本身就是屏幕坐标。
    AppStorage.setOrCreate<number>('coordOff', y < 4 ? Math.round(pageTopOff) : 0);
    AppStorage.setOrCreate<number>('topPad', this.topPad);
    AppStorage.setOrCreate<number>('headInset', topInset(this.topPad));
  }

  // 系统返回（手势/三键）：先退子页，再退 WebView，都没有才交回系统退出应用。
  onBackPress(): boolean {
    if (this.showCasWeb) {
      this.showCasWeb = false;
      return true;
    }
    if (this.navRoute.length > 0) {
      Router.back();
      return true;
    }
    return false;
  }

  // 内嵌 WebView 页面需要外层让出状态栏
  private isWebRoute(r: string): boolean {
    return r === 'official_web' || r === 'wsl_web' || r === 'jwcxk_login';
  }

  @Builder
  subPage() {
    if (this.navRoute === 'official_web') {
      OfficialWebPage()
    } else if (this.navRoute === 'wsl') {
      WslHomePage()
    } else if (this.navRoute === 'wsl_bind') {
      WslBindPage()
    } else if (this.navRoute === 'wsl_web') {
      WslWebPage()
    } else if (this.navRoute === 'library') {
      LibraryPage()
    } else if (this.navRoute === 'library_reserve') {
      LibraryReservePage()
    } else if (this.navRoute === 'proof') {
      ProofPage()
    } else if (this.navRoute === 'features') {
      FeaturesPage()
    } else if (this.navRoute === 'edit_tabs') {
      EditTabsPage()
    } else if (this.navRoute === 'shower') {
      ShowerPage()
    } else if (this.navRoute === 'pickup') {
      PickupPage()
    } else if (this.navRoute === 'classtable') {
      ClassTablePage()
    } else if (this.navRoute === 'roomoccupancy') {
      RoomOccupancyPage()
    } else if (this.navRoute === 'jwcxk_login') {
      JwcxkWebPage({
        onDone: (): void => { Router.back(); },
        onCancel: (): void => { Router.back(); }
      })
    } else if (this.navRoute === 'calendar') {
      CalendarPage()
    } else if (this.navRoute === 'progress') {
      ProgressPage()
    } else if (this.navRoute === 'usual') {
      UsualScorePage()
    } else if (this.navRoute === 'elect') {
      ElectPage()
    } else if (this.navRoute === 'roomfree') {
      RoomFreePage()
    } else if (this.navRoute === 'electricity') {
      ElectricityPage()
    } else if (this.navRoute === 'seat') {
      SeatHomePage()
    } else if (this.navRoute === 'seat_room') {
      SeatRoomPage()
    } else if (this.navRoute === 'seat_mine') {
      SeatMinePage()
    } else if (this.navRoute === 'repair') {
      RepairListPage()
    } else if (this.navRoute === 'repair_detail') {
      RepairDetailPage()
    } else if (this.navRoute === 'repair_new') {
      RepairNewPage()
    } else if (this.navRoute === 'wsl_sup') {
      SupListPage()
    } else if (this.navRoute === 'wsl_sup_detail') {
      SupDetailPage()
    } else if (this.navRoute === 'wsl_sup_compose') {
      SupComposePage()
    } else if (this.navRoute === 'vcard') {
      VcardPage()
    } else if (this.navRoute === 'vcard_code') {
      VcardCodePage()
    } else if (this.navRoute === 'drink') {
      WaterPage()
    } else if (this.navRoute === 'loginstatus') {
      LoginStatusPage()
    } else if (this.navRoute === 'diag') {
      DiagPage()
    } else if (this.navRoute === 'zhxg') {
      ZhxgPage()
    } else if (this.navRoute === 'zhxg_holiday') {
      HolidayPage()
    } else if (this.navRoute === 'update') {
      UpdatePage()
    } else {
      Column() {
        Text('页面不存在').fontSize(15).fontColor(Theme.of(this.isDark).textSecondary)
        Text('返回').fontSize(14).fontColor(Theme.of(this.isDark).primary).margin({ top: 12 })
          .onClick((): void => { Router.back(); })
      }
      .width('100%').height('100%').justifyContent(FlexAlign.Center)
    }
  }

  build() {
    Stack() {
      // 看不见的 1vp 空页：只为把 ArkWeb 引擎先点着（5 秒后自动撤掉）
      if (this.warmWeb) {
        Web({ src: 'about:blank', controller: this.warmCtl })
          .width(1)
          .height(1)
          .opacity(0.01)
          .position({ x: 0, y: 0 })
          .hitTestBehavior(HitTestMode.None)
          .focusable(false)
      }
      Column() {
        if (!this.ready) {
          Column() {
            Text('狮山通')
              .fontSize(24)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.of(this.isDark).primary)
            Text('正在准备本地数据…')
              .fontSize(13)
              .fontColor(Theme.of(this.isDark).textSecondary)
              .margin({ top: 12 })
          }
          .width('100%')
          .height('100%')
          .justifyContent(FlexAlign.Center)
        } else if (this.showCasWeb) {
          CasWebPage({
            onSuccess: (): void => {
              this.showCasWeb = false;
            },
            onCancel: (): void => {
              this.showCasWeb = false;
            }
          })
        } else {
          // 启动不再拦一个独立登录页：未登录也直接进主界面，登录入口放在「我的」页。
          // 各页自己会显示「未登录 / 登录后显示」的空态，用户想登就点「我的」。
          MainTabs({
            onRequestLogin: (): void => {
              this.showCasWeb = true;
            }
          })
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(Theme.of(this.isDark).bg)
      // 又会把本节点的 area.height 报成「整窗高度」，让下面的 measureTop 拿到

      if (this.ready && !this.showCasWeb && this.navRoute.length > 0) {
        Column() {
          this.subPage()
        }
        .width('100%')
        .height('100%')
        // 所有子页（含 WebView）现在都由 GlassPage 自己负责状态栏让位与顶部模糊，
        // 这里一律不补 topPad、不铺底色，否则状态栏会单独渲染成一条实色带
        .padding({ top: 0 })
        // 内容一律从页头下方依次往下排，禁止任何隐式垂直居中
        .justifyContent(FlexAlign.Start)
        .backgroundColor(Color.Transparent)
        // 从右侧推入 + 淡入，返回时反向 —— 不做转场的话子页是「啪」一下整屏盖上来，
        // 观感就跟浏览器跳转一模一样
        .transition(TransitionEffect.move(TransitionEdge.END)
          .combine(TransitionEffect.opacity(0)))
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.isDark).bg)
    // 顶部让位只有一处：measureTop 量出「系统已经让掉多少」，用 topInset 补差值。
    // 窗口底色（EntryAbility.setWindowBackgroundColor）与这里、与页头三者同色，
    // 状态栏那块才不会单独渲染出一条色带。
    .onAreaChange((oldValue: Area, newValue: Area): void => {
      this.measureTop(newValue);
    })
  }
}
