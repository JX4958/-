import { image } from '@kit.ImageKit';
import { Theme, ThemeColors } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { GlassPage } from '../common/GlassPage';
import { WslApi } from '../core/wsl/WslApi';
import { VcardApi, VcardWallet, VcardEntry } from '../core/wsl/VcardApi';
import { QrCode } from '../core/wsl/QrCode';
import { DiagLog } from '../common/DiagLog';

// ───────────────────── 一卡通（微生活电子钱包，原生页） ─────────────────────
@Extend(Text)
function vcardTitleStyle() {
  .fontSize(16)
  .fontWeight(FontWeight.Bold)
}

@Component
export struct VcardPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State loading: boolean = false;
  @State err: string = '';
  @State balance: string = '';
  @State bound: boolean = false;
  @State loaded: boolean = false;
  @State dayOffset: number = 0;     // 0 = 今天
  @State entries: VcardEntry[] = [];
  @State recLoading: boolean = false;
  @State recErr: string = '';

  aboutToAppear(): void {
    if (!WslApi.isBound()) {
      return;
    }
    this.load();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private today(): string {
    const d: Date = new Date();
    const dt: Date = new Date(d.getTime() - this.dayOffset * 86400000);
    const mm: string = (dt.getMonth() + 1) < 10 ? '0' + (dt.getMonth() + 1).toString() :
      (dt.getMonth() + 1).toString();
    const dd: string = dt.getDate() < 10 ? '0' + dt.getDate().toString() : dt.getDate().toString();
    return dt.getFullYear().toString() + '-' + mm + '-' + dd;
  }

  private dayLabel(): string {
    if (this.dayOffset === 0) {
      return '今天';
    }
    const d: Date = new Date(new Date().getTime() - this.dayOffset * 86400000);
    const mm: string = (d.getMonth() + 1) < 10 ? '0' + (d.getMonth() + 1).toString() :
      (d.getMonth() + 1).toString();
    const dd: string = d.getDate() < 10 ? '0' + d.getDate().toString() : d.getDate().toString();
    return mm + '-' + dd;
  }

  private async load(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    try {
      const w: VcardWallet = await VcardApi.wallet();
      this.balance = w.balance.length > 0 ? w.balance : (w.totalBalance.length > 0 ? w.totalBalance : '0.00');
      this.bound = w.bound;
      this.loaded = true;
    } catch (e) {
      this.err = '余额读取失败';
      DiagLog.add('一卡通', '余额读取失败：' + WslApi.errText(e));
    }
    this.loading = false;
    await this.loadRecords();
  }

  private async loadRecords(): Promise<void> {
    if (this.recLoading) {
      return;
    }
    this.recLoading = true;
    this.recErr = '';
    try {
      this.entries = await VcardApi.records(this.today());
    } catch (e) {
      this.entries = [];
      this.recErr = '交易记录读取失败';
      DiagLog.add('一卡通', '流水读取失败：' + WslApi.errText(e));
    }
    this.recLoading = false;
  }

  private shiftDay(delta: number): void {
    // dayOffset 是「往前回看的天数」：左箭头 shiftDay(1) → 前一天，右箭头 shiftDay(-1) → 后一天
    const next: number = this.dayOffset + delta;
    // 最多回看 7 天，不能翻到未来
    if (next < 0 || next > 7) {
      return;
    }
    this.dayOffset = next;
    this.entries = [];
    this.loadRecords();
  }

  private money(t: string): string {
    if (t.length === 0) {
      return '0.00';
    }
    const n: number = Math.abs(parseFloat(t));
    if (isNaN(n)) {
      return t;
    }
    return n.toFixed(2);
  }

  // 时间串可能是 "2026-11-18 12:03:11" 或 ISO，只取时分
  private clock(t: string): string {
    if (t.indexOf(' ') >= 0) {
      const p: string = t.split(' ')[1];
      const c: string[] = p.split(':');
      return c.length >= 2 ? (c[0] + ':' + c[1]) : p;
    }
    if (t.indexOf('T') >= 0) {
      const p: string[] = t.split('T');
      if (p.length > 1) {
        const c: string[] = p[1].split(':');
        return c.length >= 2 ? (c[0] + ':' + c[1]) : p[1];
      }
    }
    return t;
  }

  build() {
    GlassPage({
      underBar: false,
      title: '一卡通',
      pullEnabled: true,
      pull: (done: () => void): void => {
        if (!WslApi.isBound()) {
          done();
          return;
        }
        this.load().then((): void => { done(); }).catch((): void => { done(); });
      }
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 14 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
          if (!WslApi.isBound()) {
            Column({ space: 10 }) {
              Text('未绑定微生活')
                .fontSize(15)
                .fontWeight(FontWeight.Medium)
                .fontColor(this.theme().textPrimary)
              Text('一卡通余额与交易流水用的是微生活里的身份，绑定后这里直接显示。')
                .fontSize(12)
                .fontColor(this.theme().textSecondary)
              Button('去绑定', { type: ButtonType.Capsule })
                .width('100%')
                .height(44)
                .backgroundColor(this.theme().primary)
                .fontColor('#FFFFFF')
                .onClick((): void => { Router.push('wsl'); })
            }
            .width('100%')
            .padding(18)
            .backgroundColor(this.theme().surface)
            .borderRadius(18)
            .alignItems(HorizontalAlign.Start)
          } else {
            Stack({ alignContent: Alignment.BottomEnd }) {
              Column({ space: 4 }) {
                Text('电子钱包')
                  .fontSize(12.5)
                  .fontColor('#D6EFE0')
                Row({ space: 2 }) {
                  Text('¥')
                    .fontSize(18)
                    .fontColor('#F3D08A')
                    .margin({ top: 8 })
                  Text(this.loaded ? this.money(this.balance) : '—')
                    .fontSize(38)
                    .fontWeight(FontWeight.Medium)
                    .fontColor('#F3D08A')
                }
                Text(this.err.length > 0 ? this.err : '一卡通电子账户余额')
                  .fontSize(11)
                  .fontColor(this.err.length > 0 ? '#FFD9D9' : '#BFE3CE')
              }
              .alignItems(HorizontalAlign.Start)
              .padding({ left: 20, top: 22, bottom: 22, right: 20 })
              .width('100%')

              Image($rawfile('icons/school_seal.png'))
                .width(120)
                .height(120)
                .objectFit(ImageFit.Contain)
                .opacity(this.isDark ? 0.24 : 0.16)
                .margin({ right: 10, bottom: 6 })
            }
            .width('100%')
            .borderRadius(20)
            .clip(true)
            .linearGradient({
              angle: 135,
              colors: this.isDark
                ? [['#123A26', 0.0], ['#0B2417', 1.0]]
                : [['#2C6A47', 0.0], ['#1B4C32', 1.0]]
            })

            Row({ space: 8 }) {
              Circle().width(5).height(5).fill(this.theme().textSecondary)
              Text(this.bound ? '已绑定一卡通实体卡' : '未绑定一卡通实体卡')
                .fontSize(12)
                .fontColor(this.theme().textSecondary)
            }
            .width('100%')
            .padding({ left: 18, right: 18, top: 12, bottom: 12 })
            .backgroundColor(this.theme().surfaceAlt)
            .borderRadius(14)

            // 消费流水
            Column() {
              Row() {
                Text('消费流水').vcardTitleStyle().fontColor(this.theme().textPrimary)
                Blank()
                Row({ space: 18 }) {
                  Text('‹')
                    .fontSize(19)
                    .fontColor(this.dayOffset < 7 ? this.theme().primary : this.theme().tabInactive)
                    .padding({ left: 8, right: 8 })
                    .onClick((): void => { this.shiftDay(1); })
                  Text(this.dayLabel())
                    .fontSize(13)
                    .fontColor(this.theme().textPrimary)
                    .width(60)
                    .textAlign(TextAlign.Center)
                  Text('›')
                    .fontSize(19)
                    .fontColor(this.dayOffset > 0 ? this.theme().primary : this.theme().tabInactive)
                    .padding({ left: 8, right: 8 })
                    .onClick((): void => { this.shiftDay(-1); })
                }
              }
              .width('100%')
              .padding({ bottom: 6 })

              Divider().color(this.theme().divider)

              if (this.entries.length === 0) {
                Column({ space: 10 }) {
                  Stack() {
                    Circle().width(44).height(44).fill(this.theme().primarySoft)
                    Text('i')
                      .fontSize(17)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(this.theme().primary)
                  }
                  Text(this.recLoading ? '正在读取交易记录' : (this.recErr.length > 0 ? this.recErr : '当日暂无记录'))
                    .fontSize(13.5)
                    .fontColor(this.theme().textSecondary)
                }
                .width('100%')
                .padding({ top: 34, bottom: 26 })
              } else {
                Column() {
                  ForEach(this.entries, (v: VcardEntry, i: number): void => {
                    Row({ space: 12 }) {
                      Column({ space: 3 }) {
                        Text(v.desc.length > 0 ? v.desc : '一卡通消费')
                          .fontSize(13.5)
                          .fontWeight(FontWeight.Medium)
                          .fontColor(this.theme().textPrimary)
                          .maxLines(1)
                          .textOverflow({ overflow: TextOverflow.Ellipsis })
                        Text(this.clock(v.time))
                          .fontSize(10.5)
                          .fontColor(this.theme().textSecondary)
                      }
                      .layoutWeight(1)
                      .alignItems(HorizontalAlign.Start)
                      Text((v.money.indexOf('-') >= 0 ? '-¥' : '¥') + this.money(v.money))
                        .fontSize(14.5)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(v.money.indexOf('-') >= 0 ? this.theme().textPrimary : this.theme().primary)
                    }
                    .width('100%')
                    .padding({ top: 13, bottom: 13 })
                    if (i < this.entries.length - 1) {
                      Divider().color(this.theme().divider)
                    }
                  }, (v: VcardEntry, i: number): string => 'v' + i + v.time + v.money)
                }
                .width('100%')
              }
            }
            .width('100%')
            .padding({ left: 16, right: 16, top: 14, bottom: 12 })
            .backgroundColor(this.theme().surface)
            .borderRadius(18)
            .alignItems(HorizontalAlign.Start)

            Button('付款码', { type: ButtonType.Capsule })
              .width('100%')
              .height(46)
              .backgroundColor(this.theme().primary)
              .fontColor('#FFFFFF')
              .fontSize(15)
              .onClick((): void => { Router.push('vcard_code'); })
          }
        }
        .width('100%')
        .padding({left: 16, right: 16, bottom: 24})
        .justifyContent(FlexAlign.Start)
      }
      .align(Alignment.Top)
      .edgeEffect(EdgeEffect.None)
      .onScrollEdge((side: Edge) => {
        if (side === Edge.End) {
          AppStorage.setOrCreate('edgeSquash', 0.962);
          animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
            AppStorage.setOrCreate('edgeSquash', 1);
          });
        }
      })
      .layoutWeight(1)
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Start)
    .backgroundColor(this.theme().bg)
  }
}

// ───────────────────── 付款码 ─────────────────────
@Component
export struct VcardCodePage {
  @StorageLink('isDark') isDark: boolean = false;
  @State code: string = '';
  @State balance: string = '';
  @State loading: boolean = false;
  @State err: string = '';
  @State qr: image.PixelMap | undefined = undefined;
  @State left: number = 10;
  private timer: number = -1;

  aboutToAppear(): void {
    this.load();
    this.timer = setInterval((): void => {
      if (this.left <= 1) {
        this.left = 10;
        this.load();
      } else {
        this.left = this.left - 1;
      }
    }, 1000);
  }

  aboutToDisappear(): void {
    if (this.timer >= 0) {
      clearInterval(this.timer);
      this.timer = -1;
    }
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private async load(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    try {
      if (this.balance.length === 0) {
        const w: VcardWallet = await VcardApi.wallet();
        this.balance = w.balance;
      }
      const c: string = await VcardApi.payCode();
      if (c.length === 0) {
        this.err = '付款码读取失败';
      } else {
        this.code = c;
        try {
          this.qr = await QrCode.pixelMap(c, 8);
        } catch (e) {
          this.qr = undefined;
        }
      }
    } catch (e) {
      this.err = '付款码读取失败';
      DiagLog.add('一卡通', '付款码读取失败：' + WslApi.errText(e));
    }
    this.loading = false;
  }

  build() {
    GlassPage({
      fixedHead: true,
      underBar: false,
      title: '付款码',
      actionLabel: this.loading ? '更新中' : '刷新',
      actionEnabled: !this.loading,
      onAction: (): void => {
        this.left = 10;
        this.load();
      }
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column({ space: 16 }) {
      if (!WslApi.isBound()) {
        Text('未绑定微生活')
          .fontSize(15)
          .fontColor(this.theme().textPrimary)
        Text('绑定后才能出示一卡通付款码')
          .fontSize(12)
          .fontColor(this.theme().textSecondary)
        Button('去绑定', { type: ButtonType.Capsule })
          .width('100%').height(44)
          .backgroundColor(this.theme().primary).fontColor('#FFFFFF')
          .onClick((): void => { Router.push('wsl'); })
      } else {
        Column({ space: 12 }) {
          Text('付款二维码')
            .fontSize(13)
            .fontColor(this.theme().textSecondary)
          if (this.qr !== undefined) {
            Image(this.qr)
              .width(240)
              .height(240)
              .objectFit(ImageFit.Contain)
          } else {
            Stack() {
              Column({ space: 8 }) {
                if (this.loading) {
                  LoadingProgress().width(30).height(30).color(this.theme().primary)
                }
                Text(this.err.length > 0 ? this.err : (this.loading ? '正在读取付款码' : '等待刷新'))
                  .fontSize(12)
                  .fontColor(this.theme().textSecondary)
              }
            }
            .width(240)
            .height(240)
            .backgroundColor(this.theme().surfaceAlt)
            .borderRadius(14)
          }
          Text('余额 ¥' + (this.balance.length > 0 ? this.balance : '0.00'))
            .fontSize(13)
            .fontColor(this.theme().textPrimary)
          Text('每 10 秒自动刷新 · ' + this.left.toString() + 's 后刷新')
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
        }
        .width('100%')
        .padding({ top: 24, bottom: 24, left: 20, right: 20 })
        .backgroundColor(this.theme().surface)
        .borderRadius(20)
      }
    }
    .width('100%')
    .height('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ left: 20, right: 20 })
    .backgroundColor(this.theme().bg)
  }
}
