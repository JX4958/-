import { Theme } from '../common/ThemeModel';
import { LengthMetrics, promptAction } from '@kit.ArkUI';
import { Router } from '../common/Router';
import { GlassPage } from '../common/GlassPage';
import { WslApi } from '../core/wsl/WslApi';
import { SeatApi, SeatNode, SeatRoom, SeatRow, SeatCell, SeatSlots, SeatOrder } from '../core/wsl/SeatApi';

// 座位预约（图书馆自习室）：自习室列表 / 选座 / 我的预约，三页原生。
// 不再跳 library-reservation 的 H5，接口见 SeatApi。

export class SeatTarget {
  static roomId: number = 0;
  static roomName: string = '';
  static date: string = '';
}

export class SeatDates {
  static list(): string[] {
    const out: string[] = [];
    const now: Date = new Date();
    for (let i: number = 0; i < 4; i++) {
      const d: Date = new Date(now.getTime() + i * 86400000);
      const y: string = d.getFullYear().toString();
      const m: string = (d.getMonth() + 1) < 10 ? '0' + (d.getMonth() + 1).toString() : (d.getMonth() + 1).toString();
      const day: string = d.getDate() < 10 ? '0' + d.getDate().toString() : d.getDate().toString();
      out.push(y + '-' + m + '-' + day);
    }
    return out;
  }

  static label(date: string): string {
    const days: string[] = ['周日', '周一', '周二', '周三', '周四', '周五', '周六'];
    const d: Date = new Date(date);
    if (isNaN(d.getTime())) {
      return date;
    }
    return (d.getMonth() + 1).toString() + '/' + d.getDate().toString() + ' ' + days[d.getDay()];
  }
}

@Component
export struct SeatHomePage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State bound: boolean = false;
  @State err: string = '';
  @State date: string = SeatDates.list()[0];
  @State buildings: SeatNode[] = [];
  @State path: SeatNode[] = [];
  @State rooms: SeatRoom[] = [];
  @State roomsLoading: boolean = false;
  @State showRemark: boolean = false;
  private done: (() => void) | null = null;

  aboutToAppear(): void {
    this.bound = WslApi.isBound();
    if (this.bound) {
      this.loadBuildings();
    }
  }

  // 楼栋树：校区 → 苑 → 楼栋，第一层拉一次就缓存进 path 的前两级
  private async loadBuildings(): Promise<void> {
    try {
      if (this.buildings.length === 0) {
        this.buildings = await SeatApi.buildings();
      }
      if (this.path.length === 0 && this.buildings.length > 0) {
        const p: SeatNode[] = [this.buildings[0]];
        if (this.buildings[0].children.length > 0) {
          p.push(this.buildings[0].children[0]);
        }
        this.path = p;
        this.loadRooms();
      }
    } catch (e) {
      this.err = WslApi.errText(e);
    }
    if (this.done !== null) {
      this.done();
      this.done = null;
    }
  }

  private leafLevel(): string {
    if (this.path.length === 0) {
      return '';
    }
    return this.path[this.path.length - 1].level;
  }

  private async loadRooms(): Promise<void> {
    const lv: string = this.leafLevel();
    if (lv.length === 0) {
      return;
    }
    this.roomsLoading = true;
    this.err = '';
    try {
      this.rooms = await SeatApi.rooms(lv, this.date);
    } catch (e) {
      this.err = WslApi.errText(e);
    }
    this.roomsLoading = false;
  }

  private kids(): SeatNode[] {
    if (this.path.length === 0) {
      return this.buildings;
    }
    return this.path[this.path.length - 1].children;
  }

  build() {
    GlassPage({
      underBar: false,
      title: '座位预约',
      subtitle: '图书馆自习室',
      actionLabel: this.bound ? '我的预约' : '',
      actionEnabled: this.bound,
      onAction: (): void => { Router.push('seat_mine'); },
      pullEnabled: true,
      pull: (done: () => void): void => {
        this.done = done;
        this.rooms = [];
        this.loadBuildings();
      }
    }) {
      Column() {
        if (!this.bound) {
          Text('还没有绑定微生活身份').fontSize(14)
            .fontColor(Theme.of(this.isDark).textPrimary).padding({ left: 20, top: this.glassBarSpace + 12 })
        } else {
          Scroll() {
            Column({ space: 12 }) {
              Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
              this.dateRow()
              if (this.err.length > 0) {
                Text(this.err).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              }
              // 校区
              if (this.buildings.length > 0) {
                Column({ space: 0 }) {
                  ForEach(this.buildings, (n: SeatNode): void => {
                    this.nodeRow(n, 0)
                  })
                }
                .width('100%').backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
                if (this.path.length > 0 && this.path[0].children.length > 0) {
                  this.chipGroup(0)
                }
                if (this.path.length > 1 && this.path[1].children.length > 0) {
                  this.chipGroup(1)
                }
              }
              // 自习室
              if (this.roomsLoading) {
                Text('正在读取自习室…').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                  .width('100%').padding({ top: 4 })
              }
              if (!this.roomsLoading && this.rooms.length === 0 && this.err.length === 0) {
                Text('这个楼栋暂时没有开放的自习室')
                  .fontSize(12).fontColor(Theme.of(this.isDark).tabInactive)
                  .width('100%').padding({ top: 12 })
              }
              ForEach(this.rooms, (r: SeatRoom): void => {
                this.roomCard(r)
              })
              Blank().height(72)
            }
            .padding({left: 16, right: 16})
            .width('100%')
          }
          .width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
        }
      }
      .width('100%').height('100%')
    }
  }

  @Builder
  dateRow() {
    Row({ space: 8 }) {
      ForEach(SeatDates.list(), (d: string): void => {
        Text(SeatDates.label(d))
          .fontSize(12)
          .fontColor(this.date === d ? '#FFFFFF' : Theme.of(this.isDark).textPrimary)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .backgroundColor(this.date === d ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surface)
          .borderRadius(15)
          .onClick((): void => {
            this.date = d;
            this.loadRooms();
          })
      })
    }
    .width('100%')
  }

  // 苑 / 楼栋用胶囊排开，层级越多越省地方
  @Builder
  chipGroup(depth: number) {
    Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
      ForEach((depth === 0 ? this.path[0].children : this.path[1].children), (n: SeatNode): void => {
        Text(n.name)
          .fontSize(12.5)
          .padding({ left: 12, right: 12, top: 7, bottom: 7 })
          .borderRadius(15)
          .fontColor(this.path.length > depth + 1 && this.path[depth + 1].id === n.id
            ? '#FFFFFF' : Theme.of(this.isDark).textPrimary)
          .backgroundColor(this.path.length > depth + 1 && this.path[depth + 1].id === n.id
            ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surface)
          .onClick((): void => {
            const p: SeatNode[] = this.path.slice(0, depth + 1);
            p.push(n);
            this.path = p;
            if (n.children.length === 0) {
              this.loadRooms();
            } else {
              this.rooms = [];
            }
          })
      })
    }
    .width('100%')
  }

  @Builder
  nodeRow(n: SeatNode, depth: number) {
    Row({ space: 8 }) {
      Text(n.name)
        .fontSize(13.5)
        .fontColor(this.path.length > depth && this.path[depth].id === n.id
          ? Theme.of(this.isDark).primary : Theme.of(this.isDark).textPrimary)
        .layoutWeight(1)
        .padding({ left: 14, right: 8, top: 12, bottom: 12 })
      if (this.path.length > depth && this.path[depth].id === n.id) {
        Text('✓').fontSize(14).fontColor(Theme.of(this.isDark).primary).padding({ right: 14 })
      } else if (n.children.length > 0) {
        Text('›').fontSize(15).fontColor(Theme.of(this.isDark).tabInactive).padding({ right: 14 })
      }
    }
    .width('100%')
    .backgroundColor(this.path.length > depth && this.path[depth].id === n.id
      ? Theme.of(this.isDark).primarySoft : Color.Transparent)
    .onClick((): void => {
      const p: SeatNode[] = this.path.slice(0, depth);
      p.push(n);
      this.path = p;
      if (n.children.length === 0) {
        this.loadRooms();
      } else {
        this.rooms = [];
      }
    })
  }

  @Builder
  roomCard(r: SeatRoom) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(r.name).fontSize(15).fontColor(Theme.of(this.isDark).textPrimary).layoutWeight(1)
        Text(r.seatNum.toString() + ' 座')
          .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
      }
      .width('100%')
      Text(r.buildingName + ' · ' + r.openTime + '–' + r.closeTime)
        .fontSize(11).fontColor(Theme.of(this.isDark).tabInactive).width('100%')
      Row({ space: 10 }) {
        Text('选座预约')
          .fontSize(12).fontColor(Theme.of(this.isDark).primary)
          .padding({ left: 12, right: 12, top: 6, bottom: 6 })
          .backgroundColor(Theme.of(this.isDark).primarySoft).borderRadius(14)
          .onClick((): void => {
            SeatTarget.roomId = r.id;
            SeatTarget.roomName = r.name;
            SeatTarget.date = this.date;
            Router.push('seat_room');
          })
        if (r.remark.length > 0) {
          Text('预约须知').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .onClick((): void => {
              this.getUIContext().getPromptAction().showDialog({
                title: '预约须知',
                message: r.remark,
                buttons: [{ text: '知道了', color: '#1B7A4B' }]
              });
            })
        }
      }
      .width('100%')
    }
    .width('100%').padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
  }
}

@Component
export struct SeatRoomPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State rows: SeatRow[] = [];
  @State loading: boolean = true;
  @State err: string = '';
  @State seatId: string = '';
  @State seatNo: string = '';
  @State slots: SeatSlots | null = null;
  @State slotsLoading: boolean = false;
  @State start: string = '';
  @State end: string = '';
  @State sending: boolean = false;

  aboutToAppear(): void {
    this.loadSeats();
  }

  private async loadSeats(): Promise<void> {
    this.loading = true;
    this.err = '';
    try {
      this.rows = await SeatApi.seats(SeatTarget.roomId, SeatTarget.date);
    } catch (e) {
      this.err = WslApi.errText(e);
    }
    this.loading = false;
  }

  private async pick(seat: SeatCell): Promise<void> {
    if (seat.busy) {
      return;
    }
    this.seatId = seat.id;
    this.seatNo = seat.no;
    this.start = '';
    this.end = '';
    this.slots = null;
    this.slotsLoading = true;
    try {
      this.slots = await SeatApi.slots(SeatTarget.roomId, seat.id, SeatTarget.date);
    } catch (e) {
      this.err = WslApi.errText(e);
    }
    this.slotsLoading = false;
  }

  private ends(): string[] {
    if (this.slots === null || this.start.length === 0) {
      return [];
    }
    const e: string[] | undefined = this.slots.endsByStart.get(this.start);
    return e === undefined ? [] : e;
  }

  private confirm(): void {
    if (this.sending) {
      return;
    }
    if (this.seatId.length === 0) {
      this.toast('先选一个座位');
      return;
    }
    if (this.start.length === 0 || this.end.length === 0) {
      this.toast('选个时间段');
      return;
    }
    this.getUIContext().getPromptAction().showDialog({
      title: '确认预约',
      message: SeatTarget.roomName + ' · ' + this.seatNo + ' 号座\n' +
        SeatTarget.date + '  ' + this.start + '–' + this.end,
      buttons: [
        { text: '取消', color: '#8A938C' },
        { text: '确认预约', color: '#1B7A4B' }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.submit();
      }
    });
  }

  private async submit(): Promise<void> {
    this.sending = true;
    try {
      await SeatApi.reserve(this.seatId, SeatTarget.date, this.start, this.end);
      this.toast('预约成功');
      Router.push('seat_mine');
    } catch (e) {
      this.toast(WslApi.errText(e));
    }
    this.sending = false;
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1800 });
  }

  build() {
    GlassPage({ underBar: false, title: SeatTarget.roomName, subtitle: SeatTarget.date }) {
      Column() {
        Scroll() {
          Column({ space: 12 }) {
            Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
            if (this.loading) {
              Text('正在读取座位…').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                .padding({ top: 16 })
            }
            if (this.err.length > 0) {
              Text(this.err).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
            }
            if (!this.loading) {
              Column({ space: 10 }) {
                ForEach(this.rows, (row: SeatRow): void => {
                  Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                    ForEach(row.seats, (s: SeatCell): void => {
                      Text(s.no)
                        .fontSize(12)
                        .width(40).height(36)
                        .textAlign(TextAlign.Center)
                        .borderRadius(8)
                        .fontColor(this.seatId === s.id ? '#FFFFFF'
                          : (s.busy ? Theme.of(this.isDark).tabInactive : Theme.of(this.isDark).textPrimary))
                        .backgroundColor(this.seatId === s.id ? Theme.of(this.isDark).primary
                          : (s.busy ? Theme.of(this.isDark).surfaceAlt : Theme.of(this.isDark).surface))
                        .onClick((): void => { this.pick(s); })
                    })
                  }
                  .width('100%')
                })
              }
              .width('100%').padding(12)
              .backgroundColor(Theme.of(this.isDark).bg).borderRadius(12)
            }

            if (this.seatId.length > 0) {
              Column({ space: 10 }) {
                Text('已选 ' + this.seatNo + ' 号座').fontSize(13)
                  .fontColor(Theme.of(this.isDark).textPrimary).width('100%')
                if (this.slotsLoading) {
                  Text('正在读取可约时间…').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                    .width('100%')
                }
                if (this.slots !== null && this.slots.starts.length === 0 && !this.slotsLoading) {
                  Text('这个座位今天没有可约时段').fontSize(12)
                    .fontColor(Theme.of(this.isDark).tabInactive).width('100%')
                }
                if (this.slots !== null && this.slots.starts.length > 0) {
                  Text('开始时间').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
                  Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                    ForEach(this.slots.starts, (t: string): void => {
                      Text(t).fontSize(12)
                        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                        .borderRadius(12)
                        .fontColor(this.start === t ? '#FFFFFF' : Theme.of(this.isDark).textPrimary)
                        .backgroundColor(this.start === t ? Theme.of(this.isDark).primary
                          : Theme.of(this.isDark).surfaceAlt)
                        .onClick((): void => {
                          this.start = t;
                          this.end = '';
                        })
                    })
                  }
                  .width('100%')
                }
                if (this.ends().length > 0) {
                  Text('结束时间').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
                  Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(8), cross: LengthMetrics.vp(8) } }) {
                    ForEach(this.ends(), (t: string): void => {
                      Text(t).fontSize(12)
                        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
                        .borderRadius(12)
                        .fontColor(this.end === t ? '#FFFFFF' : Theme.of(this.isDark).textPrimary)
                        .backgroundColor(this.end === t ? Theme.of(this.isDark).primary
                          : Theme.of(this.isDark).surfaceAlt)
                        .onClick((): void => { this.end = t; })
                    })
                  }
                  .width('100%')
                }
                if (this.slots !== null && this.slots.blacklist.length > 0) {
                  Text('黑名单日期：' + this.slots.blacklist).fontSize(11)
                    .fontColor(Theme.of(this.isDark).tabInactive).width('100%')
                }
                if (this.slots !== null && this.slots.notice.length > 0) {
                  Text(this.slots.notice).fontSize(11)
                    .fontColor(Theme.of(this.isDark).textSecondary).width('100%')
                }
              }
              .width('100%').padding(14).alignItems(HorizontalAlign.Start)
              .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
            }
            Blank().height(60)
          }
          .padding({left: 16, right: 16})
          .width('100%')
        }
        .width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)

        Row() {
          Button(this.sending ? '提交中' : '确认预约', { type: ButtonType.Capsule })
            .width('100%').height(46)
            .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
            .enabled(!this.sending)
            .onClick((): void => { this.confirm(); })
        }
        .padding({ left: 16, right: 16, bottom: 18 })
      }
      .width('100%').height('100%')
    }
  }
}

@Component
export struct SeatMinePage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State loading: boolean = true;
  @State err: string = '';
  @State orders: SeatOrder[] = [];
  private done: (() => void) | null = null;

  aboutToAppear(): void {
    this.load();
  }

  private dateStr(offset: number): string {
    const d: Date = new Date(Date.now() + offset * 86400000);
    const m: string = (d.getMonth() + 1) < 10 ? '0' + (d.getMonth() + 1).toString() : (d.getMonth() + 1).toString();
    const day: string = d.getDate() < 10 ? '0' + d.getDate().toString() : d.getDate().toString();
    return d.getFullYear().toString() + '-' + m + '-' + day;
  }

  private async load(): Promise<void> {
    this.loading = true;
    this.err = '';
    try {
      this.orders = await SeatApi.myOrders(this.dateStr(-7), this.dateStr(7));
    } catch (e) {
      this.err = WslApi.errText(e);
    }
    this.loading = false;
    if (this.done !== null) {
      this.done();
      this.done = null;
    }
  }

  private cancel(o: SeatOrder): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '取消预约',
      message: o.room + ' · ' + o.seatNo + ' 号座  ' + o.start + '–' + o.end,
      buttons: [
        { text: '再想想', color: '#8A938C' },
        { text: '取消预约', color: '#B4453F' }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse) => {
      if (res.index === 1) {
        this.doCancel(o.id);
      }
    });
  }

  private async doCancel(id: string): Promise<void> {
    try {
      await SeatApi.cancel(id);
      this.toast('已取消');
      this.load();
    } catch (e) {
      this.toast(WslApi.errText(e));
    }
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
  }

  build() {
    GlassPage({
      underBar: false,
      title: '我的预约',
      subtitle: '座位预约',
      pullEnabled: true,
      pull: (done: () => void): void => {
        this.done = done;
        this.load();
      }
    }) {
      Column() {
        Scroll() {
          Column({ space: 12 }) {
            Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
            if (this.err.length > 0) {
              Text(this.err).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
            }
            if (!this.loading && this.orders.length === 0 && this.err.length === 0) {
              Text('还没有预约记录').fontSize(13).fontColor(Theme.of(this.isDark).tabInactive)
                .width('100%').padding({ top: 40 }).textAlign(TextAlign.Center)
            }
            ForEach(this.orders, (o: SeatOrder): void => {
              Column({ space: 8 }) {
                Row({ space: 8 }) {
                  Text(o.building + ' · ' + o.room)
                    .fontSize(14).fontColor(Theme.of(this.isDark).textPrimary).layoutWeight(1)
                    .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(o.status)
                    .fontSize(10).fontColor(Theme.of(this.isDark).primary)
                    .padding({ left: 6, right: 6, top: 2, bottom: 2 })
                    .backgroundColor(Theme.of(this.isDark).primarySoft).borderRadius(4)
                }
                .width('100%')
                Text(o.seatNo + ' 号座 · ' + o.start + '–' + o.end)
                  .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              }
              .width('100%').padding(14).alignItems(HorizontalAlign.Start)
              .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
              .onClick((): void => { this.cancel(o); })
            })
            Blank().height(60)
          }
          .padding({left: 16, right: 16})
          .width('100%')
        }
        .width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
      }
      .width('100%').height('100%')
    }
  }
}
