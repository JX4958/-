import { AppState } from '../common/AppState';
import { Router } from '../common/Router';
import { BuildProfile } from '../common/BuildProfile';
import { DateUtil } from '../common/DateUtil';
import { BrowserUtil } from '../util/BrowserUtil';
import { Theme, ThemeColors } from '../common/ThemeModel';
import { SafeAreaUtil } from '../common/SafeArea';
import { JwDataStore } from '../common/JwDataStore';
import { CardData } from '../common/CardData';
import {
  ManualCourse,
  ManualSlot,
  ScheduleExtraData,
  ScheduleExtraStore,
  emptyExtra,
  manualUid,
  occurrenceKey,
  officialUid,
  weeksText
} from '../common/ScheduleExtra';
import { JwRepository } from '../core/jw/JwRepository';
import { ScheduleResult, CourseBlock, currentWeekOf } from '../core/jwcxk/ScheduleParser';
import { CourseTimes } from '../common/CourseTimes';
import { ScoreParser, ScoreItem } from '../core/jw/ScoreParser';
import { ExamParser, ExamItem } from '../core/jw/ExamParser';
import { UsualCourse, UsualItem } from '../core/jw/ZfParsers';
import { StudentInfo } from '../core/jw/StudentInfoParser';
import { HomePane } from './HomePane';
import { LibraryPage } from './LibraryPage';
import { WslHomePage } from './WslPages';
import { FeaturesPage } from './FeaturesPage';
import { TabLayout } from '../common/TabLayout';
import { Prefs } from '../common/Prefs';
import { ThemeRuntime } from '../common/ThemeRuntime';
import { HdsHeader } from '../common/HdsHeader';
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';
import { AppConst } from '../common/AppConst';
import { DiagLog } from '../common/DiagLog';
import { LibraryStore, LibraryStatus } from '../core/libic/LibraryStore';
import { topInset, HEAD_GAP, TABBAR_H, TABBAR_SIDE, BAR_GAP } from '../common/Insets';
import { GlassPage } from '../common/GlassPage';
import { uiMaterial } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';
import { pasteboard } from '@kit.BasicServicesKit';

const WEEKDAYS: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
// 周课表表头用的单字（列宽只有 ~46vp，放「周一」会挤）
const WEEKDAYS_SHORT: string[] = ['一', '二', '三', '四', '五', '六', '日'];

// 周视图里的一格：current = 这门课在当前显示的那一周是否真的上。
// 非本周的课在「显示非本周」开启时以灰块占位。
class CellBlock {
  b: CourseBlock;
  current: boolean;
  skipped: boolean;

  constructor(b: CourseBlock, current: boolean, skipped: boolean = false) {
    this.b = b;
    this.current = current;
    this.skipped = skipped;
  }
}

/**
 * 主框架：首页、我的固定，中间三个页签可编辑。
 * 底部导航使用系统 Tabs 的悬浮页签与沉浸光感材质。
 */

@Component
export struct MainTabs {
  @StorageLink('isDark') isDark: boolean = false;
  // 放进 AppStorage：子页也能切回首页 tab
  @StorageLink('tabIndex') currentTab: number = 0;
  // 底部导航位置补偿（vp）
  @State barShift: number = 0;
  @StorageLink('coordOff') coordOff: number = 0;
  @StorageLink('topPad') topPad: number = 0;
  // 首页编辑态 / 课表添加页时隐藏底部页签
  @StorageLink('homeEditing') homeEditing: boolean = false;
  @StorageLink('scheduleAdding') scheduleAdding: boolean = false;
  // 页头距状态栏下缘的偏移（vp）
  @StorageLink('headInset') headInset: number = -1;

  private headTop(): number {
    return this.headInset >= 0 ? this.headInset : topInset(this.topPad);
  }
  @StorageLink('tabRoutesTick') tabRoutesTick: number = 0;
  @State navH: number = 0;
  @State demoKey: number = 0;
  // 设备是否支持沉浸光感材质
  @State immersive: boolean = false;
  // 当前按下的页签下标
  @State pressedIdx: number = -1;
  onRequestLogin: () => void = () => {};

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private iconOf(route: string): Resource {
    const n: string = TabLayout.iconOf(route);
    if (n === 'ic_tab_home') { return $r('app.media.ic_tab_home'); }
    if (n === 'ic_tab_me') { return $r('app.media.ic_tab_me'); }
    if (n === 'ic_tab_schedule') { return $r('app.media.ic_tab_schedule'); }
    if (n === 'ic_tab_score') { return $r('app.media.ic_tab_score'); }
    if (n === 'ic_tab_exam') { return $r('app.media.ic_tab_exam'); }
    if (n === 'ic_tab_library') { return $r('app.media.ic_tab_library'); }
    if (n === 'ic_tab_wsl') { return $r('app.media.ic_tab_wsl'); }
    return $r('app.media.ic_tab_features');
  }

  // 读一次 tabRoutesTick，编辑底栏保存后页签要跟着重画
  private tabRoutes(): string[] {
    if (this.tabRoutesTick < 0) {
      return [];
    }
    return TabLayout.all();
  }

  // 动态页签内容：首页 / 我的固定，中间三个按配置显示
  @Builder
  tabContent(route: string) {
    Stack() {
      if (route === 'home') {
        HomePane()
      } else if (route === 'schedule') {
        SchedulePane({ active: this.currentTab === TabLayout.indexOf('schedule') })
      } else if (route === 'scores') {
        ScoresPane()
      } else if (route === 'exams') {
        ExamsPane()
      } else if (route === 'library') {
        // 放进页签时由这里补顶部安全区
        Column() { LibraryPage() }
          .width('100%').height('100%')
      } else if (route === 'wsl') {
        Column() { WslHomePage() }
          .width('100%').height('100%')
      } else if (route === 'features') {
        Column() { FeaturesPage() }
          .width('100%').height('100%')
      } else {
        ProfilePane({
          onDemoChange: (): void => { this.demoKey++; },
          onRequestLogin: this.onRequestLogin
        })
      }
    }
    .width('100%')
    .height('100%')
  }

  aboutToAppear(): void {
    SafeAreaUtil.read(getContext(this), (s: number, n: number): void => {
      this.navH = n;
    });
    try {
      this.immersive = uiMaterial.isImmersiveMaterialSupported();
    } catch (e) {
      this.immersive = false;
    }
    // 仅在键不存在时初始化，避免覆盖外部设置的页签下标
    if (!AppStorage.has('tabIndex')) {
      AppStorage.setOrCreate<number>('tabIndex', 0);
    }
    if (!AppStorage.has('scheduleAdding')) {
      AppStorage.setOrCreate<boolean>('scheduleAdding', false);
    }
    AppStorage.setOrCreate<number>('homeEditTick', 0);
    AppStorage.setOrCreate<number>('tabRoutesTick', 0);
    DiagLog.add('光感', this.immersive ? '沉浸材质可用' : '沉浸材质不可用，已降级为普通悬浮页签');
  }

  // 页签文字/图标颜色
  private barFgColor(i: number): string {
    if (this.currentTab === i) {
      return this.theme().primary;
    }
    return this.isDark ? '#C2FFFFFF' : '#C21A201B';
  }

  // 单个页签内容（图标 + 文字）
  @Builder
  tabBarItem(route: string, i: number) {
    Column({ space: 2 }) {
      Image(this.iconOf(route))
        .width(20)
        .height(20)
        .objectFit(ImageFit.Contain)
        .fillColor(this.barFgColor(i))
      Text(TabLayout.labelOf(route))
        .fontSize(10)
        .fontColor(this.barFgColor(i))
        .fontWeight(this.currentTab === i ? FontWeight.Medium : FontWeight.Regular)
    }
    .width('100%')
    .height(TABBAR_H)
    .justifyContent(FlexAlign.Center)
  }

  private floatingStyle(): FloatingTabBarStyle {
    const s: FloatingTabBarStyle = {
      barSideMargin: TABBAR_SIDE,
      barBottomMargin: BAR_GAP,
      systemMaterial: this.immersiveMaterial()
    };
    return s;
  }

  // 底部页签的沉浸光感材质。不支持的设备返回 undefined，由系统降级。
  private immersiveMaterial(): uiMaterial.ImmersiveMaterial | undefined {
    if (!this.immersive) {
      return undefined;
    }
    return new uiMaterial.ImmersiveMaterial({
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: this.theme().barTint,
      applyShadow: false,
      interactive: true,
      lightEffect: { color: this.isDark ? '#B3C8E6C9' : '#B3A9DCB8' }
    });
  }

  build() {
    // 底部导航：系统悬浮页签负责材质，页面内容铺到物理边缘
    Tabs({ barPosition: BarPosition.End, index: this.currentTab }) {
      ForEach(this.tabRoutes(), (route: string, i: number): void => {
        TabContent() {
          this.tabContent(route)
        }
        .tabBar(this.tabBarItem(route, i))
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
      }, (route: string): string => 'pane-' + route)
    }
    .barMode(BarMode.Fixed)
    .barHeight(this.homeEditing || this.scheduleAdding ? 0 : TABBAR_H)
    // 悬浮页签需要 barOverlap + 非 vertical + BarPosition.End
    .barOverlap(true)
    .vertical(false)
    // 编辑态 / 课表添加页隐藏悬浮底板
    .barFloatingStyle(this.homeEditing || this.scheduleAdding
      ? { barSideMargin: 0, barBottomMargin: 0 } as FloatingTabBarStyle
      : this.floatingStyle())
    // 页签容器保持透明
    .barBackgroundColor('#00000000')
    // 关闭页签区域的额外模糊底板
    .barBackgroundBlurStyle(BlurStyle.NONE)
    .onChange((index: number): void => {
      this.currentTab = index;
    })
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme().bg)
  }
}

@Component
struct PaneTitle {
  title: string = '';
  subtitle: string = '';
  @StorageLink('isDark') isDark: boolean = false;

  build() {
    Column() {
      Text(this.title)
        .fontSize(20)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.of(this.isDark).textPrimary)
      if (this.subtitle.length > 0) {
        Text(this.subtitle)
          .fontSize(12)
          .fontColor(Theme.of(this.isDark).textSecondary)
          .margin({ top: 6 })
      }
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 20, right: 20, top: 2, bottom: 8 })
  }
}

@Component
struct EmptyCard {
  hint: string = '';
  @StorageLink('isDark') isDark: boolean = false;

  build() {
    Column() {
      Text(this.hint)
        .fontSize(13)
        .fontColor(Theme.of(this.isDark).textSecondary)
        .textAlign(TextAlign.Center)
    }
    // 用 Stretch 撑满父容器而不用 width('100%')：width 100% 再加上左右 margin 会
    // 让卡片比父容器宽 32vp，圆角被裁掉、看起来贴死屏幕两边。
    .alignSelf(ItemAlign.Stretch)
    .padding(24)
    .margin({ left: 16, right: 16, top: 8 })
    .backgroundColor(Theme.of(this.isDark).surface)
    .borderRadius(12)
  }
}

@Component
struct LivePill {
  @StorageLink('isDark') isDark: boolean = false;
  @Prop tone: string = 'ok';
  @Prop label: string = '';
  @Prop canTap: boolean = true;
  onTap: () => void = (): void => {};

  private dotColor(): string {
    if (this.tone === 'error') {
      return '#B23A3A';
    }
    if (this.tone === 'idle') {
      return Theme.of(this.isDark).tabInactive;
    }
    return Theme.of(this.isDark).primary;
  }

  build() {
    Row({ space: 6 }) {
      Circle()
        .width(6)
        .height(6)
        .backgroundColor(this.dotColor())
      Text(this.label)
        .fontSize(12)
        .fontColor(Theme.of(this.isDark).textSecondary)
      Text('↻')
        .fontSize(14)
        .fontColor(Theme.of(this.isDark).textSecondary)
    }
    .height(30)
    .padding({ left: 10, right: 10 })
    .backgroundColor(Theme.of(this.isDark).surfaceAlt)
    .borderRadius(15)
    .onClick((): void => {
      if (this.canTap) {
        this.onTap();
      }
    })
  }
}

@Component
struct PaneEmpty {
  @StorageLink('isDark') isDark: boolean = false;
  @Prop title: string = '';
  @Prop body: string = '';
  @Prop actionLabel: string = '';
  @Prop loading: boolean = false;
  @Prop topSpace: number = 0;
  onAction: () => void = (): void => {};

  build() {
    Column({ space: 14 }) {
      if (this.loading) {
        LoadingProgress()
          .width(42)
          .height(42)
          .color(Theme.of(this.isDark).primary)
      } else {
        Stack() {
          Text('i')
            .fontSize(22)
            .fontStyle(FontStyle.Italic)
            .fontWeight(FontWeight.Medium)
            .fontColor(Theme.of(this.isDark).primary)
        }
        .width(52)
        .height(52)
        .borderRadius(26)
        .backgroundColor(Theme.of(this.isDark).primarySoft)
      }
      Text(this.title)
        .fontSize(17)
        .fontWeight(FontWeight.Bold)
        .fontColor(Theme.of(this.isDark).textPrimary)
        .textAlign(TextAlign.Center)
      if (this.body.length > 0) {
        Text(this.body)
          .fontSize(13)
          .fontColor(Theme.of(this.isDark).textSecondary)
          .textAlign(TextAlign.Center)
          .lineHeight(19)
      }
      if (this.actionLabel.length > 0 && !this.loading) {
        Button(this.actionLabel, { type: ButtonType.Capsule })
          .width(96)
          .height(38)
          .fontSize(14)
          .backgroundColor(Theme.of(this.isDark).primary)
          .fontColor('#FFFFFF')
          .onClick((): void => { this.onAction(); })
      }
    }
    .width('100%')
    .height('100%')
    .padding({ left: 36, right: 36, top: this.topSpace, bottom: 118 })
    .justifyContent(FlexAlign.Center)
    .alignItems(HorizontalAlign.Center)
    .backgroundColor(Theme.of(this.isDark).bg)
  }
}

@Component
struct SchedulePane {
  @StorageLink('isDark') isDark: boolean = false;
  // 顶部安全区高度（Index 量好写进 AppStorage）：磨砂页头要先垫这么高
  @StorageLink('topPad') topPad: number = 0;
  // 顶部还差多少才到状态栏下缘。由 MainTabs 量一次后广播（见 headInset 写入处）：
  // 系统已经把内容让进安全区时它是 0，没让时才等于状态栏高度。
  @StorageLink('headInset') headInset: number = -1;

  private headTop(): number {
    return this.headInset >= 0 ? this.headInset : topInset(this.topPad);
  }
  // 仅当课表页在前台时才自动发起 SSO，避免冷启动弹登录
  @Prop @Watch('onActive') active: boolean = false;
  // 课表系统 SSO 落地成功后自增，触发本页重新拉数据（否则停在空白态）
  @StorageLink('scheduleTick') @Watch('onTick') tick: number = 0;
  // WebView 抓取已写入 store，这里只重绘
  @StorageLink('scheduleRev') @Watch('onRev') rev: number = 0;
  // JwDataStore 是普通单例，字段本身不可观察；页面用这些 @State 快照驱动重绘，
  // 否则刷新成功后缓存时间、错误提示和课表格子都不会跟着变。
  @State schedData: ScheduleResult | null = null;
  @State schedTs: number = 0;
  @State schedErr: string = '';
  @State schedNeedAuth: boolean = false;
  @State schedDemo: boolean = false;
  @State refreshNotice: string = '';
  @State refreshNoticeOk: boolean = false;
  @State refreshing: boolean = false;
  private noticeTimer: number = -1;
  // 左右滑动 / 点箭头的周偏移（0 = 本学期当前周）
  @State weekOffset: number = 0;
  // 设置项：是否显示非本周课程（显示时用灰块占位）
  @State showOtherWeek: boolean = true;
  // 周视图用原生 Swiper 分页：每一页就是一周，滑动时相邻周跟着手指进来。
  // 一旦分帧就会出现别的周闪一下 —— 交给 Swiper 就没有这个中间态了。
  private swiper: SwiperController = new SwiperController();
  @State detail: CourseBlock | null = null;
  // 卡片点进来时自增：不管上次停在哪个子页/弹层，都退回周视图课表本身
  @StorageLink('scheduleFocus') @Watch('onCardFocus') focusTick: number = 0;
  // 所以直接量页头实际高度当内容顶部的留白。
  @State headH: number = 0;
  private store: JwDataStore = JwDataStore.get();
  // 手动课程 / 临时任务 + 每周「不上」标记（和桌面卡片共用 cache/schedule_extra.json）
  @State extraData: ScheduleExtraData = emptyExtra();
  @State extraRev: number = 0;
  // 打开详情时当前显示的是第几周（周次 + 课程块决定「这一周这一次」）
  @State detailWeek: number = 0;
  // ── 添加 / 编辑课程页 ──
  @State addOpen: boolean = false;
  @State editId: string = '';
  @State fName: string = '';
  @State fRoom: string = '';
  @State fTeacher: string = '';
  @State fTemp: boolean = true;       // true 临时课（只在所选周显示）/ false 长期课
  @State fWeeks: number[] = [];
  @State fSlots: ManualSlot[] = [];
  @State pickerMode: number = 0;      // 0 无 / 1 周次选择 / 2 节次与星期选择
  @State pickerSlot: number = 0;
  @State pkWeekday: number = 1;
  @State pkStart: number = 1;
  @State pkEnd: number = 2;
  @State formErr: string = '';
  // 空白格选格态：点空白格只出浅灰「+」小卡片（无行列灰带），再点「+」进添加页；
  // 在空白格或「+」卡片上按住直接上下拖动，加号框实时跟手伸缩并显示行列高亮，松手直接进添加页。
  @State selDay: number = 0;
  @State selStart: number = 1;
  @State selEnd: number = 1;
  @State dragActive: boolean = false;
  private pressSec: number = 1;
  private pressLocalY: number = 0;
  private dragAnchor: number = 1;
  private lastDragEndAt: number = 0;
  private slotTouchDown: boolean = false;
  // 周数弹窗草稿：取消不改动 fWeeks，完成才写回；三个圆圈勾选态由 wkDraft 实时推导
  @State wkDraft: number[] = [];

  private filesDir(): string {
    try {
      return (getContext(this) as common.UIAbilityContext).filesDir;
    } catch (e) {
      return '';
    }
  }

  private loadExtra(): void {
    const dir: string = this.filesDir();
    const loaded: ScheduleExtraData = dir.length > 0 ? ScheduleExtraStore.load(dir) : emptyExtra();
    // 合并保护：内存里有、磁盘文件里暂时没有的手动课（如上次写盘抖动）合并保留并补写盘；
    // 手动删除已先从内存移除，不会被误恢复。
    let needSave: boolean = false;
    for (let i: number = 0; i < this.extraData.manual.length; i++) {
      const m: ManualCourse = this.extraData.manual[i];
      let found: boolean = false;
      for (let j: number = 0; j < loaded.manual.length; j++) {
        if (loaded.manual[j].id === m.id) {
          found = true;
          break;
        }
      }
      if (!found) {
        loaded.manual.push(m);
        needSave = true;
      }
    }
    this.extraData = loaded;
    this.extraRev = this.extraRev + 1;
    if (needSave && dir.length > 0) {
      ScheduleExtraStore.save(dir, this.extraData);
    }
  }

  private persistExtra(): void {
    const dir: string = this.filesDir();
    if (dir.length === 0) {
      return;
    }
    ScheduleExtraStore.save(dir, this.extraData);
    // 让桌面今日课程 / 整周卡片立刻同步（变灰、临时课、手动课）
    CardData.push(dir).catch((): void => {});
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1600 });
    } catch (e) {
      // 提示失败不影响数据保存
    }
  }

  private uidOf(b: CourseBlock): string {
    if (b.uid !== undefined && b.uid.length > 0) {
      return b.uid;
    }
    return officialUid(b.weekday, b.startSection, b.courseName);
  }

  private skipKeyOf(b: CourseBlock, week: number): string {
    return occurrenceKey(week, this.uidOf(b), b.weekday, b.startSection, b.courseName);
  }

  private isSkipped(b: CourseBlock, week: number): boolean {
    if (week <= 0) {
      return false;
    }
    return this.extraData.skipped.indexOf(this.skipKeyOf(b, week)) >= 0;
  }

  private manualBlocks(): CourseBlock[] {
    const out: CourseBlock[] = [];
    for (let i: number = 0; i < this.extraData.manual.length; i++) {
      const m: ManualCourse = this.extraData.manual[i];
      for (let k: number = 0; k < m.slots.length; k++) {
        const slot: ManualSlot = m.slots[k];
        const b: CourseBlock = {
          weekday: slot.weekday,
          startSection: slot.startSection,
          sectionCount: slot.sectionCount,
          courseName: m.name,
          teacher: m.teacher,
          room: m.room,
          weeks: m.weeks,
          timeText: slot.timeText,
          weekList: m.weekList,
          uid: manualUid(m.id, k),
          manual: true,
          temp: m.temp,
          manualId: m.id
        };
        out.push(b);
      }
    }
    return out;
  }

  private allBlocks(): CourseBlock[] {
    const out: CourseBlock[] = [];
    // 手动添加的课程排最前：与教务课时间重叠时优先保证用户自己加的课能显示，不被 clash 挤掉
    const mb: CourseBlock[] = this.manualBlocks();
    for (let i: number = 0; i < mb.length; i++) {
      out.push(mb[i]);
    }
    const s: ScheduleResult | null = this.schedData;
    if (s !== null) {
      for (let i: number = 0; i < s.blocks.length; i++) {
        out.push(s.blocks[i]);
      }
    }
    return out;
  }

  private manualById(id: string): ManualCourse | null {
    for (let i: number = 0; i < this.extraData.manual.length; i++) {
      if (this.extraData.manual[i].id === id) {
        return this.extraData.manual[i];
      }
    }
    return null;
  }

  private weekdayName(day: number): string {
    return day >= 1 && day <= 7 ? WEEKDAYS[day - 1] : '';
  }

  private sectionLabel(start: number, count: number): string {
    const n: number = count > 0 ? count : 1;
    const end: number = start + n - 1;
    return end > start ? ('第' + start.toString() + '-' + end.toString() + '节')
      : ('第' + start.toString() + '节');
  }

  private slotText(start: number, count: number): string {
    const endSec: number = start + (count > 0 ? count : 1) - 1;
    const a: string = CourseTimes.startOf(start);
    const b: string = CourseTimes.endOf(endSec);
    return a.length > 0 && b.length > 0 ? (a + '-' + b) : '';
  }

  private slotLabel(weekday: number, start: number, count: number): string {
    return this.weekdayName(weekday) + ' ' + this.sectionLabel(start, count);
  }

  private detailMeta(b: CourseBlock): string {
    let t: string = b.timeText;
    if (t.length === 0) {
      t = this.slotText(b.startSection, b.sectionCount);
    }
    const sec: string = this.sectionLabel(b.startSection, b.sectionCount);
    return this.weekdayName(b.weekday) + ' | ' + sec + (t.length > 0 ? (' | ' + t) : '');
  }

  private detailWeeks(b: CourseBlock): string {
    let w: string = '';
    if (b.weekList !== undefined && b.weekList.length > 0) {
      w = weeksText(b.weekList);
    } else {
      w = b.weeks;
    }
    if (b.manual !== true && w.length > 0 && w.charAt(0) !== '第') {
      w = '第' + w;
    }
    if (b.manual === true) {
      return (b.temp === true ? '临时课' : '长期课') + (w.length > 0 ? (' · ' + w) : '');
    }
    return w;
  }

  private detailSkipped(): boolean {
    const b: CourseBlock | null = this.detail;
    if (b === null || this.detailWeek <= 0 || !this.inWeek(b, this.detailWeek)) {
      return false;
    }
    return this.isSkipped(b, this.detailWeek);
  }

  private detailCanSkip(): boolean {
    const b: CourseBlock | null = this.detail;
    return b !== null && this.inWeek(b, this.detailWeek) && this.detailWeek > 0;
  }

  private openDetail(b: CourseBlock, week: number): void {
    this.selDay = 0;
    this.detail = b;
    this.detailWeek = week;
  }

  private editDetailManual(): void {
    const b: CourseBlock | null = this.detail;
    if (b !== null && b.manualId !== undefined) {
      this.openEditManual(b.manualId);
    }
  }

  private toggleDetailSkip(): void {
    const b: CourseBlock | null = this.detail;
    if (b === null || !this.detailCanSkip()) {
      return;
    }
    const key: string = this.skipKeyOf(b, this.detailWeek);
    const next: string[] = this.extraData.skipped.slice();
    const idx: number = next.indexOf(key);
    if (idx >= 0) {
      next.splice(idx, 1);
      this.toast('已恢复本周上课');
    } else {
      next.push(key);
      this.toast('已标记本周不上');
    }
    this.extraData = { manual: this.extraData.manual, skipped: next };
    this.extraRev = this.extraRev + 1;
    this.persistExtra();
  }

  // ── 添加 / 编辑课程页逻辑 ──
  private selectableSections(): number[] {
    const out: number[] = [];
    const n: number = CourseTimes.count();
    for (let i: number = 1; i <= n; i++) {
      out.push(i);
    }
    return out;
  }

  private pickerWeeks(): number[] {
    const out: number[] = [];
    const n: number = this.weekLimit();
    for (let i: number = 1; i <= n; i++) {
      out.push(i);
    }
    return out;
  }

  // 空白格单击：只显示浅灰「+」小卡片（不显示行列灰带），不直接跳添加页
  private onBlankTap(day: number): void {
    if (Date.now() - this.lastDragEndAt < 350 || this.dragActive) {
      return;
    }
    this.selDay = day;
    this.selStart = this.pressSec;
    this.selEnd = this.pressSec;
  }

  // 点击选中的「+」卡片：进入添加课程页，预填当前选中的星期与起止节次
  private tapPlusCard(): void {
    if (Date.now() - this.lastDragEndAt < 350) {
      return;
    }
    const d: number = this.selDay;
    const s: number = this.selStart;
    const e: number = this.selEnd;
    this.selDay = 0;
    this.openAddCourse(d, s, e);
  }

  // 按住直接拖动（不需要长按）：一达到位移阈值立即进入扩选态
  private startSlotDrag(day: number): void {
    this.dragActive = true;
    this.dragAnchor = this.pressSec;
    this.selDay = day;
    this.selStart = this.pressSec;
    this.selEnd = this.pressSec;
  }

  // 手指当前位置严格跟手：手指移到哪一节就扩到哪一节，往回缩立即缩回
  private moveSlotDrag(e: GestureEvent): void {
    if (!this.dragActive) {
      return;
    }
    const curY: number = this.pressLocalY + e.offsetY;
    let target: number = Math.floor(curY / SchedulePane.ROW_H) + 1;
    const maxSec: number = this.rows();
    if (target < 1) {
      target = 1;
    }
    if (target > maxSec) {
      target = maxSec;
    }
    this.selStart = Math.min(this.dragAnchor, target);
    this.selEnd = Math.max(this.dragAnchor, target);
  }

  // 拖动松手：自动进入添加课程页并填好起止节次
  private endSlotDrag(): void {
    if (!this.dragActive) {
      return;
    }
    this.dragActive = false;
    this.lastDragEndAt = Date.now();
    const d: number = this.selDay;
    const s: number = this.selStart;
    const e: number = this.selEnd;
    this.selDay = 0;
    if (d >= 1) {
      this.openAddCourse(d, s, e);
    }
  }

  private cancelSlotDrag(): void {
    this.dragActive = false;
  }

  private openAddCourse(day: number, startSec: number, endSec: number = 0): void {
    this.selDay = 0;
    this.dragActive = false;
    this.editId = '';
    this.fName = '';
    this.fRoom = '';
    this.fTeacher = '';
    this.fTemp = true;
    // 课程周期默认只有外面课表当前查看的那一周
    this.fWeeks = [this.displayWeek()];
    const wd: number = day >= 1 && day <= 7 ? day : SchedulePane.today();
    const maxSec: number = CourseTimes.count();
    let start: number = startSec >= 1 && startSec <= maxSec ? startSec : 1;
    let count: number = 2;
    if (endSec >= start) {
      count = Math.min(endSec, maxSec) - start + 1;
    }
    if (start + count - 1 > maxSec) {
      count = Math.max(1, maxSec - start + 1);
    }
    const slot: ManualSlot = {
      weekday: wd,
      startSection: start,
      sectionCount: count,
      timeText: this.slotText(start, count)
    };
    this.fSlots = [slot];
    this.formErr = '';
    this.pickerMode = 0;
    animateTo({ duration: 280, curve: Curve.Friction }, (): void => {
      this.addOpen = true;
      AppStorage.setOrCreate<boolean>('scheduleAdding', true);
    });
  }

  private openEditManual(id: string): void {
    const m: ManualCourse | null = this.manualById(id);
    if (m === null) {
      return;
    }
    this.editId = m.id;
    this.fName = m.name;
    this.fRoom = m.room;
    this.fTeacher = m.teacher;
    this.fTemp = m.temp;
    this.fWeeks = m.weekList.slice();
    const slots: ManualSlot[] = [];
    for (let i: number = 0; i < m.slots.length; i++) {
      const s: ManualSlot = m.slots[i];
      slots.push({
        weekday: s.weekday,
        startSection: s.startSection,
        sectionCount: s.sectionCount,
        timeText: s.timeText
      });
    }
    this.fSlots = slots;
    this.formErr = '';
    this.pickerMode = 0;
    this.detail = null;
    animateTo({ duration: 280, curve: Curve.Friction }, (): void => {
      this.addOpen = true;
      AppStorage.setOrCreate<boolean>('scheduleAdding', true);
    });
  }

  private closeAddCourse(): void {
    this.selDay = 0;
    this.formErr = '';
    animateTo({ duration: 240, curve: Curve.Friction }, (): void => {
      this.addOpen = false;
      this.pickerMode = 0;
      AppStorage.setOrCreate<boolean>('scheduleAdding', false);
    });
  }

  // 底部菜单统一带动画开关：弹出时收起软键盘避免遮挡面板
  private changePickerMode(m: number): void {
    if (m !== 0) {
      try {
        focusControl.requestFocus('');
      } catch (e) {
      }
    }
    const dur: number = m === 0 ? 220 : 260;
    animateTo({ duration: dur, curve: Curve.Friction }, (): void => {
      this.pickerMode = m;
    });
  }

  private openWeekPicker(): void {
    this.wkDraft = this.fWeeks.slice();
    this.changePickerMode(1);
  }

  private openSlotPicker(idx: number): void {
    if (idx < 0 || idx >= this.fSlots.length) {
      return;
    }
    const s: ManualSlot = this.fSlots[idx];
    this.pickerSlot = idx;
    this.pkWeekday = s.weekday;
    this.pkStart = s.startSection;
    this.pkEnd = s.startSection + s.sectionCount - 1;
    this.changePickerMode(2);
  }

  // 根据当前草稿周数集合推导顶部圆圈勾选：1=单周，2=双周，3=全选，0=自定义(三不勾)
  private wkModeType(): number {
    const all: number[] = this.pickerWeeks();
    if (this.wkDraft.length === all.length && this.sameWeekSet(this.wkDraft, all)) {
      return 3;
    }
    const odds: number[] = [];
    const evens: number[] = [];
    for (let i: number = 0; i < all.length; i++) {
      if (all[i] % 2 === 1) {
        odds.push(all[i]);
      } else {
        evens.push(all[i]);
      }
    }
    if (odds.length > 0 && this.sameWeekSet(this.wkDraft, odds)) {
      return 1;
    }
    if (evens.length > 0 && this.sameWeekSet(this.wkDraft, evens)) {
      return 2;
    }
    return 0;
  }

  private sameWeekSet(a: number[], b: number[]): boolean {
    if (a.length !== b.length) {
      return false;
    }
    for (let i: number = 0; i < b.length; i++) {
      if (a.indexOf(b[i]) < 0) {
        return false;
      }
    }
    return true;
  }

  // 点击顶部圆圈选项：未勾则选中对应集合；已勾（再点一次）则取消所有已选周
  private tapWeekMode(kind: number): void {
    if (this.wkModeType() === kind) {
      this.wkDraft = [];
      return;
    }
    const all: number[] = this.pickerWeeks();
    if (kind === 3) {
      this.wkDraft = all.slice();
      return;
    }
    const out: number[] = [];
    for (let i: number = 0; i < all.length; i++) {
      const w: number = all[i];
      if ((kind === 1 && w % 2 === 1) || (kind === 2 && w % 2 === 0)) {
        out.push(w);
      }
    }
    this.wkDraft = out;
  }

  // 手动切换某个周方块：勾选态由 wkDraft 重新推导，不再匹配时对应勾自动消失
  private toggleWeekDraft(w: number): void {
    const next: number[] = this.wkDraft.slice();
    const idx: number = next.indexOf(w);
    if (idx >= 0) {
      next.splice(idx, 1);
    } else {
      next.push(w);
    }
    next.sort((a: number, b: number): number => a - b);
    this.wkDraft = next;
  }

  private confirmWeekPicker(): void {
    this.fWeeks = this.wkDraft.slice();
    this.changePickerMode(0);
  }

  private pickWeekday(day: number): void {
    this.pkWeekday = day;
  }

  private pickStart(sec: number): void {
    this.pkStart = sec;
    if (this.pkEnd < sec) {
      this.pkEnd = sec;
    }
  }

  private pickEnd(sec: number): void {
    this.pkEnd = sec;
    if (this.pkStart > sec) {
      this.pkStart = sec;
    }
  }

  private confirmSlotPicker(): void {
    if (this.pickerSlot < 0 || this.pickerSlot >= this.fSlots.length) {
      this.changePickerMode(0);
      return;
    }
    const count: number = this.pkEnd - this.pkStart + 1;
    const updated: ManualSlot = {
      weekday: this.pkWeekday,
      startSection: this.pkStart,
      sectionCount: count > 0 ? count : 1,
      timeText: this.slotText(this.pkStart, count > 0 ? count : 1)
    };
    const next: ManualSlot[] = this.fSlots.slice();
    next[this.pickerSlot] = updated;
    this.fSlots = next;
    this.changePickerMode(0);
  }

  private addFormSlot(): void {
    const base: ManualSlot = this.fSlots.length > 0 ? this.fSlots[this.fSlots.length - 1]
      : { weekday: SchedulePane.today(), startSection: 1, sectionCount: 2, timeText: '10:10-11:45' };
    let start: number = base.startSection + 2;
    if (start > CourseTimes.count() - 1) {
      start = 1;
    }
    const count: number = start + 1 <= CourseTimes.count() ? 2 : 1;
    const slot: ManualSlot = {
      weekday: base.weekday,
      startSection: start,
      sectionCount: count,
      timeText: this.slotText(start, count)
    };
    const next: ManualSlot[] = this.fSlots.slice();
    next.push(slot);
    this.fSlots = next;
    this.openSlotPicker(next.length - 1);
  }

  private removeFormSlot(idx: number): void {
    if (this.fSlots.length <= 1) {
      return;
    }
    const next: ManualSlot[] = this.fSlots.slice();
    next.splice(idx, 1);
    this.fSlots = next;
  }

  private saveManualCourse(): void {
    const name: string = this.fName.trim();
    if (name.length === 0) {
      this.formErr = '请填写课程或任务名称';
      this.toast(this.formErr);
      return;
    }
    if (this.fWeeks.length === 0) {
      this.formErr = '至少选择一周';
      this.toast('请选择课程周期（至少一周）');
      return;
    }
    if (this.fSlots.length === 0) {
      this.formErr = '至少设置一个上课时间';
      this.toast('请设置上课时间');
      return;
    }
    const wl: number[] = this.fWeeks.slice();
    wl.sort((a: number, b: number): number => a - b);
    const slots: ManualSlot[] = [];
    for (let i: number = 0; i < this.fSlots.length; i++) {
      const s: ManualSlot = this.fSlots[i];
      const cnt: number = s.sectionCount > 0 ? s.sectionCount : 1;
      slots.push({
        weekday: s.weekday,
        startSection: s.startSection,
        sectionCount: cnt,
        timeText: s.timeText.length > 0 ? s.timeText : this.slotText(s.startSection, cnt)
      });
    }
    let id: string = this.editId;
    if (id.length === 0) {
      id = 'm' + Date.now().toString() + Math.floor(Math.random() * 1000).toString();
    }
    const m: ManualCourse = {
      id: id,
      name: name,
      room: this.fRoom.trim(),
      teacher: this.fTeacher.trim(),
      weeks: weeksText(wl),
      weekList: wl,
      slots: slots,
      temp: this.fTemp
    };
    const manual: ManualCourse[] = this.extraData.manual.slice();
    let replaced: boolean = false;
    for (let i: number = 0; i < manual.length; i++) {
      if (manual[i].id === id) {
        manual[i] = m;
        replaced = true;
        break;
      }
    }
    if (!replaced) {
      manual.push(m);
    }
    this.extraData = { manual: manual, skipped: this.extraData.skipped };
    this.extraRev = this.extraRev + 1;
    this.persistExtra();
    this.closeAddCourse();
    this.toast('已保存');
  }

  private deleteManualCourse(id: string): void {
    const manual: ManualCourse[] = [];
    for (let i: number = 0; i < this.extraData.manual.length; i++) {
      if (this.extraData.manual[i].id !== id) {
        manual.push(this.extraData.manual[i]);
      }
    }
    const skipped: string[] = [];
    const prefix: string = '|m:' + id + ':';
    for (let i: number = 0; i < this.extraData.skipped.length; i++) {
      if (this.extraData.skipped[i].indexOf(prefix) < 0) {
        skipped.push(this.extraData.skipped[i]);
      }
    }
    this.extraData = { manual: manual, skipped: skipped };
    this.extraRev = this.extraRev + 1;
    this.persistExtra();
    this.detail = null;
    this.closeAddCourse();
    this.toast('已删除');
  }

  private deleteEditing(): void {
    if (this.editId.length > 0) {
      this.deleteManualCourse(this.editId);
    }
  }

  // bottomBuilder（学期/周次行 + 提示条 + 星期栏）自然高度（vp）。
  // 不能用 onAreaChange 量：HDS 按 bottomBuilder.height 约束子容器最大高度，会把子 Column 压到传入高度导致永远测不出增量。
  private bottomH(): number {
    // 学期/周次行：‹ › 按钮高 26vp + 底部 padding 6vp = 32vp（实测 112px）
    let h: number = 32;
    const notice: string = this.noticeText();
    if (notice.length > 0) {
      const hasBtn: boolean = !this.refreshing && this.schedNeedAuth;
      // 11fp 文字可用宽：无登录按钮约 1194px（每行约 29 字），有登录按钮约 941px（每行约 22 字）；保守取 28 / 21 全角字每行
      const perLine: number = hasBtn ? 21 : 28;
      let units: number = 0;
      for (let i = 0; i < notice.length; i++) {
        units += notice.charCodeAt(i) < 128 ? 0.56 : 1.0;
      }
      const lines: number = Math.min(3, Math.max(1, Math.ceil(units / perLine)));
      // 文字行高实测 45px≈12.9vp，底部 padding 6vp；有「登录课表」按钮（高 79px≈22.6vp）时行高不低于按钮
      h += Math.max(lines * 12.9, hasBtn ? 22.6 : 0) + 6;
    }
    // 星期栏 dayHead 24vp + 底部 padding 4vp = 28vp
    h += 28;
    return Math.ceil(h);
  }

  private headHeight(): number {
    // 课表 Scroll 布局顶在屏幕顶 y=0（dump bounds 的 168 是父容器裁剪值），需垫状态栏下缘 + BAR_H + bottomBuilder + 模糊延伸 FADE_H + 8vp 呼吸间距
    return (this.headTop() - HEAD_GAP) + HdsHeader.BAR_H + this.bottomH() + HdsHeader.FADE_H + 8;
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  // ── 周视图网格尺寸 ──
  private static readonly ROW_H: number = 58;
  private static readonly RAIL_W: number = 34;
  private static readonly MIN_ROWS: number = 12;
  // 磨砂页头高度（标题行 + 学期/周次行 + 星期表头），内容层用它留出呼吸区。
  // 略微给余量：宁可内容起得稍低一点，也不能让内容钻进页头底下看不见。
  private static readonly HEAD_H: number = 108;



  // 这样一学期看下来颜色是稳定的，不会每次刷新换色。
  private static readonly LIGHT_FILL: string[] = [
    '#FAD4DE', '#CDE6F6', '#D5EBD0', '#FCE3C3', '#DED6F4', '#F8DCCC', '#CFEDE7', '#EBD9F0'
  ];
  private static readonly DARK_FILL: string[] = [
    '#3D2A32', '#243440', '#26382B', '#3B3222', '#302C42', '#3A2C24', '#203632', '#342A3A'
  ];

  private syncFromStore(): void {
    this.schedData = this.store.schedule;
    this.schedTs = this.store.lastScheduleTs;
    this.schedErr = this.store.scheduleError;
    this.schedNeedAuth = this.store.scheduleNeedAuth;
    this.schedDemo = this.store.isDemo;
  }

  onTick(): void {
    this.refresh();
  }

  onRev(): void {
    // WebView 抓取已写入 store：同步成页面可观察的快照，格子和缓存时间才会重绘。
    this.clearNotice();
    this.refreshNotice = '';
    this.syncFromStore();
    this.loadExtra();
    if (this.schedErr.length === 0 && this.schedTs > 0) {
      this.showNotice('已更新 · ' + DateUtil.formatClock(this.schedTs), true, 6000);
    }
  }

  // 卡片点进来：把可能还开着的课程详情 / 添加页收掉，回到课表本体
  onCardFocus(): void {
    this.detail = null;
    if (this.addOpen) {
      this.closeAddCourse();
    }
  }

  aboutToAppear(): void {
    this.showOtherWeek = Prefs.getBool(Prefs.SHOW_OTHER_WEEK, true);
    this.syncFromStore();
    this.loadExtra();
    // 未登录（免登录版首次进店就是这状态）不要去拉课表：refreshSchedule 会先
    // 去 renew 一次教务/课表会话，没凭据时要在网络里空转到超时，页面就卡在
    // 「正在从课表系统读取…」好几秒。直接显示空态 + 「登录课表系统」按钮即可。
    if (!AppState.get().session.hasCredentials()) {
      return;
    }
    // 首次进入无缓存时自动加载
    if (this.schedData === null || this.cacheTooOld()) {
      this.refresh();
    }
  }

  private cacheTooOld(): boolean {
    const s: ScheduleResult | null = this.schedData;
    if (s === null || s.blocks.length === 0) {
      return false;
    }
    return s.blocks[0].weekList === undefined;
  }

  private static today(): number {
    const d: number = new Date().getDay();
    return d === 0 ? 7 : d;
  }

  // 网格总行数：至少 12 节，有课排得更靠后就跟着加，避免最后两节被截掉。
  private rows(): number {
    let n: number = SchedulePane.MIN_ROWS;
    const all: CourseBlock[] = this.allBlocks();
    for (let i: number = 0; i < all.length; i++) {
      const end: number = all[i].startSection + all[i].sectionCount - 1;
      if (end > n) {
        n = end;
      }
    }
    return n;
  }

  private sectionList(): number[] {
    const out: number[] = [];
    const n: number = this.rows();
    for (let i: number = 1; i <= n; i++) {
      out.push(i);
    }
    return out;
  }

  private timeOf(sec: number): string {
    return CourseTimes.startOf(sec);
  }

  private fillOf(name: string): string {
    let h: number = 7;
    for (let i: number = 0; i < name.length; i++) {
      h = (h * 31 + name.charCodeAt(i)) % 9973;
    }
    const palette: string[] = this.isDark ? SchedulePane.DARK_FILL : SchedulePane.LIGHT_FILL;
    return palette[h % palette.length];
  }

  private cellText(): string {
    return this.isDark ? '#DCE7DF' : '#2C3A32';
  }

  private cellTextSoft(): string {
    return this.isDark ? '#9FB3A6' : '#5C6A61';
  }

  // 非本周课的灰块
  private greyFill(): string {
    return this.isDark ? '#242926' : '#ECEEEA';
  }

  private greyText(): string {
    return this.isDark ? '#7C8A81' : '#98A19B';
  }

  private isToday(day: number): boolean {
    return day === SchedulePane.today();
  }

  // 周次过滤。优先用接口给的精确周次 weekList（weekIndexes 原样），
  // 这样「1-4,6-13 周」「单周」「第 7 周」这些写法都不会判错。
  // 只有旧缓存没有 weekList 时才退回解析 weeks 文本。
  private inWeek(b: CourseBlock, week: number): boolean {
    if (week <= 0) {
      return true;
    }
    const list: number[] | undefined = b.weekList;
    if (list !== undefined && list.length > 0) {
      return list.indexOf(week) >= 0;
    }
    const raw: string = b.weeks.replace(/[周\s第]/g, '');
    if (raw.length === 0) {
      // 一条周次信息都没有：宁可当成本周有课，不要凭空消失
      return true;
    }
    const odd: boolean = b.weeks.indexOf('单') >= 0;
    const even: boolean = b.weeks.indexOf('双') >= 0;
    const parts: string[] = raw.split(',');
    for (let i: number = 0; i < parts.length; i++) {
      const p: string = parts[i];
      if (p.length === 0) {
        continue;
      }
      const dash: number = p.indexOf('-');
      let a: number = NaN;
      let z: number = NaN;
      if (dash > 0) {
        a = Number.parseInt(p.substring(0, dash));
        z = Number.parseInt(p.substring(dash + 1));
      } else {
        a = Number.parseInt(p);
        z = a;
      }
      if (isNaN(a) || isNaN(z)) {
        continue;
      }
      if (week >= a && week <= z) {
        if (odd && week % 2 === 0) {
          continue;
        }
        if (even && week % 2 === 1) {
          continue;
        }
        return true;
      }
    }
    return false;
  }

  // 当前显示第几周（学期当前周 + 用户左右滑动的偏移）
  private displayWeek(): number {
    const base: number = this.baseWeek();
    const w: number = base + this.weekOffset;
    return w < 1 ? 1 : w;
  }

  // 本周 = 按学期开始日期推算（干不过 weekIndex 的兜底 1，见 currentWeekOf 注释）
  private baseWeek(): number {
    return currentWeekOf(this.schedData);
  }

  // Swiper 的页序：第 1 周 … 最后一教学周
  private weekList(): number[] {
    const out: number[] = [];
    const n: number = this.weekLimit();
    for (let w: number = 1; w <= n; w++) {
      out.push(w);
    }
    return out;
  }

  // 周数上限：至少 25 周（手动添加课程默认第 1-25 周，也能滑到这些周查看），
  // 再合并课表和手动课程里的最大周次。
  private weekLimit(): number {
    let max: number = 25;
    const s: ScheduleResult | null = this.schedData;
    if (s !== null) {
      for (let i: number = 0; i < s.blocks.length; i++) {
        const wl: number[] | undefined = s.blocks[i].weekList;
        if (wl !== undefined && wl.length > 0) {
          for (let k: number = 0; k < wl.length; k++) {
            if (wl[k] > max) {
              max = wl[k];
            }
          }
          continue;
        }
        const raw: string = s.blocks[i].weeks.replace(/[周\s]/g, '');
        if (raw.length === 0) {
          continue;
        }
        const parts: string[] = raw.split(',');
        for (let k: number = 0; k < parts.length; k++) {
          const p: string = parts[k];
          const dash: number = p.indexOf('-');
          const n: number = Number.parseInt(dash > 0 ? p.substring(dash + 1) : p);
          if (!isNaN(n) && n > max) {
            max = n;
          }
        }
      }
    }
    for (let i: number = 0; i < this.extraData.manual.length; i++) {
      const wl: number[] = this.extraData.manual[i].weekList;
      for (let k: number = 0; k < wl.length; k++) {
        if (wl[k] > max) {
          max = wl[k];
        }
      }
    }
    return max;
  }

  // 翻周：直接让 Swiper 走到目标页，动画、跟手、回弹全由 Swiper 负责
  private shiftWeek(delta: number): void {
    const target: number = this.displayWeek() + delta;
    if (target < 1 || target > this.weekLimit()) {
      return;
    }
    this.swiper.changeIndex(target - 1);
  }

  // 回到本学期当前周
  private backToNow(): void {
    const base: number = this.baseWeek();
    if (this.displayWeek() === base) {
      return;
    }
    this.swiper.changeIndex(base - 1);
  }

  private toggleOtherWeek(): void {
    this.showOtherWeek = !this.showOtherWeek;
    Prefs.setBool(Prefs.SHOW_OTHER_WEEK, this.showOtherWeek);
  }

  // 某一列要画的格子：本周课（彩色）+ 非本周课（灰块占位，受开关控制）。
  // 手动「临时课」只在自己的周次出现，别的周连非本周占位都不画；
  // 手动「长期课」和教务课一样，别的周在开启「显示非本周」时灰块占位。
  // 同一节/同一段位置只放一个块 —— 叠在一起会互相糊住（两门不同周次的课可能落在同一格）。
  private blocksOf(day: number, week: number): CellBlock[] {
    const out: CellBlock[] = [];
    const all: CourseBlock[] = this.allBlocks();
    const used: number[] = [];
    for (let i: number = 0; i < all.length; i++) {
      const b: CourseBlock = all[i];
      if (b.weekday !== day || !this.inWeek(b, week)) {
        continue;
      }
      const span: number[] = [];
      for (let k: number = 0; k < b.sectionCount; k++) {
        span.push(b.startSection + k);
      }
      let clash: boolean = false;
      for (let k: number = 0; k < span.length; k++) {
        if (used.indexOf(span[k]) >= 0) {
          clash = true;
        }
      }
      if (clash) {
        continue;
      }
      for (let k: number = 0; k < span.length; k++) {
        used.push(span[k]);
      }
      out.push(new CellBlock(b, true, this.isSkipped(b, week)));
    }
    if (this.showOtherWeek) {
      for (let i: number = 0; i < all.length; i++) {
        const b: CourseBlock = all[i];
        if (b.weekday !== day || this.inWeek(b, week)) {
          continue;
        }
        // 临时课不参与「非本周」占位：不在设定的周就彻底不显示
        if (b.manual === true && b.temp === true) {
          continue;
        }
        const span: number[] = [];
        for (let k: number = 0; k < b.sectionCount; k++) {
          span.push(b.startSection + k);
        }
        let clash: boolean = false;
        for (let k: number = 0; k < span.length; k++) {
          if (used.indexOf(span[k]) >= 0) {
            clash = true;
          }
        }
        if (clash) {
          continue;
        }
        for (let k: number = 0; k < span.length; k++) {
          used.push(span[k]);
        }
        out.push(new CellBlock(b, false, false));
      }
    }
    out.sort((a: CellBlock, b: CellBlock): number => a.b.startSection - b.b.startSection);
    return out;
  }

  private semesterText(): string {
    const s: ScheduleResult | null = this.schedData;
    if (s === null) {
      return '未获取学期';
    }
    if (s.semesterLabel.length > 0) {
      return s.semesterLabel;
    }
    return s.term.length > 0 ? s.term : '未获取学期';
  }

  private weekText(): string {
    if (this.schedData === null) {
      return '';
    }
    return '第 ' + this.displayWeek() + ' 周';
  }

  private cacheLabel(): string {
    return this.schedTs === 0 ? '' : DateUtil.cacheLabelSec(this.schedTs);
  }

  private clearNotice(): void {
    if (this.noticeTimer >= 0) {
      clearTimeout(this.noticeTimer);
      this.noticeTimer = -1;
    }
  }

  private showNotice(text: string, ok: boolean, autoHideMs: number = 0): void {
    this.clearNotice();
    this.refreshNotice = text;
    this.refreshNoticeOk = ok;
    if (autoHideMs > 0) {
      this.noticeTimer = setTimeout((): void => {
        this.refreshNotice = '';
        this.noticeTimer = -1;
      }, autoHideMs);
    }
  }

  private noticeText(): string {
    if (this.refreshing) {
      return '正在刷新课表，请稍候…';
    }
    if (this.refreshNotice.length > 0) {
      return this.refreshNotice;
    }
    if (this.schedErr.length > 0) {
      const keep: string = this.schedTs > 0
        ? '，仍显示 ' + DateUtil.formatClock(this.schedTs) + ' 的缓存' : '';
      return '同步失败：' + this.schedErr + keep;
    }
    return '';
  }

  private noticeOk(): boolean {
    return !this.refreshing && this.refreshNotice.length > 0 && this.refreshNoticeOk;
  }

  private noticeColor(): string {
    if (this.noticeOk()) {
      return Theme.of(this.isDark).primary;
    }
    if (this.refreshing) {
      return Theme.of(this.isDark).textSecondary;
    }
    return this.isDark ? '#F08A8A' : '#B23A3A';
  }

  private setFailureNotice(): void {
    const keep: string = this.schedTs > 0
      ? '，仍显示 ' + DateUtil.formatClock(this.schedTs) + ' 的缓存' : '';
    const why: string = this.schedErr.length > 0 ? this.schedErr : '没有取到新的课表数据';
    this.showNotice('刷新失败：' + why + keep, false);
  }

  private async refresh(): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.clearNotice();
    this.refreshNotice = '';
    this.refreshing = true;
    const hadData: boolean = this.schedData !== null;
    const beforeTs: number = this.schedTs;
    const weekBefore: number = this.displayWeek();
    await JwRepository.refreshSchedule();
    this.refreshing = false;
    this.syncFromStore();
    this.loadExtra();
    // 刷新前后保持用户正在看的周次不变，避免刷新后课表跳走让人误以为手动课程没了
    if (weekBefore >= 1 && weekBefore <= this.weekLimit() && this.displayWeek() !== weekBefore) {
      this.weekOffset = weekBefore - this.baseWeek();
      this.swiper.changeIndex(weekBefore - 1);
    }
    if (this.schedErr.length === 0 && this.schedData !== null && this.schedTs > beforeTs) {
      this.showNotice('已更新 · ' + DateUtil.formatClock(this.schedTs), true, 6000);
      if (hadData) {
        try {
          this.getUIContext().getPromptAction().showToast({ message: '课表已更新', duration: 1500 });
        } catch (e) {
          // 吐司失败不影响页头里的更新提示。
        }
      }
    } else if (this.schedErr.length > 0 || this.schedData === null) {
      this.setFailureNotice();
    } else {
      // 请求结束但时间戳没有变化：明确告诉用户没有确认到更新，不能假装成功。
      const keep: string = this.schedTs > 0
        ? '，仍显示 ' + DateUtil.formatClock(this.schedTs) + ' 的缓存' : '';
      this.showNotice('刷新未确认到新数据' + keep + '，请稍后再试', false);
    }
  }

  // 登录统一收在「我的」页，课表页只显示页内登录按钮
  onActive(): void {
    this.syncFromStore();
    this.loadExtra();
  }

  @Builder
  dayHead(label: string, idx: number) {
    Column() {
      Row() {
        Text(label)
          .fontSize(12)
          .fontWeight(this.isToday(idx + 1) ? FontWeight.Medium : FontWeight.Regular)
          .fontColor(this.isToday(idx + 1)
            ? (this.isDark ? '#0E1411' : '#FFFFFF')
            : Theme.of(this.isDark).textSecondary)
      }
      .width(24)
      .height(24)
      .justifyContent(FlexAlign.Center)
      .borderRadius(12)
      .backgroundColor(this.isToday(idx + 1) ? Theme.of(this.isDark).primary : Color.Transparent)
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }

  // 一天一列：底格线 + 今天淡染 + 空位点击添加 + 课程色块（按节次绝对定位，跨几节就拉多高）
  @Builder
  dayColumn(day: number, week: number) {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        ForEach(this.sectionList(), (sec: number): void => {
          Column()
            .width('100%')
            .height(SchedulePane.ROW_H)
            .border({ width: { bottom: 1 }, color: Theme.of(this.isDark).divider })
        }, (sec: number): string => 'gl' + day + '-' + week + '-' + sec)
      }
      .width('100%')

      if (this.isToday(day)) {
        Column()
          .width('100%')
          .height(this.rows() * SchedulePane.ROW_H)
          .backgroundColor(Theme.of(this.isDark).primarySoft)
          .opacity(0.45)
      }

      // 拖动扩选高亮（对齐参考像素）：选中列整列浅灰竖柱；横向灰块只铺在选中列「左边」的列，右边各列保持干净
      if (this.dragActive && this.selDay >= 1) {
        if (day === this.selDay) {
          Column()
            .width('100%')
            .height(this.rows() * SchedulePane.ROW_H)
            .backgroundColor(this.isDark ? '#33FFFFFF' : '#DFE3E6')
            .position({ x: 0, y: 0 })
            .hitTestBehavior(HitTestMode.None)
        } else if (day < this.selDay) {
          Column()
            .width('100%')
            .height((this.selEnd - this.selStart + 1) * SchedulePane.ROW_H)
            .backgroundColor(this.isDark ? '#33FFFFFF' : '#DFE3E6')
            .position({ x: 0, y: (this.selStart - 1) * SchedulePane.ROW_H })
            .hitTestBehavior(HitTestMode.None)
        }
      }

      // 空位手势层：纯点击显示浅灰「+」小卡片；不绑滑动，保证课表上下滚动完全不冲突
      Column()
        .width('100%')
        .height(this.rows() * SchedulePane.ROW_H)
        .onTouch((e: TouchEvent): void => {
          if (e.type === TouchType.Down && e.touches.length > 0) {
            this.pressLocalY = e.touches[0].y;
            const s: number = Math.floor(e.touches[0].y / SchedulePane.ROW_H) + 1;
            this.pressSec = Math.max(1, Math.min(this.rows(), s));
          }
        })
        .onClick((): void => { this.onBlankTap(day); })

      ForEach(this.blocksOf(day, week), (cell: CellBlock): void => {
        Column({ space: 2 }) {
          // 非本周：灰块 + 「非本周」小字占位
          if (!cell.current) {
            Text('非本周')
              .fontSize(8)
              .fontColor(this.greyText())
              .width('100%')
              .textAlign(TextAlign.Start)
          } else if (cell.skipped) {
            Text('本周不上')
              .fontSize(8)
              .fontColor(this.greyText())
              .width('100%')
              .textAlign(TextAlign.Start)
          }
          Text('《' + cell.b.courseName + '》')
            .fontSize(9.5)
            .fontWeight(cell.current && !cell.skipped ? FontWeight.Medium : FontWeight.Regular)
            .fontColor(cell.current && !cell.skipped ? this.cellText() : this.greyText())
            .maxLines(4)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
            .width('100%')
            .textAlign(TextAlign.Start)
          if (cell.b.room.length > 0 && cell.current) {
            Text('@' + cell.b.room)
              .fontSize(7.5)
              .fontColor(cell.skipped ? this.greyText() : this.cellTextSoft())
              .maxLines(3)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
              .width('100%')
              .textAlign(TextAlign.Start)
          }
        }
        // 96% 宽 + 左右各留 2 的点位、高度比整段少 4 —— 上下左右都有缝，
        .width('96%')
        .height(cell.b.sectionCount * SchedulePane.ROW_H - 4)
        .padding({ left: 3, right: 2, top: 3, bottom: 3 })
        .borderRadius(6)
        .backgroundColor(cell.current && !cell.skipped ? this.fillOf(cell.b.courseName) : this.greyFill())
        .onClick((): void => { this.openDetail(cell.b, week); })
        // 非本周再套一圈虚线：灰块和「空白格」一眼能分出来；本周不上用实线灰块
        .border({
          width: cell.current && !cell.skipped ? 0 : 1,
          color: cell.current && cell.skipped ? this.greyText() : (cell.current ? Color.Transparent : this.greyText()),
          style: cell.current ? BorderStyle.Solid : BorderStyle.Dashed
        })
        .position({ x: 2, y: (cell.b.startSection - 1) * SchedulePane.ROW_H + 1 })
      }, (cell: CellBlock): string =>
        'bk' + day + '-' + week + '-' + this.extraRev + '-' + cell.b.startSection + '-' +
          cell.b.courseName + '-' + (cell.current ? '1' : '0') + (cell.skipped ? 's' : '0'))

      // 选中「+」卡片：浅灰圆角小框无阴影（对齐图二），再点它进入添加课程页；按住它上下拖动也能扩节次、松手进添加页
      if (this.selDay === day) {
        Stack({ alignContent: Alignment.Center }) {
          Row()
            .width(22)
            .height(2.5)
            .borderRadius(1.25)
            .backgroundColor(this.isDark ? '#A8B0AA' : '#8F9591')
          Row()
            .width(2.5)
            .height(22)
            .borderRadius(1.25)
            .backgroundColor(this.isDark ? '#A8B0AA' : '#8F9591')
        }
        .width('88%')
        .height((this.selEnd - this.selStart + 1) * SchedulePane.ROW_H - 8)
        .backgroundColor(this.isDark ? '#282E2B' : '#F2F2F2')
        .borderRadius(6)
        .border({ width: 1, color: this.isDark ? '#3A423D' : '#D8DCD9' })
        .position({ x: 3, y: (this.selStart - 1) * SchedulePane.ROW_H + 4 })
        .onTouch((e: TouchEvent): void => {
          if (e.type === TouchType.Down && e.touches.length > 0) {
            this.slotTouchDown = true;
            const localY: number = (this.selStart - 1) * SchedulePane.ROW_H + e.touches[0].y;
            this.pressLocalY = localY;
            const s: number = Math.floor(localY / SchedulePane.ROW_H) + 1;
            this.pressSec = Math.max(1, Math.min(this.rows(), s));
          } else if (e.type === TouchType.Up || e.type === TouchType.Cancel) {
            this.slotTouchDown = false;
          }
        })
        .onClick((): void => { this.tapPlusCard(); })
        .gesture(
          PanGesture({ direction: PanDirection.Vertical, distance: 6 })
            .onActionStart((): void => { this.startSlotDrag(day); })
            .onActionUpdate((e: GestureEvent): void => { this.moveSlotDrag(e); })
            .onActionEnd((): void => { this.endSlotDrag(); })
            .onActionCancel((): void => { this.cancelSlotDrag(); })
        )
      }
    }
    .layoutWeight(1)
    .height(this.rows() * SchedulePane.ROW_H)
  }

  // 一页 = 左侧节次时间轴 + 七列（都按传进来的 week 画，所以每页都是它自己那一周）
  @Builder
  weekPage(week: number, key: string) {
    if (week < 1 || week > this.weekLimit()) {
      // 越界的那一页留空：露出的是白底，不会假装有课
      Column()
        .width('100%')
        .height(this.rows() * SchedulePane.ROW_H)
    } else {
      Stack({ alignContent: Alignment.TopStart }) {
        // 选区行左侧时间栏的横向高亮衬底（放在最底层，不遮时间数字）
        if (this.dragActive && this.selDay >= 1) {
          Column()
            .width(SchedulePane.RAIL_W)
            .height((this.selEnd - this.selStart + 1) * SchedulePane.ROW_H)
            .backgroundColor(this.isDark ? '#33FFFFFF' : '#DFE3E6')
            .position({ x: 0, y: (this.selStart - 1) * SchedulePane.ROW_H })
            .hitTestBehavior(HitTestMode.None)
        }
        Row() {
          Column() {
            ForEach(this.sectionList(), (sec: number): void => {
              Column({ space: 1 }) {
                Text(sec.toString())
                  .fontSize(10)
                  .fontColor(Theme.of(this.isDark).textSecondary)
                if (this.timeOf(sec).length > 0) {
                  Text(this.timeOf(sec))
                    .fontSize(7)
                    .fontColor(Theme.of(this.isDark).textSecondary)
                    .opacity(0.7)
                  Text(CourseTimes.endOf(sec))
                    .fontSize(7)
                    .fontColor(Theme.of(this.isDark).textSecondary)
                    .opacity(0.7)
                }
              }
              .width(SchedulePane.RAIL_W)
              .height(SchedulePane.ROW_H)
              .justifyContent(FlexAlign.Center)
              .alignItems(HorizontalAlign.Center)
              .border({ width: { bottom: 1 }, color: Theme.of(this.isDark).divider })
            }, (sec: number): string => 'ax' + key + '-' + sec)
          }
          .width(SchedulePane.RAIL_W)

          ForEach([1, 2, 3, 4, 5, 6, 7], (day: number): void => {
            this.dayColumn(day, week)
          }, (day: number): string => key + '-col' + day)
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)
      }
      .width('100%')
      .padding({ right: 4 })
    }
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      // 官方 HDS 空间渐变模糊页头：内容铺到页头下方，滚动时从渐变模糊底下穿透过去。
      HdsNavigation() {
      Scroll() {
        Column() {
        Column().width('100%').height(this.headHeight())

        if (this.schedData === null) {
          Column({ space: 10 }) {
              EmptyCard({
                hint: this.refreshing
                  ? '正在从课表系统读取…'
                  : '课表来自课表系统（jwcxk），需要先做一次统一身份认证。\n点下面按钮即可，认证过期也用它重新登录。'
              })
              Button('登录课表系统', { type: ButtonType.Capsule })
                .fontSize(13)
                .height(36)
                .backgroundColor(Theme.of(this.isDark).primary)
                .fontColor('#FFFFFF')
                .onClick((): void => { Router.push('jwcxk_login'); })
            }
            .width('100%')
            .padding({ bottom: 124 })
            .justifyContent(FlexAlign.Start)
        } else {
          // 一周一页：Swiper 负责跟手换页、回弹、落页动画。每页内容按它自己的周次
          // 画好，翻页过程中不存在「窗口换位」的中间态，非本周灰块不会闪、也不会乱跳。
            Swiper(this.swiper) {
              ForEach(this.weekList(), (w: number): void => {
                this.weekPage(w, 'w' + this.schedTs + '_' + this.extraRev + '_' + w)
              }, (w: number): string => 'sw' + this.schedTs + '_' + this.extraRev + '_' + w)
            }
            .index(this.displayWeek() - 1)
            .loop(false)
            .indicator(false)
            .duration(220)
            .curve(Curve.EaseOut)
            .width('100%')
            .height(this.rows() * SchedulePane.ROW_H)
            .onChange((i: number): void => {
              this.weekOffset = (i + 1) - this.baseWeek();
              this.selDay = 0;
            })
        }
        }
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
      .align(Alignment.Top)
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .contentEndOffset(118)
      .onGestureRecognizerJudgeBegin((event: BaseGestureEvent, current: GestureRecognizer, recognizers: Array<GestureRecognizer>): GestureJudgeResult => {
        if (this.slotTouchDown && current.getType() === GestureControl.GestureType.PAN_GESTURE) {
          return GestureJudgeResult.REJECT;
        }
        return GestureJudgeResult.CONTINUE;
      })
      }
      .mode(NavigationMode.Stack)
      .titleMode(HdsNavigationTitleMode.MINI)
      .hideBackButton(true)
      .hideToolBar(true)
      .hideTitleBar(false)
      .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
      .titleBar(HdsHeader.options(this.isDark, Theme.of(this.isDark).textPrimary,
        Theme.of(this.isDark).textSecondary, (): void => { this.schedTopRow(); },
        (): void => { this.schedBottom(); }, this.bottomH()))
      .width('100%')
      .height('100%')

      if (this.detail !== null) {
        Stack({ alignContent: Alignment.Center }) {
          // 背景蒙层 + 模糊：参考图的毛玻璃课表背景
          Column()
            .width('100%')
            .height('100%')
            .backgroundColor(this.isDark ? '#99000000' : '#55101311')
            .backdropBlur(18)
            .onClick((): void => { this.detail = null; })

          // 居中详情卡（《课程名》+ 右上角操作按钮 + 周次/节次时间/教室/老师）
          this.detailCard()
        }
        .width('100%')
        .height('100%')
      }

      if (this.addOpen) {
        this.addPage()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.isDark).bg)
  }

  // HDS stackBuilder：第一行「课表」标题与刷新/加课/设置按钮
  @Builder
  schedTopRow() {
    Row() {
      Column({ space: 2 }) {
        Text('课表')
          .fontSize(22)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.of(this.isDark).textPrimary)
        Text((this.schedDemo ? '演示数据 · ' : '') + '周视图 · 离线优先')
          .fontSize(10)
          .fontColor(Theme.of(this.isDark).textSecondary)
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Button(this.refreshing ? '刷新中' : '刷新', { type: ButtonType.Capsule })
        .fontSize(13)
        .height(34)
        .width(70)
        .enabled(!this.refreshing)
        .backgroundColor(Theme.of(this.isDark).primary)
        .fontColor('#FFFFFF')
        .onClick((): void => {
          this.refresh();
        })

      if (this.schedData !== null) {
        Text('+')
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .width(34)
          .height(34)
          .textAlign(TextAlign.Center)
          .backgroundColor(Theme.of(this.isDark).primary)
          .borderRadius(17)
          .margin({ left: 6 })
          .onClick((): void => { this.openAddCourse(0, 0); })
      }

      Text('⋯')
        .fontSize(18)
        .fontColor(Theme.of(this.isDark).textPrimary)
        .width(36)
        .height(34)
        .textAlign(TextAlign.Center)
        .margin({ left: 4 })
        .bindMenu([
          {
            value: (this.showOtherWeek ? '✓ ' : '    ') + '显示非本周课程',
            action: (): void => { this.toggleOtherWeek(); }
          },
          {
            value: '回到本周（第 ' + this.baseWeek() + ' 周）',
            action: (): void => { this.backToNow(); }
          }
        ])
    }
    .width('100%')
    .height(HdsHeader.BAR_H)
    .padding({ left: 20, right: 16 })
    .alignItems(VerticalAlign.Center)
  }

  // HDS bottomBuilder：学期/周次行 + 刷新反馈（如有）+ 星期表头；根 Column 不写死高度以便测量自然高度
  @Builder
  schedBottom() {
    Column() {
      // 学期 + 周次 + 缓存时间
      Row({ space: 8 }) {
        Text(this.semesterText())
          .fontSize(12)
          .fontColor(Theme.of(this.isDark).textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        if (this.weekText().length > 0) {
          Row({ space: 2 }) {
            Text('‹')
              .fontSize(15)
              .fontColor(this.displayWeek() <= 1
                ? this.theme().tabInactive : this.theme().primary)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .onClick((): void => { this.shiftWeek(-1); })
            Text(this.weekText())
              .fontSize(11)
              .fontColor(this.theme().primary)
              .onClick((): void => { this.backToNow(); })
            Text('›')
              .fontSize(15)
              .fontColor(this.displayWeek() >= this.weekLimit()
                ? this.theme().tabInactive : this.theme().primary)
              .width(26)
              .height(26)
              .textAlign(TextAlign.Center)
              .onClick((): void => { this.shiftWeek(1); })
          }
          .backgroundColor(this.theme().primarySoft)
          .borderRadius(13)
        }
        if (this.weekOffset !== 0) {
          Row({ space: 3 }) {
            Text('↺')
              .fontSize(11)
              .fontColor('#FFFFFF')
            Text('回到本周')
              .fontSize(11)
              .fontColor('#FFFFFF')
          }
          .padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .backgroundColor(this.theme().primary)
          .borderRadius(11)
          .onClick((): void => { this.backToNow(); })
        }
        if (this.cacheLabel().length > 0) {
          Text(this.cacheLabel())
            .fontSize(10)
            .fontColor(Theme.of(this.isDark).textSecondary)
            .opacity(0.75)
        }
      }
      .width('100%')
      .padding({ left: 20, right: 16, bottom: 6 })

      if (this.noticeText().length > 0) {
        Row({ space: 8 }) {
          Text(this.noticeText())
            .fontSize(11)
            .fontColor(this.noticeColor())
            .layoutWeight(1)
            .maxLines(3)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (!this.refreshing && this.schedNeedAuth) {
            Text('登录课表')
              .fontSize(11)
              .fontColor('#FFFFFF')
              .padding({ left: 10, right: 10, top: 5, bottom: 5 })
              .backgroundColor(Theme.of(this.isDark).primary)
              .borderRadius(12)
              .onClick((): void => { Router.push('jwcxk_login'); })
          }
        }
        .width('100%')
        .padding({ left: 20, right: 16, bottom: 6 })
        .alignItems(VerticalAlign.Center)
      }

      Row() {
        Blank().width(SchedulePane.RAIL_W)
        ForEach(WEEKDAYS_SHORT, (w: string, idx: number): void => {
          this.dayHead(w, idx)
        }, (w: string, idx: number): string => 'hd' + idx)
      }
      .width('100%')
      .padding({ right: 4, bottom: 4 })
    }
    .width('100%')
    // 星期栏/学期行吸顶磨砂衬底：课程块上滑穿到星期栏下方时被柔化，绝不与星期栏字叠在一起；下缘接 HDS GRADIENT_BLUR 柔和消散
    .backdropBlur(22)
  }

// 课程详情卡：参考图 2 —— 模糊课表背景 + 居中圆角卡片
  @Builder
  detailCard() {
    if (this.detail !== null) {
      Column() {
        Row() {
          Text('《' + this.detail.courseName + '》')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.detailSkipped()
              ? (this.isDark ? '#9AA79E' : '#77837A')
              : (this.isDark ? '#F1F5F1' : '#1F2621'))
            .layoutWeight(1)
            .maxLines(2)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          if (this.detail.manual === true) {
            Text('编辑')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().primary)
              .backgroundColor(this.isDark ? '#3C433E' : '#FFFFFF')
              .padding({ left: 14, right: 14, top: 7, bottom: 7 })
              .borderRadius(14)
              .margin({ left: 10 })
              .onClick((): void => { this.editDetailManual(); })
          } else if (this.detailCanSkip()) {
            Text(this.detailSkipped() ? '恢复上课' : '本周不上')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.detailSkipped() ? this.theme().primary : (this.isDark ? '#E2E8E3' : '#3A433D'))
              .backgroundColor(this.isDark ? '#3C433E' : '#FFFFFF')
              .padding({ left: 12, right: 12, top: 7, bottom: 7 })
              .borderRadius(14)
              .margin({ left: 10 })
              .onClick((): void => { this.toggleDetailSkip(); })
          }
        }
        .width('100%')
        .alignItems(VerticalAlign.Top)

        if (this.detailWeeks(this.detail).length > 0) {
          Row({ space: 8 }) {
            Text(this.detailWeeks(this.detail))
              .fontSize(13)
              .fontColor(this.isDark ? '#B3C1B6' : '#5F6D63')
            if (this.detailSkipped()) {
              Text('本周不上')
                .fontSize(11)
                .fontColor(this.isDark ? '#C6D1C8' : '#68746B')
                .padding({ left: 7, right: 7, top: 3, bottom: 3 })
                .backgroundColor(this.isDark ? '#434B45' : '#DFE4DF')
                .borderRadius(8)
            }
          }
          .width('100%')
          .margin({ top: 8 })
          .alignItems(VerticalAlign.Center)
        }

        Text(this.detailMeta(this.detail))
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.isDark ? '#E5ECE6' : '#2A342D')
          .width('100%')
          .margin({ top: 14 })

        if (this.detail.room.length > 0) {
          Text('教室：' + this.detail.room)
            .fontSize(14)
            .fontColor(this.isDark ? '#C5D0C8' : '#415048')
            .width('100%')
            .margin({ top: 8 })
        }
        if (this.detail.teacher.length > 0) {
          Text('老师：' + this.detail.teacher)
            .fontSize(14)
            .fontColor(this.isDark ? '#C5D0C8' : '#415048')
            .width('100%')
            .margin({ top: 8 })
        }

        if (this.detail.manual === true) {
          Text(this.detail.temp === true ? '临时课只在所选周显示' : '长期课按所选周循环显示')
            .fontSize(11)
            .fontColor(this.isDark ? '#95A69B' : '#7B887F')
            .width('100%')
            .margin({ top: 14 })
        } else {
          Divider()
            .color(this.isDark ? '#3D4640' : '#DDE2DD')
            .strokeWidth(0.6)
            .margin({ top: 16, bottom: 10 })
          Text('查看执行计划 / 开课详情  ›')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().primary)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 6, bottom: 4 })
            .onClick((): void => {
              this.detail = null;
              Router.push('elect');
            })
        }
      }
      .width('86%')
      .padding({ left: 22, right: 22, top: 22, bottom: 20 })
      .backgroundColor(this.isDark ? '#F22B302D' : '#F5F4F6F3')
      .borderRadius(26)
      .shadow({ radius: 30, color: '#40000000', offsetX: 0, offsetY: 12 })
      .onClick((): void => {})
    }
  }

  // 添加 / 编辑课程页（全屏，覆盖课表；隐藏底部页签）
  @Builder
  addPage() {
    Stack({ alignContent: Alignment.TopStart }) {
      Column() {
        Row() {
          Text('‹')
            .fontSize(30)
            .fontWeight(FontWeight.Lighter)
            .fontColor(this.theme().textPrimary)
            .width(40)
            .height(44)
            .textAlign(TextAlign.Center)
            .onClick((): void => { this.closeAddCourse(); })
          Text(this.editId.length > 0 ? '编辑课程' : '添加课程')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          Text('保存')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().primary)
            .width(48)
            .height(44)
            .textAlign(TextAlign.End)
            .onClick((): void => { this.saveManualCourse(); })
        }
        .width('100%')
        .height(46)
        .padding({ left: 8, right: 18 })
        .alignItems(VerticalAlign.Center)

        if (this.formErr.length > 0) {
          Text(this.formErr)
            .fontSize(12)
            .fontColor(this.isDark ? '#F08A8A' : '#B23A3A')
            .width('100%')
            .padding({ left: 20, right: 20, bottom: 6 })
            .textAlign(TextAlign.Start)
        }

        Scroll() {
          Column({ space: 12 }) {
            // 当前学期提示
            Column({ space: 4 }) {
              Row() {
                Text('当前学期为')
                  .fontSize(13)
                  .fontColor(this.theme().primary)
                Blank()
                Text(this.semesterText())
                  .fontSize(13)
                  .fontColor(this.theme().primary)
              }
              .width('100%')
              Text('返回课程表页面即可切换学期')
                .fontSize(11)
                .fontColor(this.theme().primary)
                .opacity(0.78)
                .width('100%')
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 13, bottom: 13 })
            .backgroundColor(this.theme().primarySoft)
            .borderRadius(10)

            // 表单卡片
            Column() {
              Row() {
                Text('课程名称')
                  .fontSize(15)
                  .fontColor(this.theme().textPrimary)
                  .width(86)
                TextInput({ text: this.fName, placeholder: '请输入添加的课程名称' })
                  .fontSize(14)
                  .fontColor(this.theme().textPrimary)
                  .placeholderColor(this.theme().textSecondary)
                  .placeholderFont({ size: 14 })
                  .backgroundColor(Color.Transparent)
                  .padding(0)
                  .textAlign(TextAlign.End)
                  .layoutWeight(1)
                  .height(48)
                  .onChange((v: string): void => {
                    this.fName = v;
                    if (this.formErr.length > 0) {
                      this.formErr = '';
                    }
                  })
              }
              .width('100%')
              .height(52)

              Divider()
                .color(this.theme().divider)
                .strokeWidth(0.5)

              // 临时 / 长期
              Column({ space: 7 }) {
                Row() {
                  Text('课程类型')
                    .fontSize(15)
                    .fontColor(this.theme().textPrimary)
                  Blank()
                  Row({ space: 8 }) {
                    Text('临时课')
                      .fontSize(13)
                      .fontColor(this.fTemp ? '#FFFFFF' : this.theme().primary)
                      .backgroundColor(this.fTemp ? this.theme().primary : this.theme().primarySoft)
                      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                      .borderRadius(14)
                      .onClick((): void => { this.fTemp = true; })
                    Text('长期课')
                      .fontSize(13)
                      .fontColor(!this.fTemp ? '#FFFFFF' : this.theme().primary)
                      .backgroundColor(!this.fTemp ? this.theme().primary : this.theme().primarySoft)
                      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                      .borderRadius(14)
                      .onClick((): void => { this.fTemp = false; })
                  }
                }
                .width('100%')
                Text(this.fTemp
                  ? '临时：只在选中的周显示，其他周完全隐藏'
                  : '长期：按选中的周循环，其他周可显示「非本周」灰块')
                  .fontSize(11)
                  .fontColor(this.theme().textSecondary)
                  .width('100%')
              }
              .width('100%')
              .padding({ top: 11, bottom: 11 })

              Divider()
                .color(this.theme().divider)
                .strokeWidth(0.5)

              Row() {
                Text('课程周期')
                  .fontSize(15)
                  .fontColor(this.theme().textPrimary)
                Text(this.fWeeks.length > 0 ? weeksText(this.fWeeks) : '请选择周次')
                  .fontSize(14)
                  .fontColor(this.fWeeks.length > 0 ? this.theme().textPrimary : this.theme().textSecondary)
                  .layoutWeight(1)
                  .textAlign(TextAlign.End)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('›')
                  .fontSize(18)
                  .fontColor(this.theme().textSecondary)
                  .margin({ left: 4 })
              }
              .width('100%')
              .height(50)
              .onClick((): void => { this.openWeekPicker(); })

              Divider()
                .color(this.theme().divider)
                .strokeWidth(0.5)

              ForEach(this.fSlots, (slot: ManualSlot, idx: number): void => {
                Column() {
                  Row() {
                    Text(idx === 0 ? '课程节数' : ('上课时间 ' + (idx + 1).toString()))
                      .fontSize(15)
                      .fontColor(this.theme().textPrimary)
                    Row({ space: 2 }) {
                      Text(this.slotLabel(slot.weekday, slot.startSection, slot.sectionCount))
                        .fontSize(14)
                        .fontColor(this.theme().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text('›')
                        .fontSize(18)
                        .fontColor(this.theme().textSecondary)
                    }
                    .height('100%')
                    .layoutWeight(1)
                    .justifyContent(FlexAlign.End)
                    .alignItems(VerticalAlign.Center)
                    .onClick((): void => { this.openSlotPicker(idx); })
                    if (this.fSlots.length > 1) {
                      Text('移除')
                        .fontSize(12)
                        .fontColor('#C1544C')
                        .padding({ left: 10, top: 8, bottom: 8 })
                        .onClick((): void => { this.removeFormSlot(idx); })
                    }
                  }
                  .width('100%')
                  .height(50)
                  .alignItems(VerticalAlign.Center)

                  Divider()
                    .color(this.theme().divider)
                    .strokeWidth(0.5)
                }
              }, (slot: ManualSlot, idx: number): string =>
                'fs' + idx + '-' + slot.weekday + '-' + slot.startSection + '-' + slot.sectionCount + '-' +
                  slot.timeText + '-' + this.fSlots.length)

              Row() {
                Text('教室地点')
                  .fontSize(15)
                  .fontColor(this.theme().textPrimary)
                  .width(86)
                TextInput({ text: this.fRoom, placeholder: '请输入教室地点' })
                  .fontSize(14)
                  .fontColor(this.theme().textPrimary)
                  .placeholderColor(this.theme().textSecondary)
                  .placeholderFont({ size: 14 })
                  .backgroundColor(Color.Transparent)
                  .padding(0)
                  .textAlign(TextAlign.End)
                  .layoutWeight(1)
                  .height(48)
                  .onChange((v: string): void => { this.fRoom = v; })
              }
              .width('100%')
              .height(50)

              Divider()
                .color(this.theme().divider)
                .strokeWidth(0.5)

              Row() {
                Text('任课老师')
                  .fontSize(15)
                  .fontColor(this.theme().textPrimary)
                  .width(86)
                TextInput({ text: this.fTeacher, placeholder: '请输入任课老师' })
                  .fontSize(14)
                  .fontColor(this.theme().textPrimary)
                  .placeholderColor(this.theme().textSecondary)
                  .placeholderFont({ size: 14 })
                  .backgroundColor(Color.Transparent)
                  .padding(0)
                  .textAlign(TextAlign.End)
                  .layoutWeight(1)
                  .height(48)
                  .onChange((v: string): void => { this.fTeacher = v; })
              }
              .width('100%')
              .height(50)
            }
            .width('100%')
            .padding({ left: 16, right: 16 })
            .backgroundColor(this.theme().surface)
            .borderRadius(16)

            Text('如果有多个上课时间，点此增加上课时间  +')
              .fontSize(13)
              .fontColor(this.theme().primary)
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 13, bottom: 13 })
              .backgroundColor(this.theme().primarySoft)
              .borderRadius(10)
              .onClick((): void => { this.addFormSlot(); })

            if (this.editId.length > 0) {
              Text('删除这门课程 / 任务')
                .fontSize(14)
                .fontColor('#C1544C')
                .width('100%')
                .textAlign(TextAlign.Center)
                .padding({ top: 13, bottom: 13 })
                .backgroundColor(this.isDark ? '#3A2424' : '#FBEDED')
                .borderRadius(10)
                .onClick((): void => { this.deleteEditing(); })
            }
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 6, bottom: 44 })
        }
        .width('100%')
        .layoutWeight(1)
        .align(Alignment.Top)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.None)
      }
      .width('100%')
      .height('100%')
      .padding({ top: this.headTop() })
      .backgroundColor(this.theme().bg)
      .onClick((): void => {})

      if (this.pickerMode === 1) {
        this.weekPickerSheet()
      }
      if (this.pickerMode === 2) {
        this.slotPickerSheet()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme().bg)
    .transition(TransitionEffect.asymmetric(
      TransitionEffect.translate({ x: '100%' }).animation({ duration: 280, curve: Curve.Friction }),
      TransitionEffect.translate({ x: '100%' }).animation({ duration: 240, curve: Curve.Friction })
    ))
  }

  // 选周弹窗顶部的单个圆圈勾选选项：单周 / 双周 / 全选
  @Builder
  weekOptItem(label: string, kind: number) {
    Row({ space: 8 }) {
      Stack({ alignContent: Alignment.Center }) {
        Circle()
          .width(20)
          .height(20)
          .fill(this.wkModeType() === kind ? this.theme().primary : Color.Transparent)
          .stroke(this.wkModeType() === kind ? this.theme().primary : '#C5CBC7')
          .strokeWidth(1.6)
        if (this.wkModeType() === kind) {
          Row()
            .width(5.2)
            .height(2)
            .borderRadius(1)
            .backgroundColor('#FFFFFF')
            .rotate({ angle: 40 })
            .position({ x: 4.2, y: 11.1 })
          Row()
            .width(10.2)
            .height(2)
            .borderRadius(1)
            .backgroundColor('#FFFFFF')
            .rotate({ angle: -45 })
            .position({ x: 6.9, y: 9.2 })
        }
      }
      .width(20)
      .height(20)

      Text(label)
        .fontSize(14)
        .fontColor(this.theme().textPrimary)
    }
    .padding({ left: 6, right: 6, top: 8, bottom: 8 })
    .onClick((): void => { this.tapWeekMode(kind); })
  }

  @Builder
  weekPickerSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick((): void => { this.changePickerMode(0); })
        .transition(TransitionEffect.opacity(0).animation({ duration: 240, curve: Curve.EaseOut }))

      Column() {
        // 标题栏：取消 / 周数 / 完成（取消放弃草稿，完成写回课程周期）
        Row() {
          Text('取消')
            .fontSize(16)
            .fontColor(this.theme().textSecondary)
            .layoutWeight(1)
            .textAlign(TextAlign.Start)
            .padding({ top: 6, bottom: 6 })
            .onClick((): void => { this.changePickerMode(0); })
          Text('周数')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
          Row() {
            Blank()
            Text('完成')
              .fontSize(16)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().primary)
              .padding({ left: 12, top: 6, bottom: 6 })
              .onClick((): void => { this.confirmWeekPicker(); })
          }
          .layoutWeight(1)
        }
        .width('100%')
        .margin({ bottom: 10 })

        // 单周 / 双周 / 全选 三个圆圈勾选选项
        Row({ space: 20 }) {
          this.weekOptItem('单周', 1)
          this.weekOptItem('双周', 2)
          this.weekOptItem('全选', 3)
        }
        .justifyContent(FlexAlign.Center)
        .width('100%')
        .margin({ bottom: 16 })

        Grid() {
          ForEach(this.pickerWeeks(), (w: number): void => {
            GridItem() {
              Text(w.toString())
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.wkDraft.indexOf(w) >= 0 ? '#FFFFFF' : this.theme().textPrimary)
                .backgroundColor(this.wkDraft.indexOf(w) >= 0 ? this.theme().primary : this.theme().primarySoft)
                .width('100%')
                .height(44)
                .textAlign(TextAlign.Center)
                .borderRadius(9)
                .onClick((): void => { this.toggleWeekDraft(w); })
            }
          }, (w: number): string => 'pw' + w + '-' + (this.wkDraft.indexOf(w) >= 0 ? '1' : '0'))
        }
        .columnsTemplate('1fr 1fr 1fr 1fr 1fr')
        .columnsGap(10)
        .rowsGap(10)
        .width('100%')
        .height(260)
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 16, bottom: 28 })
      .backgroundColor(this.theme().surface)
      .borderRadius({ topLeft: 22, topRight: 22 })
      .onClick((): void => {})
      .transition(TransitionEffect.asymmetric(
        TransitionEffect.translate({ y: '100%' }).animation({ duration: 260, curve: Curve.Friction }),
        TransitionEffect.translate({ y: '100%' }).animation({ duration: 220, curve: Curve.Friction })
      ))
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  slotPickerSheet() {
    Stack({ alignContent: Alignment.Bottom }) {
      Column()
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .onClick((): void => { this.changePickerMode(0); })
        .transition(TransitionEffect.opacity(0).animation({ duration: 240, curve: Curve.EaseOut }))

      Column() {
        Row() {
          Text('选择上课时间')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
          Blank()
          Text('完成')
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().primary)
            .padding({ left: 10, top: 6, bottom: 6 })
            .onClick((): void => { this.confirmSlotPicker(); })
        }
        .width('100%')
        .margin({ bottom: 6 })

        Text(this.slotLabel(this.pkWeekday, this.pkStart, this.pkEnd - this.pkStart + 1) +
          (this.slotText(this.pkStart, this.pkEnd - this.pkStart + 1).length > 0
            ? (' · ' + this.slotText(this.pkStart, this.pkEnd - this.pkStart + 1)) : ''))
          .fontSize(13)
          .fontColor(this.theme().primary)
          .width('100%')
          .margin({ bottom: 12 })

        Text('星期')
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .width('100%')
          .margin({ bottom: 6 })
        Row({ space: 4 }) {
          ForEach([1, 2, 3, 4, 5, 6, 7], (day: number): void => {
            Text(WEEKDAYS_SHORT[day - 1])
              .fontSize(13)
              .fontColor(this.pkWeekday === day ? '#FFFFFF' : this.theme().textPrimary)
              .backgroundColor(this.pkWeekday === day ? this.theme().primary : this.theme().primarySoft)
              .layoutWeight(1)
              .height(36)
              .textAlign(TextAlign.Center)
              .borderRadius(9)
              .onClick((): void => { this.pickWeekday(day); })
          }, (day: number): string => 'pkd' + day + '-' + (this.pkWeekday === day ? '1' : '0'))
        }
        .width('100%')
        .margin({ bottom: 12 })

        Text('开始节次')
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .width('100%')
          .margin({ bottom: 6 })
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.selectableSections(), (sec: number): void => {
              Text(sec.toString())
                .fontSize(13)
                .fontColor(this.pkStart === sec ? '#FFFFFF' : this.theme().textPrimary)
                .backgroundColor(this.pkStart === sec ? this.theme().primary : this.theme().primarySoft)
                .width(36)
                .height(34)
                .textAlign(TextAlign.Center)
                .borderRadius(9)
                .onClick((): void => { this.pickStart(sec); })
            }, (sec: number): string => 'pks' + sec + '-' + (this.pkStart === sec ? '1' : '0'))
          }
          .padding({ right: 10 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .height(36)
        .margin({ bottom: 12 })

        Text('结束节次')
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .width('100%')
          .margin({ bottom: 6 })
        Scroll() {
          Row({ space: 6 }) {
            ForEach(this.selectableSections(), (sec: number): void => {
              Text(sec.toString())
                .fontSize(13)
                .fontColor(this.pkEnd === sec ? '#FFFFFF' : this.theme().textPrimary)
                .backgroundColor(this.pkEnd === sec ? this.theme().primary : this.theme().primarySoft)
                .width(36)
                .height(34)
                .textAlign(TextAlign.Center)
                .borderRadius(9)
                .onClick((): void => { this.pickEnd(sec); })
            }, (sec: number): string => 'pke' + sec + '-' + (this.pkEnd === sec ? '1' : '0'))
          }
          .padding({ right: 10 })
        }
        .scrollable(ScrollDirection.Horizontal)
        .scrollBar(BarState.Off)
        .width('100%')
        .height(36)
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 16, bottom: 30 })
      .backgroundColor(this.theme().surface)
      .borderRadius({ topLeft: 22, topRight: 22 })
      .onClick((): void => {})
      .transition(TransitionEffect.asymmetric(
        TransitionEffect.translate({ y: '100%' }).animation({ duration: 260, curve: Curve.Friction }),
        TransitionEffect.translate({ y: '100%' }).animation({ duration: 220, curve: Curve.Friction })
      ))
    }
    .width('100%')
    .height('100%')
  }
}

@Component
struct ScoresPane {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('topPad') topPad: number = 0;
  // 顶部还差多少才到状态栏下缘。由 MainTabs 量一次后广播（见 headInset 写入处）：
  // 系统已经把内容让进安全区时它是 0，没让时才等于状态栏高度。
  @StorageLink('headInset') headInset: number = -1;

  private headTop(): number {
    return this.headInset >= 0 ? this.headInset : topInset(this.topPad);
  }
  // 登录落地 / 切号后自增，强制重新拉一次。
  @StorageLink('scheduleTick') @Watch('onTick') tick: number = 0;
  @State selectedTerm: string = '';
  @State refreshing: boolean = false;
  // 成绩 / 平时成绩在同一个页签内切换，不再跳到独立页面
  @State segment: string = 'scores';
  @State usualLoading: boolean = false;
  @State usualTermSel: string = '';
  @State headH: number = 0;
  private store: JwDataStore = JwDataStore.get();

  private static readonly HEAD_H: number = 96;

  private barSpace(): number {
    return (this.headTop() - HEAD_GAP) + HdsHeader.BAR_H + 40 + HdsHeader.FADE_H + 8;
  }

  onTick(): void {
    this.refresh();
  }

  aboutToAppear(): void {
    // 没有缓存就主动拉一次，避免登录后进成绩页还是「登录后显示」的空白态。
    if (this.store.scores === null) {
      this.refresh();
    }
  }

  private terms(): string[] {
    if (this.store.scores === null) {
      return [];
    }
    return ScoreParser.termList(this.store.scores.items);
  }

  private filtered(): ScoreItem[] {
    if (this.store.scores === null) {
      return [];
    }
    return ScoreParser.filterByTerm(this.store.scores.items, this.selectedTerm);
  }

  private cacheLabel(): string {
    // DateUtil.cacheLabel 已经自带「缓存 」前缀，这里不再重复拼，否则显示成「缓存 缓存 …」。
    return this.store.lastScoreTs === 0 ? '暂无缓存' : DateUtil.cacheLabel(this.store.lastScoreTs);
  }

  private needLogin(): boolean {
    return this.store.scoreError === JwRepository.NEED_LOGIN ||
      this.store.scoreError.indexOf('尚未登录') >= 0;
  }

  // 已经登录了统一身份认证，但正方 ?sid= 过期：不能笼统写「未登录」，
  // 否则课表明明能用，成绩页却像整机掉登录。
  private authExpired(): boolean {
    return this.needLogin() && AppState.get().session.isLoggedIn();
  }

  private networkBlocked(): boolean {
    return this.store.scoreError.indexOf('校园网') >= 0;
  }

  private softEmpty(): boolean {
    if (this.store.scoreError.indexOf('未解析到成绩记录') >= 0) {
      return true;
    }
    return this.store.scoreError.length === 0 &&
      this.store.scores !== null && this.store.scores.items.length === 0;
  }

  private hasError(): boolean {
    return this.store.scoreError.length > 0 && !this.needLogin() && !this.softEmpty();
  }

  private isLoading(): boolean {
    return this.refreshing && this.store.scores === null;
  }

  private showEmpty(): boolean {
    return this.store.scores === null || this.filtered().length === 0;
  }

  private emptyTitle(): string {
    if (this.isLoading()) {
      return '正在读取成绩…';
    }
    if (this.needLogin()) {
      return this.authExpired() ? '教务会话已失效' : '登录后查看成绩';
    }
    if (this.store.scores !== null && this.store.scores.items.length > 0 &&
      this.filtered().length === 0) {
      return '该学期暂无成绩';
    }
    if (this.hasError()) {
      return this.networkBlocked() ? '需要连接校园网' : '成绩加载失败';
    }
    return '本学期暂无成绩';
  }

  private emptyBody(): string {
    if (this.isLoading()) {
      return '正在连接教务系统，请稍候。';
    }
    if (this.needLogin()) {
      return this.authExpired()
        ? '教务会话已过期，点下面重新登录后即可恢复读取成绩。'
        : '登录教务系统后即可读取本学期成绩。';
    }
    if (this.store.scores !== null && this.store.scores.items.length > 0 &&
      this.filtered().length === 0) {
      return '当前筛选的学期没有成绩记录，换个学期或刷新试试。';
    }
    if (this.hasError()) {
      return this.networkBlocked()
        ? '成绩只能从校内教务系统读取，请连接校园网或 VPN 后点重试。'
        : this.store.scoreError;
    }
    if (this.softEmpty()) {
      return '教务系统没有返回这个学期的成绩。';
    }
    return '点刷新重新读取本学期成绩。';
  }

  private emptyAction(): string {
    if (this.isLoading()) {
      return '';
    }
    if (this.needLogin()) {
      return this.authExpired() ? '重新登录' : '去登录';
    }
    if (this.hasError()) {
      return '重试';
    }
    return '刷新';
  }

  private statusText(): string {
    if (this.refreshing) {
      return '连接中';
    }
    if (this.needLogin()) {
      return this.authExpired() ? '需重新登录' : '未登录';
    }
    if (this.hasError()) {
      return '连接失败';
    }
    if (this.store.scores === null && this.store.scoreError.length === 0) {
      return '待连接';
    }
    return '已连接';
  }

  private statusTone(): string {
    if (this.refreshing) {
      return 'busy';
    }
    if (this.authExpired()) {
      return 'error';
    }
    if (this.hasError()) {
      return 'error';
    }
    if (this.needLogin() ||
      (this.store.scores === null && this.store.scoreError.length === 0)) {
      return 'idle';
    }
    return 'ok';
  }

  private onEmptyAction(): void {
    if (this.needLogin()) {
      AppStorage.set<number>('tabIndex', TabLayout.indexOf('profile'));
      return;
    }
    this.refresh();
  }

  // ── 平时成绩：成绩页内直接切换，不再 Router.push 到独立页 ──
  private usualTerms(): string[] {
    return this.store.usualTermLabels();
  }

  private usualShown(): UsualCourse[] {
    const all: UsualCourse[] = this.store.usualCourses;
    if (this.usualTermSel.length === 0) {
      return all;
    }
    const out: UsualCourse[] = [];
    for (let i: number = 0; i < all.length; i++) {
      if (all[i].termLabel === this.usualTermSel) {
        out.push(all[i]);
      }
    }
    return out;
  }

  private usualEmpty(): boolean {
    return this.store.usualCourses.length === 0;
  }

  private usualNeedLogin(): boolean {
    return this.store.usualError === JwRepository.NEED_LOGIN ||
      this.store.usualError.indexOf('尚未登录') >= 0;
  }

  private usualAuthExpired(): boolean {
    return this.usualNeedLogin() && AppState.get().session.isLoggedIn();
  }

  private usualNetworkBlocked(): boolean {
    return this.store.usualError.indexOf('校园网') >= 0;
  }

  private usualSoftEmpty(): boolean {
    return this.store.usualError.indexOf('未解析到平时成绩') >= 0;
  }

  private usualMeta(c: UsualCourse): string {
    const parts: string[] = [];
    if (c.code.length > 0) {
      parts.push(c.code);
    }
    if (c.teacher.length > 0) {
      parts.push(c.teacher);
    }
    if (c.college.length > 0) {
      parts.push(c.college);
    }
    return parts.join(' · ');
  }

  private usualEmptyTitle(): string {
    if (this.usualLoading && this.store.usualCourses.length === 0) {
      return '正在读取平时成绩…';
    }
    if (this.usualNeedLogin()) {
      return this.usualAuthExpired() ? '教务会话已失效' : '登录后查看平时成绩';
    }
    if (this.usualSoftEmpty()) {
      return '暂无平时成绩';
    }
    if (this.store.usualError.length > 0) {
      return this.usualNetworkBlocked() ? '需要连接校园网' : '平时成绩加载失败';
    }
    return '暂无平时成绩';
  }

  private usualEmptyBody(): string {
    if (this.usualLoading && this.store.usualCourses.length === 0) {
      return '正在连接教务系统，请稍候。';
    }
    if (this.usualNeedLogin()) {
      return this.usualAuthExpired()
        ? '教务会话已过期，点下面重新登录后即可恢复读取平时成绩。'
        : '登录教务系统后即可读取各项平时分构成。';
    }
    if (this.usualSoftEmpty()) {
      return '教务系统没有返回这个学期的平时成绩。';
    }
    if (this.store.usualError.length > 0) {
      return this.usualNetworkBlocked()
        ? '平时成绩只能从校内教务系统读取，请连接校园网或 VPN 后点重试。'
        : this.store.usualError;
    }
    return '点刷新，从教务系统读取各项平时分构成。';
  }

  private usualEmptyAction(): string {
    if (this.usualLoading) {
      return '';
    }
    if (this.usualNeedLogin()) {
      return this.usualAuthExpired() ? '重新登录' : '去登录';
    }
    if (this.usualSoftEmpty()) {
      return '刷新';
    }
    return this.store.usualError.length > 0 ? '重试' : '刷新';
  }

  private usualStatusText(): string {
    if (this.usualLoading) {
      return '连接中';
    }
    if (this.usualNeedLogin()) {
      return this.usualAuthExpired() ? '需重新登录' : '未登录';
    }
    if (this.usualSoftEmpty()) {
      return '已连接';
    }
    if (this.store.usualError.length > 0) {
      return '连接失败';
    }
    if (this.store.usualCourses.length === 0 && this.store.lastUsualTs === 0) {
      return '待连接';
    }
    return '已连接';
  }

  private usualStatusTone(): string {
    if (this.usualLoading) {
      return 'busy';
    }
    if (this.usualAuthExpired()) {
      return 'error';
    }
    if (this.usualSoftEmpty()) {
      return 'ok';
    }
    if (this.store.usualError.length > 0) {
      return 'error';
    }
    if (this.usualNeedLogin() ||
      (this.store.usualCourses.length === 0 && this.store.lastUsualTs === 0)) {
      return 'idle';
    }
    return 'ok';
  }

  private async loadUsual(): Promise<void> {
    if (this.usualLoading) {
      return;
    }
    this.usualLoading = true;
    await JwRepository.refreshUsual('');
    this.usualLoading = false;
  }

  private switchSegment(seg: string): void {
    this.segment = seg;
    if (seg === 'usual' && this.store.usualCourses.length === 0 &&
      this.store.usualError.length === 0 && !this.usualLoading) {
      this.loadUsual();
    }
  }

  private onUsualEmptyAction(): void {
    if (this.usualNeedLogin()) {
      AppStorage.set<number>('tabIndex', TabLayout.indexOf('profile'));
      return;
    }
    this.loadUsual();
  }

  private async refresh(): Promise<void> {
    this.refreshing = true;
    await JwRepository.refreshScores();
    this.refreshing = false;
  }

  @Builder
  usualBody() {
    Scroll() {
      Column({ space: 8 }) {
        Column().width('100%').height(this.barSpace())
        Column({ space: 10 }) {
          if (this.usualTerms().length > 1) {
            Scroll() {
              Row({ space: 8 }) {
                Text('全部')
                  .fontSize(12)
                  .fontColor(this.usualTermSel.length === 0
                    ? '#FFFFFF' : Theme.of(this.isDark).textSecondary)
                  .backgroundColor(this.usualTermSel.length === 0
                    ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(14)
                  .onClick((): void => { this.usualTermSel = ''; })
                ForEach(this.usualTerms(), (t: string): void => {
                  Text(t)
                    .fontSize(12)
                    .fontColor(this.usualTermSel === t
                      ? '#FFFFFF' : Theme.of(this.isDark).textSecondary)
                    .backgroundColor(this.usualTermSel === t
                      ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                    .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                    .borderRadius(14)
                    .onClick((): void => {
                      this.usualTermSel = this.usualTermSel === t ? '' : t;
                    })
                }, (t: string): string => t)
              }
              .padding({ left: 8, right: 8 })
            }.align(Alignment.Top)
            .scrollable(ScrollDirection.Horizontal)
            .scrollBar(BarState.Off)
            .width('100%')
          }

          Row() {
            Text('共 ' + this.usualShown().length + ' 门课程')
              .fontSize(12)
              .fontColor(Theme.of(this.isDark).textSecondary)
              .layoutWeight(1)
            if (this.store.lastUsualTs > 0) {
              Text(DateUtil.cacheLabel(this.store.lastUsualTs))
                .fontSize(11)
                .fontColor(Theme.of(this.isDark).textSecondary)
            }
          }
          .width('100%')
          .padding({ left: 4, right: 4 })

          ForEach(this.usualShown(), (c: UsualCourse): void => {
            Column() {
              Text(c.name)
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.of(this.isDark).textPrimary)
                .width('100%')
              Text(this.usualMeta(c))
                .fontSize(11)
                .fontColor(Theme.of(this.isDark).textSecondary)
                .margin({ top: 4 })
                .width('100%')
              if (c.items.length > 0) {
                Column({ space: 4 }) {
                  ForEach(c.items, (it: UsualItem): void => {
                    Row() {
                      Text(it.name + (it.full.length > 0 ? '（' + it.full + '）' : ''))
                        .fontSize(12)
                        .fontColor(Theme.of(this.isDark).textSecondary)
                        .layoutWeight(1)
                      Text(it.score.length > 0 ? it.score : '—')
                        .fontSize(15)
                        .fontWeight(FontWeight.Bold)
                        .fontColor(Theme.of(this.isDark).primary)
                    }
                    .width('100%')
                    .padding({ top: 5, bottom: 5 })
                  }, (it: UsualItem, i: number): string => it.name + i.toString())
                }
                .width('100%')
                .margin({ top: 10 })
                .padding({ top: 4 })
              }
              if (c.termLabel.length > 0) {
                Text(c.termLabel)
                  .fontSize(10)
                  .fontColor(Theme.of(this.isDark).textSecondary)
                  .backgroundColor(Theme.of(this.isDark).surfaceAlt)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .borderRadius(9)
                  .margin({ top: 8 })
              }
            }
            .width('100%')
            .padding(16)
            .backgroundColor(Theme.of(this.isDark).surface)
            .borderRadius(12)
            .alignItems(HorizontalAlign.Start)
          }, (c: UsualCourse, ci: number): string => c.code + c.name + ci.toString())

          if (this.store.usualError.length > 0) {
            Text(this.store.usualError)
              .fontSize(11)
              .fontColor(Theme.of(this.isDark).textSecondary)
              .width('100%')
              .padding({ left: 4, right: 4 })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
      .constraintSize({ minHeight: '100%' })
      .justifyContent(FlexAlign.Start)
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
    .align(Alignment.Top)
    .contentEndOffset(124)
    .width('100%')
    .height('100%')
    .scrollBar(BarState.Off)
    .backgroundColor(Theme.of(this.isDark).bg)
  }

  build() {
    HdsNavigation() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.segment === 'scores') {
        if (this.showEmpty()) {
          PaneEmpty({
            title: this.emptyTitle(),
            body: this.emptyBody(),
            actionLabel: this.emptyAction(),
            loading: this.isLoading(),
            topSpace: this.barSpace(),
            onAction: (): void => { this.onEmptyAction(); }
          })
        } else {
        Scroll() {
          Column({ space: 8 }) {
            // 顶部留白放进滚动内容：内容才能从磨砂页头底下穿过去
            Column().width('100%').height(this.barSpace())
            Column() {
              Text(this.cacheLabel())
                .fontSize(12)
                .fontColor(Theme.of(this.isDark).textSecondary)
                .padding({ left: 20, top: 8, bottom: 4 })

              Row() {
                Text('GPA')
                  .fontSize(13)
                  .fontColor(Theme.of(this.isDark).textSecondary)
                Text(this.store.scores !== null && this.store.scores.gpa.length > 0
                  ? this.store.scores.gpa : '—')
                  .fontSize(22)
                  .fontWeight(FontWeight.Bold)
                  .fontColor(Theme.of(this.isDark).primary)
                  .margin({ left: 8 })
              }
              .padding({ left: 20, top: 4, bottom: 8 })

              if (this.terms().length > 1) {
                Scroll() {
                  Row() {
                    ForEach(this.terms(), (t: string): void => {
                      Text(t)
                        .fontSize(12)
                        .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                        .fontColor(this.selectedTerm === t ? '#FFFFFF' : Theme.of(this.isDark).textSecondary)
                        .backgroundColor(this.selectedTerm === t ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                        .borderRadius(14)
                        .onClick((): void => {
                          this.selectedTerm = t;
                        })
                    }, (t: string): string => t)
                  }
                  .padding({ left: 8, right: 8 })
                }.align(Alignment.Top)
                .scrollable(ScrollDirection.Horizontal)
                .width('100%')
                .margin({ bottom: 6 })
              }

              ForEach(this.filtered(), (s: ScoreItem): void => {
                ScoreRow({ item: s })
              }, (s: ScoreItem, i: number): string => s.courseName + '#' + i.toString())
            }
            .width('100%')
            // Column 默认水平居中，不写 Start 会让缓存在屏中间、左右各留一大块空白。
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .constraintSize({ minHeight: '100%' })
          .justifyContent(FlexAlign.Start)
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
        .align(Alignment.Top)
        .contentEndOffset(124)
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .backgroundColor(Theme.of(this.isDark).bg)
      }
      } else if (this.usualEmpty()) {
        PaneEmpty({
          title: this.usualEmptyTitle(),
          body: this.usualEmptyBody(),
          actionLabel: this.usualEmptyAction(),
          loading: this.usualLoading,
          topSpace: this.barSpace(),
          onAction: (): void => { this.onUsualEmptyAction(); }
        })
      } else {
        this.usualBody()
      }
    }
    .width('100%')
    .height('100%')
    }
    .mode(NavigationMode.Stack)
    .titleMode(HdsNavigationTitleMode.MINI)
    .hideBackButton(true)
    .hideToolBar(true)
    .hideTitleBar(false)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
    .titleBar(HdsHeader.options(this.isDark, Theme.of(this.isDark).textPrimary,
      Theme.of(this.isDark).textSecondary, (): void => { this.scoreTopRow(); },
      (): void => { this.scoreSegRow(); }, 40))
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.isDark).bg)
  }

  @Builder
  scoreTopRow() {
    Row() {
      PaneTitle({ title: '成绩' })
        .layoutWeight(1)
      LivePill({
        tone: this.segment === 'scores' ? this.statusTone() : this.usualStatusTone(),
        label: this.segment === 'scores' ? this.statusText() : this.usualStatusText(),
        canTap: this.segment === 'scores' ? !this.refreshing : !this.usualLoading,
        onTap: (): void => {
          if (this.segment === 'scores') {
            this.refresh();
          } else {
            this.loadUsual();
          }
        }
      })
    }
    .width('100%')
    .height(HdsHeader.BAR_H)
    .padding({ left: 0, right: 16 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  scoreSegRow() {
    Row() {
      Row() {
        Text('成绩')
          .layoutWeight(1)
          .height(30)
          .fontSize(13)
          .fontWeight(this.segment === 'scores' ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.segment === 'scores'
            ? Theme.of(this.isDark).textPrimary : Theme.of(this.isDark).textSecondary)
          .textAlign(TextAlign.Center)
          .backgroundColor(this.segment === 'scores'
            ? Theme.of(this.isDark).surface : Color.Transparent)
          .borderRadius(15)
          .onClick((): void => { this.switchSegment('scores'); })
        Text('平时成绩')
          .layoutWeight(1)
          .height(30)
          .fontSize(13)
          .fontWeight(this.segment === 'usual' ? FontWeight.Medium : FontWeight.Normal)
          .fontColor(this.segment === 'usual'
            ? Theme.of(this.isDark).textPrimary : Theme.of(this.isDark).textSecondary)
          .textAlign(TextAlign.Center)
          .backgroundColor(this.segment === 'usual'
            ? Theme.of(this.isDark).surface : Color.Transparent)
          .borderRadius(15)
          .onClick((): void => { this.switchSegment('usual'); })
      }
      .width('100%')
      .height(36)
      .padding(3)
      .backgroundColor(Theme.of(this.isDark).surfaceAlt)
      .borderRadius(18)
    }
    .width('100%')
    .height(40)
    .padding({ left: 16, right: 16, bottom: 4 })
    .backdropBlur(22)
  }
}

@Component
struct ScoreRow {
  item: ScoreItem = {
    term: '', courseName: '', courseId: '', credit: '', score: '', gradePoint: '', retake: false, category: ''
  };
  @StorageLink('isDark') isDark: boolean = false;

  build() {
    Row() {
      Column() {
        Text(this.item.courseName)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.of(this.isDark).textPrimary)
        Row() {
          if (this.item.credit.length > 0) {
            Text('学分 ' + this.item.credit).fontSize(11).fontColor(Theme.of(this.isDark).textSecondary).margin({ right: 10 })
          }
          if (this.item.retake) {
            Text('重修').fontSize(11).fontColor('#B23A3A').margin({ right: 10 })
          }
          if (this.item.category.length > 0) {
            Text(this.item.category).fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
          }
        }
        .margin({ top: 6 })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Column() {
        Text(this.item.score)
          .fontSize(18)
          .fontWeight(FontWeight.Bold)
          .fontColor(Theme.of(this.isDark).textPrimary)
        if (this.item.gradePoint.length > 0) {
          Text('绩点 ' + this.item.gradePoint)
            .fontSize(11)
            .fontColor(Theme.of(this.isDark).textSecondary)
            .margin({ top: 4 })
        }
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding(16)
    .margin({ left: 16, right: 16, top: 8 })
    .backgroundColor(Theme.of(this.isDark).surface)
    .borderRadius(12)
  }
}

@Component
struct ExamsPane {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('topPad') topPad: number = 0;
  // 顶部还差多少才到状态栏下缘。由 MainTabs 量一次后广播（见 headInset 写入处）：
  // 系统已经把内容让进安全区时它是 0，没让时才等于状态栏高度。
  @StorageLink('headInset') headInset: number = -1;

  private headTop(): number {
    return this.headInset >= 0 ? this.headInset : topInset(this.topPad);
  }
  @StorageLink('scheduleTick') @Watch('onTick') tick: number = 0;
  @State refreshing: boolean = false;
  private store: JwDataStore = JwDataStore.get();
  @State headH: number = 0;

  private static readonly HEAD_H: number = 96;

  private barSpace(): number {
    return (this.headTop() - HEAD_GAP) + HdsHeader.BAR_H + 40 + HdsHeader.FADE_H + 8;
  }

  onTick(): void {
    this.refresh();
  }

  aboutToAppear(): void {
    if (this.store.exams.length === 0) {
      this.refresh();
    }
  }

  private cacheLabel(): string {
    return this.store.lastExamTs === 0 ? '暂无缓存' : DateUtil.cacheLabel(this.store.lastExamTs);
  }

  // 当前学期按 9 月切分：2026 年 11 月 → 26-27-1，和教务系统口径一致。
  private termText(): string {
    const now: Date = new Date();
    const year: number = now.getFullYear();
    const month: number = now.getMonth() + 1;
    const startYear: number = month >= 9 ? year : year - 1;
    const yy: string = startYear.toString().substring(2);
    const ny: string = (startYear + 1).toString().substring(2);
    return yy + '-' + ny + '-' + (month >= 9 ? '1' : '2');
  }

  private needLogin(): boolean {
    return this.store.examError === JwRepository.NEED_LOGIN ||
      this.store.examError.indexOf('尚未登录') >= 0;
  }

  private authExpired(): boolean {
    return this.needLogin() && AppState.get().session.isLoggedIn();
  }

  private networkBlocked(): boolean {
    return this.store.examError.indexOf('校园网') >= 0;
  }

  private softEmpty(): boolean {
    if (this.store.examError.indexOf('没解析到考试安排') >= 0) {
      return true;
    }
    return this.store.examError.length === 0 && this.store.exams.length === 0;
  }

  private hasError(): boolean {
    return this.store.examError.length > 0 && !this.needLogin() && !this.softEmpty();
  }

  private isLoading(): boolean {
    return this.refreshing && this.store.exams.length === 0 && this.store.examError.length === 0;
  }

  private showEmpty(): boolean {
    return this.store.exams.length === 0;
  }

  private emptyTitle(): string {
    if (this.isLoading()) {
      return '正在读取考试…';
    }
    if (this.needLogin()) {
      return this.authExpired() ? '教务会话已失效' : '登录后查看考试';
    }
    if (this.hasError()) {
      return this.networkBlocked() ? '需要连接校园网' : '考试加载失败';
    }
    return '本学期暂无考试';
  }

  private emptyBody(): string {
    if (this.isLoading()) {
      return '正在连接教务系统，请稍候。';
    }
    if (this.needLogin()) {
      return this.authExpired()
        ? '教务会话已过期，点下面重新登录后即可恢复读取考试。'
        : '登录教务系统后即可读取本学期考试。';
    }
    if (this.hasError()) {
      return this.networkBlocked()
        ? '考试安排只能从校内教务系统读取，请连接校园网或 VPN 后点重试。'
        : this.store.examError;
    }
    if (this.softEmpty()) {
      return '教务系统没有返回这个学期的考试。';
    }
    return '点重试重新读取本学期考试。';
  }

  private emptyAction(): string {
    if (this.isLoading()) {
      return '';
    }
    if (this.needLogin()) {
      return this.authExpired() ? '重新登录' : '去登录';
    }
    return '重试';
  }

  private statusText(): string {
    if (this.refreshing) {
      return '连接中';
    }
    if (this.needLogin()) {
      return this.authExpired() ? '需重新登录' : '未登录';
    }
    if (this.hasError()) {
      return '连接失败';
    }
    if (this.store.exams.length === 0 && this.store.examError.length === 0 &&
      this.store.lastExamTs === 0) {
      return '待连接';
    }
    return '已连接';
  }

  private statusTone(): string {
    if (this.refreshing) {
      return 'busy';
    }
    if (this.authExpired()) {
      return 'error';
    }
    if (this.hasError()) {
      return 'error';
    }
    if (this.needLogin() || (this.store.exams.length === 0 &&
      this.store.examError.length === 0 && this.store.lastExamTs === 0)) {
      return 'idle';
    }
    return 'ok';
  }

  private onEmptyAction(): void {
    if (this.needLogin()) {
      AppStorage.set<number>('tabIndex', TabLayout.indexOf('profile'));
      return;
    }
    this.refresh();
  }

  private async refresh(): Promise<void> {
    this.refreshing = true;
    await JwRepository.refreshExams();
    this.refreshing = false;
  }

  build() {
    HdsNavigation() {
    Stack({ alignContent: Alignment.Top }) {
      if (this.showEmpty()) {
        PaneEmpty({
          title: this.emptyTitle(),
          body: this.emptyBody(),
          actionLabel: this.emptyAction(),
          loading: this.isLoading(),
          topSpace: this.barSpace(),
          onAction: (): void => { this.onEmptyAction(); }
        })
      } else {
        Scroll() {
          // 提示条放进滚动区、并让内容从顶端起排：
          // 放在滚动区外面时，它会被页头的下沿压掉半行（页头实际比 HEAD_H 高几 px）；
          // 而 Scroll 只有一张短卡片时会把整块居中，看起来就是「顶部一大片空白」。
          Column({ space: 8 }) {
            // 顶部留白放进滚动内容：内容才能从磨砂页头底下穿过去
            Column().width('100%').height(this.barSpace())
            Column() {
              Text(this.cacheLabel())
                .fontSize(12)
                .fontColor(Theme.of(this.isDark).textSecondary)
                .padding({ left: 20, top: 8, bottom: 4 })
              ForEach(this.store.exams, (e: ExamItem): void => {
                ExamCard({ item: e })
              }, (e: ExamItem): string => e.courseName + e.examTimeText)
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }
          .width('100%')
          .constraintSize({ minHeight: '100%' })
          .justifyContent(FlexAlign.Start)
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
        .align(Alignment.Top)
        .contentEndOffset(124)
        .width('100%')
        .height('100%')
        .scrollBar(BarState.Off)
        .backgroundColor(Theme.of(this.isDark).bg)
      }
    }
    .width('100%')
    .height('100%')
    }
    .mode(NavigationMode.Stack)
    .titleMode(HdsNavigationTitleMode.MINI)
    .hideBackButton(true)
    .hideToolBar(true)
    .hideTitleBar(false)
    .ignoreLayoutSafeArea([LayoutSafeAreaType.SYSTEM], [LayoutSafeAreaEdge.TOP])
    .titleBar(HdsHeader.options(this.isDark, Theme.of(this.isDark).textPrimary,
      Theme.of(this.isDark).textSecondary, (): void => { this.examTopRow(); },
      (): void => { this.examBottomRow(); }, 40))
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.isDark).bg)
  }

  @Builder
  examTopRow() {
    Row() {
      PaneTitle({ title: '考试' })
    }
    .width('100%')
    .height(HdsHeader.BAR_H)
    .padding({ left: 0, right: 16 })
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  examBottomRow() {
    Row() {
      Row({ space: 6 }) {
        Text('学期：' + this.termText())
          .fontSize(12)
          .fontColor(Theme.of(this.isDark).textSecondary)
        Text('⌄')
          .fontSize(12)
          .fontColor(Theme.of(this.isDark).textSecondary)
      }
      .height(30)
      .padding({ left: 12, right: 12 })
      .backgroundColor(Theme.of(this.isDark).surfaceAlt)
      .borderRadius(15)

      LivePill({
        tone: this.statusTone(),
        label: this.statusText(),
        canTap: !this.refreshing,
        onTap: (): void => { this.refresh(); }
      })
    }
    .width('100%')
    .height(40)
    .padding({ left: 16, right: 16, bottom: 4 })
    .justifyContent(FlexAlign.SpaceBetween)
    .backdropBlur(22)
  }
}

@Component
struct ExamCard {
  item: ExamItem = { courseName: '', examTimeText: '', examTs: 0, room: '', seat: '', term: '' };
  @StorageLink('isDark') isDark: boolean = false;

  build() {
    Column() {
      Row() {
        Text(this.item.courseName)
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(Theme.of(this.isDark).textPrimary)
          .layoutWeight(1)
        Text(ExamParser.countdown(this.item, DateUtil.now()))
          .fontSize(13)
          .fontColor(Theme.of(this.isDark).primary)
      }
      .width('100%')
      if (this.item.examTimeText.length > 0) {
        Text(this.item.examTimeText)
          .fontSize(12)
          .fontColor(Theme.of(this.isDark).textSecondary)
          .margin({ top: 6 })
      }
      Row() {
        if (this.item.room.length > 0) {
          Text('考场 ' + this.item.room).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).margin({ right: 12 })
        }
        if (this.item.seat.length > 0) {
          Text('座位 ' + this.item.seat).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
        }
      }
      .margin({ top: 4 })
    }
    .width('100%')
    .padding(16)
    .margin({ left: 16, right: 16, top: 8 })
    .backgroundColor(Theme.of(this.isDark).surface)
    .borderRadius(12)
  }
}

@Component
struct ProfilePane {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('topPad') topPad: number = 0;
  // 顶部还差多少才到状态栏下缘。由 MainTabs 量一次后广播（见 headInset 写入处）：
  // 系统已经把内容让进安全区时它是 0，没让时才等于状态栏高度。
  @StorageLink('headInset') headInset: number = -1;

  private headTop(): number {
    return this.headInset >= 0 ? this.headInset : topInset(this.topPad);
  }

  @StorageLink('wslTick') wslTick: number = 0;
  @StorageLink('glassBarSpace') glassBarSpace: number = 140;
  @State updateHint: string = '未配置更新清单，检查功能已关闭';
  @State demo: boolean = JwDataStore.get().demoOn;
  @State loggedIn: boolean = AppState.get().session.isLoggedIn();
  // 学生信息是异步拉的，store 本身不是可观察对象，这里用本地状态承接结果，
  // 顺便拿到 StudentInfo | null 的可靠类型收窄。
  @State student: StudentInfo | null = null;
  @State studentError: string = '';
  @State updateBusy: boolean = false;
  @State footerHint: string = '';
  // 主题切换后强制重绘分组（groups() 里的文案来自 Prefs，不是可观察状态）
  @State themeTick: number = 0;
  @State themePickOn: boolean = false;
  // 登录/退出后要重算「登录状态」这一组的条目（登录 / 退出登录 二选一）。
  @StorageLink('sessionTick') @Watch('onSessionChange') sessionTick: number = 0;
  onDemoChange: () => void = () => {};
  onRequestLogin: () => void = () => {};

  private store: JwDataStore = JwDataStore.get();

  aboutToAppear(): void {
    this.pull();
  }

  onSessionChange(): void {
    this.loggedIn = AppState.get().session.isLoggedIn();
    this.pull();
  }

  // 学籍错误文案里，仓库层写的是「请先在『我的』页登录」——这句出现在「我的」页本身
  // 很荒唐，本页统一换成「点此行重新登录」。
  private softError(raw: string): string {
    return raw.indexOf('「我的」页') >= 0 ? '教务会话已失效 · 点此行重新登录' : raw;
  }

  // 先吃缓存（秒开），再按需静默刷新一次；刷新失败只更新错误文案，不清空已展示的数据。
  private pull(): void {
    const cached: StudentInfo | null = this.store.student;
    this.student = cached;
    this.studentError = this.softError(this.store.studentError);
    if (cached === null) {
      this.refresh();
    }
  }

  private refresh(): void {
    if (!AppState.get().session.hasCredentials()) {
      this.studentError = '未登录 · 登录后可读取学籍信息';
      return;
    }
    JwRepository.refreshStudentInfo().then((): void => {
      this.student = this.store.student;
      this.studentError = this.store.studentError.length > 0
        ? this.softError(this.store.studentError)
        : (this.store.student === null ? '未取到学籍信息，点此重试' : '');
    }).catch((): void => {
      this.studentError = '读取学籍信息失败，请检查网络';
    });
  }


  // 学生卡字段（白字压在主色背景上）；w 是这一列占的比重，
  // 学院名比专业/年级长得多，得单独给它更大的份，否则会被省略号截掉
  @Builder infoCell(label: string, value: string, w: number) {
    Column() {
      Text(label)
        .fontSize(10.5)
        .fontColor('#BDD6C7')
      Text(value.length > 0 ? value : '—')
        .fontSize(13.5)
        .fontWeight(FontWeight.Medium)
        .fontColor('#FFFFFF')
        .margin({ top: 4 })
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(w)
    .alignItems(HorizontalAlign.Start)
  }

  // 上下叠会多占一行高度，卡片就显得又高又满）
  @Builder inlineCell(label: string, value: string) {
    Row({ space: 6 }) {
      Text(label)
        .fontSize(10)
        .fontColor('#BDD6C7')
      Text(value.length > 0 ? value : '—')
        .fontSize(12.5)
        .fontColor('#FFFFFF')
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
    }
    .layoutWeight(1)
    .alignItems(VerticalAlign.Center)
  }

  @Builder section(t: string) {
    Text(t)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor(Theme.of(this.isDark).textSecondary)
      .width('100%')
      .padding({ left: 20, top: 8 })
  }

  // 页脚「反馈」：点一下把反馈邮箱复制到剪贴板，并给出提示。
  private copyFeedbackEmail(): void {
    const email: string = 'jx4958@outlook.com';
    const data: pasteboard.PasteData = pasteboard.createData(
      pasteboard.MIMETYPE_TEXT_PLAIN, email);
    pasteboard.getSystemPasteboard().setData(data)
      .then((): void => {
        this.footerHint = '邮箱已复制：' + email;
      })
      .catch((): void => {
        this.footerHint = '邮箱：' + email;
      });
  }

  //   学生卡 → 登录状态(SessionSection) → 个性化(PersonalizeSection，内含背景模式)
  //   → 设置(SettingsSection) → 学校服务(ServiceSection) → 页脚(ProfileFooter)
  private themeModeNow(): string {
    return Prefs.getString(Prefs.THEME_MODE, Prefs.THEME_SYSTEM);
  }

  private themeChoices(): ThemeChoice[] {
    return [
      { label: '跟随系统', desc: '系统切深色时自动跟随', mode: Prefs.THEME_SYSTEM },
      { label: '浅色', desc: '始终使用浅色', mode: Prefs.THEME_LIGHT },
      { label: '深色', desc: '始终使用深色', mode: Prefs.THEME_DARK }
    ];
  }

  // 选了就立刻写偏好 + 同步系统 colorMode（底部玻璃背板跟的是系统 colorMode，
  // 只改页面配色的话导航栏会留一条浅灰带），再让分组文案重绘。
  private pickTheme(mode: string): void {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    this.themePickOn = false;
    if (mode === this.themeModeNow()) {
      return;
    }
    ThemeRuntime.setMode(ctx, mode).then((): void => {
      this.themeTick++;
    }).catch((): void => {
      this.themeTick++;
    });
    this.themeTick++;
  }

  // 半模态内容卡：只画卡片本身。遮罩、弹出/收起动画、拖拽把手和下拉收起
  // 交给系统 bindSheet —— 自绘遮罩没有动画，一出现就整块糊上来，很难看。
  // 注意：弹层是独立 overlay 节点，@StorageLink 在这里不保证已同步，
  // 所以颜色直接从 AppStorage 读一次，避免深色模式下弹出白色卡片。
  private sheetTheme(): ThemeColors {
    return Theme.of(AppStorage.get<boolean>('isDark') ?? this.isDark);
  }

  @Builder
  themeSheet() {
    Column() {
      Row() {
        Text('背景模式')
          .fontSize(17)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.sheetTheme().textPrimary)
          .layoutWeight(1)
        Text('完成')
          .fontSize(15)
          .fontColor(this.sheetTheme().primary)
          .onClick((): void => { this.themePickOn = false; })
      }
      .width('100%')
      .padding({ left: 20, right: 20, bottom: 4 })

      Text('跟随系统时随系统深浅自动切换，选择后立即生效')
        .fontSize(11)
        .fontColor(this.sheetTheme().textSecondary)
        .width('100%')
        .padding({ left: 20, right: 20, bottom: 14 })

      // 三个选项装在一张小卡里，比三行直接铺在弹层底色上更有层次。
      // 小卡用外层 padding 让出左右 20 —— 直接给 width('100%') 加 margin 会溢出。
      Row() {
        Column() {
          ForEach(this.themeChoices(), (c: ThemeChoice, idx: number): void => {
            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text(c.label)
                  .fontSize(15)
                  .fontColor(this.sheetTheme().textPrimary)
                Text(c.desc)
                  .fontSize(11)
                  .fontColor(this.sheetTheme().textSecondary)
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)

              // 单选圆点：当前项实心打勾，其余空心
              Stack() {
                if (this.themeModeNow() === c.mode) {
                  Text('✓')
                    .fontSize(12)
                    .fontColor('#FFFFFF')
                }
              }
              .width(20)
              .height(20)
              .borderRadius(10)
              .backgroundColor(this.themeModeNow() === c.mode
                ? this.sheetTheme().primary : Color.Transparent)
              .border({
                width: this.themeModeNow() === c.mode ? 0 : 1,
                color: this.sheetTheme().tabInactive
              })
            }
            .width('100%')
            .height(58)
            .padding({ left: 16, right: 16 })
            .onClick((): void => { this.pickTheme(c.mode); })

            if (idx < 2) {
              Divider()
                .color(this.sheetTheme().divider)
                .margin({ left: 16 })
            }
          }, (c: ThemeChoice): string => c.mode + '#' + this.themeTick)
        }
        .width('100%')
        .backgroundColor(this.sheetTheme().surfaceAlt)
        .borderRadius(14)
      }
      .width('100%')
      .padding({ left: 20, right: 20 })
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ top: 16, bottom: 28 })
  }

  private groups(): ProfileGroup[] {
    // 读一次 themeTick，让主题切换能触发分组重绘
    if (this.themeTick < 0) {
      return [];
    }
    const out: ProfileGroup[] = [];
    out.push({
      title: '个性化',
      items: [
        // 背景模式是个性化第一项，点开才给 跟随系统 / 浅色 / 深色 三选一
        { label: '背景模式', value: Prefs.themeLabel(), action: 'theme_pick', icon: 'palette' },
        { label: '编辑底栏', value: '', action: 'edit_tabs', icon: 'tune' },
        { label: '编辑首页', value: '', action: 'home_edit', icon: 'dashboard' },
        { label: '全部功能', value: '', action: 'features', icon: 'apps' }
      ]
    });
    out.push({
      title: '学校服务',
      items: [
        { label: '信息化服务', value: '', action: 'quick_nic', icon: 'globe' },
        { label: '教务处', value: '', action: 'quick_jwc', icon: 'exam' },
        { label: '图书馆', value: '', action: 'quick_lib', icon: 'book' }
      ]
    });
    out.push({
      title: '设置',
      items: [
        { label: '诊断日志', value: '', action: 'diag', icon: 'bug' },
        { label: '开源仓库', value: '', action: 'repo', icon: 'code' }
      ]
    });
    return out;
  }

  private sessChips(): ProfChip[] {
    const app: AppState = AppState.get();
    const zf: boolean = app.session.getZfSid().length > 0 || app.cookies.hasSessionFor(AppConst.ZF_ORIGIN);
    const jw: boolean = app.cookies.hasSessionFor(AppConst.JWCXK_ORIGIN);
    const zh: boolean = app.cookies.hasSessionFor(AppConst.ZHXG_ORIGIN);
    const lib: LibraryStatus | null = LibraryStore.status();
    const libOk: boolean = lib !== null && lib.ok;
    return [
      new ProfChip('教务', zf, false),
      new ProfChip('课表', jw, false),
      new ProfChip('学工', zh, false),
      new ProfChip('图书馆', libOk, true)
    ];
  }

  private sessOkCount(): number {
    let n: number = 0;
    const list: ProfChip[] = this.sessChips();
    for (let i: number = 0; i < list.length; i++) {
      if (list[i].ok) {
        n++;
      }
    }
    return n;
  }

  private sessSummary(): string {
    const list: ProfChip[] = this.sessChips();
    return (list.length - this.sessOkCount()).toString() + ' 个需验证，' +
      this.sessOkCount().toString() + ' 个可用';
  }

  private pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  private sessLastText(): string {
    const t: number = AppState.get().session.lastVisitAt();
    if (t <= 0) {
      return '—';
    }
    const d: Date = new Date(t);
    return (d.getMonth() + 1) + '-' + this.pad2(d.getDate()) + ' ' +
      this.pad2(d.getHours()) + ':' + this.pad2(d.getMinutes());
  }

  @Builder
  sessionSection() {
    Column({ space: 8 }) {
      Text('登录状态')
        .fontSize(13)
        .fontWeight(FontWeight.Medium)
        .fontColor(Theme.of(this.isDark).textSecondary)
        .width('100%')
        .padding({ left: 4 })
      Column({ space: 10 }) {
        Text(this.sessSummary())
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.sessOkCount() < this.sessChips().length
            ? '#E08A5E' : Theme.of(this.isDark).textPrimary)
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.sessChips(), (c: ProfChip): void => {
            Text(c.name + ' · ' + (c.ok ? '可用' : (c.lib ? '已过期' : '需验证')))
              .fontSize(11)
              .fontColor(c.ok ? Theme.of(this.isDark).primary : '#E0736A')
              .padding({ left: 9, right: 9, top: 3, bottom: 3 })
              .margin({ right: 8, bottom: 6 })
              .backgroundColor(c.ok ? Theme.of(this.isDark).primarySoft
                : Theme.of(this.isDark).surfaceAlt)
              .borderRadius(9)
          }, (c: ProfChip): string => 'pc-' + c.name + (c.ok ? '1' : '0'))
        }
        .width('100%')
        Row() {
          Text('最近验证 · ' + this.sessLastText())
            .fontSize(11)
            .fontColor(Theme.of(this.isDark).textSecondary)
          Blank()
          if (this.sessOkCount() === 0) {
            Text('登录')
              .fontSize(12.5)
              .fontColor(Theme.of(this.isDark).primary)
          } else {
            Text('查看详情')
              .fontSize(12.5)
              .fontColor(Theme.of(this.isDark).primary)
          }
        }
        .width('100%')
      }
      .width('100%')
      .padding(16)
      .backgroundColor(Theme.of(this.isDark).surface)
      .borderRadius(14)
      .alignItems(HorizontalAlign.Start)
      // 整张卡都可点：没登录就直接去登录，有会话就进「登录状态」详情
      .onClick((): void => {
        if (this.sessOkCount() === 0) {
          this.onRequestLogin();
        } else {
          Router.push('loginstatus');
        }
      })
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
  }

  build() {
    // 我的页和首页使用同一套页面容器与标题栏参数
    GlassPage({
      title: '我的',
      subtitle: '',
      showBack: false,
      underBar: true,
      actionIcon: 'appearance',
      onAction: (): void => { this.themePickOn = true; }
    }) {
      Stack({ alignContent: Alignment.Top }) {
      Scroll() {
        Column({ space: 8 }) {
          // 顶部呼吸区：留白高度与 GlassPage 的页头+渐变带同步，卡片从页头下沿下方滚过去。
          Row()
            .width('100%')
            .height(this.glassBarSpace)

          // 学院/专业两列、班级独占一行、年级学制性别类型一行内「标签 值」并排。
          // 卡片左右各留 20，圆角 22，不再顶到屏幕两边。
          if (this.student !== null) {
          // 注意：不能给卡片同时写 width('100%') + margin —— 那样总宽 = 100% + 边距，
          // 会溢出父容器、被居中裁到屏幕两边，看起来就是「太宽、占得太满」。
          // 用外层 Row 的 padding 撑留白，卡片自己只占满 content box。
          Row() {
            Stack({ alignContent: Alignment.End }) {
              Image($rawfile('icons/school_seal.png'))
                .width(146)
                .height(146)
                .objectFit(ImageFit.Contain)
                .opacity(0.3)
                .margin({ right: 6 })
              Column() {
              Row() {
                Text(this.student.name.length > 0 ? this.student.name : '未取到姓名')
                  .fontSize(24)
                  .fontWeight(FontWeight.Bold)
                  .fontColor('#FFFFFF')
                  .layoutWeight(1)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text('在读')
                  .fontSize(10)
                  .fontColor('#DFF3E6')
                  .padding({ left: 8, right: 8, top: 2, bottom: 2 })
                  .backgroundColor('#26FFFFFF')
                  .borderRadius(8)
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)

              Text('学号 ' + this.student.sno)
                .fontSize(12)
                .fontColor('#CFE3D6')
                .width('100%')
                .margin({ top: 6 })

              Divider()
                .color('#2EFFFFFF')
                .margin({ top: 16, bottom: 14 })

              Row({ space: 14 }) {
                this.infoCell('学院', this.student.college, 2.0)
                this.infoCell('专业', this.student.major, 1.2)
                this.infoCell('年级', this.student.grade, 0.7)
              }
              .width('100%')

              Row() {
                this.infoCell('班级', this.student.clazz, 1)
              }
              .width('100%')
              .margin({ top: 12 })
            }
            .width('100%')
            .padding(20)
            .alignItems(HorizontalAlign.Start)
            }
            .width('100%')
            .linearGradient({
              angle: 120,
              colors: [['#2B5A3B', 0], ['#173321', 1]]
            })
            .borderRadius(22)
            .clip(true)
            .onClick((): void => { this.refresh(); })
          }
          .width('100%')
          .padding({ left: 20, right: 20 })
        } else {
          Row() {
            Row() {
              Text('狮')
                .fontSize(22)
                .fontColor('#FFFFFF')
                .width(56)
                .height(56)
                .textAlign(TextAlign.Center)
                .borderRadius(28)
                .backgroundColor(Theme.of(this.isDark).primary)
              Column() {
                Text('狮山通')
                  .fontSize(18)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.of(this.isDark).textPrimary)
                Text(this.studentError.length > 0
                  ? this.studentError
                  : (this.loggedIn ? '正在读取学籍信息…' : '未登录 · 点此登录后读取学籍信息'))
                  .fontSize(12)
                  .fontColor(this.studentError.length > 0
                    ? '#B23A3A' : Theme.of(this.isDark).textSecondary)
                  .margin({ top: 4 })
                  .maxLines(2)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              .margin({ left: 14 })
            }
            .width('100%')
            .padding(16)
            .backgroundColor(Theme.of(this.isDark).surface)
            .borderRadius(22)
          }
          .width('100%')
          .padding({ left: 20, right: 20 })
          .onClick((): void => {
            if (this.loggedIn) {
              this.refresh();
            } else {
              this.onRequestLogin();
            }
          })
        }

        // 每组一张卡、行间细分割线，不再一行一张小卡。
        ForEach(this.groups(), (g: ProfileGroup, gi: number): void => {
          Column({ space: 8 }) {
            Text(g.title)
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(Theme.of(this.isDark).textSecondary)
              .width('100%')
              .padding({ left: 4 })
            ProfileGroupCard({
              items: g.items,
              onItem: (action: string): void => {
                const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
                if (action === 'login') {
                  this.onRequestLogin();
                  return;
                }
                if (action === 'repo') {
                  BrowserUtil.openLink(ctx, BuildProfile.REPO_URL);
                  return;
                }
                // 个性化 → 背景模式：弹层里选，三态各一项（不再平铺成三行）
                if (action === 'theme_pick') {
                  this.themePickOn = true;
                  return;
                }
                // 个性化 → 编辑首页：切回首页 tab 并触发首页进入编辑态
                if (action === 'home_edit') {
                  AppStorage.set<number>('tabIndex', 0);
                  AppStorage.set<number>('homeEditTick',
                    (AppStorage.get<number>('homeEditTick') ?? 0) + 1);
                  return;
                }
                if (action === 'quick_nic') {
                  BrowserUtil.openLink(ctx, 'https://nic.sicnu.edu.cn/p/38/');
                  return;
                }
                if (action === 'quick_jwc') {
                  BrowserUtil.openLink(ctx, 'https://jwc.sicnu.edu.cn/MoreCan.aspx');
                  return;
                }
                if (action === 'quick_lib') {
                  BrowserUtil.openLink(ctx, 'https://lib.sicnu.edu.cn/index');
                  return;
                }
                Router.push(action);
              },
              onLogout: (): void => {
                AppState.get().session.logout();
                JwDataStore.get().clearZf();
              }
            })
          }
          .width('100%')
          .padding({ left: 20, right: 20 })
        }, (g: ProfileGroup): string => g.title + '#' + this.themeTick)

        this.sessionSection()

        // 页脚：版本 · 检查更新 · 反馈
        Row() {
          Text('版本 ' + AppConst.VERSION_NAME + '（' + AppConst.VERSION_CODE.toString() + '）')
            .fontSize(11)
            .fontColor(Theme.of(this.isDark).textSecondary)
          Text('·')
            .fontSize(11)
            .fontColor(Theme.of(this.isDark).textSecondary)
            .margin({ left: 8, right: 8 })
          Text('检查更新')
            .fontSize(11)
            .fontColor(this.updateBusy ? Theme.of(this.isDark).tabInactive : Theme.of(this.isDark).primary)
            .onClick((): void => { Router.push('update'); })
          Text('·')
            .fontSize(11)
            .fontColor(Theme.of(this.isDark).textSecondary)
            .margin({ left: 8, right: 8 })
          Text('反馈')
            .fontSize(11)
            .fontColor(Theme.of(this.isDark).primary)
            .onClick((): void => { this.copyFeedbackEmail(); })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
        .padding({ top: 20, bottom: 4 })

        if (this.footerHint.length > 0) {
          Text(this.footerHint)
            .fontSize(10)
            .fontColor(Theme.of(this.isDark).textSecondary)
            .width('100%')
            .textAlign(TextAlign.Center)
        }

        Text('非官方客户端 · 与四川师范大学无任何关联')
          .fontSize(11)
          .fontColor(Theme.of(this.isDark).textSecondary)
          .margin({ top: 20, bottom: 6 })

        Text('感谢大佬zjy2968466837的开源')
          .fontSize(11)
          .fontColor(Theme.of(this.isDark).textSecondary)
          .margin({ bottom: 16 })
      }
      .width('100%')
    }.align(Alignment.Top)
      .edgeEffect(EdgeEffect.None)
      .onScrollEdge((side: Edge) => {
        if (side === Edge.End) {
          AppStorage.setOrCreate('edgeSquash', 0.962);
          animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
            AppStorage.setOrCreate('edgeSquash', 1);
          });
        }
      })
    .contentEndOffset(100)
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.isDark).bg)

      }
      .width('100%')
      .height('100%')
      // 背景模式弹层走系统半模态：自带从底部滑入 / 下滑收起的动画、拖拽把手、
      // 点遮罩收起，圆角和底色跟系统一致，不用自己画遮罩
      .bindSheet(this.themePickOn, this.themeSheet(), {
        height: SheetSize.FIT_CONTENT,
        dragBar: true,
        showClose: false,
        preferType: SheetType.BOTTOM,
        backgroundColor: this.sheetTheme().surface,
        maskColor: '#66000000',
        onDisappear: (): void => { this.themePickOn = false; }
      })
    }
  }
}

export interface ProfileItem {
  label: string;
  value: string;
  action: string;   // 路由名；空串表示不可点
  icon: string;
}

export interface ProfileGroup {
  title: string;
  items: ProfileItem[];
}

// 登录状态摘要卡上的一颗胶囊
class ProfChip {
  name: string = '';
  ok: boolean = false;
  lib: boolean = false;
  constructor(name: string, ok: boolean, lib: boolean) {
    this.name = name;
    this.ok = ok;
    this.lib = lib;
  }
}

// 「背景模式」弹层里的一个选项
export interface ThemeChoice {
  label: string;
  desc: string;
  mode: string;
}

@Component
struct ProfileGroupCard {
  @StorageLink('isDark') isDark: boolean = false;
  items: ProfileItem[] = [];
  onItem: (action: string) => void = (_a: string): void => {};
  onLogout: () => void = (): void => {};

  private rowColor(): string {
    return Theme.of(this.isDark).surface;
  }

  // 出站条目：学校服务三条官网外链 + 开源仓库，入口都交给系统浏览器/外部 App
  private static isExternal(action: string): boolean {
    return action === 'repo' || action.indexOf('quick_') === 0;
  }

  @Builder
  row(it: ProfileItem, idx: number) {
    Row({ space: 12 }) {
      if (it.icon.length > 0) {
        Image($rawfile('icons/' + it.icon + '.svg'))
          .width(24)
          .height(24)
          .objectFit(ImageFit.Contain)
          .interpolation(ImageInterpolation.High)
      }
      Column({ space: 3 }) {
        Text(it.label)
          .fontSize(16)
          .fontColor(it.action.length === 0 ? Theme.of(this.isDark).textSecondary
            : (it.label === '退出登录' ? '#B23A3A' : Theme.of(this.isDark).textPrimary))
        if (it.value.length > 0) {
          Text(it.value)
            .fontSize(12)
            .fontColor(Theme.of(this.isDark).textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
      if (it.action.length === 0) {
        Text('暂未开放')
          .fontSize(10)
          .fontColor(Theme.of(this.isDark).tabInactive)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(Theme.of(this.isDark).surfaceAlt)
          .borderRadius(6)
      } else if (ProfileGroupCard.isExternal(it.action)) {
        Text('↗')
          .fontSize(14)
          .fontColor(Theme.of(this.isDark).textSecondary)
          .width(24)
          .height(24)
          .textAlign(TextAlign.Center)
          .backgroundColor(Theme.of(this.isDark).surfaceAlt)
          .borderRadius(7)
      } else {
        Text('›').fontSize(19).fontColor(Theme.of(this.isDark).tabInactive)
      }
    }
    .width('100%')
    .height(it.value.length > 0 ? 68 : 62)
    .padding({ left: 16, right: 12 })
    .onClick((): void => {
      if (it.label === '退出登录') {
        this.onLogout();
        return;
      }
      if (it.action.length > 0) {
        this.onItem(it.action);
      }
    })

    if (idx < this.items.length - 1) {
      Divider()
        .color(Theme.of(this.isDark).divider)
        .margin({ left: 54 })
    }
  }

  build() {
    Column() {
      ForEach(this.items, (it: ProfileItem, idx: number): void => {
        this.row(it, idx)
      }, (it: ProfileItem): string => it.label + '#' + it.value)
    }
    .width('100%')
    .backgroundColor(this.rowColor())
    .borderRadius(14)
  }
}

@Component
struct ProfileRow {
  label: string = '';
  value: string = '';
  onItemClick: () => void = () => {};
  @StorageLink('isDark') isDark: boolean = false;

  build() {
    // 外层 Row 用 padding 让出边距，卡片自己 width('100%') 占满 content box。
    // 直接 width('100%') + margin 会溢出父容器，卡片被顶到屏幕两边。
    Row() {
      Row() {
        Column() {
          Text(this.label).fontSize(15).fontColor(Theme.of(this.isDark).textPrimary)
          Text(this.value).fontSize(11).fontColor(Theme.of(this.isDark).textSecondary).margin({ top: 4 })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text('›').fontSize(20).fontColor(Theme.of(this.isDark).tabInactive)
      }
      .width('100%')
      .padding(16)
      .backgroundColor(Theme.of(this.isDark).surface)
      .borderRadius(14)
    }
    .width('100%')
    .padding({ left: 20, right: 20 })
    .onClick((): void => { this.onItemClick(); })
  }
}
