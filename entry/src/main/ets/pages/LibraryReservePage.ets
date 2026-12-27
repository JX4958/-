import { Theme, ThemeColors } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { NoticeBar } from '../common/UiKit';
import { DiagLog } from '../common/DiagLog';
import { LibicClient } from '../core/libic/LibicClient';
import { GlassPage } from '../common/GlassPage';
import {
  LibicRoom, LibicCampus, LibicFloor, LibicSpace, LibicSeat, LibicResv, LibicReserveParser
} from '../core/libic/LibicReserve';

// 确认对话框 → 提交。座位数据来自 GET /ic-web/reserve（逐个座位带百分比坐标），
// 不是官网 H5，所以这里用原生网格按坐标摆放座位点，点哪个座就是哪个座。
//
//   座位树        GET  seatMenu?sysKind=8                  → 馆 → 楼层 → 房间（total/remain）
//   学习空间      GET  roomMenu?sysKind=8                  → 空间房间
//   逐座座位      GET  reserve?resvDates=yyyyMMdd&sysKind=8&roomIds=<房间 id>
//   开放时间      GET  seatRoom/openScope?roomId=<房间 id>
//   我的预约      GET  reserve/resvInfo?beginDate=&endDate=
//   建预约        POST reserve（appAccNo/memberKind/resvDev/resvMember/resvProperty/sysKind/时间/memo）
//   取消/提前结束 POST reserve/delete、reserve/endAhaed（{"resvId":…}）

const WEEK_CN: string[] = ['日', '一', '二', '三', '四', '五', '六'];

// 预约时间字符串 → 毫秒。'yyyy-MM-dd HH:mm(:ss)' 与 'yyyyMMddHHmm' 都能认。
// 放在模块级，ArkTS 的 struct 里不能用 struct 名调 static 方法。
function libicStamp(s: string): number {
  if (s.length < 8) {
    return 0;
  }
  const y: number = Number(s.substring(0, 4));
  const mo: number = Number(s.substring(5, 7));
  const d: number = Number(s.substring(8, 10));
  let hh: number = 0;
  let mm: number = 0;
  const sp: number = s.indexOf(' ');
  if (sp > 0 && s.length >= sp + 6) {
    hh = Number(s.substring(sp + 1, sp + 3));
    mm = Number(s.substring(sp + 4, sp + 6));
  }
  if (Number.isNaN(y) || Number.isNaN(mo) || Number.isNaN(d)) {
    return 0;
  }
  return new Date(y, mo - 1, d, hh, mm).getTime();
}

@Component
export struct LibraryReservePage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State loading: boolean = true;
  @State err: string = '';
  @State loggedIn: boolean = false;
  @State reservations: LibicResv[] = [];
  @State campuses: LibicCampus[] = [];
  @State seatCampuses: LibicCampus[] = [];
  @State spaceCampuses: LibicCampus[] = [];
  // 官网首页的两个 tab：座位 / 空间
  @State tab: string = 'seat';
  // campus = 选校区；rooms = 该校区楼层/房间；seats = 座位图；book = 选时段
  @State view: string = 'campus';
  @State curCampus: LibicCampus = new LibicCampus();
  @State curRoom: LibicRoom = new LibicRoom();
  @State devList: LibicSpace[] = [];
  @State curDev: LibicSpace = new LibicSpace();
  @State dayIndex: number = 0;
  @State beginH: number = 8;
  @State endH: number = 10;
  @State busy: boolean = false;
  @State tip: string = '';
  @State openText: string = '';
  @State seats: LibicSeat[] = [];
  @State seatLoading: boolean = false;
  @State seatErr: string = '';
  @State seatFree: number = 0;
  // 默认看今天（和官网一致），可以切到明天
  @State seatDay: number = 0;
  @State confirmOpen: boolean = false;
  @State selSeatName: string = '';
  @State selSeatId: number = 0;
  @State selSeatBegin: string = '';
  @State selSeatEnd: string = '';
  // 否则用 translate 偏移会让点击热区和看到的圆点错位。
  @State mapW: number = 0;
  @State mapH: number = 0;
  // 相邻座位最近间距（画布像素，zoom=1 时），决定圆点最大直径
  @State seatGap: number = 0;
  // 座位重心（画布坐标），放大时若中心没有座位就用它作锚点
  @State seatCX: number = 0;
  @State seatCY: number = 0;
  // 座位图缩放/拖动（手机上点太小，双指放大后才好点）
  @State zoom: number = 1;
  @State panX: number = 0;
  @State panY: number = 0;
  private zoomStart: number = 1;
  private panStartX: number = 0;
  private panStartY: number = 0;
  private days: string[] = [];

  aboutToAppear(): void {
    this.buildDays();
    this.load();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private pad2(n: number): string {
    return n < 10 ? ('0' + n.toString()) : n.toString();
  }

  private buildDays(): void {
    const list: string[] = [];
    const now: Date = new Date();
    for (let i: number = 0; i < 7; i++) {
      const d: Date = new Date(now.getFullYear(), now.getMonth(), now.getDate() + i);
      list.push(d.getFullYear() + '-' + this.pad2(d.getMonth() + 1) + '-' + this.pad2(d.getDate()));
    }
    this.days = list;
  }

  private dayLabel(i: number): string {
    if (i === 0) {
      return '今天';
    }
    if (i === 1) {
      return '明天';
    }
    if (i === 2) {
      return '后天';
    }
    const ymd: string = this.days[i];
    const d: Date = new Date(ymd.substring(0, 4) + '/' + ymd.substring(5, 7) + '/' + ymd.substring(8, 10));
    return '周' + WEEK_CN[d.getDay()];
  }

  private daySub(i: number): string {
    const ymd: string = this.days[i];
    return ymd.substring(5, 7) + '/' + ymd.substring(8, 10);
  }

  private ymdOf(i: number): string {
    return i >= 0 && i < this.days.length ? this.days[i] : '';
  }

  private stamp(ymd: string, hour: number): string {
    return ymd + ' ' + this.pad2(hour) + ':00:00';
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.err = '';
    try {
      const ok: boolean = await LibicClient.ensureLogin();
      this.loggedIn = ok;
      if (!ok) {
        this.err = '还没登录图书馆。先在图书馆首页点「统一身份认证登录」，回来这里就能直接预约。';
        this.loading = false;
        return;
      }
      await this.reloadLists();
    } catch (e) {
      this.err = '读取预约数据失败：' + ((e instanceof Error) ? e.message : '网络异常');
    }
    this.loading = false;
  }

  private async reloadLists(): Promise<void> {
    const begin: string = this.ymdOf(0);
    const end: string = this.ymdOf(this.days.length - 1);
    const infoRaw: string = await LibicClient.reserveInfoRaw(begin, end);
    this.reservations = LibicReserveParser.parseReservations(infoRaw);
    // 座位树就是官网「座位」那三个分类（狮子山 944 / 成龙 2303 / 未来学习中心 312），
    // 不额外造分类；「空间」tab 用 roomMenu，同样挂在同名校区下。
    const seatRaw: string = await LibicClient.seatMenuRaw();
    const seatTree: LibicCampus[] = LibicReserveParser.parseCampus(seatRaw, false);
    const spaceRaw: string = await LibicClient.roomMenuRaw();
    const spaceTree: LibicCampus[] = LibicReserveParser.parseCampus(spaceRaw, true);
    this.seatCampuses = seatTree;
    this.spaceCampuses = spaceTree;
    this.campuses = this.tab === 'seat' ? seatTree : spaceTree;    let rooms: number = 0;
    for (let i: number = 0; i < this.campuses.length; i++) {
      rooms += this.campuses[i].roomCount();
    }
    DiagLog.add('图书馆', '预约数据：我的 ' + this.reservations.length + ' 条，校区 ' +
      this.campuses.length + ' 个，房间 ' + rooms + ' 个');
    // 把每条预约的原始状态与时间打出来：resvStatus 是位掩码，只有拿到真实数值
    // 才能确定「已取消 / 已结束」对应哪一位，别再按 1~4 硬映射猜。
    for (let i: number = 0; i < this.reservations.length; i++) {
      const r: LibicResv = this.reservations[i];
      DiagLog.add('图书馆', '预约#' + (i + 1) + ' id=' + r.resvId + ' resvStatus=' + r.status +
        ' text=' + (r.statusText.length > 0 ? r.statusText : '-') +
        ' cancel=' + (r.cancelTime.length > 0 ? r.cancelTime : '-') +
        ' ' + r.begin + '~' + r.end + ' → 显示「' + this.statusText(r) + '」');
    }
  }

  private switchTab(t: string): void {
    if (this.tab === t) {
      return;
    }
    this.tab = t;
    this.campuses = t === 'seat' ? this.seatCampuses : this.spaceCampuses;
    this.tip = '';
  }

  private openCampus(c: LibicCampus): void {
    DiagLog.add('图书馆', '进入校区：' + c.name + ' 房间 ' + c.roomCount() + ' 个');
    this.curCampus = c;
    this.tip = '';
    this.view = 'rooms';
  }

  private openRoom(r: LibicRoom): void {
    this.curRoom = r;
    this.curDev = new LibicSpace();
    this.devList = [];
    this.tip = '';
    this.openText = '';
    this.seats = [];
    this.seatErr = '';
    this.view = 'seats';
    DiagLog.add('图书馆', '座位页 → ' + r.name + '（roomId ' + r.id.toString() + '）');
    LibicClient.openScopeRaw(r.id).then((raw: string): void => {
      const list: string[] = LibicReserveParser.parseOpenScope(raw);
      this.openText = list.length > 0 ? list[0] : '';
    }).catch((): void => {
      this.openText = '';
    });
    this.loadSeats();
  }

  // ymd 必须是 yyyyMMdd（服务端只认这种写法），days 里存的是 yyyy-MM-dd，这里去掉横线
  private ymdCompact(i: number): string {
    const ymd: string = this.ymdOf(i);
    return ymd.replaceAll('-', '');
  }

  private async loadSeats(): Promise<void> {
    if (this.curRoom.id <= 0) {
      return;
    }
    this.seatLoading = true;
    this.seatErr = '';
    try {
      const ok: boolean = await LibicClient.ensureLogin();
      if (!ok) {
        this.seatErr = '登录态失效，先回图书馆首页点「统一身份认证登录」。';
        this.seatLoading = false;
        return;
      }
      const raw: string = await LibicClient.seatDevicesRaw(this.curRoom.id, this.ymdCompact(this.seatDay));
      const list: LibicSeat[] = LibicReserveParser.parseSeats(raw);
      this.seats = list;
      // 原始坐标在密集房间会互相压住，先整理成有间距的行/列格子
      this.measureSeats();
      this.seatFree = LibicReserveParser.freeCount(list);
      if (list.length === 0) {
        this.seatErr = '这间房当天没有返回座位（可能未开放或已满）。';
      }
      DiagLog.add('图书馆', '座位 ' + this.curRoom.name + ' ' + this.ymdCompact(this.seatDay) +
        '：共 ' + list.length + ' 个，空闲 ' + this.seatFree);
    } catch (e) {
      this.seatErr = '座位读取失败：' + ((e instanceof Error) ? e.message : '网络异常');
    }
    this.seatLoading = false;
  }

  private pickSeatDay(i: number): void {
    if (this.seatDay === i) {
      return;
    }
    this.seatDay = i;
    this.loadSeats();
  }

  private askSeat(s: LibicSeat): void {
    if (s.state === 1) {
      this.tip = '座位 ' + s.devName + ' 这个时段已在使用';
      return;
    }
    if (s.state === 3) {
      this.tip = '座位 ' + s.devName + ' 部分时段已被预约（' + this.hourRange(s) + '），换一个空闲座位吧';
      return;
    }
    if (s.state === 2) {
      this.tip = '座位 ' + s.devName + ' 当前不开放';
      return;
    }
    this.selSeatId = s.devId;
    this.selSeatName = s.devName;
    this.selSeatBegin = s.openStart.length > 0 ? s.openStart : '08:00';
    this.selSeatEnd = s.openEnd.length > 0 ? s.openEnd : '22:00';
    this.confirmOpen = true;
  }

  // 「2026-11-15 08:13:00」→「08:13」
  private hourRange(s: LibicSeat): string {
    let b: string = s.begin;
    let e: string = s.end;
    if (b.length >= 16) {
      b = b.substring(11, 16);
    }
    if (e.length >= 16) {
      e = e.substring(11, 16);
    }
    return b + (e.length > 0 ? '–' + e : '');
  }

  private async submitSelSeat(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.confirmOpen = false;
    this.busy = true;
    this.tip = '正在提交预约…';
    const ymd: string = this.ymdOf(this.seatDay);
    const begin: string = ymd + ' ' + this.selSeatBegin + ':00';
    const end: string = ymd + ' ' + this.selSeatEnd + ':00';
    const res: string = await LibicClient.createReserve(this.selSeatId, begin, end, '狮山通预约');
    this.busy = false;
    if (res.length === 0) {
      this.tip = '预约成功：' + this.selSeatName + ' · ' + ymd + ' ' + this.selSeatBegin + '–' + this.selSeatEnd;
      await this.reloadLists();
      await this.loadSeats();
    } else {
      this.tip = '预约失败：' + res;
    }
  }

  // 颜色与官网一致：空闲绿 / 半空闲 绿+黄 半格 / 使用中 黄 / 不开放 灰
  private seatColor(s: LibicSeat): string {
    if (s.state === 0) {
      return this.theme().primary;
    }
    if (s.state === 1) {
      return '#F7C955';
    }
    if (s.state === 3) {
      return '#F7C955';
    }
    return '#B3B3B3';
  }

  private pickDev(d: LibicSpace): void {
    this.curDev = d;
    this.dayIndex = 0;
    this.beginH = 8;
    this.endH = 10;
    this.tip = '';
    this.view = 'book';
  }

  private async submit(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    const begin: string = this.stamp(this.ymdOf(this.dayIndex), this.beginH);
    const end: string = this.stamp(this.ymdOf(this.dayIndex), this.endH);
    if (this.beginH >= this.endH) {
      this.busy = false;
      this.tip = '结束时间必须晚于开始时间';
      return;
    }
    this.tip = '正在提交预约…';
    const memo: string = '狮山通预约';
    const res: string = await LibicClient.createReserve(this.curDev.devId, begin, end, memo);
    this.busy = false;
    if (res.length === 0) {
      this.tip = '预约成功：' + this.curDev.devName + ' · ' + begin.substring(11, 16) + '–' + end.substring(11, 16);
      this.view = 'campus';
      await this.reloadLists();
    } else {
      this.tip = '预约失败：' + res;
    }
  }

  private async cancelOne(r: LibicResv): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.tip = '正在取消…';
    let res: string = '取消失败';
    try {
      res = await LibicClient.cancelReserve(r.resvId, r.uuid);
    } catch (e) {
      res = '取消失败：' + ((e instanceof Error) ? e.message : '网络异常');
    } finally {
      this.busy = false;
    }
    this.tip = res.length === 0 ? '已取消预约' : ('取消失败：' + res);
    if (res.length === 0) {
      await this.reloadLists();
    }
  }

  private async endOne(r: LibicResv): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.tip = '正在提前结束…';
    let res: string = '操作失败';
    try {
      res = await LibicClient.endAhead(r.resvId, r.uuid);
    } catch (e) {
      res = '操作失败：' + ((e instanceof Error) ? e.message : '网络异常');
    } finally {
      this.busy = false;
    }
    this.tip = res.length === 0 ? '已提前结束' : ('操作失败：' + res);
    if (res.length === 0) {
      await this.reloadLists();
    }
  }

  private whenText(r: LibicResv): string {
    const b: string = r.begin;
    const e: string = r.end;
    if (b.length >= 16 && e.length >= 16) {
      return b.substring(0, 10) + ' ' + b.substring(11, 16) + '–' + e.substring(11, 16);
    }
    return b.length > 0 ? b : '时段未知';
  }

  private whereText(r: LibicResv): string {
    const parts: string[] = [];
    if (r.roomName.length > 0) {
      parts.push(r.roomName);
    }
    if (r.devName.length > 0 && r.devName !== r.roomName) {
      parts.push(r.devName);
    }
    if (parts.length === 0 && r.labName.length > 0) {
      parts.push(r.labName);
    }
    return parts.length > 0 ? parts.join(' · ') : '图书馆';
  }

  // 状态文案。旧实现按 status 1/2/3/4 硬映射，但服务端 resvStatus 是位掩码，
  // 取不到 1~4 时一律落到「预约中」—— 取消掉的、早就结束的预约全显示成预约中。
  // 现在依次按「服务端文字状态 → 取消时间 → 时间轴」判定，不猜位值：
  //   cancelTime 有值            → 已取消
  //   还没到开始时间              → 预约中
  //   开始 ≤ 现在 ≤ 结束          → 使用中
  //   已过结束时间                → 已结束
  private statusText(r: LibicResv): string {
    if (r.statusText.length > 0) {
      return r.statusText;
    }
    if (r.cancelTime.length > 0) {
      return '已取消';
    }
    const now: number = Date.now();
    const b: number = libicStamp(r.begin);
    const e: number = libicStamp(r.end);
    if (e > 0 && now > e) {
      return '已结束';
    }
    if (b > 0 && now >= b) {
      return '使用中';
    }
    return '预约中';
  }

  // 只有「还没开始 / 正在进行」的预约才给取消、提前结束按钮；
  // 已取消、已结束的条目不再显示操作（否则点下去服务端只会报错）。
  private isActive(r: LibicResv): boolean {
    const t: string = this.statusText(r);
    return t === '预约中' || t === '已预约' || t === '使用中';
  }

  // 'yyyy-MM-dd HH:mm' / 'yyyy-MM-dd HH:mm:ss' / 'yyyyMMddHHmm' 都能认
  private stampOf(s: string): number {
    return libicStamp(s);
  }

  // 座位号：devName 形如「1003_01」，只留后段；不符合规则就原样显示
  private seatLabel(d: LibicSpace): string {
    const n: string = d.devName;
    const idx: number = n.lastIndexOf('_');
    if (idx > 0 && idx < n.length - 1) {
      return n.substring(idx + 1);
    }
    return n;
  }

  @Builder
  cardTitle(title: string) {
    Text(title)
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme().textSecondary)
      .width('100%')
      .margin({ bottom: 2 })
  }

  @Builder
  resvRow(r: LibicResv, i: number) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(this.whereText(r))
          .fontSize(14)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(this.statusText(r))
          .fontSize(11)
          .fontColor(this.theme().primary)
          .backgroundColor(this.theme().surfaceAlt)
          .borderRadius(8)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      }
      .width('100%')
      Text(this.whenText(r))
        .fontSize(12)
        .fontColor(this.theme().textSecondary)
        .width('100%')
      if (this.isActive(r)) {
        Row({ space: 10 }) {
          Text('取消')
            .fontSize(12)
            .fontColor(this.theme().textSecondary)
            .backgroundColor(this.theme().surfaceAlt)
            .borderRadius(10)
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .onClick((): void => { this.cancelOne(r); })
          Text('提前结束')
            .fontSize(12)
            .fontColor(this.theme().primary)
            .backgroundColor(this.theme().surfaceAlt)
            .borderRadius(10)
            .padding({ left: 14, right: 14, top: 6, bottom: 6 })
            .onClick((): void => { this.endOne(r); })
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ top: 10, bottom: 10 })
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  campusCard(c: LibicCampus, i: number) {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(c.name)
          .fontSize(16)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
          .width('100%')
          .textAlign(TextAlign.Start)
        Text(c.roomCount() + ' 个房间' + (c.total > 0 ? (' · 空位 ' + c.remain + ' / ' + c.total) : ''))
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .width('100%')
          .textAlign(TextAlign.Start)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(16)
        .fontColor(this.theme().tabInactive)
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.theme().surface)
    .borderRadius(16)
  }

  @Builder
  roomRow(r: LibicRoom) {
    Row({ space: 10 }) {
      Column({ space: 3 }) {
        Text(r.name)
          .fontSize(14)
          .fontColor(this.theme().textPrimary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .width('100%')
          .textAlign(TextAlign.Start)
        Text(r.isSpace ? '学习空间 / 研讨间' : '自习室座位')
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .width('100%')
          .textAlign(TextAlign.Start)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text(r.total > 0 ? (r.remain + ' / ' + r.total) : '查看座位')
        .fontSize(12)
        .fontColor(r.total > 0 && r.remain === 0 ? this.theme().tabInactive : this.theme().textSecondary)
      Text('›')
        .fontSize(14)
        .fontColor(this.theme().tabInactive)
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  @Builder
  campusBody() {
    Scroll() {
      Column({ space: 14 }) {
        Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
        if (this.err.length > 0) {
          NoticeBar({ text: this.err })
        }
        if (this.tip.length > 0) {
          NoticeBar({ text: this.tip })
        }

        Column({ space: 4 }) {
          Row() {
            Text('我的预约')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().textSecondary)
              .layoutWeight(1)
            Text(this.loading ? '读取中…' : (this.reservations.length + ' 条'))
              .fontSize(11)
              .fontColor(this.theme().tabInactive)
          }
          .width('100%')
          if (this.reservations.length === 0) {
            Text(this.loading ? '正在读取预约记录…' : '近 7 天没有预约记录。选校区 → 房间 → 座位就能预约。')
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
              .width('100%')
              .padding({ top: 6, bottom: 6 })
          } else {
            ForEach(this.reservations, (r: LibicResv, i: number): void => {
              this.resvRow(r, i)
              if (i < this.reservations.length - 1) {
                Divider().color(this.theme().divider)
              }
            }, (r: LibicResv, i: number): string => 'resv' + i.toString() + r.resvId.toString())
          }
        }
        .width('100%')
        .padding(16)
        .backgroundColor(this.theme().surface)
        .borderRadius(16)
        .alignItems(HorizontalAlign.Start)

        // 官网首页就是两个 tab：座位 / 空间；分类不另造
        Row({ space: 10 }) {
          Text('座位')
            .fontSize(13)
            .fontWeight(this.tab === 'seat' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.tab === 'seat' ? '#FFFFFF' : this.theme().textPrimary)
            .backgroundColor(this.tab === 'seat' ? this.theme().primary : this.theme().surface)
            .borderRadius(12)
            .padding({ left: 18, right: 18, top: 7, bottom: 7 })
            .onClick((): void => { this.switchTab('seat'); })
          Text('空间')
            .fontSize(13)
            .fontWeight(this.tab === 'space' ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(this.tab === 'space' ? '#FFFFFF' : this.theme().textPrimary)
            .backgroundColor(this.tab === 'space' ? this.theme().primary : this.theme().surface)
            .borderRadius(12)
            .padding({ left: 18, right: 18, top: 7, bottom: 7 })
            .onClick((): void => { this.switchTab('space'); })
        }
        .width('100%')

        if (this.campuses.length === 0) {
          Text(this.loading ? '正在读取校区…' : '没有读到校区，点右上角刷新试试。')
            .fontSize(12)
            .fontColor(this.theme().textSecondary)
            .width('100%')
            .padding(16)
            .backgroundColor(this.theme().surface)
            .borderRadius(16)
        } else {
          ForEach(this.campuses, (c: LibicCampus, i: number): void => {
            Column() {
              this.campusCard(c, i)
            }
            .width('100%')
            .onClick((): void => { this.openCampus(c); })
          }, (c: LibicCampus, i: number): string => 'campus' + i.toString() + c.id.toString())
        }
      }
      .width('100%')
      .justifyContent(FlexAlign.Start)
      .padding({left: 16, right: 16, bottom: 24})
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
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  @Builder
  roomsBody() {
    Scroll() {
      Column({ space: 14 }) {
        Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
        Row({ space: 8 }) {
          Text('‹ 换个校区')
            .fontSize(12)
            .fontColor(this.theme().primary)
            .onClick((): void => { this.view = 'campus'; this.tip = ''; })
          Blank()
          Text(this.curCampus.name)
            .fontSize(12)
            .fontColor(this.theme().textSecondary)
        }
        .width('100%')

        if (this.tip.length > 0) {
          NoticeBar({ text: this.tip })
        }

        ForEach(this.curCampus.floors, (fl: LibicFloor, fi: number): void => {
          Column({ space: 4 }) {
            this.cardTitle(fl.name)
            ForEach(fl.rooms, (r: LibicRoom, i: number): void => {
              Column() {
                this.roomRow(r)
              }
              .width('100%')
              .onClick((): void => { this.openRoom(r); })
              if (i < fl.rooms.length - 1) {
                Divider().color(this.theme().divider)
              }
            }, (r: LibicRoom, i: number): string => 'room' + fi.toString() + i.toString() + r.id.toString())
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.theme().surface)
          .borderRadius(16)
          .alignItems(HorizontalAlign.Start)
        }, (fl: LibicFloor, fi: number): string => 'floor' + fi.toString() + fl.name)
      }
      .width('100%')
      .justifyContent(FlexAlign.Start)
      .padding({left: 16, right: 16, bottom: 24})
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
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  // 座位点：按服务端给的真实百分比坐标摆放，形状就是楼层里的真实位置（和官网一致）。
  // 密集房间的点会挨得很近，所以圆点直径按「最近邻间距」自动收放：1:1 时缩小避免压住，
  // 放大后间距变大、圆点也跟着变大。位置始终不动。
  @Builder
  seatDot(s: LibicSeat) {
    Column() {
      if (s.state === 3) {
        // 半空闲：左黄（已占时段）右绿（空余时段），与官网的半格图标同义
        Row() {
          Column()
            .width(this.dotSize() / 2)
            .height(this.dotSize())
            .backgroundColor('#F7C955')
          Column()
            .width(this.dotSize() / 2)
            .height(this.dotSize())
            .backgroundColor(this.theme().primary)
        }
        .width(this.dotSize())
        .height(this.dotSize())
        .borderRadius(this.dotSize() / 2)
        .clip(true)
        .border({ width: s.devId === this.selSeatId ? 1.6 : 0.8, color: '#FFFFFF' })
      } else {
        Column()
          .width(this.dotSize())
          .height(this.dotSize())
          .borderRadius(this.dotSize() / 2)
          .backgroundColor(this.seatColor(s))
          .border({ width: s.devId === this.selSeatId ? 1.6 : 0.8, color: '#FFFFFF' })
      }
    }
    .width(this.tapBox())
    .height(this.tapBox())
    .justifyContent(FlexAlign.Center)
    .position({ x: this.seatX(s), y: this.seatY(s) })
    .onClick((): void => { this.askSeat(s); })
  }

  // 最近邻间距换算成画布像素（随 zoom 缩放）
  private gapPx(): number {
    const g: number = this.seatGap * this.zoom;
    return g > 0 ? g : 28 * this.zoom;
  }

  private dotSize(): number {
    let d: number = this.gapPx() * 0.78;
    const maxD: number = 15 * this.zoom;
    if (d > maxD) {
      d = maxD;
    }
    if (d < 4) {
      d = 4;
    }
    return d;
  }

  // 点击区 = 圆点的两倍，但不超过间距，避免抢到隔壁座位的点击
  private tapBox(): number {
    const g: number = this.gapPx();
    const want: number = this.dotSize() * 2;
    return want < g ? want : g;
  }

  private seatX(s: LibicSeat): number {
    return this.mapW * this.zoom * s.x / 100 - this.tapBox() / 2;
  }

  private seatY(s: LibicSeat): number {
    return this.mapH * this.zoom * s.y / 100 - this.tapBox() / 2;
  }

  // 量一下相邻座位最近的距离，作为圆点/点击区的上限——位置不动，只调大小
  private measureSeats(): void {
    this.seatGap = 0;
    if (this.seats.length < 2 || this.mapW <= 0 || this.mapH <= 0) {
      return;
    }
    let best: number = 1e9;
    let sx: number = 0;
    let sy: number = 0;
    for (let i: number = 0; i < this.seats.length; i++) {
      const a: LibicSeat = this.seats[i];
      sx += a.x;
      sy += a.y;
      for (let j: number = i + 1; j < this.seats.length; j++) {
        const b: LibicSeat = this.seats[j];
        const dx: number = (a.x - b.x) * this.mapW / 100;
        const dy: number = (a.y - b.y) * this.mapH / 100;
        const d: number = Math.sqrt(dx * dx + dy * dy);
        if (d < best) {
          best = d;
        }
      }
    }
    this.seatGap = best;
    // 座位重心（画布坐标），放大时用作锚点
    this.seatCX = this.mapW * sx / this.seats.length / 100;
    this.seatCY = this.mapH * sy / this.seats.length / 100;
    DiagLog.add('图书馆', '座位最近间距 ' + best.toFixed(1) + 'vp（' + this.seats.length + ' 座）');
  }

  // 缩放范围 1–4 倍；放大后把拖动位置夹回边界，避免拖出空白
  private applyZoom(z: number): void {
    let nz: number = z;
    if (nz < 1) {
      nz = 1;
    }
    if (nz > 4) {
      nz = 4;
    }
    // 若中心附近根本没有座位（房间布局偏一侧），就锚到座位的重心，免得放大后看到一片空白。
    const oldZ: number = this.zoom > 0 ? this.zoom : 1;
    let cx: number = (this.mapW / 2 - this.panX) / oldZ;
    let cy: number = (this.mapH / 2 - this.panY) / oldZ;
    if (!this.seatNear(cx, cy)) {
      cx = this.seatCX;
      cy = this.seatCY;
    }
    const cw: number = this.mapW * nz;
    const ch: number = this.mapH * nz;
    let px: number = this.mapW / 2 - cx * nz;
    let py: number = this.mapH / 2 - cy * nz;
    px = cw <= this.mapW ? 0 : Math.max(this.mapW - cw, Math.min(0, px));
    py = ch <= this.mapH ? 0 : Math.max(this.mapH - ch, Math.min(0, py));
    this.zoom = nz;
    this.panX = px;
    this.panY = py;
  }

  // 画布坐标（zoom=1 的内坐标）附近有没有座位
  private seatNear(px: number, py: number): boolean {
    if (this.seats.length === 0) {
      return true;
    }
    for (let i: number = 0; i < this.seats.length; i++) {
      const s: LibicSeat = this.seats[i];
      const sx: number = this.mapW * s.x / 100;
      const sy: number = this.mapH * s.y / 100;
      if (Math.abs(sx - px) < this.mapW * 0.15 && Math.abs(sy - py) < this.mapH * 0.15) {
        return true;
      }
    }
    return false;
  }

  private panTo(x: number, y: number): void {
    const cw: number = this.mapW * this.zoom;
    const ch: number = this.mapH * this.zoom;
    this.panX = cw <= this.mapW ? 0 : Math.max(this.mapW - cw, Math.min(0, x));
    this.panY = ch <= this.mapH ? 0 : Math.max(this.mapH - ch, Math.min(0, y));
  }

  @Builder
  legendDot(color: string, label: string) {
    Row({ space: 5 }) {
      Column().width(9).height(9).borderRadius(5).backgroundColor(color)
      Text(label)
        .fontSize(11)
        .fontColor(this.theme().textSecondary)
    }
  }

  // 半空闲图例：左黄右绿半个，跟座位图上的半格点一致
  @Builder
  legendHalf() {
    Row({ space: 5 }) {
      Row() {
        Column().width(5).height(9).backgroundColor('#F7C955')
        Column().width(5).height(9).backgroundColor(this.theme().primary)
      }
      .width(10)
      .height(9)
      .borderRadius(5)
      .clip(true)
      Text('半空闲')
        .fontSize(11)
        .fontColor(this.theme().textSecondary)
    }
  }

  @Builder
  dayChip(i: number) {
    Text(this.dayLabel(i))
      .fontSize(12)
      .fontColor(this.seatDay === i ? '#FFFFFF' : this.theme().textPrimary)
      .backgroundColor(this.seatDay === i ? this.theme().primary : this.theme().surface)
      .borderRadius(10)
      .padding({ left: 16, right: 16, top: 6, bottom: 6 })
      .onClick((): void => { this.pickSeatDay(i); })
  }

  @Builder
  seatsBody() {
    Scroll() {
      Column({ space: 10 }) {
        Row().width('100%').height(Math.max(0, this.glassBarSpace - 10))
        Row({ space: 8 }) {
          Text('‹ 换个房间')
            .fontSize(12)
            .fontColor(this.theme().primary)
            .onClick((): void => { this.view = 'rooms'; this.tip = ''; })
          Blank()
          Text(this.curCampus.name + ' · ' + this.curRoom.name)
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
            .maxLines(1)
        }
        .width('100%')

        Row({ space: 8 }) {
          this.dayChip(0)
          this.dayChip(1)
          Blank()
          Text(this.seatLoading ? '读取中…' :
            ('共 ' + this.seats.length + ' 个 · 空闲 ' + this.seatFree))
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
        }
        .width('100%')

        if (this.openText.length > 0) {
          Row({ space: 6 }) {
            Text('开放时间 ' + this.openText)
              .fontSize(11)
              .fontColor(this.theme().textSecondary)
            Blank()
            // 缩放控件放在图外，避免遮住座位点
            Text('−')
              .fontSize(15)
              .fontColor(this.theme().textPrimary)
              .width(30)
              .height(26)
              .textAlign(TextAlign.Center)
              .backgroundColor(this.theme().surface)
              .borderRadius(13)
              .onClick((): void => { this.applyZoom(this.zoom - 0.5); })
            Text(this.zoom.toFixed(1) + '×')
              .fontSize(10)
              .fontColor(this.theme().textSecondary)
              .width(34)
              .textAlign(TextAlign.Center)
            Text('+')
              .fontSize(15)
              .fontColor(this.theme().textPrimary)
              .width(30)
              .height(26)
              .textAlign(TextAlign.Center)
              .backgroundColor(this.theme().surface)
              .borderRadius(13)
              .onClick((): void => { this.applyZoom(this.zoom + 0.5); })
          }
          .width('100%')
        } else {
          Row({ space: 6 }) {
            Blank()
            Text('−')
              .fontSize(15)
              .fontColor(this.theme().textPrimary)
              .width(30)
              .height(26)
              .textAlign(TextAlign.Center)
              .backgroundColor(this.theme().surface)
              .borderRadius(13)
              .onClick((): void => { this.applyZoom(this.zoom - 0.5); })
            Text(this.zoom.toFixed(1) + '×')
              .fontSize(10)
              .fontColor(this.theme().textSecondary)
              .width(34)
              .textAlign(TextAlign.Center)
            Text('+')
              .fontSize(15)
              .fontColor(this.theme().textPrimary)
              .width(30)
              .height(26)
              .textAlign(TextAlign.Center)
              .backgroundColor(this.theme().surface)
              .borderRadius(13)
              .onClick((): void => { this.applyZoom(this.zoom + 0.5); })
          }
          .width('100%')
        }

        if (this.tip.length > 0) {
          NoticeBar({ text: this.tip })
        }
        if (this.seatErr.length > 0) {
          NoticeBar({ text: this.seatErr })
        }

        // 座位图本体：按坐标落位的点阵，可双指缩放、单指拖动，右侧按钮兜底
        Column() {
          Stack() {
            // 可视窗口：裁掉放大后超出部分
            Stack() {
              // 画布：尺寸 = 容器 × 缩放倍率，座位按缩放后的实际像素定位
              Stack() {
                Column()
                  .width('100%')
                  .height('100%')
                  .backgroundColor(this.theme().surfaceAlt)
                  .borderRadius(12)
                if (this.seats.length > 0) {
                  ForEach(this.seats, (s: LibicSeat): void => {
                    this.seatDot(s)
                  }, (s: LibicSeat): string => 'seat' + s.devId.toString())
                } else {
                  Text(this.seatLoading ? '正在读取座位，请稍候。' : '这一天没有可显示的座位')
                    .fontSize(12)
                    .fontColor(this.theme().textSecondary)
                }
              }
              .width(this.mapW * this.zoom)
              .height(this.mapH * this.zoom)
              .position({ x: this.panX, y: this.panY })
            }
            .width('100%')
            .height('100%')
            .clip(true)
          }
          .width('100%')
          .height(440)
          .borderRadius(12)
          .clip(true)
          .margin({ top: 8 })
          .onAreaChange((oldV: Area, newV: Area): void => {
            // 座位坐标是百分比，先拿到可视区真实宽高才能换算成像素定位
            this.mapW = newV.width as number;
            this.mapH = newV.height as number;
            this.applyZoom(this.zoom);
            // 有了真实宽高才能把百分比间距换算成像素，圆点大小按它算
            this.measureSeats();
          })
          .gesture(
            GestureGroup(GestureMode.Parallel,
              PinchGesture({ fingers: 2 })
                .onActionStart((): void => {
                  this.zoomStart = this.zoom;
                })
                .onActionUpdate((e: GestureEvent): void => {
                  this.applyZoom(this.zoomStart * e.scale);
                }),
              PanGesture({ fingers: 1 })
                .onActionStart((): void => {
                  this.panStartX = this.panX;
                  this.panStartY = this.panY;
                })
                .onActionUpdate((e: GestureEvent): void => {
                  this.panTo(this.panStartX + e.offsetX, this.panStartY + e.offsetY);
                })
            )
          )
        }
        .width('100%')
        .padding(10)
        .backgroundColor(this.theme().surface)
        .borderRadius(16)

        Text('双指可缩放、单指拖动查看；点一下座位即选中。')
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .width('100%')

        Row({ space: 14 }) {
          this.legendDot(this.theme().primary, '空闲')
          this.legendHalf()
          this.legendDot('#F7C955', '使用中')
          this.legendDot('#B3B3B3', '不开放')
        }
        .width('100%')
        .justifyContent(FlexAlign.Center)

        if (this.selSeatName.length > 0) {
          Text('已选座位：' + this.selSeatName)
            .fontSize(12)
            .fontColor(this.theme().primary)
            .width('100%')
        }

        Text('座位按图书馆给的真实坐标摆放（与官网一致）；密集房间的点较小，双指放大后再点更准。点一下座位即可预约，当天预约需到馆签到后才能取消。')
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .width('100%')
      }
      .width('100%')
      .justifyContent(FlexAlign.Start)
      .padding({left: 16, right: 16, bottom: 24})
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
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  @Builder
  confirmPanel() {
    Column({ space: 12 }) {
      Text('确认预约')
        .fontSize(16)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme().textPrimary)
      Text('座位 ' + this.selSeatName)
        .fontSize(14)
        .fontColor(this.theme().textPrimary)
      Text(this.dayLabel(this.seatDay) + '（' + this.ymdOf(this.seatDay) + '）' +
        this.selSeatBegin + '–' + this.selSeatEnd + ' · ' + this.curRoom.name)
        .fontSize(12)
        .fontColor(this.theme().textSecondary)
      Text('确认后生成预约；当天预约需到馆签到后才能取消。')
        .fontSize(11)
        .fontColor(this.theme().textSecondary)
      Row({ space: 12 }) {
        Button('取消', { type: ButtonType.Capsule })
          .layoutWeight(1)
          .height(42)
          .backgroundColor(this.theme().surfaceAlt)
          .fontColor(this.theme().textPrimary)
          .onClick((): void => { this.confirmOpen = false; })
        Button(this.busy ? '提交中…' : '确认提交', { type: ButtonType.Capsule })
          .layoutWeight(1)
          .height(42)
          .enabled(!this.busy)
          .backgroundColor(this.theme().primary)
          .fontColor('#FFFFFF')
          .onClick((): void => { this.submitSelSeat(); })
      }
      .width('100%')
    }
    .width('86%')
    .padding(18)
    .backgroundColor(this.theme().surface)
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  // 选时段：日期 7 天 + 起止整点（08–22），提交前本地校验先后
  @Builder
  bookBody() {
    Scroll() {
      Column({ space: 14 }) {
        Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
        Row({ space: 8 }) {
          Text('‹ 换个座位')
            .fontSize(12)
            .fontColor(this.theme().primary)
            .onClick((): void => { this.view = 'seats'; this.tip = ''; })
          Blank()
          Text(this.openText.length > 0 ? ('开放 ' + this.openText) : '')
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
        }
        .width('100%')

        Text(this.curDev.devName)
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
          .width('100%')
        Text(this.curCampus.name + ' · ' + this.curRoom.name +
          (this.curDev.kindName.length > 0 ? (' · ' + this.curDev.kindName) : ''))
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .width('100%')

        Text('日期')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textSecondary)
          .width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach(this.days, (d: string, i: number): void => {
            Column({ space: 2 }) {
              Text(this.dayLabel(i))
                .fontSize(13)
                .fontColor(this.dayIndex === i ? '#FFFFFF' : this.theme().textPrimary)
              Text(this.daySub(i))
                .fontSize(10)
                .fontColor(this.dayIndex === i ? '#FFFFFF' : this.theme().textSecondary)
            }
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .margin({ right: 8, bottom: 8 })
            .backgroundColor(this.dayIndex === i ? this.theme().primary : this.theme().surface)
            .borderRadius(10)
            .onClick((): void => { this.dayIndex = i; })
          }, (d: string, i: number): string => 'day' + i.toString() + d)
        }
        .width('100%')

        Text('开始时间')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textSecondary)
          .width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach([8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21], (h: number): void => {
            Text(this.pad2(h) + ':00')
              .fontSize(12)
              .fontColor(this.beginH === h ? '#FFFFFF' : this.theme().textPrimary)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .margin({ right: 6, bottom: 6 })
              .backgroundColor(this.beginH === h ? this.theme().primary : this.theme().surface)
              .borderRadius(8)
              .onClick((): void => { this.beginH = h; })
          }, (h: number): string => 'bh' + h.toString())
        }
        .width('100%')

        Text('结束时间')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textSecondary)
          .width('100%')
        Flex({ wrap: FlexWrap.Wrap }) {
          ForEach([9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22], (h: number): void => {
            Text(this.pad2(h) + ':00')
              .fontSize(12)
              .fontColor(this.endH === h ? '#FFFFFF' : this.theme().textPrimary)
              .padding({ left: 10, right: 10, top: 6, bottom: 6 })
              .margin({ right: 6, bottom: 6 })
              .backgroundColor(this.endH === h ? this.theme().primary : this.theme().surface)
              .borderRadius(8)
              .onClick((): void => { this.endH = h; })
          }, (h: number): string => 'eh' + h.toString())
        }
        .width('100%')

        if (this.tip.length > 0) {
          NoticeBar({ text: this.tip })
        }

        Text(this.dayLabel(this.dayIndex) + ' ' + this.pad2(this.beginH) + ':00–' +
          this.pad2(this.endH) + ':00 · ' + this.curRoom.name + ' ' + this.seatLabel(this.curDev))
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
          .width('100%')

        Button(this.busy ? '提交中…' : '确认预约', { type: ButtonType.Capsule })
          .width('100%')
          .height(46)
          .enabled(!this.busy)
          .backgroundColor(this.theme().primary)
          .fontColor('#FFFFFF')
          .onClick((): void => { this.submit(); })
      }
      .width('100%')
      .justifyContent(FlexAlign.Start)
      .padding({left: 16, right: 16, bottom: 24})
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
    .layoutWeight(1)
    .scrollBar(BarState.Off)
  }

  private headerTitle(): string {
    if (this.view === 'seats') {
      return this.curRoom.name;
    }
    if (this.view === 'book') {
      return '选时段';
    }
    if (this.view === 'rooms') {
      return this.curCampus.name;
    }
    return '图书馆预约';
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
        title: this.headerTitle(),
        subtitle: this.view === 'campus' ? '' : this.curCampus.name,
        // 下拉刷新：系统 Refresh 自带的转圈动画，页头不再放刷新按钮
        pullEnabled: true,
        pull: (done: () => void): void => {
          if (this.view === 'campus') {
            this.load();
          } else if (this.view === 'seats') {
            this.loadSeats();
          } else if (this.view === 'rooms') {
            this.view = 'campus';
          }
          setTimeout((): void => { done(); }, 1000);
        },
        actionEnabled: !this.loading && !this.busy,
        secondLabel: '',
        onBack: (): void => {
          if (this.view === 'book') {
            this.view = 'seats';
          } else if (this.view === 'seats') {
            this.view = 'rooms';
            this.tip = '';
          } else if (this.view === 'rooms') {
            this.view = 'campus';
            this.tip = '';
          } else {
            Router.back();
          }
        },
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Stack() {
      Column() {
        if (this.view === 'rooms') {
          this.roomsBody()
        } else if (this.view === 'seats') {
          this.seatsBody()
        } else if (this.view === 'book') {
          this.bookBody()
        } else {
          this.campusBody()
        }
      }
      .width('100%')
      .height('100%')
      .backgroundColor(this.theme().bg)

      if (this.confirmOpen) {
        Column() {
          this.confirmPanel()
        }
        .width('100%')
        .height('100%')
        .backgroundColor('#66000000')
        .justifyContent(FlexAlign.Center)
        .alignItems(HorizontalAlign.Center)
        .onClick((): void => {
          // 点遮罩不关闭，避免误触；关闭走「取消」按钮
        })
      }
    }
    .width('100%')
    .height('100%')
  }
}
