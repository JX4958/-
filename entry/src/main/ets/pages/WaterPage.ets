import { image } from '@kit.ImageKit';
import { util } from '@kit.ArkTS';
import { common } from '@kit.AbilityKit';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { Theme, ThemeColors } from '../common/ThemeModel';
import { GlassPage } from '../common/GlassPage';
import { AppState } from '../common/AppState';
import { DiagLog } from '../common/DiagLog';
import { ZhuliApi, ZhuliSession, ZhuliRecord, ZhuliDevice, ZhuliSaved, ZhuliBill, ZhuliActiveOrder, ZhuliPrepared } from '../core/zhuli/ZhuliApi';
import { ZhuliDevStore } from '../core/zhuli/ZhuliDevStore';
import { FileUtil } from '../util/FileUtil';

// ───────────────────── 饮水（住理生活 · 助理生活） ─────────────────────
// 余额 / 常用设备（+ 添加，可扫码）→ 消费账单 → 开始饮水（开始出水 / 结束出水）。
//   device/get_by_id → selectNetType → device/collect_gprs_device_status
//   → consume/create_order → staff/get_bill_detail_by_id 轮询
//   → consume/remote_end_order 结束。
@Component
export struct WaterPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;

  // 登录
  @State phone: string = '';
  @State pwd: string = '';
  @State code: string = '';
  @State busy: boolean = false;
  @State err: string = '';
  @State logged: boolean = false;
  @State cap: image.PixelMap | undefined = undefined;
  @State capPath: string = '';
  @State capSeq: number = 0;
  @State capBusy: boolean = false;

  // 余额 / 账单
  @State balance: string = '';
  @State records: ZhuliRecord[] = [];
  @State recBusy: boolean = false;
  @State recErr: string = '';
  @State balErr: string = '';

  // 常用设备
  @State devices: ZhuliSaved[] = [];
  @State querying: boolean = false;
  @State scanning: boolean = false;
  @State devMsg: string = '';

  // 出水
  @State prepDevId: string = '';
  @State prepDevName: string = '';
  @State prepNetType: number = 0;
  @State starting: boolean = false;
  @State running: boolean = false;
  @State ending: boolean = false;
  @State activeOrderId: string = '';
  @State activeDeviceId: string = '';
  @State activeDeviceName: string = '';
  @State elapsed: number = 0;
  @State nowCost: string = '';
  @State waterMsg: string = '';

  private tickId: number = -1;
  private billId: number = -1;
  private alive: boolean = true;

  aboutToAppear(): void {
    this.alive = true;
    try {
      const s: ZhuliSession | null = ZhuliApi.current();
      this.logged = s !== null;
      if (s !== null) {
        this.phone = s.phone;
        this.balance = s.balance === undefined ? '' : s.balance;
        // 冷启动后立刻读网络 + 画列表容易在首帧挤在一起，推到下一帧再做
        setTimeout((): void => {
          if (this.alive) {
            this.loadData();
          }
        }, 0);
      }
    } catch (e) {
      DiagLog.add('饮水', '进入页面异常：' + ZhuliApi.errText(e));
    }
  }

  aboutToDisappear(): void {
    this.alive = false;
    if (this.tickId >= 0) {
      clearInterval(this.tickId);
      this.tickId = -1;
    }
    if (this.billId >= 0) {
      clearInterval(this.billId);
      this.billId = -1;
    }
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  // 一律用启动时挂上的 Application Context：冷启动第一帧 getHostContext()
  // 偶尔还拿不到，取到 undefined 再取 filesDir 就会直接闪退（这是首开饮水的崩溃点之一）。
  private ctx(): Context {
    try {
      return AppState.get().context();
    } catch (e) {
      const c: Context | undefined = this.getUIContext().getHostContext() as Context;
      if (c !== undefined && c !== null) {
        return c;
      }
      const d: Context = getContext(this) as Context;
      if (d === undefined || d === null) {
        throw new Error('应用上下文未就绪');
      }
      return d;
    }
  }

  private ctxUI(): common.UIAbilityContext {
    return this.ctx() as common.UIAbilityContext;
  }

  private userId(): string {
    const s: ZhuliSession | null = ZhuliApi.current();
    return s === null ? '' : s.userId;
  }

  private async toPix(b64: string): Promise<image.PixelMap | undefined> {
    try {
      let text: string = b64;
      const comma: number = text.indexOf(',');
      if (text.indexOf('base64,') >= 0 && comma >= 0) {
        text = text.substring(comma + 1);
      }
      const helper: util.Base64Helper = new util.Base64Helper();
      const bytes: Uint8Array = helper.decodeSync(text);
      const src: image.ImageSource = image.createImageSource(bytes.buffer as ArrayBuffer);
      return await src.createPixelMap();
    } catch (e) {
      DiagLog.add('饮水', '验证码图片解析失败：' + ZhuliApi.errText(e));
      return undefined;
    }
  }

  private async loadCaptcha(): Promise<void> {
    if (this.busy || this.capBusy) {
      return;
    }
    if (!/^1[0-9]{10}$/.test(this.phone)) {
      this.err = '请输入正确的手机号';
      this.cap = undefined;
      return;
    }
    this.capBusy = true;
    this.err = '';
    try {
      const img: string = await ZhuliApi.captcha(this.phone);
      if (img.indexOf('<svg') >= 0) {
        const p: string = this.ctx().filesDir + '/zhuli_cap_' + (this.capSeq % 2).toString() + '.svg';
        this.capSeq = this.capSeq + 1;
        await FileUtil.writeText(p, img);
        this.capPath = 'file://' + p;
        this.cap = undefined;
      } else {
        this.capPath = '';
        this.cap = await this.toPix(img);
      }
      if (this.capPath.length === 0 && this.cap === undefined) {
        this.err = '验证码加载失败';
      }
    } catch (e) {
      this.capPath = '';
      this.cap = undefined;
      this.err = '验证码加载失败';
      DiagLog.add('饮水', '验证码失败：' + ZhuliApi.errText(e));
    }
    this.capBusy = false;
  }

  private async doLogin(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (!/^1[0-9]{10}$/.test(this.phone)) {
      this.err = '请输入正确的手机号';
      return;
    }
    if (this.pwd.length === 0) {
      this.err = '请输入住理生活密码';
      return;
    }
    if (this.code.length === 0) {
      this.err = '请输入图形验证码';
      return;
    }
    this.busy = true;
    this.err = '';
    try {
      await ZhuliApi.login(this.ctx(), this.phone, this.pwd, this.code);
      this.logged = true;
      this.code = '';
      this.pwd = '';
      this.cap = undefined;
      this.loadData();
    } catch (e) {
      this.err = ZhuliApi.errText(e);
      this.loadCaptcha();
    }
    this.busy = false;
  }

  // 页面数据：余额 + 消费记录 + 正在进行的订单
  private async loadData(): Promise<void> {
    if (this.recBusy) {
      return;
    }
    this.recBusy = true;
    this.recErr = '';
    this.balErr = '';
    try {
      this.balance = await ZhuliApi.balance();
    } catch (e) {
      const s: ZhuliSession | null = ZhuliApi.current();
      if (s !== null && s.balance !== undefined && s.balance.length > 0) {
        this.balance = s.balance;
      }
      this.balErr = ZhuliApi.errText(e);
      DiagLog.add('饮水', '余额失败：' + this.balErr);
    }
    try {
      const end: Date = new Date();
      const start: Date = new Date(end.getTime() - 30 * 86400000);
      this.records = await ZhuliApi.records(this.stamp(start), this.stamp(end));
    } catch (e) {
      const m: string = ZhuliApi.errText(e);
      this.recErr = m.length > 0 ? m : '账单读取失败';
      DiagLog.add('饮水', '账单失败：' + this.recErr);
    }
    try {
      this.devices = ZhuliDevStore.load(this.ctx(), this.userId());
    } catch (e) {
      this.devices = [];
      DiagLog.add('饮水', '常用设备读取失败：' + ZhuliApi.errText(e));
    }
    if (!this.running) {
      await this.resumeActive();
    }
    this.recBusy = false;
  }

  // 冷启动/重新进入时接上还没结束的订单
  private async resumeActive(): Promise<void> {
    try {
      const a: ZhuliActiveOrder | null = await ZhuliApi.activeDrinking();
      if (a === null) {
        return;
      }
      this.activeOrderId = a.orderId;
      this.activeDeviceId = a.deviceId;
      this.activeDeviceName = a.deviceName;
      this.running = true;
      this.elapsed = 0;
      this.startTimers();
      DiagLog.add('饮水', '接上未结束订单 ' + a.orderId);
    } catch (e) {
      DiagLog.add('饮水', '同步进行中订单失败：' + ZhuliApi.errText(e));
    }
  }

  private startTimers(): void {
    if (this.tickId >= 0) {
      clearInterval(this.tickId);
    }
    this.tickId = setInterval((): void => {
      if (this.alive) {
        this.elapsed++;
      }
    }, 1000);
    if (this.billId >= 0) {
      clearInterval(this.billId);
    }
    this.billId = setInterval((): void => {
      this.pollBill();
    }, 6000);
  }

  private async pollBill(): Promise<void> {
    if (!this.running || this.activeOrderId.length === 0 || this.ending) {
      return;
    }
    try {
      const b: ZhuliBill = await ZhuliApi.bill(this.activeOrderId);
      this.nowCost = b.amount;
      if (ZhuliApi.isFinished(b.status)) {
        this.finishOrder(b);
      }
    } catch (e) {
      // 轮询失败就等下一次
    }
  }

  private finishOrder(b: ZhuliBill): void {
    this.running = false;
    this.ending = false;
    this.waterMsg = '';
    if (this.tickId >= 0) {
      clearInterval(this.tickId);
      this.tickId = -1;
    }
    if (this.billId >= 0) {
      clearInterval(this.billId);
      this.billId = -1;
    }
    const amount: string = b.amount.length > 0 ? b.amount : '0.00';
    AlertDialog.show({
      title: '本次饮水',
      message: '本次消费 ¥' + amount + '\n订单已结束（' + b.status + '）',
      autoCancel: false,
      alignment: DialogAlignment.Center,
      primaryButton: {
        value: '完成',
        action: (): void => {
          this.activeOrderId = '';
          this.activeDeviceId = '';
          this.activeDeviceName = '';
          this.elapsed = 0;
          this.nowCost = '';
          this.loadData();
        }
      }
    });
  }

  private stamp(d: Date): string {
    const p = (n: number): string => n < 10 ? '0' + n.toString() : n.toString();
    return d.getFullYear().toString() + '-' + p(d.getMonth() + 1) + '-' + p(d.getDate()) +
      ' ' + p(d.getHours()) + ':' + p(d.getMinutes()) + ':' + p(d.getSeconds());
  }

  private shortTime(t: string): string {
    if (t.length >= 16 && t.indexOf('-') >= 0) {
      return t.substring(5, 16);
    }
    return t;
  }

  private fmtDur(sec: number): string {
    const m: number = Math.floor(sec / 60);
    const s: number = sec % 60;
    return m.toString() + ':' + (s < 10 ? '0' + s.toString() : s.toString());
  }

  private async doLogout(): Promise<void> {
    if (this.running) {
      this.waterMsg = '请先结束当前订单再退出';
      return;
    }
    const uid: string = this.userId();
    await ZhuliApi.logout(this.ctx());
    await ZhuliDevStore.clear(this.ctx(), uid);
    this.logged = false;
    this.balance = '';
    this.records = [];
    this.devices = [];
    this.nowCost = '';
    this.prepDevId = '';
    this.prepDevName = '';
    this.prepNetType = 0;
    this.devMsg = '';
    this.loadCaptcha();
  }

  // ── 扫码 / 点设备：查设备 → 加入常用设备 → prepare → 直接确认出水 ──
  private async addAndPrepare(target: string, fromScan: boolean): Promise<void> {
    const dev: string = target.trim();
    if (dev.length === 0) {
      this.devMsg = '未识别到设备二维码';
      return;
    }
    if (this.querying || this.running || this.starting) {
      return;
    }
    this.querying = true;
    this.devMsg = '';
    this.waterMsg = '';
    try {
      // 扫码时先把设备落到常用设备，网络较慢时也能马上看到设备名称；
      // prepare 再做类型/维护状态校验和联网唤醒。
      if (fromScan) {
        const scanned: ZhuliDevice = await ZhuliApi.device(dev);
        await ZhuliDevStore.save(this.ctx(), this.userId(), scanned);
        this.devices = ZhuliDevStore.load(this.ctx(), this.userId());
      }
      const prep: ZhuliPrepared = await ZhuliApi.prepare(dev);
      const d: ZhuliDevice = prep.device;
      await ZhuliDevStore.save(this.ctx(), this.userId(), d);
      this.devices = ZhuliDevStore.load(this.ctx(), this.userId());
      this.prepDevId = d.id;
      this.prepDevName = d.name.length > 0 ? d.name : d.id;
      this.prepNetType = prep.netType;
      this.showStartConfirm();
    } catch (e) {
      const m: string = ZhuliApi.errText(e);
      this.devMsg = m.length > 0 ? m : '设备不存在或已下线';
      DiagLog.add('饮水', (fromScan ? '扫码添加失败：' : '查询设备失败：') + this.devMsg);
    }
    this.querying = false;
  }

  private showStartConfirm(): void {
    const bal: string = this.balance.length > 0 ? this.balance : '—';
    AlertDialog.show({
      title: '开始出水',
      message: '设备：' + this.prepDevName + '\n余额：¥' + bal +
        '\n\n将按设备原费率计费，结束后以账单为准。',
      autoCancel: false,
      alignment: DialogAlignment.Center,
      primaryButton: { value: '取消', action: (): void => {} },
      secondaryButton: {
        value: '开始出水',
        fontColor: this.theme().primary,
        action: (): void => { this.startWater(); }
      }
    });
  }

  private async scanQr(): Promise<void> {
    if (this.scanning || this.querying || this.running) {
      return;
    }
    this.scanning = true;
    this.devMsg = '';
    this.waterMsg = '';
    try {
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.ALL],
        enableMultiMode: false,
        enableAlbum: true
      };
      const res: scanBarcode.ScanResult = await scanBarcode.startScanForResult(this.ctxUI(), options);
      const raw: string = res.originalValue === undefined ? '' : res.originalValue.trim();
      if (raw.length > 0) {
        await this.addAndPrepare(raw, true);
      } else {
        this.devMsg = '未识别到设备二维码';
      }
    } catch (e) {
      this.devMsg = '无法打开扫码页';
      DiagLog.add('饮水', '打开扫码页失败：' + ZhuliApi.errText(e));
    }
    this.scanning = false;
  }

  // ── 选设备 → 准备 → 开始出水 ──
  private async pick(saved: ZhuliSaved): Promise<void> {
    if (this.running || this.starting || this.querying) {
      return;
    }
    await this.addAndPrepare(saved.id, false);
  }

  private async startWater(): Promise<void> {
    if (this.starting || this.running || this.prepDevId.length === 0) {
      return;
    }
    this.starting = true;
    this.waterMsg = '';
    try {
      const d: ZhuliDevice = await ZhuliApi.device(this.prepDevId);
      const orderId: string = await ZhuliApi.startWater(d);
      this.activeOrderId = orderId;
      this.activeDeviceId = d.id;
      this.activeDeviceName = d.name.length > 0 ? d.name : d.id;
      this.running = true;
      this.elapsed = 0;
      this.nowCost = '';
      this.startTimers();
      DiagLog.add('饮水', '开始出水 order=' + orderId + ' device=' + d.id);
    } catch (e) {
      const m: string = ZhuliApi.errText(e);
      this.waterMsg = m.length > 0 ? m : '开始失败';
      DiagLog.add('饮水', '开始出水失败：' + this.waterMsg);
    }
    this.starting = false;
  }

  private async stopWater(): Promise<void> {
    if (this.ending || !this.running) {
      return;
    }
    this.ending = true;
    this.waterMsg = '';
    try {
      await ZhuliApi.endOrder(this.activeOrderId, this.activeDeviceId);
      // 结束指令下发后按账单为准，轮询到 finished 再出结果
      for (let i: number = 0; i < 8; i++) {
        await ZhuliApi.sleep(1500);
        try {
          const b: ZhuliBill = await ZhuliApi.bill(this.activeOrderId);
          if (this.alive) {
            this.nowCost = b.amount;
          }
          if (ZhuliApi.isFinished(b.status)) {
            if (this.alive) {
              this.finishOrder(b);
            }
            return;
          }
        } catch (e) {
          // 单次查询失败继续
        }
      }
      if (this.alive) {
        this.waterMsg = '已提交结束，账单稍后刷新查看';
      }
    } catch (e) {
      const m: string = ZhuliApi.errText(e);
      this.waterMsg = m.length > 0 ? m : '结束失败，请重试';
    }
    this.ending = false;
  }

  build() {
    GlassPage({
      underBar: false,
      title: '饮水',
      actionLabel: this.logged ? '退出' : '',
      actionEnabled: true,
      onAction: (): void => { this.doLogout(); },
      pullEnabled: true,
      pull: (done: () => void): void => {
        if (this.logged) {
          this.loadData().finally((): void => { done(); });
        } else {
          done();
        }
      }
    }) {
      this.inner()
    }
  }

  @Builder
  line(t: string) {
    Text(t)
      .fontSize(12.5)
      .fontColor(this.theme().textSecondary)
      .width('100%')
  }

  @Builder
  groupLabel(t: string) {
    Text(t)
      .fontSize(14)
      .fontColor(this.theme().textSecondary)
      .width('100%')
      .padding({ left: 4, top: 6 })
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
          if (this.logged) {
            this.balanceCard()
            this.devicesCard()
            this.billsCard()
            this.waterCard()
            if (this.waterMsg.length > 0) {
              Text(this.waterMsg)
                .fontSize(12)
                .fontColor('#C0453C')
                .width('100%')
            }
          } else {
            this.loginCard()
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, bottom: 24 })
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

  // 余额卡：与热水/一卡通一致的深墨绿 + 川师校徽水印
  @Builder
  balanceCard() {
    Stack({ alignContent: Alignment.End }) {
      Image($rawfile('icons/school_seal.png'))
        .width(140)
        .height(140)
        .objectFit(ImageFit.Contain)
        .opacity(0.16)
        .margin({ right: 6, bottom: 2 })
      Column({ space: 6 }) {
        Row() {
          Column({ space: 2 }) {
            Text('住理生活')
              .fontSize(13)
              .fontColor('#EAF4EE')
            Text(this.phone.length > 0 ? ('已登录 ' + this.phone) : '已登录')
              .fontSize(11)
              .fontColor('#B9D6C3')
          }
          .alignItems(HorizontalAlign.Start)
          .layoutWeight(1)
          Text('刷新')
            .fontSize(12)
            .fontColor('#CFE3D6')
            .onClick((): void => { this.loadData(); })
        }
        .width('100%')

        Text('¥' + (this.balance.length > 0 ? this.balance : '0.00'))
          .fontSize(30)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F3D08A')
        if (this.balErr.length > 0) {
          Text(this.balErr)
            .fontSize(11.5)
            .fontColor('#F0A97F')
        }
      }
      .width('100%')
      .padding({ left: 20, right: 20, top: 16, bottom: 16 })
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .linearGradient({
      angle: 120,
      colors: this.isDark
        ? [['#123A26', 0.0], ['#0B2417', 1.0]]
        : [['#2B5A3B', 0.0], ['#173321', 1.0]]
    })
    .borderRadius(20)
    .clip(true)
  }

  @Builder
  devicesCard() {
    Column({ space: 10 }) {
      Row() {
        Text('常用设备')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
        Text(this.scanning ? '扫码中…' : (this.querying ? '接水中…' : '+'))
          .fontSize(this.scanning || this.querying ? 12.5 : 20)
          .fontColor(this.theme().primary)
          .padding({ left: 12, right: 2 })
          .onClick((): void => { this.scanQr(); })
      }
      .width('100%')

      if (this.devices.length === 0) {
        Text(this.devicesHint())
          .fontSize(13)
          .fontColor(this.theme().textSecondary)
          .width('100%')
          .padding({ top: 2, bottom: 4 })
      } else {
        Column() {
          ForEach(this.devices, (d: ZhuliSaved, i: number): void => {
            Row({ space: 8 }) {
              Column({ space: 3 }) {
                Text(d.name.length > 0 ? d.name : d.id)
                  .fontSize(14.5)
                  .fontColor(this.theme().textPrimary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (d.location.length > 0) {
                  Text(d.location)
                    .fontSize(10.5)
                    .fontColor(this.theme().textSecondary)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .alignItems(HorizontalAlign.Start)
              .layoutWeight(1)
              Text('接水')
                .fontSize(12.5)
                .fontColor(this.theme().primary)
            }
            .width('100%')
            .padding({ top: 11, bottom: 11 })
            .onClick((): void => { this.pick(d); })
            if (i < this.devices.length - 1) {
              Divider().color(this.theme().divider)
            }
          }, (d: ZhuliSaved, i: number): string => 'd' + d.id + i)
        }
        .width('100%')
      }
      if (this.devMsg.length > 0) {
        Text(this.devMsg)
          .fontSize(12)
          .fontColor('#C0453C')
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 12 })
    .backgroundColor(this.theme().surface)
    .borderRadius(18)
    .alignItems(HorizontalAlign.Start)
  }

  private devicesHint(): string {
    if (this.running) {
      return '正在出水，结束后再切换设备';
    }
    return '暂无设备';
  }

  @Builder
  billsCard() {
    Column() {
      Row() {
        Text('消费账单')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
        Text('全部账单 >')
          .fontSize(12.5)
          .fontColor(this.theme().primary)
          .onClick((): void => { this.showAllBills(); })
      }
      .width('100%')
      .padding({ bottom: 6 })

      Divider().color(this.theme().divider)

      if (this.records.length === 0) {
        Text(this.recBusy ? '读取中…' : (this.recErr.length > 0 ? this.recErr : '近 30 天暂无饮水消费'))
          .fontSize(13)
          .fontColor(this.theme().textSecondary)
          .width('100%')
          .padding({ top: 22, bottom: 16 })
      } else {
        Column() {
          ForEach(this.records.slice(0, 3), (r: ZhuliRecord, i: number): void => {
            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text(r.deviceName.length > 0 ? r.deviceName : '饮水消费')
                  .fontSize(13.5)
                  .fontColor(this.theme().textPrimary)
                  .maxLines(1)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                Text(r.createAt.length > 10 ? r.createAt : this.shortTime(r.createAt))
                  .fontSize(10.5)
                  .fontColor(this.theme().textSecondary)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Text('-¥' + (r.amount.length > 0 ? r.amount : '0.00'))
                .fontSize(14)
                .fontColor(this.theme().textPrimary)
            }
            .width('100%')
            .padding({ top: 12, bottom: 12 })
            if (i < Math.min(3, this.records.length) - 1) {
              Divider().color(this.theme().divider)
            }
          }, (r: ZhuliRecord, i: number): string => 'b' + i + r.createAt + r.amount)
        }
        .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 10 })
    .backgroundColor(this.theme().surface)
    .borderRadius(18)
    .alignItems(HorizontalAlign.Start)
  }

  private showAllBills(): void {
    if (this.records.length === 0) {
      this.waterMsg = '近 30 天暂无饮水消费';
      return;
    }
    const lines: string[] = [];
    for (let i: number = 0; i < this.records.length; i++) {
      const r: ZhuliRecord = this.records[i];
      lines.push((r.createAt.length > 10 ? r.createAt : this.shortTime(r.createAt)) + '   -¥' +
        (r.amount.length > 0 ? r.amount : '0.00'));
    }
    AlertDialog.show({
      title: '全部账单',
      message: lines.join('\n'),
      alignment: DialogAlignment.Center,
      primaryButton: { value: '完成', action: (): void => {} }
    });
  }

  @Builder
  waterCard() {
    Column({ space: 10 }) {
      Row() {
        Text(this.running ? '正在出水' : '开始饮水')
          .fontSize(16)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
        if (this.running) {
          Text('已用 ' + this.fmtDur(this.elapsed))
            .fontSize(12.5)
            .fontColor(this.theme().primary)
        }
      }
      .width('100%')

      if (this.running) {
        this.line('设备：' + (this.activeDeviceName.length > 0 ? this.activeDeviceName
          : this.activeDeviceId))
        this.line(this.nowCost.length > 0 ? ('本次饮水 ¥' + this.nowCost) : '正在计费…')
        Button(this.ending ? '正在结束…' : '结束出水', { type: ButtonType.Capsule })
          .width('100%')
          .height(46)
          .enabled(!this.ending)
          .backgroundColor(this.theme().primary)
          .fontColor('#FFFFFF')
          .fontSize(15)
          .onClick((): void => { this.stopWater(); })
        this.line('结束后以平台账单为准；结果未知时请刷新，不要重复开始。')
      } else {
        this.line(this.devices.length === 0
          ? '点「常用设备」右上角的 + 扫码添加。'
          : '点上面的常用设备，确认设备后开始出水。')
      }
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor(this.theme().surface)
    .borderRadius(18)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  loginCard() {
    Column({ space: 12 }) {
      Text('住理生活 · 饮水')
        .fontSize(16)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme().textPrimary)
        .width('100%')
      this.line('账号需先在住理生活完成学校绑定并设置密码')

      TextInput({ placeholder: '手机号', text: this.phone })
        .type(InputType.PhoneNumber)
        .height(46)
        .backgroundColor(this.theme().surfaceAlt)
        .fontColor(this.theme().textPrimary)
        .borderRadius(12)
        .onChange((v: string): void => {
          this.phone = v;
          if (/^1[0-9]{10}$/.test(v) && this.cap === undefined) {
            this.loadCaptcha();
          }
        })

      TextInput({ placeholder: '密码', text: this.pwd })
        .type(InputType.Password)
        .height(46)
        .backgroundColor(this.theme().surfaceAlt)
        .fontColor(this.theme().textPrimary)
        .borderRadius(12)
        .onChange((v: string): void => { this.pwd = v; })

      Row({ space: 10 }) {
        TextInput({ placeholder: '图形验证码', text: this.code })
          .height(46)
          .layoutWeight(1)
          .backgroundColor(this.theme().surfaceAlt)
          .fontColor(this.theme().textPrimary)
          .borderRadius(12)
          .onChange((v: string): void => { this.code = v; })
        Stack() {
          if (this.capPath.length > 0) {
            Image(this.capPath)
              .width(120)
              .height(46)
              .objectFit(ImageFit.Contain)
          } else if (this.cap !== undefined) {
            Image(this.cap)
              .width(120)
              .height(46)
              .objectFit(ImageFit.Contain)
          } else {
            Text(this.capBusy ? '加载中' : (this.phone.length > 0 ? '获取验证码' : '点下方获取'))
              .fontSize(11.5)
              .fontColor(this.theme().textSecondary)
          }
        }
        .width(120)
        .height(46)
        .backgroundColor(this.theme().surfaceAlt)
        .borderRadius(12)
        .onClick((): void => { this.loadCaptcha(); })
      }
      .width('100%')

      Button(this.busy ? '登录中…' : '登录', { type: ButtonType.Capsule })
        .width('100%')
        .height(46)
        .backgroundColor(this.theme().primary)
        .fontColor('#FFFFFF')
        .enabled(!this.busy)
        .onClick((): void => { this.doLogin(); })

      if (this.err.length > 0) {
        Text(this.err)
          .fontSize(12)
          .fontColor('#B23A3A')
          .width('100%')
      }
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 20, bottom: 20 })
    .backgroundColor(this.theme().surface)
    .borderRadius(18)
    .alignItems(HorizontalAlign.Start)
  }
}
