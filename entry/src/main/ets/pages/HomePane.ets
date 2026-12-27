import { Theme, ThemeColors } from '../common/ThemeModel';
import { Frost } from '../common/Frost';
import { Glass } from '../common/Glass';
import { Router } from '../common/Router';
import { JwDataStore } from '../common/JwDataStore';
import { JwRepository } from '../core/jw/JwRepository';
import { ScheduleResult, CourseBlock, currentWeekOf } from '../core/jwcxk/ScheduleParser';
import { ExamItem } from '../core/jw/ExamParser';
import { WslApi, WslSession } from '../core/wsl/WslApi';
import { ElectricityApi, ElectricUser, ElectricAccount } from '../core/wsl/ElectricityApi';
import { VcardApi, VcardWallet } from '../core/wsl/VcardApi';
import { ZhuliApi } from '../core/zhuli/ZhuliApi';
import { LibicClient } from '../core/libic/LibicClient';
import { LibraryParser } from '../core/libic/LibraryParser';
import { LibraryStore, LibraryStatus } from '../core/libic/LibraryStore';
import { QzxyStore } from '../core/qzxy/QzxyStore';
import { QzxyApi, QzxyWallet, moneyText } from '../core/qzxy/QzxyApi';
import { HomeCard, HomeLayout, FeatureTile } from '../common/HomeLayout';
import { PickupCache, PickupLabeled, pickupKinds } from '../core/pickup/PickupCore';
import { TabLayout } from '../common/TabLayout';
import { DiagLog } from '../common/DiagLog';
import { topInset } from '../common/Insets';
import { GlassPage } from '../common/GlassPage';
import { CourseTimes } from '../common/CourseTimes';
import { LengthMetrics, window } from '@kit.ArkUI';
import { common } from '@kit.AbilityKit';

const WEEKDAY_CN: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];



// 磨砂页头高度（与其它 4 个 Pane 一致）。页头背景从屏幕物理顶端铺起，
// padding-top 用 common/Insets.topInset() 让出状态栏 —— 全应用统一，不再各页各算一套。
const HEAD_H: number = 56;
// Navigation 标题栏自身高度（含副标题两行 = 72vp）
// 内容从 y=0 起排，滚动区首个呼吸区要盖住状态栏 + 标题栏（约 96vp）

// 编辑态卡片抽屉：收起只露把手和标题，展开露完整列表。
// 高度参与拖动跟手，所以用具体 vp 值，而不是让内容自然撑开。
const DRAWER_CLOSED_H: number = 78;
const DRAWER_OPEN_H: number = 410;
// 上/下拖超过这个距离就触发开/合，不必把整段行程拖完。
const DRAWER_SNAP_DISTANCE: number = 44;

interface HomeNotice {
  uuid: string;
  title: string;
  date: string;
}

// ───────────────────────── 首页 ─────────────────────────
//   home-status → home-today → home-quick → home-quick-hint
//   → home-todo → home-features → home-notices
//   今日课程 = jwcxk 课表；待办 = 正方考试 + zhxg 假期登记；
//   快捷卡 = 趣智校园热水 / libic 图书馆 / 川师微生活智能用电；
//   常用功能 = FeatureCatalog 10 项；服务动态 = libic 通知公告（news 接口）。
// 沉浸光感 / 磨砂页头 / 顶部贴顶是单独要求的鸿蒙适配，保留。
@Component
export struct HomePane {
  @StorageLink('isDark') isDark: boolean = false;
  @StorageLink('topPad') topPad: number = 0;
  @StorageLink('glassBarSpace') glassBarSpace: number = 140;
  @StorageLink('headInset') headInset: number = -1;

  private headTop(): number {
    return this.headInset >= 0 ? this.headInset : topInset(this.topPad);
  }
  @StorageLink('scheduleTick') @Watch('onTick') tick: number = 0;
  @StorageLink('wslTick') @Watch('onWslTick') wslTick: number = 0;
  @StorageLink('libTick') @Watch('onLibTick') libTick: number = 0;
  @StorageLink('homeEditTick') @Watch('onHomeEdit') editTick: number = 0;
  // 快递页抓到取件码后广播，首页「待取件 N」跟着变
  @StorageLink('pickupRev') pickupRev: number = 0;

  // 两套可编辑清单：快捷卡、常用功能
  @State editing: boolean = false;
  @State editingFeatures: boolean = false;
  @State order: string[] = [];
  @State hidden: string[] = [];
  // 走「小卡」形态的快捷卡 id：同一功能卡有标准 / 小卡两个版本，由用户选择
  @State smallCards: string[] = [];
  @State featureOrder: string[] = [];
  @State featureHidden: string[] = [];
  // 编辑态：底部卡片抽屉 / 正在拖动的生活服务卡
  @State drawerOpen: boolean = false;
  // 抽屉当前高度：拖动时直接跟着手指变，触发阈值后再动画到目标高度
  @State drawerH: number = DRAWER_CLOSED_H;
  // 抽屉内容是否挂出：收起后只留标题，展开/拖起时才挂 tabs 和列表
  @State drawerBodyVisible: boolean = false;
  // 抽屉里当前预览哪一版：false = 标准卡，true = 小卡
  @State drawerSmallTab: boolean = false;
  @State dragId: string = '';
  @State dragOffset: number = 0;
  @State drawerDragId: string = '';
  @State drawerDragOffset: number = 0;
  private cardHeights: Map<string, number> = new Map();
  private dragBase: number = 0;

  @State refreshing: boolean = false;
  // 今日课程卡的「缓存 HH:mm」
  @State todayAt: number = 0;
  @State studentName: string = '';
  @State hasNextExam: boolean = false;
  @State nextName: string = '';
  @State nextTime: string = '';
  // 微生活 / 电费
  @State wslBound: boolean = false;
  @State electricBalance: string = '';
  @State electricSub: string = '';
  @State electricState: string = '';   // '' | loading | ok | error | unbound
  // 一卡通（微生活电子钱包）与饮水（住理生活）
  @State vcardBalance: string = '';
  @State vcardState: string = '';      // '' | loading | ok | error | unbound
  @State drinkBalance: string = '';
  @State drinkState: string = '';      // '' | loading | ok | error | logged-out
  // 图书馆
  @State libFree: number = -1;
  @State libUsed: number = -1;
  @State libResv: string = '';
  @State libOk: boolean = false;
  @State libLoggedIn: boolean = false;
  // 热水（趣智校园）：登录后展示钱包余额
  @State showerLoggedIn: boolean = false;
  @State showerMoney: string = '';
  @State showerSub: string = '';
  // 服务动态
  @State notices: HomeNotice[] = [];
  @State noticeHint: string = '';
  // 每分钟重算一次「今天的课是否已经全部上完」，否则卡片会一直停在最后一节绿底
  @State clockTick: number = 0;

  private store: JwDataStore = JwDataStore.get();
  private lastQuickLoad: number = 0;
  private clockTimer: number = -1;

  aboutToAppear(): void {
    this.clockTimer = setInterval((): void => {
      this.clockTick = this.clockTick + 1;
    }, 30000);
    this.order = HomeLayout.order();
    this.hidden = HomeLayout.hidden();
    this.smallCards = HomeLayout.small();
    this.featureOrder = HomeLayout.featureOrder();
    this.featureHidden = HomeLayout.featureHidden();
    this.syncLocal();
    this.syncWsl();
    this.syncLib();
    this.loadShower();
    this.loadVcard();
    this.loadDrink();
    this.loadQuick(false);
    if (this.store.schedule === null || this.store.exams.length === 0) {
      this.refreshBase();
    }
  }

  aboutToDisappear(): void {
    if (this.clockTimer >= 0) {
      clearInterval(this.clockTimer);
      this.clockTimer = -1;
    }
  }

  onTick(): void {
    this.refreshBase();
  }

  onWslTick(): void {
    this.syncWsl();
    this.loadElectric();
    this.loadVcard();
  }

  onLibTick(): void {
    this.syncLib();
  }

  // 「我的 → 编辑首页」：切回首页 tab 后直接进入编辑态
  onHomeEdit(): void {
    this.setEditing(true);
  }

  // 编辑态要盖住底部页签，页签的显隐由 MainTabs 读 homeEditing 决定
  private setEditing(v: boolean): void {
    this.editing = v;
    if (!v) {
      this.drawerOpen = false;
      this.drawerH = DRAWER_CLOSED_H;
      this.drawerBodyVisible = false;
      this.dragId = '';
      this.drawerDragId = '';
    }
    AppStorage.setOrCreate<boolean>('homeEditing', v);
    this.syncNavBar(v);
  }

  // 编辑态抽屉一直铺到屏幕底：窗口底色用抽屉色，导航区透明，
  private syncNavBar(editing: boolean): void {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    window.getLastWindow(ctx).then((w: window.Window): void => {
      w.setWindowBackgroundColor(editing ? this.theme().tabBar : this.theme().bg);
      w.setWindowSystemBarProperties({
        navigationBarColor: this.theme().navBar,
        navigationBarContentColor: this.theme().navContent
      }).catch((): void => {});
    }).catch((): void => {});
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private syncLocal(): void {
    const e: ExamItem | null = this.nextExam();
    this.hasNextExam = e !== null;
    this.nextName = e === null ? '' : e.courseName;
    this.nextTime = e === null ? '' : (e.examTimeText + (e.room.length > 0 ? ' · ' + e.room : ''));
    this.studentName = this.store.student === null ? '' : this.store.student.name;
    // 课程卡右上「缓存 HH:mm」：首次进页也标一次，别一直显示「未更新」
    if (this.todayAt === 0 && this.store.schedule !== null) {
      this.todayAt = Date.now();
    }
  }

  private syncWsl(): void {
    this.wslBound = WslApi.isBound();
  }

  private syncLib(): void {
    const s: LibraryStatus | null = LibraryStore.status();
    if (s === null) {
      this.libOk = false;
      this.libFree = -1;
      this.libUsed = -1;
      this.libResv = '';
    } else {
      this.libOk = s.ok;
      this.libFree = s.freeTotal;
      this.libUsed = s.usedTotal;
      this.libResv = s.reservationText;
    }
    this.libLoggedIn = LibicClient.hasSession();
  }

  private async refreshBase(): Promise<void> {
    try {
      if (this.store.schedule === null) {
        await JwRepository.refreshSchedule();
      }
      if (this.store.exams.length === 0) {
        await JwRepository.refreshExams();
      }
    } catch (e) {
      DiagLog.add('首页', '基础数据刷新失败');
    }
    this.syncLocal();
  }

  private async refreshAll(): Promise<void> {
    if (this.refreshing) {
      return;
    }
    this.refreshing = true;
    await this.refreshBase();
    await JwRepository.refreshSchedule();
    await JwRepository.refreshExams();
    this.syncLocal();
    await this.loadQuick(true);
    this.todayAt = Date.now();
    this.refreshing = false;
  }

  // 页头/课程卡里的「缓存 HH:mm」
  private clockOf(ts: number): string {
    const d: Date = new Date(ts);
    const h: number = d.getHours();
    const m: number = d.getMinutes();
    return (h < 10 ? '0' + h : h.toString()) + ':' + (m < 10 ? '0' + m : m.toString());
  }

  // 快捷卡的三个数据源：libic 座位树 / 智能用电 / 图书馆通知公告
  private async loadQuick(force: boolean): Promise<void> {
    const now: number = Date.now();
    if (!force && now - this.lastQuickLoad < 60000) {
      return;
    }
    this.lastQuickLoad = now;
    await this.loadLibrary();
    await this.loadElectric();
    await this.loadNotices();
  }

  // 与 LibraryPage 同一份合成结构：seat(/seatMenu) + own(/reserve/endList) + count + acct
  private mergeRaw(seat: string, resv: string, cnt: string, acct: string): string {
    const wrapper: Record<string, Object> = {};
    const put = (key: string, raw: string, label: string): void => {
      if (raw.length === 0) {
        return;
      }
      try {
        wrapper[key] = JSON.parse(raw) as Object;
      } catch (e) {
        DiagLog.add('图书馆', label + '响应不是合法 JSON');
      }
    };
    put('seat', seat, '座位');
    put('own', resv, '预约记录');
    put('count', cnt, '预约条数');
    put('acct', acct, '读者');
    return JSON.stringify(wrapper);
  }

  private async loadLibrary(): Promise<void> {
    try {
      const ok: boolean = await LibicClient.ensureLogin();
      this.libLoggedIn = ok;
      if (!ok) {
        this.syncLib();
        return;
      }
      const seat: string = await LibicClient.seatMenuRaw();
      const resv: string = await LibicClient.reservationsRaw();
      const cnt: string = await LibicClient.reserveCountRaw();
      const acct: string = await LibicClient.accountRaw();
      const s: LibraryStatus = LibraryParser.parse(this.mergeRaw(seat, resv, cnt, acct));
      if (s.ok) {
        LibraryStore.set(s);
      }
      this.syncLib();
    } catch (e) {
      this.syncLib();
    }
  }

  // 趣智校园热水卡：登录后取 /account/wallet 显示余额；未登录只提示去热水页登录
  private async loadShower(): Promise<void> {
    this.showerLoggedIn = QzxyStore.isLoggedIn();
    if (!this.showerLoggedIn) {
      this.showerMoney = '';
      this.showerSub = '登录趣智校园后可看余额与开阀';
      return;
    }
    try {
      const r = await QzxyApi.wallet();
      if (!r.ok || r.data === null) {
        this.showerSub = '余额读取失败，进淋浴页可重试';
        return;
      }
      const w: QzxyWallet = r.data as QzxyWallet;
      const m: string = moneyText(w.money);
      this.showerMoney = m;
      const devCount: number = QzxyStore.deviceList().length;
      this.showerSub = '趣智校园余额 · ' + (devCount > 0 ? ('已绑定 ' + devCount.toString() + ' 台水控') : '未绑定水控');
    } catch (e) {
      this.showerSub = '余额读取失败，进淋浴页可重试';
    }
  }

  private async loadVcard(): Promise<void> {
    if (!WslApi.isBound()) {
      this.vcardState = 'unbound';
      this.vcardBalance = '';
      return;
    }
    this.vcardState = 'loading';
    try {
      const w: VcardWallet = await VcardApi.wallet();
      const bal: string = w.balance.length > 0 ? w.balance : w.totalBalance;
      this.vcardBalance = bal;
      this.vcardState = 'ok';
    } catch (e) {
      this.vcardState = 'error';
    }
  }

  // 饮水（住理生活）：没登录就是「去登录」，登录过显示余额
  private async loadDrink(): Promise<void> {
    if (!ZhuliApi.isLogged()) {
      this.drinkState = 'unbound';
      this.drinkBalance = '';
      return;
    }
    this.drinkState = 'loading';
    try {
      this.drinkBalance = await ZhuliApi.balance();
      this.drinkState = 'ok';
    } catch (e) {
      this.drinkState = 'error';
    }
  }

  private async loadElectric(): Promise<void> {
    if (!WslApi.isBound()) {
      this.electricState = 'unbound';
      this.electricBalance = '';
      this.electricSub = '';
      return;
    }
    this.electricState = 'loading';
    try {
      const s: WslSession | null = WslApi.current();
      if (s === null) {
        this.electricState = 'unbound';
        return;
      }
      const u: ElectricUser | null = await ElectricityApi.login(s.tenantCode, s.userCode);
      if (u === null) {
        this.electricState = 'error';
        this.electricSub = '用电身份已失效，请回川师微生活重绑';
        return;
      }
      const a: ElectricAccount | null = await ElectricityApi.account(u);
      if (a === null) {
        this.electricState = 'error';
        this.electricSub = '用电服务暂时不可用';
        return;
      }
      const bal: string = a.meters.length > 0 ? a.meters[0].balance : a.balance;
      if (bal.length === 0) {
        this.electricState = 'error';
        this.electricSub = '余额未读到，可下拉或进电费页重试';
        return;
      }
      this.electricBalance = bal;
      let sub: string = '宿舍电表余额 · 川师微生活';
      if (a.meters.length > 0 && a.meters[0].readTime.length > 0) {
        sub = '最近抄表 ' + a.meters[0].readTime + ' · 只读展示';
      }
      this.electricSub = sub;
      this.electricState = 'ok';
    } catch (e) {
      this.electricState = 'error';
      this.electricSub = '用电服务连接失败，请检查网络';
    }
  }

  private async loadNotices(): Promise<void> {
    try {
      const raw: string = await LibicClient.noticesRaw();
      if (raw.length === 0) {
        this.noticeHint = '图书馆通知暂时读不到';
        return;
      }
      const list: HomeNotice[] = HomePane.parseNotices(raw);
      this.notices = list;
      this.noticeHint = list.length === 0 ? '暂无图书馆通知' : '';
    } catch (e) {
      this.noticeHint = '图书馆通知暂时读不到';
    }
  }

  private static pickArray(v: Object | undefined): Object[] | null {
    if (v === undefined || v === null) {
      return null;
    }
    if (Array.isArray(v)) {
      return v as Object[];
    }
    return null;
  }

  private static str(o: Record<string, Object>, keys: string[]): string {
    for (let i: number = 0; i < keys.length; i++) {
      const v: Object | undefined = o[keys[i]];
      if (v !== undefined && v !== null && typeof v === 'string' && (v as string).length > 0) {
        return v as string;
      }
    }
    return '';
  }

  private static parseNotices(raw: string): HomeNotice[] {
    const out: HomeNotice[] = [];
    try {
      const root: Record<string, Object> = JSON.parse(raw) as Record<string, Object>;
      let list: Object[] | null = HomePane.pickArray(root['data']);
      if (list === null) {
        list = HomePane.pickArray(root['list']);
      }
      if (list === null) {
        const data: Object | undefined = root['data'];
        if (data !== undefined && data !== null) {
          const rec: Record<string, Object> = data as Record<string, Object>;
          list = HomePane.pickArray(rec['list']);
          if (list === null) {
            list = HomePane.pickArray(rec['records']);
          }
          if (list === null) {
            list = HomePane.pickArray(rec['rows']);
          }
        }
      }
      if (list === null) {
        return out;
      }
      for (let i: number = 0; i < list.length && out.length < 5; i++) {
        const rec: Record<string, Object> = list[i] as Record<string, Object>;
        const title: string = HomePane.str(rec, ['title', 'noticeTitle', 'name', 'subject']);
        if (title.length === 0) {
          continue;
        }
        const n: HomeNotice = {
          uuid: HomePane.str(rec, ['uuid', 'id', 'sid']),
          title: title,
          date: HomePane.str(rec, ['gmtCreate', 'noticeTime', 'createTime', 'publishedAt'])
        };
        out.push(n);
      }
    } catch (e) {
      return out;
    }
    return out;
  }

  private static today(): number {
    const d: number = new Date().getDay();
    return d === 0 ? 7 : d;
  }

  private subtitle(): string {
    const d: Date = new Date();
    const parts: string[] = [(d.getMonth() + 1) + '月' + d.getDate() + '日 ' + WEEKDAY_CN[d.getDay()]];
    const s: ScheduleResult | null = this.store.schedule;
    if (s !== null) {
      // 与课表页同一口径：按学期开始日期算本周（抓取路径的 weekIndex 只是兜底 1）
      parts.push('第' + currentWeekOf(s) + '周');
      const term: string = this.semesterText(s);
      if (term.length > 0) {
        parts.push(term);
      }
    }
    return parts.join(' ');
  }

  // 学期名：解析端没给 semesterLabel 时，用 term（2026-2027-1）拼成「26-27学年第一学期」
  private semesterText(s: ScheduleResult): string {
    if (s.semesterLabel.length > 0) {
      return s.semesterLabel;
    }
    const seg: string[] = s.term.split('-');
    if (seg.length < 2 || seg[0].length < 4) {
      return '';
    }
    const tail: string = seg.length > 2 ? seg[2] : '';
    const half: string = tail === '2' ? '第二学期' : (tail === '3' ? '第三学期' : '第一学期');
    return seg[0].substring(2) + '-' + seg[1].substring(2) + '学年' + half;
  }

  private todayBlocks(): CourseBlock[] {
    const s: ScheduleResult | null = this.store.schedule;
    if (s === null) {
      return [];
    }
    const day: number = HomePane.today();
    // 只显示本周真正要上的课：课表接口里同一时段会挂着「非本周」的课，
    // 全推给「今日课程」会让学生以为今天有 6 节（其实只有 3 节），也和桌面卡片对不上。
    const week: number = currentWeekOf(s);
    const out: CourseBlock[] = [];
    for (let i: number = 0; i < s.blocks.length; i++) {
      const b: CourseBlock = s.blocks[i];
      if (b.weekday !== day) {
        continue;
      }
      if (week > 0 && b.weekList !== undefined && b.weekList.length > 0) {
        let hit: boolean = false;
        for (let k: number = 0; k < b.weekList.length; k++) {
          if (b.weekList[k] === week) {
            hit = true;
          }
        }
        if (!hit) {
          continue;
        }
      }
      out.push(b);
    }
    out.sort((a: CourseBlock, b: CourseBlock): number => a.startSection - b.startSection);
    return out;
  }

  private periodText(b: CourseBlock): string {
    return CourseTimes.rangeOf(b.startSection, b.sectionCount, b.timeText, ' / ');
  }

  private hmToMin(s: string): number {
    const p: string[] = s.split(':');
    if (p.length < 2) {
      return -1;
    }
    return Number.parseInt(p[0]) * 60 + Number.parseInt(p[1]);
  }

  // 今天的课是不是已经全部结束（最后一节的下课时间也过了）
  private todayDone(): boolean {
    const blocks: CourseBlock[] = this.todayBlocks();
    if (blocks.length === 0) {
      return false;
    }
    const now: Date = new Date();
    const mins: number = now.getHours() * 60 + now.getMinutes();
    for (let i: number = 0; i < blocks.length; i++) {
      const b: CourseBlock = blocks[i];
      const endSec: number = b.startSection + Math.max(1, b.sectionCount) - 1;
      const end: number = this.hmToMin(CourseTimes.endOf(endSec));
      if (end < 0 || end > mins) {
        return false;
      }
    }
    return true;
  }

  // 明天的课（周日之后是下周一的课，周次也要 +1）
  private tomorrowBlocks(): CourseBlock[] {
    const s: ScheduleResult | null = this.store.schedule;
    if (s === null) {
      return [];
    }
    const today: number = HomePane.today();
    const nextDay: number = today >= 7 ? 1 : today + 1;
    let week: number = currentWeekOf(s);
    if (today >= 7) {
      week = week + 1;
    }
    const out: CourseBlock[] = [];
    for (let i: number = 0; i < s.blocks.length; i++) {
      const b: CourseBlock = s.blocks[i];
      if (b.weekday !== nextDay) {
        continue;
      }
      if (week > 0 && b.weekList !== undefined && b.weekList.length > 0) {
        let hit: boolean = false;
        for (let k: number = 0; k < b.weekList.length; k++) {
          if (b.weekList[k] === week) {
            hit = true;
          }
        }
        if (!hit) {
          continue;
        }
      }
      out.push(b);
    }
    out.sort((a: CourseBlock, b: CourseBlock): number => a.startSection - b.startSection);
    return out;
  }

  private courseState(b: CourseBlock): string {
    const t: string = this.periodText(b);
    const parts: string[] = t.split(' / ');
    if (parts.length < 2) {
      return '';
    }
    const now: Date = new Date();
    const mins: number = now.getHours() * 60 + now.getMinutes();
    const toMin = (s: string): number => {
      const seg: string[] = s.split(':');
      if (seg.length < 2) {
        return -1;
      }
      return Number.parseInt(seg[0]) * 60 + Number.parseInt(seg[1]);
    };
    const a: number = toMin(parts[0]);
    const z: number = toMin(parts[1]);
    if (a < 0 || z < 0) {
      return '';
    }
    if (mins >= a && mins < z) {
      return (z - mins <= 15) ? '即将下课' : '进行中';
    }
    if (mins < a && a - mins <= 60) {
      return '即将开始';
    }
    if (mins < a) {
      return '下一节';
    }
    return '';
  }

  // 首页只高亮「当前/即将上的那一节」：按时间取第一个还没下课的，后面的一律不标
  private hotLessonKey(): string {
    const blocks: CourseBlock[] = this.todayBlocks();
    const now: Date = new Date();
    const mins: number = now.getHours() * 60 + now.getMinutes();
    for (let i: number = 0; i < blocks.length; i++) {
      const b: CourseBlock = blocks[i];
      const t: string[] = this.periodText(b).split(' / ');
      if (t.length < 2) {
        continue;
      }
      const seg: string[] = t[1].split(':');
      if (seg.length < 2) {
        continue;
      }
      const end: number = Number.parseInt(seg[0]) * 60 + Number.parseInt(seg[1]);
      if (end > mins) {
        return b.startSection.toString() + '|' + b.courseName;
      }
    }
    return '';
  }

  private nextExam(): ExamItem | null {
    const now: number = Date.now() - 86400000;
    let best: ExamItem | null = null;
    for (let i: number = 0; i < this.store.exams.length; i++) {
      const e: ExamItem = this.store.exams[i];
      if (e.examTs >= now && (best === null || e.examTs < best.examTs)) {
        best = e;
      }
    }
    return best;
  }

  private statusText(): string {
    if (this.store.schedule === null) {
      return this.refreshing ? '今日课程读取中' : '今日课程未同步';
    }
    const n: number = this.todayBlocks().length;
    return n === 0 ? '今日没有课' : ('今日 ' + n + ' 节课');
  }

  // ── 编辑态操作 ──
  private moveQuick(index: number, delta: number): void {
    const target: number = index + delta;
    if (target < 0 || target >= this.order.length) {
      return;
    }
    const next: string[] = this.order.slice(0);
    const tmp: string = next[index];
    next[index] = next[target];
    next[target] = tmp;
    this.order = next;
    HomeLayout.saveQuick(next, this.hidden);
  }

  private toggleQuickHidden(id: string): void {
    const next: string[] = this.hidden.slice(0);
    const at: number = next.indexOf(id);
    if (at >= 0) {
      next.splice(at, 1);
    } else {
      if (this.order.length - next.length <= 1) {
        return;
      }
      next.push(id);
    }
    this.hidden = next;
    HomeLayout.saveQuick(this.order, next);
  }

  private moveFeature(index: number, delta: number): void {
    const target: number = index + delta;
    if (target < 0 || target >= this.featureOrder.length) {
      return;
    }
    const next: string[] = this.featureOrder.slice(0);
    const tmp: string = next[index];
    next[index] = next[target];
    next[target] = tmp;
    this.featureOrder = next;
    HomeLayout.saveFeatures(next, this.featureHidden);
  }

  private toggleFeatureHidden(key: string): void {
    const next: string[] = this.featureHidden.slice(0);
    const at: number = next.indexOf(key);
    if (at >= 0) {
      next.splice(at, 1);
    } else {
      next.push(key);
    }
    this.featureHidden = next;
    HomeLayout.saveFeatures(this.featureOrder, next);
  }

  private resetQuick(): void {
    this.order = HomeLayout.resetToDefault();
    this.hidden = [];
    this.smallCards = [];
  }

  // 编辑态：右上角「−」直接把这张卡从首页删掉（回到抽屉里），抽屉里长按拖出来再加回
  private removeQuick(id: string): void {
    if (this.order.length <= 1) {
      return;
    }
    const at: number = this.order.indexOf(id);
    if (at < 0) {
      return;
    }
    const next: string[] = this.order.slice(0);
    next.splice(at, 1);
    this.order = next;
    const h: string[] = this.hidden.slice(0);
    const hi: number = h.indexOf(id);
    if (hi < 0) {
      h.push(id);
    }
    this.hidden = h;
    HomeLayout.saveQuick(next, h);
  }

  private isSmall(id: string): boolean {
    return this.smallCards.indexOf(id) >= 0;
  }

  // 选择某个功能卡的标准版 / 小卡版；没在首页的顺手加进来，已在首页的原位换形态
  private chooseVariant(id: string, small: boolean): void {
    const next: string[] = this.smallCards.slice(0);
    const at: number = next.indexOf(id);
    if (small && at < 0) {
      next.push(id);
    } else if (!small && at >= 0) {
      next.splice(at, 1);
    }
    this.smallCards = next;
    HomeLayout.saveSmall(next);
    if (this.order.indexOf(id) < 0) {
      const ord: string[] = this.order.slice(0);
      ord.push(id);
      this.order = ord;
      const h: string[] = this.hidden.slice(0);
      const hi: number = h.indexOf(id);
      if (hi >= 0) {
        h.splice(hi, 1);
      }
      this.hidden = h;
      HomeLayout.saveQuick(ord, h);
    }
  }

  private addQuick(id: string): void {
    if (this.order.indexOf(id) >= 0) {
      return;
    }
    const next: string[] = this.order.slice(0);
    next.push(id);
    this.order = next;
    this.drawerOpen = false;
    const h: string[] = this.hidden.slice(0);
    const hi: number = h.indexOf(id);
    if (hi >= 0) {
      h.splice(hi, 1);
    }
    this.hidden = h;
    HomeLayout.saveQuick(next, h);
  }

  // 抽屉里始终摆出全部生活服务卡，已加到首页的标「已添加」，未加的点击/上拖即可加入
  private drawerCards(): string[] {
    return HomeCard.ids();
  }

  private drawerMissing(): string[] {
    const out: string[] = [];
    const all: string[] = HomeCard.ids();
    for (let i: number = 0; i < all.length; i++) {
      if (this.order.indexOf(all[i]) < 0) {
        out.push(all[i]);
      }
    }
    return out;
  }

  // 拖动时按手指位移跨过半张卡就换位，换位用 animateTo，其它卡片跟着让位
  private dragShift(id: string): void {
    let idx: number = this.order.indexOf(id);
    if (idx < 0) {
      return;
    }
    while (this.dragOffset > 0 && idx < this.order.length - 1) {
      const nid: string = this.order[idx + 1];
      const h: number = this.cardHeights.get(nid) ?? 96;
      if (this.dragOffset < h / 2) {
        break;
      }
      const from: number = idx;
      animateTo({ duration: 200, curve: Curve.EaseInOut }, (): void => {
        this.moveQuick(from, 1);
        // 位移补偿必须和换位在同一段动画里，否则拖着的卡会先跳一格再回弹（闪一下）
        this.dragOffset -= h;
      });
      idx++;
    }
    while (this.dragOffset < 0 && idx > 0) {
      const pid: string = this.order[idx - 1];
      const h: number = this.cardHeights.get(pid) ?? 96;
      if (-this.dragOffset < h / 2) {
        break;
      }
      const from: number = idx;
      animateTo({ duration: 200, curve: Curve.EaseInOut }, (): void => {
        this.moveQuick(from, -1);
        this.dragOffset += h;
      });
      idx--;
    }
  }

  private resetFeatures(): void {
    this.featureOrder = HomeLayout.resetFeatures();
    this.featureHidden = [];
  }

  private isHidden(id: string): boolean {
    return this.hidden.indexOf(id) >= 0;
  }

  private isFeatureHidden(key: string): boolean {
    return this.featureHidden.indexOf(key) >= 0;
  }

  private visibleQuick(): string[] {
    const out: string[] = [];
    for (let i: number = 0; i < this.order.length; i++) {
      const id: string = this.order[i];
      if (this.editing || !this.isHidden(id)) {
        out.push(id);
      }
    }
    return out;
  }

  private visibleFeatures(): FeatureTile[] {
    const out: FeatureTile[] = [];
    for (let i: number = 0; i < this.featureOrder.length; i++) {
      const key: string = this.featureOrder[i];
      const t: FeatureTile | null = HomeLayout.tileOf(key);
      if (t === null) {
        continue;
      }
      if (this.editingFeatures || !this.isFeatureHidden(key)) {
        out.push(t);
      }
    }
    return out;
  }

  // ── 通用积木 ──
  @Builder
  icon(name: string, size: number) {
    Image($rawfile('icons/' + (name.indexOf('.') >= 0 ? name : name + '.svg')))
      .width(size)
      .height(size)
      .objectFit(ImageFit.Contain)
      .interpolation(ImageInterpolation.High)
  }

  @Builder
  chip(text: string, on: boolean) {
    Text(text)
      .fontSize(10)
      .fontColor(on ? this.theme().primary : this.theme().textSecondary)
      .padding({ left: 8, right: 8, top: 2, bottom: 2 })
      .backgroundColor(on ? this.theme().primarySoft : this.theme().surfaceAlt)
      .borderRadius(8)
  }

  @Builder
  outlineBtn(label: string, action: () => void) {
    Text(label)
      .fontSize(12)
      .fontColor(this.theme().primary)
      .padding({ left: 12, right: 12, top: 5, bottom: 5 })
      .borderRadius(14)
      .border({ width: 1, color: this.theme().primary })
      .onClick(action)
  }

  @Builder
  editBar(label: string, index: number, total: number,
    onUp: () => void, onDown: () => void, onHide: () => void, hidden: boolean) {
    Row({ space: 8 }) {
      Text('≡').fontSize(15).fontColor(this.theme().textSecondary)
      Text(label).fontSize(11).fontColor(this.theme().textSecondary).layoutWeight(1)
      Text('↑')
        .fontSize(14)
        .fontColor(index === 0 ? this.theme().divider : this.theme().textSecondary)
        .padding({ left: 7, right: 7 })
        .onClick(onUp)
      Text('↓')
        .fontSize(14)
        .fontColor(index >= total - 1 ? this.theme().divider : this.theme().textSecondary)
        .padding({ left: 7, right: 7 })
        .onClick(onDown)
      Text(hidden ? '已隐藏' : '隐藏')
        .fontSize(10)
        .fontColor(hidden ? '#8A6D1F' : this.theme().textSecondary)
        .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        .borderRadius(6)
        .backgroundColor(hidden ? 'rgba(227,178,60,0.16)' : this.theme().surfaceAlt)
        .onClick(onHide)
    }
    .width('100%')
    .padding({ left: 6, right: 6, top: 2, bottom: 6 })
  }

  // ── home-status ──
  @Builder
  statusBar() {
    // 日期 / 周次 / 学期已经在磨砂页头的副标题里，这里再放一遍就是两行重复长串，
    // 首页上半屏会显得又挤又满。状态条只留「今日 N 节课」。
    Row({ space: 8 }) {
      this.icon('schedule', 16)
      Text(this.statusText())
        .fontSize(12)
        .fontColor(this.theme().textPrimary)
        .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 6, bottom: 0 })
  }

  private secTime(section: number, isEnd: boolean): string {
    return isEnd ? CourseTimes.endOf(section) : CourseTimes.startOf(section);
  }

  private sectionRange(b: CourseBlock): string {
    const end: number = b.startSection + Math.max(1, b.sectionCount) - 1;
    return end > b.startSection ? ('第' + b.startSection + '-' + end + '节') : ('第' + b.startSection + '节');
  }

  private hotOf(b: CourseBlock): boolean {
    return this.hotLessonKey() === (b.startSection.toString() + '|' + b.courseName);
  }

  @Builder
  todayCard() {
    Column() {
      Row({ space: 6 }) {
        Text('今日课程')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
        if (this.todayBlocks().length > 0) {
          Text(this.todayDone() ? '已完成' : (this.todayBlocks().length.toString() + ' 节'))
            .fontSize(10)
            .fontColor(this.theme().primary)
            .padding({ left: 7, right: 7, top: 2, bottom: 2 })
            .backgroundColor(this.theme().primarySoft)
            .borderRadius(8)
        }
        Blank()
        Row({ space: 4 }) {
          Text('●')
            .fontSize(9)
            .fontColor(this.theme().textSecondary)
          Text(this.todayAt > 0 ? ('缓存 ' + this.clockOf(this.todayAt)) : '未更新')
            .fontSize(10)
            .fontColor(this.theme().textSecondary)
          Text(this.refreshing ? '↻' : '↻')
            .fontSize(12)
            .fontColor(this.theme().primary)
            .onClick((): void => { this.refreshAll(); })
        }
        .padding({ left: 8, right: 6, top: 3, bottom: 3 })
        .backgroundColor(this.theme().surfaceAlt)
        .borderRadius(10)
      }
      .width('100%')
      .padding({ left: 16, right: 14, top: 12, bottom: 6 })

      if (this.todayBlocks().length === 0) {
        Text(this.store.schedule === null ? '登录后查看今日课程' : '今天没有课')
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .width('100%')
          .padding({ left: 16, right: 16, top: 8, bottom: 16 })
      } else if (this.clockTick >= 0 && this.todayDone()) {
        Column() {
          Text('今日课程已全部完成')
            .fontSize(12)
            .fontColor(this.theme().textSecondary)
            .width('100%')
            .textAlign(TextAlign.Center)
            .padding({ top: 6, bottom: 8 })
          Row({ space: 6 }) {
            Text('明天')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().textPrimary)
            Text(this.tomorrowBlocks().length.toString() + ' 节')
              .fontSize(10)
              .fontColor(this.theme().primary)
              .padding({ left: 7, right: 7, top: 2, bottom: 2 })
              .backgroundColor(this.theme().primarySoft)
              .borderRadius(8)
            Blank()
          }
          .width('100%')
          .padding({ left: 16, right: 16, bottom: 2 })

          if (this.tomorrowBlocks().length === 0) {
            Text('明天没有课')
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
              .width('100%')
              .padding({ left: 16, right: 16, top: 6, bottom: 14 })
          } else {
            ForEach(this.tomorrowBlocks(), (b: CourseBlock, idx: number): void => {
              Column() {
                Row({ space: 10 }) {
                  Column({ space: 1 }) {
                    Text(this.secTime(b.startSection, false))
                      .fontSize(12.5)
                      .fontColor(this.theme().textPrimary)
                    Text(this.secTime(b.startSection + Math.max(1, b.sectionCount) - 1, true))
                      .fontSize(9.5)
                      .fontColor(this.theme().textSecondary)
                  }
                  .width(46)
                  .alignItems(HorizontalAlign.Start)

                  Column() {
                    Circle().width(6).height(6).fill(this.theme().primary)
                  }
                  .width(10)
                  .height(38)
                  .justifyContent(FlexAlign.Center)

                  Column({ space: 3 }) {
                    Text(b.courseName)
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.theme().textPrimary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text((b.room.length > 0 ? b.room : '教室待定') + '  ' + this.sectionRange(b))
                      .fontSize(10.5)
                      .fontColor(this.theme().textSecondary)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                  }
                  .layoutWeight(1)
                  .alignItems(HorizontalAlign.Start)
                }
                .width('100%')
                .padding({ left: 14, right: 10, top: 7, bottom: 7 })
                .borderRadius(14)
                .backgroundColor(idx === 0 ? this.theme().primarySoft : Color.Transparent)
              }
              .width('100%')
              .padding({ left: 16, right: 16 })
            }, (b: CourseBlock): string => 'n' + b.startSection + b.courseName)
            Text('').height(6).width('100%')
          }
        }
        .width('100%')
      } else {
        ForEach(this.todayBlocks(), (b: CourseBlock): void => {
          Column() {
            Row({ space: 10 }) {
            // 左侧：开始 / 结束时间，两行
            Column({ space: 1 }) {
              Text(this.secTime(b.startSection, false))
                .fontSize(12.5)
                .fontColor(this.theme().textPrimary)
              Text(this.secTime(b.startSection + Math.max(1, b.sectionCount) - 1, true))
                .fontSize(9.5)
                .fontColor(this.theme().textSecondary)
            }
            .width(46)
            .alignItems(HorizontalAlign.Start)

            // 时间轴圆点
            Column() {
              Circle().width(6).height(6).fill(this.theme().primary)
            }
            .width(10)
            .height(38)
            .justifyContent(FlexAlign.Center)

            Column({ space: 3 }) {
              Text(b.courseName)
                .fontSize(14)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text((b.room.length > 0 ? b.room : '教室待定') + '  ' + this.sectionRange(b))
                .fontSize(10.5)
                .fontColor(this.theme().textSecondary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)

            }
            .width('100%')
            .padding({ left: 14, right: 10, top: 7, bottom: 7 })
            .borderRadius(14)
            .backgroundColor(this.hotOf(b) ? this.theme().primarySoft : Color.Transparent)
          }
          .width('100%')
          .padding({ left: 16, right: 16 })
        }, (b: CourseBlock): string => 'c' + b.startSection + b.courseName)
        Text('').height(6).width('100%')
      }
    }
    .width('100%')
    .constraintSize({ minHeight: 96 })
    .backgroundColor(this.theme().surface)
    .borderRadius(18)
  }

  private quickSub(id: string): string {
    if (id === HomeCard.PICKUP.id) {
      return this.pickupPending() > 0
        ? ('待取件 ' + this.pickupPending().toString() + ' · 20 分钟内有效')
        : '去登录';
    }
    if (id === HomeCard.SHOWER.id) {
      if (!this.showerLoggedIn) {
        return '未登录';
      }
      return this.showerMoney.length > 0 ? ('余额 ¥' + this.showerMoney) : '待同步';
    }
    if (id === HomeCard.LIBRARY.id) {
      if (!this.libLoggedIn) {
        return '未登录';
      }
      return this.libOk ? ('空位 ' + this.libFree.toString()) : '待同步';
    }
    if (id === HomeCard.VCARD.id) {
      if (this.vcardState === 'unbound') {
        return '未登录';
      }
      if (this.vcardBalance.length > 0) {
        return '余额 ¥' + this.vcardBalance;
      }
      return this.vcardState === 'loading' ? '读取中' : '待同步';
    }
    if (id === HomeCard.DRINK.id) {
      if (this.drinkState === 'unbound') {
        return '未登录';
      }
      if (this.drinkBalance.length > 0) {
        return '余额 ¥' + this.drinkBalance;
      }
      return this.drinkState === 'loading' ? '读取中' : '待同步';
    }
    if (this.electricBalance.length > 0) {
      return '余额 ¥' + this.electricBalance;
    }
    if (this.electricState === 'loading') {
      return '读取中';
    }
    if (this.electricState === 'unbound') {
      return '未绑定';
    }
    return this.electricState === 'error' ? '读取失败' : '待同步';
  }

  private quickAction(id: string): string {
    if (id === HomeCard.PICKUP.id) {
      return '查看';
    }
    if (id === HomeCard.SHOWER.id) {
      return this.showerLoggedIn ? '进淋浴' : '去登录';
    }
    if (id === HomeCard.LIBRARY.id) {
      return '预约';
    }
    if (id === HomeCard.VCARD.id) {
      return '明细';
    }
    if (id === HomeCard.DRINK.id) {
      return this.drinkState === 'unbound' ? '去登录' : '账单';
    }
    return this.electricState === 'unbound' ? '去绑定' : '账单';
  }

  private quickRoute(id: string): void {
    if (id === HomeCard.PICKUP.id) {
      Router.push('pickup');
    } else if (id === HomeCard.SHOWER.id) {
      Router.push('shower');
    } else if (id === HomeCard.LIBRARY.id) {
      Router.push('library');
    } else if (id === HomeCard.VCARD.id) {
      Router.push('vcard');
    } else if (id === HomeCard.DRINK.id) {
      Router.push('drink');
    } else {
      Router.push(this.wslBound ? 'electricity' : 'wsl_bind');
    }
  }

  @Builder
  serviceRow(id: string) {
    Column() {
      Row({ space: 14 }) {
        this.icon(HomeCard.iconOf(id), 30)
        Column({ space: 9 }) {
          Text(HomeCard.labelOf(id))
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
          Text(this.quickSub(id))
            .fontSize(12.5)
            .fontColor(this.theme().textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)

        Text(this.quickAction(id))
          .fontSize(14)
          .fontColor(this.theme().primary)
        Text('›').fontSize(18).fontColor(this.theme().tabInactive)
      }
      .width('100%')
      .padding({ left: 18, right: 14, top: 16, bottom: 16 })
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        if (this.editing) {
          return;
        }
        this.quickRoute(id);
      })
    }
    .width('100%')
    .backgroundColor(this.theme().surface)
    .borderRadius(20)
  }

  private pickupPlatforms(): PickupLabeled[] {
    const all: PickupLabeled[] = pickupKinds();
    const out: PickupLabeled[] = [];
    for (let i: number = 0; i < all.length; i++) {
      if (all[i].key !== 'cainiao') {
        out.push(all[i]);
      }
    }
    return out;
  }

  @Builder
  platformBadge(key: string) {
    Stack() {
      Image($rawfile('icons/' + key + '_logo.png'))
        .width(key === 'sf' ? 46 : (key === 'taobao' ? 33 : 30))
        .height(key === 'sf' ? 46 : (key === 'taobao' ? 33 : 30))
        .objectFit(ImageFit.Contain)
        .interpolation(ImageInterpolation.High)
    }
    .width(46)
    .height(46)
    .borderRadius(13)
    .clip(true)
    .backgroundColor(key === 'jd' ? '#FCEDEF'
      : (key === 'taobao' ? '#FDEBE2'
        : (key === 'sf' ? '#FFFFFF' : '#FBECF1')))
  }

  @Builder
  identityRow() {
    Column({ space: 12 }) {
      Row({ space: 14 }) {
        this.icon('barcode', 30)
        Column({ space: 9 }) {
          Text('身份码')
            .fontSize(17)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
          Text(this.pickupPending() > 0
            ? ('待取件 ' + this.pickupPending().toString() + ' · 20 分钟内有效')
            : '去登录')
            .fontSize(12.5)
            .fontColor(this.theme().textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        Text('›').fontSize(18).fontColor(this.theme().tabInactive)
      }
      .width('100%')
      .alignItems(VerticalAlign.Center)
      .onClick((): void => {
        if (this.editing) {
          return;
        }
        Router.push('pickup');
      })

      Row() {
        ForEach(this.pickupPlatforms(), (k: PickupLabeled): void => {
          Column({ space: 7 }) {
            this.platformBadge(k.key)
            Text(k.label)
              .fontSize(11.5)
              .fontColor(this.theme().textSecondary)
          }
          .layoutWeight(1)
          .onClick((): void => {
            if (this.editing) {
              return;
            }
            AppStorage.setOrCreate<string>('pickupKind', k.key);
            Router.push('pickup');
          })
        }, (k: PickupLabeled): string => 'pk-' + k.key)
      }
      .width('100%')
    }
    .width('100%')
    .padding({ left: 18, right: 14, top: 16, bottom: 16 })
    .backgroundColor(this.theme().surface)
    .borderRadius(20)
  }

  // 标准生活服务卡的完整卡片本体（首页与抽屉预览共用，保证样式一致）
  @Builder
  quickCardBody(id: string) {
    if (id === HomeCard.PICKUP.id) {
      this.identityRow()
    } else {
      this.serviceRow(id)
    }
  }

  // 生活服务卡片外壳：编辑态右上角「−」，整张卡可长按拖起、拖动换位
  @Builder
  quickCard(id: string) {
    Stack({ alignContent: Alignment.TopEnd }) {
      this.quickCardBody(id)
      if (this.editing) {
        Text('−')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .width(20)
          .height(20)
          .textAlign(TextAlign.Center)
          .borderRadius(10)
          .backgroundColor('#D9534F')
          .margin({ right: -6, top: -6 })
          .zIndex(1)
          .onClick((): void => {
            animateTo({ duration: 220, curve: Curve.EaseInOut }, (): void => {
              this.removeQuick(id);
            });
          })
      }
    }
    .width('100%')
    .onAreaChange((oldValue: Area, newValue: Area): void => {
      this.cardHeights.set(id, newValue.height as number);
    })
    .scale(this.dragId === id ? { x: 1.02, y: 1.02 } : { x: 1, y: 1 })
    .translate({ y: this.dragId === id ? this.dragOffset : 0 })
    .zIndex(this.dragId === id ? 3 : 0)
    .shadow(this.dragId === id
      ? { radius: 16, color: 'rgba(0,0,0,0.18)', offsetX: 0, offsetY: 6 }
      : { radius: 0, color: Color.Transparent, offsetX: 0, offsetY: 0 })
    .gesture(GestureGroup(GestureMode.Sequence,
      LongPressGesture({ duration: 500 })
        .onAction((): void => {
          if (!this.editing) {
            this.setEditing(true);
          }
          this.dragId = id;
          this.dragOffset = 0;
          this.dragBase = 0;
        }),
      PanGesture({ direction: PanDirection.Vertical, distance: 4 })
        .onActionUpdate((e: GestureEvent): void => {
          if (this.dragId !== id) {
            return;
          }
          this.dragOffset = e.offsetY - this.dragBase;
          this.dragShift(id);
          this.dragBase = e.offsetY - this.dragOffset;
        })
        .onActionEnd((): void => {
          this.dragId = '';
          this.dragOffset = 0;
        })
        .onActionCancel((): void => {
          this.dragId = '';
          this.dragOffset = 0;
        })
    ))
  }

  @Builder
  quickRows() {
    Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween,
      alignItems: ItemAlign.Start, space: { main: LengthMetrics.vp(10), cross: LengthMetrics.vp(12) } }) {
      ForEach(this.visibleQuick(), (id: string): void => {
        if (this.isSmall(id)) {
          this.quickSmallCard(id)
        } else {
          this.quickCard(id)
        }
      }, (id: string): string => 'q-' + id)
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 2, bottom: 4 })
  }

  // 小卡版的完整卡片本体（首页与抽屉预览共用，保证样式一致）
  @Builder
  smallCardBody(id: string) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        this.icon(HomeCard.iconOf(id), 26)
        Blank()
        if (!this.editing) {
          Text('›').fontSize(16).fontColor(this.theme().tabInactive)
        }
      }
      .width('100%')
      Text(HomeCard.labelOf(id))
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Text(this.quickSub(id))
        .fontSize(11)
        .fontColor(this.theme().textSecondary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      Blank()
      Text(this.quickAction(id))
        .fontSize(12)
        .fontColor(this.theme().primary)
    }
    .width('100%')
    .height(150)
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(this.theme().surface)
    .borderRadius(20)
  }

  // 同一张功能卡的标准版（整宽单行）与小卡版（半宽、双高、两列排）
  @Builder
  quickSmallCard(id: string) {
    Stack({ alignContent: Alignment.TopEnd }) {
      this.smallCardBody(id)
      if (this.editing) {
        Text('−')
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor(Color.White)
          .width(20)
          .height(20)
          .textAlign(TextAlign.Center)
          .borderRadius(10)
          .backgroundColor('#D9534F')
          .margin({ right: -6, top: -6 })
          .zIndex(1)
          .onClick((): void => {
            animateTo({ duration: 220, curve: Curve.EaseInOut }, (): void => {
              this.removeQuick(id);
            });
          })
      }
    }
    .width('48%')
    .onAreaChange((oldValue: Area, newValue: Area): void => {
      this.cardHeights.set(id, newValue.height as number);
    })
    .onClick((): void => {
      if (this.editing) {
        return;
      }
      this.quickRoute(id);
    })
  }

  // 抽屉里按真实样式预览：标准卡是整宽单行，小卡是半宽双高
  @Builder
  previewStandard(id: string) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column() {
        this.quickCardBody(id)
      }
      .width('100%')
      .borderRadius(20)
      .clip(true)
    }
    .width('100%')
    .borderRadius(20)
    .border({
      width: this.order.indexOf(id) >= 0 && !this.isSmall(id) ? 2 : 1,
      color: this.order.indexOf(id) >= 0 && !this.isSmall(id)
        ? this.theme().primary : this.theme().divider
    })
    // 透明命中：点按仍由整张卡选版本，纵向拖动则继续交给抽屉 Scroll 滚动
    .hitTestBehavior(HitTestMode.Transparent)
    .onClick((): void => {
      this.chooseVariant(id, false);
    })
  }

  @Builder
  previewSmall(id: string) {
    Stack({ alignContent: Alignment.TopEnd }) {
      Column() {
        this.smallCardBody(id)
      }
      .width('100%')
      .borderRadius(20)
      .clip(true)
    }
    .width('47%')
    .borderRadius(20)
    .border({
      width: this.order.indexOf(id) >= 0 && this.isSmall(id) ? 2 : 1,
      color: this.order.indexOf(id) >= 0 && this.isSmall(id)
        ? this.theme().primary : this.theme().divider
    })
    .hitTestBehavior(HitTestMode.Transparent)
    .onClick((): void => {
      this.chooseVariant(id, true);
    })
  }

  // 抽屉开合动画：点箭头或拖过阈值后都走这里，同时改高度和箭头方向
  private snapDrawer(open: boolean): void {
    if (open) {
      this.drawerBodyVisible = true;
    }
    animateTo({
      duration: 260,
      curve: Curve.EaseInOut,
      onFinish: (): void => {
        if (!this.drawerOpen) {
          this.drawerBodyVisible = false;
        }
      }
    }, (): void => {
      this.drawerOpen = open;
      this.drawerH = open ? DRAWER_OPEN_H : DRAWER_CLOSED_H;
    });
  }

  private toggleDrawer(): void {
    this.snapDrawer(!this.drawerOpen);
  }

  private drawerPanArmed: boolean = false;
  private drawerDragStartH: number = DRAWER_CLOSED_H;

  private drawerPanStart(): void {
    this.drawerPanArmed = true;
    this.drawerDragStartH = this.drawerH;
    this.drawerBodyVisible = true;
  }

  // 跟手：先把抽屉高度按手指位移改掉；超过 44vp 直接吸到开/合目标，
  private drawerPanUpdate(e: GestureEvent): void {
    if (!this.drawerPanArmed) {
      return;
    }
    let next: number = this.drawerDragStartH - e.offsetY;
    next = Math.max(DRAWER_CLOSED_H, Math.min(DRAWER_OPEN_H, next));
    this.drawerH = next;
    if (!this.drawerOpen && next - DRAWER_CLOSED_H >= DRAWER_SNAP_DISTANCE) {
      this.drawerPanArmed = false;
      this.snapDrawer(true);
    } else if (this.drawerOpen && DRAWER_OPEN_H - next >= DRAWER_SNAP_DISTANCE) {
      this.drawerPanArmed = false;
      this.snapDrawer(false);
    }
  }

  // 未越过阈值就松手：回到当前状态对应的高度。
  private drawerPanEnd(): void {
    if (this.drawerPanArmed) {
      this.drawerPanArmed = false;
      this.snapDrawer(this.drawerOpen);
    }
  }

  // 编辑态底部抽屉：收起时只剩把手，展开后是全部生活服务卡的小卡版本
  @Builder
  cardDrawer() {
    Column() {
      // 标题横排整体可点、可上下拖：箭头和「更多卡片」都在这一块里
      Column() {
        Row() {
          Path({ width: 36, height: 12, commands: 'M1 11 L18 1 L35 11' })
            .stroke(this.theme().textSecondary)
            .strokeWidth(2.4)
            .strokeLineCap(LineCapStyle.Round)
            .fill(Color.Transparent)
            .rotate({ angle: this.drawerOpen ? 180 : 0 })
        }
        .width('100%')
        .height(28)
        .justifyContent(FlexAlign.Center)
        .padding({ top: 2, bottom: 0 })

        Row() {
          Text('更多卡片')
            .fontSize(14)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
        }
        .width('100%')
        .padding({ left: 18, right: 16, top: 2, bottom: 8 })
      }
      .width('100%')
      .gesture(GestureGroup(GestureMode.Exclusive,
        TapGesture().onAction((): void => {
          this.toggleDrawer();
        }),
        PanGesture({ direction: PanDirection.Vertical, distance: 5 })
          .onActionStart((): void => {
            this.drawerPanStart();
          })
          .onActionUpdate((e: GestureEvent): void => {
            this.drawerPanUpdate(e);
          })
          .onActionEnd((_e: GestureEvent): void => {
            this.drawerPanEnd();
          })
          .onActionCancel((): void => {
            this.drawerPanEnd();
          })))

      if (this.drawerBodyVisible) {
        Row({ space: 8 }) {
          Text('标准卡')
            .fontSize(12)
            .fontColor(!this.drawerSmallTab ? this.theme().primary : this.theme().textSecondary)
            .padding({ left: 12, right: 12, top: 5, bottom: 5 })
            .backgroundColor(!this.drawerSmallTab ? this.theme().surface : this.theme().surfaceAlt)
            .borderRadius(10)
            .onClick((): void => { this.drawerSmallTab = false; })
          Text('小卡')
            .fontSize(12)
            .fontColor(this.drawerSmallTab ? this.theme().primary : this.theme().textSecondary)
            .padding({ left: 12, right: 12, top: 5, bottom: 5 })
            .backgroundColor(this.drawerSmallTab ? this.theme().surface : this.theme().surfaceAlt)
            .borderRadius(10)
            .onClick((): void => { this.drawerSmallTab = true; })
          Blank()
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 2, bottom: 6 })
      }

      if (this.drawerBodyVisible) {
        Scroll() {
          if (this.drawerSmallTab) {
            Flex({ wrap: FlexWrap.Wrap, justifyContent: FlexAlign.SpaceBetween,
              alignItems: ItemAlign.Start, space: { main: LengthMetrics.vp(10), cross: LengthMetrics.vp(10) } }) {
              ForEach(HomeCard.ids(), (id: string): void => {
                this.previewSmall(id)
              }, (id: string): string => 'ps-' + id)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 2, bottom: 0 })
          } else {
            Column({ space: 8 }) {
              ForEach(HomeCard.ids(), (id: string): void => {
                this.previewStandard(id)
              }, (id: string): string => 'pn-' + id)
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 2, bottom: 0 })
          }
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .edgeEffect(EdgeEffect.Spring)
        // 抽屉列表滚到边界时不要再把滚动链传给后面的首页列表
        .nestedScroll({
          scrollForward: NestedScrollMode.SELF_ONLY,
          scrollBackward: NestedScrollMode.SELF_ONLY
        })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme().tabBar)
    .borderRadius({ topLeft: 22, topRight: 22 })
    // 只挡住自己不穿透，但把触摸继续交给里面的 tabs / 卡片 / 列表
    .hitTestBehavior(HitTestMode.Transparent)
  }
  // ── home-pickup：快递（待取件 / 身份码），数据来自快递页的本地缓存 ──
  private pickupPending(): number {
    // 读一次 pickupRev，让快递页抓取后这里能重算
    if (this.pickupRev < 0) {
      return 0;
    }
    return PickupCache.pendingCount();
  }

  private pickupSub(): string {
    if (this.pickupPending() > 0) {
      return '身份码 20 分钟内有效 · 取件码已缓存';
    }
    return '身份码 / 取件码 · 点此出示';
  }

  @Builder
  pickupCard() {
    Row({ space: 12 }) {
      this.icon('list', 26)
      Column({ space: 3 }) {
        Text('快递')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
        Text(this.pickupSub())
          .fontSize(10.5)
          .fontColor(this.theme().textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.pickupPending() > 0 ? ('待取件 ' + this.pickupPending().toString()) : '暂无取件')
        .fontSize(12)
        .fontColor(this.pickupPending() > 0 ? this.theme().primary : this.theme().textSecondary)
        .padding({ left: 10, right: 10, top: 4, bottom: 4 })
        .backgroundColor(this.pickupPending() > 0 ? this.theme().primarySoft : this.theme().surfaceAlt)
        .borderRadius(10)
      Text('›').fontSize(18).fontColor(this.theme().tabInactive)
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 12, bottom: 12 })
    .backgroundColor(this.theme().surface)
    .borderRadius(16)
    .onClick((): void => { Router.push('pickup'); })
  }

  // ── home-todo：待办 ──
  @Builder
  todoCard() {
    Column({ space: 2 }) {
      Text('待办')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme().textPrimary)
        .width('100%')
        .padding({ left: 16, right: 16, top: 14, bottom: 8 })

      Row({ space: 10 }) {
        this.icon('exam', 26)
        Column({ space: 2 }) {
          Text('最近考试')
            .fontSize(13)
            .fontColor(this.theme().textPrimary)
          Text(this.hasNextExam ? (this.nextName + (this.nextTime.length > 0 ? ' · ' + this.nextTime : ''))
            : '暂无考试安排')
            .fontSize(10.5)
            .fontColor(this.theme().textSecondary)
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text('›').fontSize(18).fontColor(this.theme().tabInactive)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 8 })
      .onClick((): void => { AppStorage.set<number>('tabIndex', TabLayout.indexOf('exams')); })

      Divider().color(this.theme().divider).strokeWidth(0.5).margin({ left: 16, right: 16 })

      Row({ space: 10 }) {
        this.icon('bed', 26)
        Column({ space: 2 }) {
          Text('假期登记')
            .fontSize(13)
            .fontColor(this.theme().textPrimary)
          Text('离校 / 留校 / 返校状态与历史')
            .fontSize(10.5)
            .fontColor(this.theme().textSecondary)
        }
        .layoutWeight(1)
        .alignItems(HorizontalAlign.Start)
        Text('›').fontSize(18).fontColor(this.theme().tabInactive)
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 8, bottom: 14 })
      .onClick((): void => { Router.push('zhxg_holiday'); })
    }
    .width('100%')
    .backgroundColor(this.theme().surface)
    .borderRadius(18)
  }

  // ── home-features：常用功能 ──
  @Builder
  featureCell(tile: FeatureTile, index: number) {
    Column() {
      if (this.editingFeatures) {
        Row({ space: 4 }) {
          Text('↑').fontSize(12).fontColor(this.theme().textSecondary)
            .onClick((): void => { this.moveFeature(index, -1); })
          Text('↓').fontSize(12).fontColor(this.theme().textSecondary)
            .onClick((): void => { this.moveFeature(index, 1); })
          Text(this.isFeatureHidden(tile.key) ? '隐藏' : '显示')
            .fontSize(10)
            .fontColor(this.theme().primary)
            .onClick((): void => { this.toggleFeatureHidden(tile.key); })
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)
      }
      this.icon(tile.icon, 30)
      Text(tile.name)
        .fontSize(10.5)
        .fontColor(this.theme().textPrimary)
        .maxLines(1)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .margin({ top: 5 })
    }
    .width('25%')
    .height(this.editingFeatures ? 88 : 72)
    .justifyContent(FlexAlign.Center)
    .opacity(this.isFeatureHidden(tile.key) ? 0.4 : 1)
    .onClick((): void => {
      if (!this.editingFeatures) {
        Router.push(tile.route);
      }
    })
  }

  @Builder
  featureSection() {
    Column({ space: 10 }) {
      Row() {
        Text('常用功能')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
        Text('全部功能')
          .fontSize(12.5)
          .fontColor(this.theme().textSecondary)
          .onClick((): void => { Router.push('features'); })
        Text('›')
          .fontSize(13)
          .fontColor(this.theme().textSecondary)
          .margin({ left: 2 })
          .onClick((): void => { Router.push('features'); })
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      Column() {
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.visibleFeatures(), (tile: FeatureTile, i: number): void => {
            this.featureCell(tile, i)
          }, (tile: FeatureTile): string => 'f-' + tile.key)
        }
        .width('100%')
        .padding({ left: 4, right: 4, top: 6, bottom: 6 })

        if (this.editingFeatures) {
          Text('点「全部功能」可看完整目录。')
            .fontSize(10.5)
            .fontColor(this.theme().textSecondary)
            .width('100%')
            .padding({ left: 14, right: 14, bottom: 12 })
        }
      }
      .width('100%')
      .backgroundColor(this.theme().surface)
      .borderRadius(20)
    }
    .width('100%')
  }

  // ── home-notices：服务动态 ──
  @Builder
  serviceFeed() {
    Column({ space: 10 }) {
      Row() {
        Text('服务动态')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
        Text('更新')
          .fontSize(12.5)
          .fontColor(this.theme().textSecondary)
          .onClick((): void => { this.loadNotices(); })
      }
      .width('100%')
      .padding({ left: 4, right: 4 })

      Column() {
        if (this.notices.length === 0) {
          Text(this.noticeHint.length > 0 ? this.noticeHint : '图书馆还没有发布通知公告。')
            .fontSize(11.5)
            .fontColor(this.theme().textSecondary)
            .width('100%')
            .padding({ left: 16, right: 16, top: 12, bottom: 16 })
        } else {
          ForEach(this.notices, (n: HomeNotice, idx: number): void => {
            Column() {
              Row({ space: 10 }) {
                this.icon('bell', 20)
                Column({ space: 2 }) {
                  Text(n.title.length > 0 ? n.title : '无标题通知')
                    .fontSize(13)
                    .fontColor(this.theme().textPrimary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  if (n.date.length > 0) {
                    Text(n.date)
                      .fontSize(10.5)
                      .fontColor(this.theme().textSecondary)
                  }
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)
                Text('›').fontSize(15).fontColor(this.theme().tabInactive)
              }
              .width('100%')
              .padding({ left: 16, right: 16, top: 11, bottom: 11 })
              .onClick((): void => { Router.push('library'); })

              if (idx < this.notices.length - 1) {
                Divider()
                  .color(this.theme().divider)
                  .margin({ left: 46, right: 16 })
              }
            }
            .width('100%')
          }, (n: HomeNotice, i: number): string => 'n-' + i.toString() + '-' + n.uuid)
        }
      }
      .width('100%')
      .backgroundColor(this.theme().surface)
      .borderRadius(20)
    }
    .width('100%')
  }

  private greeting(): string {
    const h: number = new Date().getHours();
    if (h < 5) {
      return '夜深了';
    }
    if (h < 12) {
      return '早上好';
    }
    if (h < 18) {
      return '下午好';
    }
    return '晚上好';
  }

  @Builder
  homeGreeting() {
    Column({ space: 2 }) {
      Text(this.greeting())
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme().textPrimary)
      Text(this.subtitle())
        .fontSize(13)
        .fontColor(this.theme().textSecondary)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 20, right: 20, top: 6, bottom: 14 })
  }

  build() {
    // 整个首页放进 Navigation 标题栏壳里：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      title: this.editing ? '编辑首页' : '首页',
      subtitle: '',
      showBack: false,
      underBar: true,
      // 正常态只有「编辑首页」；刷新改成下拉刷新（系统 Refresh 自带转圈动画）
      pullEnabled: true,
      pull: (done: () => void): void => {
        this.refreshAll().then((): void => { done(); });
      },
      secondIcon: '',
      extraLabel: this.editing ? '恢复默认' : '',
      actionLabel: this.editing ? '完成' : '编辑首页',
      actionFilled: this.editing,
      onSecond: (): void => { this.refreshAll(); },
      onExtra: (): void => {
        this.resetQuick();
        this.resetFeatures();
      },
      onAction: (): void => {
        if (this.editing) {
          this.editingFeatures = false;
          this.setEditing(false);
        } else {
          this.setEditing(true);
          this.drawerOpen = false;
        }
      }
    }) {
      Stack({ alignContent: Alignment.Top }) {
      // 内容层铺满整屏：顶部留白也放进滚动内容里，滚动时内容才能从磨砂页头底下穿过去
      // （留白放在滚动区外面的话，内容会被页头下沿裁住，页头永远只是一块实色）。
      Scroll() {
        Column() {
          Column().width('100%').height(this.glassBarSpace)
            this.homeGreeting()
            // ② home-today
            Column() { this.todayCard() }
              .width('100%')
              .padding({ left: 16, right: 16, bottom: 10 })
            Row() {
              Text('生活服务')
                .fontSize(16)
                .fontWeight(FontWeight.Bold)
                .fontColor(this.theme().textPrimary)
                .layoutWeight(1)
            }
            .width('100%')
            .padding({ left: 20, right: 16, top: 6, bottom: 2 })
            this.quickRows()
            // ③ home-features：常用功能
            Column() { this.featureSection() }
              .width('100%')
              .padding({ left: 16, right: 16, top: 10 })
            // ④ home-notices：服务动态
            Column() { this.serviceFeed() }
              .width('100%')
              .padding({ left: 16, right: 16, top: 10 })
          }
          // 悬浮页签是半透明磨砂材质，内容必须留够空白，
          // 预留底部空间，避免最后一张卡压在页签上
          .padding({ bottom: this.editing ? 180 : 12 })
          .width('100%')
        }
      .edgeEffect(EdgeEffect.None)
      // 抽屉展开时锁住首页列表，避免拖抽屉时后面的主页跟着滚
      .enableScrollInteraction(!(this.editing && this.drawerOpen))
      .onScrollEdge((side: Edge) => {
        if (side === Edge.End) {
          AppStorage.setOrCreate('edgeSquash', 0.962);
          animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
            AppStorage.setOrCreate('edgeSquash', 1);
          });
        }
      })
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .contentEndOffset(112)
      .backgroundColor(this.theme().bg)

      // 编辑态底部卡片抽屉（类似应用抽屉，可展开/收起；不挡上方滚动）
      if (this.editing) {
        Column() {
          Blank()
          // 高度跟手：拖动时由 drawerH 直接驱动，超过阈值再动画到 410 / 78
          // 阴影放在不裁剪的底层，抽屉内容单独裁剪，避免裁切边出现一条亮缝
          Stack({ alignContent: Alignment.Top }) {
            Column()
              .width('100%')
              .height(this.drawerH)
              .backgroundColor(this.theme().tabBar)
              .borderRadius({ topLeft: 22, topRight: 22 })
              .shadow({
                radius: 28,
                color: this.isDark ? 'rgba(0,0,0,0.55)' : 'rgba(16,40,24,0.16)',
                offsetX: 0,
                offsetY: -8
              })
            Column() {
              this.cardDrawer()
            }
            .width('100%')
            .height(this.drawerH)
            .borderRadius({ topLeft: 22, topRight: 22 })
            .clip(true)
          }
          .width('100%')
          .height(this.drawerH)
        }
        .width('100%')
        .height('100%')
        .padding({ bottom: 0 })
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.BOTTOM])
        .hitTestBehavior(HitTestMode.Transparent)
        .zIndex(5)
      }

      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.theme().bg)
    }
  }
}
