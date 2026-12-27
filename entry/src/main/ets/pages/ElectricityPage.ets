import { Theme, ThemeColors } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { StatePanel } from '../common/UiKit';
import { WslApi, WslSession } from '../core/wsl/WslApi';
import {
  ElectricityApi, ElectricUser, ElectricAccount, ElectricMeter, ElectricBill
} from '../core/wsl/ElectricityApi';
import { ElectricStore, ElectricSnapshot } from '../core/wsl/ElectricStore';
import { DiagLog } from '../common/DiagLog';
import { GlassPage } from '../common/GlassPage';

// ───────────────────── 智能用电（原生页） ─────────────────────
// 余额、用能设备、充值/用能账单都直接打 electricity-api，接口与字段见 ElectricityApi。
// 加载策略：进页面先同步读 ElectricStore 的快照把内容铺出来，再后台自动更新；
// 更新失败保留缓存（只提示一句），不再整页空白、账单区反复闪「读取中…」。
@Component
export struct ElectricityPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State loading: boolean = false;
  @State err: string = '';
  @State balance: string = '';
  @State accountName: string = '';
  @State totalScale: string = '';
  @State meters: ElectricMeter[] = [];
  @State bills: ElectricBill[] = [];
  @State recharge: boolean = false;
  @State billsLoading: boolean = false;
  @State bound: boolean = false;
  @State fromCache: boolean = false;
  @State syncedAt: number = 0;
  @State billsAt: number = 0;
  private user: ElectricUser | null = null;
  private account: ElectricAccount | null = null;
  // 切 tab 时如果上一次请求还没回来，先记一笔，等它结束后补发当前 tab 的请求
  private billsPending: boolean = false;

  aboutToAppear(): void {
    this.bound = WslApi.isBound();
    if (this.bound) {
      this.restoreCache();
      this.load();
    }
  }

  // 同步读缓存（不 await）：先把上次的余额/设备/账单画出来，网络结果到了再覆盖。
  private restoreCache(): void {
    const s: WslSession | null = WslApi.current();
    if (s === null) {
      return;
    }
    const snap: ElectricSnapshot | null = ElectricStore.get(s.userCode);
    if (snap === null) {
      return;
    }
    if (snap.accountName.length > 0) {
      this.accountName = snap.accountName;
    }
    if (snap.balance.length > 0) {
      this.balance = snap.balance;
    }
    if (snap.totalScale.length > 0) {
      this.totalScale = snap.totalScale;
    }
    if (snap.meters.length > 0) {
      this.meters = snap.meters;
    }
    const cachedBills: ElectricBill[] = ElectricStore.bills(s.userCode, this.recharge);
    if (cachedBills.length > 0) {
      this.bills = cachedBills;
    }
    this.billsAt = ElectricStore.billsTs(s.userCode, this.recharge);
    this.syncedAt = snap.infoTs;
    this.fromCache = snap.infoTs > 0;
  }

  private hasContent(): boolean {
    return this.balance.length > 0 || this.accountName.length > 0;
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
    const s: WslSession | null = WslApi.current();
    if (s === null) {
      this.err = '先绑定川师微生活';
      this.loading = false;
      return;
    }
    const u: ElectricUser | null = await ElectricityApi.login(s.tenantCode, s.userCode);
    if (u === null) {
      // 有缓存就继续展示，只提示「没更新上」
      this.err = this.hasContent() ? '暂时没连上用电服务，显示的是上次同步的数据' : '账户信息读取失败（可能没有绑定用电账户）';
      this.loading = false;
      return;
    }
    this.user = u;
    const a: ElectricAccount | null = await ElectricityApi.account(u);
    if (a === null) {
      this.err = this.hasContent() ? '暂时没连上用电服务，显示的是上次同步的数据' : '账户余额读取失败';
      this.loading = false;
      return;
    }
    this.account = a;
    this.accountName = a.accountName.length > 0 ? a.accountName : (u.realName.length > 0 ? u.realName : '用电账户');
    this.balance = a.balance.length > 0 ? a.balance : '0.00';
    this.totalScale = a.totalScale;
    this.meters = a.meters;
    this.fromCache = false;
    this.loading = false;
    ElectricStore.saveInfo(s.userCode, a.accountId, this.accountName, this.balance, this.totalScale, this.meters);
    this.syncedAt = Date.now();
    // 余额拿到了就继续把当前 tab 的账单也刷新一遍
    await this.loadBills();
  }

  private async loadBills(): Promise<void> {
    if (this.billsLoading) {
      // 上一次请求还在飞（可能是另一个 tab 的）：先记下，回来后再补拉当前 tab
      this.billsPending = true;
      return;
    }
    const s: WslSession | null = WslApi.current();
    if (s === null) {
      return;
    }
    this.billsLoading = true;
    // 记下这次请求的是哪个 tab：请求途中用户切了 tab，结果就不能往界面上贴
    const want: boolean = this.recharge;
    const u: ElectricUser | null = this.user;
    if (u !== null) {
      const acc: ElectricAccount | null = this.account;
      const list: ElectricBill[] | null =
        await ElectricityApi.bills(u.applyId, acc === null ? '' : acc.accountId, u.userId, want, 1);
      if (list !== null) {
        ElectricStore.saveBills(s.userCode, want, list);
        if (want === this.recharge) {
          this.bills = list;
          this.billsAt = Date.now();
        }
      }
      // list 为 null：这次没取到，保留已显示的缓存，状态行会提示「没更新上」
    }
    this.billsLoading = false;
    if (this.billsPending) {
      this.billsPending = false;
      this.loadBills();
    }
  }

  private switchBills(recharge: boolean): void {
    if (this.recharge === recharge) {
      return;
    }
    this.recharge = recharge;
    // 先换成本 tab 的缓存，再自动刷新；只有完全没有缓存时才短暂显示「读取中」
    const s: WslSession | null = WslApi.current();
    const cached: ElectricBill[] = s === null ? [] : ElectricStore.bills(s.userCode, recharge);
    this.bills = cached;
    this.billsAt = s === null ? 0 : ElectricStore.billsTs(s.userCode, recharge);
    this.loadBills();
  }

  private clock(ts: number): string {
    if (ts <= 0) {
      return '';
    }
    const d: Date = new Date(ts);
    const h: string = d.getHours() < 10 ? '0' + d.getHours() : d.getHours().toString();
    const m: string = d.getMinutes() < 10 ? '0' + d.getMinutes() : d.getMinutes().toString();
    return h + ':' + m;
  }

  // 账单主行：日期（充值记录里的 paid_at 带时分秒，只取到分钟，避免一行太长）
  private billMain(b: ElectricBill): string {
    if (b.date.length === 0) {
      return b.address.length > 0 ? b.address : (this.recharge ? '充值' : '用电');
    }
    if (this.recharge) {
      const sp: string = b.date.trim().replace(/^([0-9]{4}-[0-9]{2}-[0-9]{2})\s+([0-9]{2}:[0-9]{2}).*$/, '$1 $2');
      return sp;
    }
    return b.date;
  }

  // 账单副行：用能显示「电表 · 3.19 kWh」，充值显示支付方式
  private billSub(b: ElectricBill): string {
    if (this.recharge) {
      return b.kind.length > 0 ? (b.kind === '微信' ? '微信支付' : b.kind) : '充值';
    }
    return b.dose.length > 0 ? ('电表 · 用电 ' + b.dose + ' kWh') : '电表';
  }

  private money(v: string): string {
    if (v.length === 0) {
      return '0.00';
    }
    const n: number = Number(v);
    return isNaN(n) ? v : n.toFixed(2);
  }

  @Builder
  seg(recharge: boolean, label: string) {
    Text(label)
      .fontSize(13)
      .fontColor(this.recharge === recharge ? '#FFFFFF' : this.theme().textSecondary)
      .textAlign(TextAlign.Center)
      .layoutWeight(1)
      .height(34)
      .borderRadius(9)
      .backgroundColor(this.recharge === recharge ? this.theme().primary : Color.Transparent)
      .onClick((): void => { this.switchBills(recharge); })
  }

  @Builder
  meterRow(m: ElectricMeter) {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(m.typeName.length > 0 ? m.typeName : '电表')
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
        Text(m.address.length > 0 ? m.address : '未取到地址')
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Column({ space: 3 }) {
        Text(m.totalPower.length > 0 ? (m.totalPower + ' kWh') : '—')
          .fontSize(13)
          .fontColor(this.theme().textPrimary)
        Text(m.readTime.length > 0 ? m.readTime : '')
          .fontSize(10)
          .fontColor(this.theme().textSecondary)
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .padding({ top: 12, bottom: 12 })
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '智能用电',
      pullEnabled: true,
      pull: (done: () => void): void => {
        if (!this.bound) {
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
          if (!this.bound) {
            StatePanel({
              title: '先绑定川师微生活',
              body: '智能用电用的是微生活里的身份。\n绑定后这里直接显示余额、用能设备和账单。'
            })
            Button('去绑定', { type: ButtonType.Capsule })
              .width('100%').height(44)
              .backgroundColor(this.theme().primary).fontColor('#FFFFFF')
              .onClick((): void => { Router.push('wsl'); })
          } else {
            // 余额卡：和一卡通一样，深绿渐变 + 右下角川师校徽水印
            Stack({ alignContent: Alignment.BottomEnd }) {
              Column({ space: 6 }) {
                Text(this.accountName)
                  .fontSize(12)
                  .fontColor('#D8EFE4')
                Text('¥' + this.money(this.balance))
                  .fontSize(34)
                  .fontWeight(FontWeight.Medium)
                  .fontColor('#FFFFFF')
                Row() {
                  Text(this.totalScale.length > 0 ? ('累计用电 ' + this.totalScale + ' kWh') : '账户余额')
                    .fontSize(11)
                    .fontColor('#E4F3EB')
                  Blank()
                  if (this.meters.length > 0) {
                    Text('设备 ' + this.meters.length + ' 台')
                      .fontSize(11)
                      .fontColor('#E4F3EB')
                  }
                }
                .width('100%')
                .padding({ right: 96 })
              }
              .width('100%')
              .padding({ left: 20, top: 22, bottom: 22, right: 20 })
              .alignItems(HorizontalAlign.Start)

              Image($rawfile('icons/school_seal.png'))
                .width(120)
                .height(120)
                .objectFit(ImageFit.Contain)
                .opacity(this.isDark ? 0.24 : 0.16)
                .margin({ right: 10, bottom: 6 })
            }
            .width('100%')
            .borderRadius(22)
            .clip(true)
            .linearGradient({
              angle: 135,
              colors: this.isDark
                ? [['#123A26', 0.0], ['#0B2417', 1.0]]
                : [['#2C6A47', 0.0], ['#1B4C32', 1.0]]
            })

            if (this.err.length > 0) {
              Text(this.err)
                .fontSize(12)
                .fontColor('#B23A3A')
                .width('100%')
            } else if (this.fromCache && this.syncedAt > 0) {
              Text('已显示上次同步的数据（' + this.clock(this.syncedAt) + '），正在自动更新')
                .fontSize(11)
                .fontColor(this.theme().textSecondary)
                .width('100%')
            }

            if (this.meters.length > 0) {
              Column() {
                Text('用能设备')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme().textSecondary)
                  .width('100%')
                  .margin({ bottom: 2 })
                ForEach(this.meters, (m: ElectricMeter, i: number): void => {
                  this.meterRow(m)
                  if (i < this.meters.length - 1) {
                    Divider().color(this.theme().divider)
                  }
                }, (m: ElectricMeter, i: number): string => 'm' + i + m.address)
              }
              .width('100%')
              .padding(16)
              .backgroundColor(this.theme().surface)
              .borderRadius(16)
              .alignItems(HorizontalAlign.Start)
            }

            // 账单
            Column({ space: 8 }) {
              Row() {
                Text(this.recharge ? '充值记录' : '用能记录')
                  .fontSize(13)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme().textSecondary)
                Blank()
                Text(this.billsLoading ? '更新中…' :
                  (this.billsAt > 0 ? ('同步于 ' + this.clock(this.billsAt)) : ''))
                  .fontSize(10.5)
                  .fontColor(this.theme().textSecondary)
              }
              .width('100%')
              Row() {
                this.seg(false, '用能')
                this.seg(true, '充值')
              }
              .width('100%')
              .padding(3)
              .backgroundColor(this.theme().surfaceAlt)
              .borderRadius(11)

              if (this.bills.length === 0) {
                Text(this.billsLoading ? '读取中…' : '暂无记录')
                  .fontSize(12)
                  .fontColor(this.theme().textSecondary)
                  .width('100%')
                  .padding({ top: 8 })
              } else {
                ForEach(this.bills, (b: ElectricBill, i: number): void => {
                  Row({ space: 12 }) {
                    Column({ space: 3 }) {
                      // 日期当主行，类型/电量当副行：一眼能分清每一条的起始
                      Text(this.billMain(b))
                        .fontSize(13.5)
                        .fontWeight(FontWeight.Medium)
                        .fontColor(this.theme().textPrimary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                      Text(this.billSub(b))
                        .fontSize(10.5)
                        .fontColor(this.theme().textSecondary)
                        .maxLines(1)
                        .textOverflow({ overflow: TextOverflow.Ellipsis })
                    }
                    .layoutWeight(1)
                    .alignItems(HorizontalAlign.Start)
                    Text(b.amount.length > 0 ? '¥' + this.money(b.amount) : '—')
                      .fontSize(14)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(b.kind === '微信' ? this.theme().primary : this.theme().textPrimary)
                  }
                  .width('100%')
                  .padding({ top: 12, bottom: 12 })
                  // 每条之间一条分隔线，边界不再靠留白去猜
                  if (i < this.bills.length - 1) {
                    Divider().color(this.theme().divider)
                  }
                }, (b: ElectricBill, i: number): string => 'b' + i + b.date + b.amount)
              }
            }
            .width('100%')
            .padding(16)
            .backgroundColor(this.theme().surface)
            .borderRadius(16)
            .alignItems(HorizontalAlign.Start)
          }
        }
        .width('100%')
        .justifyContent(FlexAlign.Start)
        .padding({ left: 16, right: 16, bottom: 24 })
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
