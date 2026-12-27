import { Theme, ThemeColors } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { StatusChip, BadgeTone } from '../common/UiKit';
import { GlassPage } from '../common/GlassPage';
import { AppState } from '../common/AppState';
import { DiagLog } from '../common/DiagLog';
import { QzxyStore, QzxyAuth, QzxyDevice } from '../core/qzxy/QzxyStore';
import {
  QzxyApi, QzxyResp, QzxyLoginData, QzxyWallet, QzxyCampusUser, QzxyDeviceInfo,
  QzxyBill, QzxyBillItem, QzxyDownRate, QzxyCloseResult, QzxyUploadData, moneyText, numText, txt
} from '../core/qzxy/QzxyApi';
import { QzxyMd5, QzxySign } from '../core/qzxy/QzxyCrypto';
import { QzxyAes } from '../core/qzxy/QzxyAes';
import { KlcxFrame, KlcxQueryState } from '../core/qzxy/KlcxFrame';
import { BleShowerLink, BleCallResult } from '../core/qzxy/BleShowerLink';
import { BlePermission } from '../core/qzxy/BlePermission';
import { scanBarcode, scanCore } from '@kit.ScanKit';
import { common } from '@kit.AbilityKit';

//
//   1. 手机号 + 密码登录 v3-api.china-qzxy.cn（密码先 MD5Utils.encryptPassword：
//      md5 取后 10 位转大写），拿到 loginCode / userId / accountId / projectId。
//   2. 钱包余额 / 校园账户 / 账单全部原生 HTTP 读，只读展示；
//      登录状态失效」）。
//   3. 绑定水控：附近扫描或手输 MAC → GET /device/info/mac 换 DeviceInfo → 存本地。
//   4. 开阀：BLE 连 FF00 → 0x23 查状态 → POST /order/downRate/bluetooth/rateOrder
//      取费率包（签名 signRateOrder）→ 0x21 下发费率包。
//   5. 结束用水：0x22 关阀 → 0x85 抄表 → POST /order/upload/bluetooth/data 上传用量 →
//      0x86 结算回写 → POST /order/tcpDevice/closeOrder 关单。
//

interface BillRow {
  orderNo: string;
  title: string;
  date: string;
  money: string;
}

@Component
export struct ShowerPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State phone: string = '';
  @State password: string = '';
  @State loginMode: number = 0;
  @State smsCode: string = '';
  @State codeCooldown: number = 0;
  @State codeText: string = '获取验证码';
  @State busy: boolean = false;
  @State notice: string = '';
  @State errorText: string = '';
  @State multiCardBlocked: boolean = false;
  @State loggedIn: boolean = false;
  @State refreshing: boolean = false;
  @State accountName: string = '';
  @State walletMoney: string = '';
  @State walletGiven: string = '';
  @State campusName: string = '';
  @State campusNo: string = '';
  @State campusAmount: string = '';
  @State devList: QzxyDevice[] = [];
  @State bills: BillRow[] = [];
  @State month: string = '';
  @State manualMac: string = '';
  @State qrText: string = '';
  @State scanning: boolean = false;
  @State scanHint: string = '';
  // 附近扫描结果：[deviceId, 名称, rssi]
  @State scanList: string[][] = [];
  // 用水会话
  @State inUse: boolean = false;
  @State inUseSn: string = '';
  @State inUseName: string = '';
  @State elapsed: number = 0;
  @State orderNo: string = '';
  @State rateHint: string = '';
  @State lastCost: string = '';

  private link: BleShowerLink = new BleShowerLink();
  private timerId: number = -1;
  private queryState: KlcxQueryState | null = null;

  aboutToAppear(): void {
    QzxyStore.attach(AppState.get().context());
    QzxyApi.syncAuth();
    const a: QzxyAuth | null = QzxyStore.current();
    this.loggedIn = QzxyStore.isLoggedIn();
    if (a !== null) {
      this.accountName = txt(a.name);
      this.phone = a.telephone;
    }
    this.devList = QzxyStore.deviceList();
    this.month = ShowerPage.monthNow();
    if (this.loggedIn) {
      this.loadAll();
    }
  }

  aboutToDisappear(): void {
    if (this.timerId >= 0) {
      clearInterval(this.timerId);
      this.timerId = -1;
    }
    // 但本端不托管后台会话，这里只断开 GATT（不会关阀，水阀仍开着）。
    this.link.disconnect();
  }

  private static monthNow(): string {
    const d: Date = new Date();
    const m: number = d.getMonth() + 1;
    return d.getFullYear().toString() + '-' + (m < 10 ? '0' : '') + m.toString();
  }

  private static shiftMonth(month: string, delta: number): string {
    const y: number = Number.parseInt(month.substring(0, 4), 10);
    const m: number = Number.parseInt(month.substring(5, 7), 10);
    let ny: number = y;
    let nm: number = m + delta;
    if (nm <= 0) {
      nm = 12;
      ny--;
    } else if (nm > 12) {
      nm = 1;
      ny++;
    }
    return ny.toString() + '-' + (nm < 10 ? '0' : '') + nm.toString();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private errText(e: Object): string {
    const err = e as Error;
    return err.message === undefined ? '' : err.message;
  }

  // ── 登录 ──
  private async doLogin(): Promise<void> {
    if (this.busy) {
      return;
    }
    if (this.phone.length !== 11) {
      this.errorText = '请输入 11 位手机号';
      return;
    }
    if (this.loginMode === 0 && this.password.length === 0) {
      this.errorText = '请输入趣智校园密码';
      return;
    }
    if (this.loginMode === 1 && this.smsCode.length === 0) {
      this.errorText = '请输入短信验证码';
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    try {
      let r: QzxyResp;
      if (this.loginMode === 0) {
        r = await QzxyApi.login(this.phone, QzxyMd5.encryptPassword(this.password));
      } else {
        r = await QzxyApi.loginBySms(this.phone, this.smsCode);
      }
      await this.finishLogin(r);
    } catch (e) {
      this.errorText = '登录异常：' + this.errText(e);
      this.busy = false;
    }
  }

  // 登录成功后的落地：同样是 loginCode / userId / accountId / projectId / telephone
  private async finishLogin(r: QzxyResp): Promise<void> {
    if (!r.ok || r.data === null) {
      this.errorText = '登录失败' + (r.msg.length > 0 ? '：' + r.msg : '') + '（账号与趣智校园小程序相同）';
      this.busy = false;
      return;
    }
    const login: QzxyLoginData = r.data as QzxyLoginData;
    const code: string = txt(login.loginCode);
    if (code.length === 0) {
      this.errorText = '登录返回缺少 loginCode，请稍后重试';
      this.busy = false;
      return;
    }
    const ua = login.userAccount;
    const auth: QzxyAuth = {
      loginCode: code,
      userId: login.userId === undefined ? '0' : login.userId.toString(),
      accountId: (ua === undefined || ua.accountId === undefined) ? '0' : ua.accountId.toString(),
      projectId: (ua === undefined || ua.projectId === undefined) ? '0' : ua.projectId.toString(),
      telephone: this.phone,
      name: ua === undefined ? '' : txt(ua.name)
    };
    await QzxyStore.setAuth(AppState.get().context(), auth);
    QzxyApi.syncAuth();
    this.loggedIn = true;
    this.accountName = txt(auth.name);
    this.multiCardBlocked = false;
    this.password = '';
    this.smsCode = '';
    await this.loadAll();
    this.busy = false;
  }

  private async sendCode(): Promise<void> {
    if (this.codeCooldown > 0) {
      return;
    }
    if (this.phone.length !== 11) {
      this.errorText = '请输入 11 位手机号';
      return;
    }
    this.errorText = '';
    this.notice = '';
    try {
      const r: QzxyResp = await QzxyApi.sendSmsCode(this.phone);
      if (!r.ok) {
        this.errorText = '验证码发送失败' + (r.msg.length > 0 ? '：' + r.msg : '');
        return;
      }
      this.notice = '验证码已发送到 ' + this.phone;
      this.codeCooldown = 60;
      this.codeText = '60 秒后重发';
      const id: number = setInterval((): void => {
        this.codeCooldown--;
        if (this.codeCooldown <= 0) {
          this.codeCooldown = 0;
          this.codeText = '获取验证码';
          clearInterval(id);
        } else {
          this.codeText = this.codeCooldown.toString() + ' 秒后重发';
        }
      }, 1000);
    } catch (e) {
      this.errorText = '验证码发送异常：' + this.errText(e);
    }
  }

  private async doLogout(): Promise<void> {
    await QzxyStore.logout(AppState.get().context());
    QzxyApi.syncAuth();
    this.loggedIn = false;
    this.accountName = '';
    this.walletMoney = '';
    this.walletGiven = '';
    this.devList = [];
    this.bills = [];
    this.campusName = '';
    this.campusNo = '';
    this.campusAmount = '';
    this.multiCardBlocked = false;
  }

  private async loadAll(): Promise<void> {
    if (!this.loggedIn) {
      return;
    }
    this.busy = true;
    try {
      await this.loadWallet();
      await this.loadCampus();
      await this.loadBills();
    } catch (e) {
      DiagLog.add('淋浴', '取数失败：' + this.errText(e));
    }
    this.busy = false;
  }

  private async loadWallet(): Promise<void> {
    const r: QzxyResp = await QzxyApi.wallet();
    if (!r.ok || r.data === null) {
      this.notice = '钱包余额读取失败' + (r.msg.length > 0 ? '：' + r.msg : '');
      return;
    }
    const w: QzxyWallet = r.data as QzxyWallet;
    this.walletMoney = moneyText(w.money);
    this.walletGiven = moneyText(w.accountGivenMoney);
  }

  // 趣智把「未开通支付宝多卡通」放在 msg 里返回；命中就切到整页红条，
  // 不再同时叠一条底部错误条。
  private absorbMultiCard(msg: string): boolean {
    if (msg.indexOf('多卡通') < 0) {
      return false;
    }
    this.multiCardBlocked = true;
    this.errorText = '';
    this.notice = '';
    return true;
  }

  private async loadCampus(): Promise<void> {
    const r: QzxyResp = await QzxyApi.campusUserInfo();
    if (!r.ok || r.data === null) {
      return;
    }
    const c: QzxyCampusUser = r.data as QzxyCampusUser;
    this.campusName = txt(c.studentName);
    this.campusNo = txt(c.studentNumber);
    this.campusAmount = moneyText(c.amount);
    // signStatus: 0 = 未签约支付宝多卡通；1 = 已签约。字段缺失时不动，
    // 真遇到拦截还可以靠 /bluetooth/rateOrder 返回的 msg 兜底。
    if (c.signStatus !== undefined) {
      DiagLog.add('淋浴', '校园账户 signStatus=' + c.signStatus.toString());
      if (c.signStatus === 0) {
        this.multiCardBlocked = true;
      } else if (c.signStatus === 1) {
        this.multiCardBlocked = false;
      }
    }
  }

  private async loadBills(): Promise<void> {
    // 传 1 时接口虽然返回 200，但列表为空。
    const r: QzxyResp = await QzxyApi.billList(this.month, 2);
    if (!r.ok || r.data === null) {
      this.bills = [];
      if (r.msg.length > 0) {
        this.notice = '账单读取失败：' + r.msg;
      }
      return;
    }
    const rows: BillRow[] = [];
    const raw: Object = r.data;
    if (Array.isArray(raw)) {
      const list = raw as QzxyBillItem[];
      for (let i: number = 0; i < list.length; i++) {
        const it: QzxyBillItem = list[i];
        const b: QzxyBill | undefined = it.consumeBillDTO;
        if (b === undefined) {
          continue;
        }
        rows.push({
          orderNo: txt(b.orderNo),
          title: b.description === undefined ? '淋浴消费' : txt(b.description),
          date: txt(b.consumeDate),
          money: moneyText(b.consumeMoney)
        });
      }
    }
    this.bills = rows;
  }

  private async changeMonth(delta: number): Promise<void> {
    this.month = ShowerPage.shiftMonth(this.month, delta);
    await this.loadBills();
  }

  // ── 绑定设备 ──
  private async bindByMac(mac: string): Promise<void> {
    const norm: string = KlcxFrame.normalizeMac(mac);
    if (norm.length !== 12) {
      this.errorText = '这台水控没有可用的地址';
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.scanHint = '';
    try {
      const r: QzxyResp = await QzxyApi.deviceByMac(norm);
      if (!r.ok || r.data === null) {
        const msg: string = r.msg;
        const okButEmpty: boolean = msg === '成功' || msg.toLowerCase() === 'success' || msg.length === 0;
        this.errorText = okButEmpty
          ? ('设备库里没有这台水表（MAC ' + norm + '），确认是不是本校的水控')
          : ('未找到该设备：' + msg);
        this.busy = false;
        return;
      }
      const d: QzxyDeviceInfo = r.data as QzxyDeviceInfo;
      const dev: QzxyDevice = {
        deviceId: d.deviceId === undefined ? 0 : d.deviceId,
        snCode: txt(d.snCode),
        macAddress: d.macAddress === undefined ? norm : txt(d.macAddress),
        realMac: txt(d.realMac),
        deviceName: d.deviceName === undefined ? '趣智水控' : txt(d.deviceName),
        bigTypeId: d.bigTypeId === undefined ? 0 : d.bigTypeId,
        smallTypeId: d.smallTypeId === undefined ? 0 : d.smallTypeId,
        bigTypeName: txt(d.bigTypeName),
        smallTypeName: txt(d.smallTypeName),
        isBle: d.isBle === undefined ? true : d.isBle
      };
      if (dev.snCode.length === 0) {
        this.errorText = '设备信息不完整（缺少 snCode），无法开阀';
        this.busy = false;
        return;
      }
      await QzxyStore.upsertDevice(AppState.get().context(), dev);
      this.devList = QzxyStore.deviceList();
      this.manualMac = '';
    } catch (e) {
      this.errorText = '绑定异常：' + this.errText(e);
    }
    this.busy = false;
  }

  // 二维码原文含 "KLCXKJ-Water"（不区分大小写）；取最后一个逗号之后的文本，
  // 去掉冒号、转大写，必须是 12 位 [0-9A-F] 才算合法 MAC，否则视为无效二维码。
  static parseQrMac(raw: string): string {
    const s: string = raw.trim();
    if (s.length === 0) {
      return '';
    }
    const idx: number = s.lastIndexOf(',');
    const tail: string = (idx >= 0 ? s.substring(idx + 1) : s).trim();
    let mac: string = '';
    for (let i: number = 0; i < tail.length; i++) {
      const ch: string = tail.charAt(i);
      if (ch !== ':') {
        mac += ch;
      }
    }
    mac = mac.toUpperCase();
    if (mac.length !== 12) {
      return '';
    }
    for (let i: number = 0; i < 12; i++) {
      const c: number = mac.charCodeAt(i);
      const isDigit: boolean = c >= 48 && c <= 57;
      const isHex: boolean = c >= 65 && c <= 70;
      if (!isDigit && !isHex) {
        return '';
      }
    }
    return mac;
  }

  // 扫码即用：公共浴室隔间多、水表不固定，扫到哪台就连哪台，用完就丢，不写本地设备表。
  private async scanAndUse(): Promise<void> {
    if (this.busy || this.inUse) {
      return;
    }
    this.errorText = '';
    this.scanHint = '';
    this.lastCost = '';
    try {
      const ctx = AppState.get().context() as common.UIAbilityContext;
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.ALL],
        enableMultiMode: false,
        enableAlbum: true
      };
      const res: scanBarcode.ScanResult = await scanBarcode.startScanForResult(ctx, options);
      const raw: string = res.originalValue === undefined ? '' : res.originalValue;
      if (raw.length === 0) {
        this.errorText = '没有识别到二维码内容，请重试';
        return;
      }
      if (raw.includes('KLCXKJ-Water') !== true && raw.includes('klcxkj-water') !== true) {
        this.errorText = '这不是凯路水表的二维码（原文：' + raw + '）';
        return;
      }
      const mac: string = ShowerPage.parseQrMac(raw);
      if (mac.length === 0) {
        this.errorText = '二维码不合法';
        return;
      }
      this.scanHint = '识别到水表 ' + mac + '，正在连接…';
      this.busy = true;
      const norm: string = KlcxFrame.normalizeMac(mac);
      const r: QzxyResp = await QzxyApi.deviceByMac(norm);
      if (!r.ok || r.data === null) {
        this.busy = false;
        this.errorText = '设备库里没有这台水表（MAC ' + norm + '），确认是不是本校的水控';
        return;
      }
      const dev: QzxyDevice = ShowerPage.devFromInfo(r.data as QzxyDeviceInfo, norm);
      this.busy = false;
      if (dev.snCode.length === 0) {
        this.errorText = '设备信息不完整（缺少 snCode），无法开阀';
        return;
      }
      await this.openValve(dev);
    } catch (e) {
      this.busy = false;
      this.errorText = '扫码未完成：' + this.errText(e);
    }
  }

  private static devFromInfo(d: QzxyDeviceInfo, norm: string): QzxyDevice {
    return {
      deviceId: d.deviceId === undefined ? 0 : d.deviceId,
      snCode: txt(d.snCode),
      macAddress: d.macAddress === undefined ? norm : txt(d.macAddress),
      realMac: txt(d.realMac),
      deviceName: d.deviceName === undefined ? '趣智水控' : txt(d.deviceName),
      bigTypeId: d.bigTypeId === undefined ? 0 : d.bigTypeId,
      smallTypeId: d.smallTypeId === undefined ? 0 : d.smallTypeId,
      bigTypeName: txt(d.bigTypeName),
      smallTypeName: txt(d.smallTypeName),
      isBle: d.isBle === undefined ? true : d.isBle
    };
  }

  // 扫码：走系统扫码组件（扫码/从相册选图都支持），拿原文再按上面规则解 MAC
  private async scanQr(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.errorText = '';
    this.scanHint = '';
    try {
      const ctx = AppState.get().context() as common.UIAbilityContext;
      const options: scanBarcode.ScanOptions = {
        scanTypes: [scanCore.ScanType.ALL],
        enableMultiMode: false,
        enableAlbum: true
      };
      const res: scanBarcode.ScanResult = await scanBarcode.startScanForResult(ctx, options);
      const raw: string = res.originalValue === undefined ? '' : res.originalValue;
      if (raw.length === 0) {
        this.errorText = '没有识别到二维码内容，请重试';
        return;
      }
      if (raw.includes('KLCXKJ-Water') !== true && raw.includes('klcxkj-water') !== true) {
        this.errorText = '这不是凯路水表的二维码（原文：' + raw + '）';
        return;
      }
      const mac: string = ShowerPage.parseQrMac(raw);
      if (mac.length === 0) {
        this.errorText = '二维码不合法';
        return;
      }
      this.scanHint = '识别到水表 ' + mac;
      await this.bindByMac(mac);
    } catch (e) {
      this.errorText = '扫码未完成：' + this.errText(e);
    }
  }

  private async bindByQrText(): Promise<void> {
    const raw: string = this.qrText;
    if (raw.trim().length === 0) {
      this.errorText = '请先粘贴水表二维码的内容';
      return;
    }
    const mac: string = ShowerPage.parseQrMac(raw);
    if (mac.length === 0) {
      this.errorText = '二维码里没有水控编号';
      return;
    }
    this.qrText = '';
    await this.bindByMac(mac);
  }

  private async scanNearby(): Promise<void> {
    if (this.scanning) {
      return;
    }
    if (!BleShowerLink.available()) {
      this.scanHint = '本机没有可用的蓝牙';
      return;
    }
    // 扫描前必须先拿到蓝牙运行时权限，否则 startBLEScan 直接 201 Permission denied
    const granted: boolean = await BlePermission.ensure(getContext(this) as common.UIAbilityContext);
    if (!granted) {
      this.scanHint = '需要蓝牙权限才能扫描水控';
      return;
    }
    this.scanning = true;
    this.scanHint = '正在扫描附近水控…';
    this.scanList = [];
    const found: string[][] = await BleShowerLink.scan(6000);
    this.scanning = false;
    if (found.length === 0) {
      this.scanHint = '没有发现设备，靠近水控器再扫描。';
      return;
    }
    this.scanList = found;
    this.scanHint = '发现 ' + found.length.toString() + ' 个设备，点一台绑定';
    for (let i: number = 0; i < found.length; i++) {
      const mac: string = found[i][0];
      const r: QzxyResp = await QzxyApi.deviceByMac(KlcxFrame.normalizeMac(mac));
      if (r.ok && r.data !== null) {
        await this.bindByMac(mac);
        this.scanList = [];
        return;
      }
    }
    this.scanHint = '未找到这台水控';
  }

  // ── 开阀 ──
  private async openValve(dev: QzxyDevice): Promise<void> {
    if (this.inUse) {
      this.errorText = '正在用水，请先结束当前用水';
      return;
    }
    if (this.multiCardBlocked) {
      this.errorText = '请先在支付宝开通多卡通后再用水';
      return;
    }
    const auth: QzxyAuth | null = QzxyStore.current();
    if (auth === null) {
      this.errorText = '登录信息不完整，请重新登录';
      return;
    }
    // 12 位地址同时用于 BLE 连接和费率请求的 macAddress。
    const mac: string = KlcxFrame.normalizeMac(dev.realMac.length > 0 ? dev.realMac : dev.macAddress);
    if (mac.length !== 12) {
      this.errorText = '这台水控没有可用的地址';
      return;
    }
    if (this.walletMoney.length === 0) {
      this.errorText = '请先刷新余额';
      return;
    }
    this.busy = true;
    this.errorText = '';
    this.notice = '';
    // 开阀要直连水表，先过蓝牙运行时权限（否则 connect 直接 201 Permission denied）
    const granted: boolean = await BlePermission.ensure(getContext(this) as common.UIAbilityContext);
    if (!granted) {
      this.errorText = '需要蓝牙权限才能连接水控';
      this.busy = false;
      return;
    }
    try {
      // 1. 连接
      const c = await this.link.connect(mac);
      if (!c.ok) {
        this.scanHint = '';
        this.errorText = c.reason.length > 0 ? c.reason : '蓝牙连接失败，请靠近水表后重试';
        this.busy = false;
        return;
      }
      // 已经连上后不再显示「正在连接…」，否则失败提示会被这行旧文案盖住
      this.scanHint = '';
      // 2. 查状态
      const st: KlcxQueryState | null = await this.link.query();
      if (st === null) {
        this.errorText = '设备无响应，请靠近后重试';
        this.link.disconnect();
        this.busy = false;
        return;
      }
      this.queryState = st;
      if (st.state === 3 || st.state === 6) {
        this.errorText = '这台水控有未结算账单（state=' + st.state.toString() + '），请先在趣智校园小程序结清';
        this.link.disconnect();
        this.busy = false;
        return;
      }
      if (st.state !== 0) {
        this.errorText = '设备正在使用中（state=' + st.state.toString() + '）';
        this.link.disconnect();
        this.busy = false;
        return;
      }
      // 3. 向服务端要费率包
      const deviceId: string = dev.deviceId.toString();
      const xfModel: string = '0';
      const randomNumber: string = st.randomNumber.toLowerCase();
      const sign: string = QzxySign.signRateOrder(auth.loginCode, auth.telephone, deviceId,
        xfModel, randomNumber);
      if (sign.length === 0) {
        this.errorText = '设备验证失败，请重新登录';
        this.link.disconnect();
        this.busy = false;
        return;
      }
      const rate: QzxyResp = await QzxyApi.bluetoothRate(deviceId, mac, QzxySign.macType(st.devType, st.a1),
        dev.bigTypeId.toString(), dev.smallTypeId.toString(), st.protocolType, randomNumber,
        xfModel, sign);
      if (!rate.ok || rate.data === null) {
        if (!this.absorbMultiCard(rate.msg)) {
          this.errorText = '获取计费信息失败，请重试' + (rate.msg.length > 0 ? '：' + rate.msg : '');
        }
        this.link.disconnect();
        this.busy = false;
        return;
      }
      const down: QzxyDownRate = rate.data as QzxyDownRate;
      const downHex: string = txt(down.downData);
      const downBytes: number[] | null = KlcxFrame.fromHex(downHex);
      if (downBytes === null) {
        this.errorText = '计费信息获取失败';
        this.link.disconnect();
        this.busy = false;
        return;
      }
      // 4. 下发费率包 = 开阀
      const w: BleCallResult = await this.link.writeRate(downBytes);
      if (!w.ok || !KlcxFrame.isAckOk(w.payload)) {
        this.errorText = '蓝牙开阀失败：' + (w.reason.length > 0 ? w.reason : '设备未确认');
        this.link.disconnect();
        this.busy = false;
        return;
      }
      const rawOrderNo: string = numText(down.orderNo, '');
      const rawLiquidNo: string = numText(down.liquidOrderNo, '');
      this.orderNo = rawOrderNo.length > 0 ? rawOrderNo : rawLiquidNo;
      DiagLog.add('淋浴', '开阀应答 orderNo=' + rawOrderNo + ' liquidOrderNo=' + rawLiquidNo +
        ' perMoney=' + numText(down.perMoney, '') + ' preDeductMoney=' +
        numText(down.preDeductMoney, ''));
      this.rateHint = '';
      this.inUseSn = dev.snCode;
      this.inUseName = dev.deviceName.length > 0 ? dev.deviceName : '水控设备';
      this.inUse = true;
      this.elapsed = 0;
      this.lastCost = '';
      if (this.timerId >= 0) {
        clearInterval(this.timerId);
      }
      this.timerId = setInterval((): void => {
        this.elapsed++;
      }, 1000);
      DiagLog.add('淋浴', '蓝牙开阀成功 orderNo=' + this.orderNo);
    } catch (e) {
      this.errorText = '开阀异常：' + this.errText(e);
      this.link.disconnect();
    }
    this.busy = false;
  }

  // ── 结束用水 ──
  private async closeValve(): Promise<void> {
    if (this.busy) {
      return;
    }
    const auth: QzxyAuth | null = QzxyStore.current();
    if (auth === null) {
      this.errorText = '登录信息不完整，请重新登录';
      return;
    }
    this.busy = true;
    this.errorText = '';
    const sn: string = this.inUseSn;
    const orderNo: string = this.orderNo;
    try {
      if (this.link.isConnected()) {
        // 1. 关阀
        const cv: BleCallResult = await this.link.closeValve();
        if (!cv.ok) {
          this.errorText = '关阀指令未确认（' + (cv.reason.length > 0 ? cv.reason : '设备未应答') + '），请重试';
          this.busy = false;
          return;
        }
        // 2. 抄表取用量
        const col: BleCallResult = await this.link.collect();
        if (col.ok && col.payload.length > 0) {
          DiagLog.add('淋浴', '抄表应答 ' + col.payload.length.toString() + ' 字节，首字节=0x' +
            (col.payload[0] & 0xFF).toString(16));
          if (col.payload.length >= 42 && (col.payload[0] & 0xFF) === 0x80) {
          const xfData: string = KlcxFrame.toHex(col.payload).toLowerCase();
          const st: KlcxQueryState | null = this.queryState;
          const proto: string = st === null ? '' : st.protocolType;
          const rand: string = st === null ? '' : st.randomNumber.toLowerCase();
          const upSign: string = QzxySign.signUpload(auth.loginCode, auth.telephone, xfData);
          DiagLog.add('淋浴', '用量上传 xfData ' + xfData.length.toString() + ' 字符：' +
            (xfData.length > 32 ? xfData.substring(0, 32) : xfData));
          const up: QzxyResp = await QzxyApi.bluetoothUpload(proto, rand, xfData, upSign);
          const code: number = up.errorCode === undefined ? -1 : up.errorCode;
          const uploadOk: boolean = up.ok || code === 0 || code === 206 || code === 209;
          if (!uploadOk) {
            DiagLog.add('淋浴', '用量上传失败：' + up.msg + ' code=' + code.toString());
          } else if (up.data !== null) {
            const ud: QzxyUploadData = up.data as QzxyUploadData;
            const clData: string = txt(ud.clData);
            if (clData.length > 0) {
              const backBytes: number[] | null = await QzxyAes.decryptWriteBack(clData);
              if (backBytes !== null && backBytes.length > 0) {
                const wb: BleCallResult = await this.link.writeBack(backBytes);
                if (!wb.ok) {
                  DiagLog.add('淋浴', '结算写回未确认：' +
                    (wb.reason.length > 0 ? wb.reason : '设备未应答'));
                }
                const qs: KlcxQueryState | null = await this.link.query();
                if (qs !== null) {
                  DiagLog.add('淋浴', '结算写回后设备状态=' + qs.state.toString());
                }
              } else {
                DiagLog.add('淋浴', '结算写回数据解密失败');
              }
            }
          }
          } else {
            DiagLog.add('淋浴', '抄表数据异常，长度不足 42 或首字节不是 0x80，跳过上传');
          }
        }
      } else {
        DiagLog.add('淋浴', '关阀时蓝牙未连接，改走服务端关单');
      }
      // 3. 服务端关单（BLE 关阀失败也要关单，否则会一直挂着占用）
      if (sn.length > 0 && orderNo.length > 0) {
        const close: QzxyResp = await QzxyApi.closeOrder(sn, orderNo);
        if (close.ok) {
          const cost: string = close.data === null ? ''
            : moneyText((close.data as QzxyCloseResult).consumeMoney);
          this.lastCost = cost.length > 0 ? ('本次消费 ¥' + cost) : '订单已结束';
          // 不等它结束就刷新钱包会一直是预扣后的 0.00。
          await ShowerPage.waitForOrderEnd(sn);
        } else {
          this.lastCost = '已关阀，但服务端关单失败' + (close.msg.length > 0 ? '：' + close.msg : '');
        }
      } else {
        this.lastCost = '已关阀（本次没有拿到订单号，未做关单）';
      }
      this.inUse = false;
      this.inUseSn = '';
      this.inUseName = '';
      this.orderNo = '';
      this.rateHint = '';
      if (this.timerId >= 0) {
        clearInterval(this.timerId);
        this.timerId = -1;
      }
      this.link.disconnect();
      await ShowerPage.sleep(800);
      await this.loadWallet();
      await this.loadBills();
    } catch (e) {
      this.errorText = '结束用水异常：' + this.errText(e);
      this.link.disconnect();
    }
    this.busy = false;
  }

  private static async waitForOrderEnd(sn: string): Promise<void> {
    for (let i: number = 0; i < 5; i++) {
      const r: QzxyResp = await QzxyApi.usingOrder(sn, '0');
      if (r.ok) {
        if (r.data === null) {
          return;
        }
        const raw: Object = r.data;
        if (typeof raw === 'boolean') {
          if (!(raw as boolean)) {
            return;
          }
        } else {
          const st: QzxyCloseResult = raw as QzxyCloseResult;
          if (numText(st.orderNo, '').length === 0) {
            return;
          }
        }
      }
      await ShowerPage.sleep(1000);
    }
  }

  private static sleep(ms: number): Promise<void> {
    return new Promise<void>((resolve: () => void): void => {
      setTimeout(resolve, ms);
    });
  }

  private static fmtDur(sec: number): string {
    const m: number = Math.floor(sec / 60);
    const s: number = sec % 60;
    return (m < 10 ? '0' : '') + m.toString() + ':' + (s < 10 ? '0' : '') + s.toString();
  }

  // ── UI ──
  @Builder
  adHeader() {
    Row({ space: 10 }) {
      Text('淋浴')
        .fontSize(28)
        .fontWeight(FontWeight.Bold)
        .fontColor(this.theme().textPrimary)
        .layoutWeight(1)
      Stack() {
        Image($rawfile('icons/refresh.svg'))
          .width(20)
          .height(20)
          .objectFit(ImageFit.Contain)
      }
      .width(46)
      .height(46)
      .borderRadius(23)
      .backgroundColor(this.theme().surfaceAlt)
      .onClick((): void => { this.loadAll(); })
      if (this.loggedIn) {
        Text('退出')
          .fontSize(14)
          .fontColor(this.theme().primary)
          .padding({ left: 18, right: 18, top: 11, bottom: 11 })
          .borderRadius(23)
          .backgroundColor(this.theme().surfaceAlt)
          .onClick((): void => { this.doLogout(); })
      }
    }
    .width('100%')
    .alignItems(VerticalAlign.Center)
    .padding({ left: 20, right: 20, top: 8, bottom: 10 })
  }

  @Builder
  sectionLabel(t: string) {
    Text(t)
      .fontSize(14)
      .fontColor(this.theme().textSecondary)
      .width('100%')
      .padding({ left: 4, top: 4 })
  }

  // 余额卡：深墨绿 + 校徽水印，余额大字暖金色（与一卡通一致，充值入口已按需求去掉）
  @Builder
  balanceCard() {
    Stack({ alignContent: Alignment.End }) {
      Image($rawfile('icons/school_seal.png'))
        .width(150)
        .height(150)
        .objectFit(ImageFit.Contain)
        .opacity(0.18)
        .margin({ right: 6 })
      Column({ space: 8 }) {
        Row() {
          Text('趣智校园余额')
            .fontSize(13)
            .fontColor('#CFE3D6')
            .layoutWeight(1)
        }
        .width('100%')

        Text(this.walletMoney.length > 0 ? ('¥ ' + this.walletMoney) : '¥ —')
          .fontSize(34)
          .fontWeight(FontWeight.Bold)
          .fontColor('#F3D08A')

        Text(this.errorText.length > 0 ? this.errorText
          : (this.walletGiven.length > 0 ? ('赠送余额 ¥' + this.walletGiven) : '余额读取正常'))
          .fontSize(13)
          .fontColor(this.errorText.length > 0 ? '#F0A97F' : '#B9D6C3')
          .maxLines(2)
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
    .borderRadius(20)
    .clip(true)
  }

  @Builder
  cardTitle(t: string, action: string, onAction: () => void) {
    Row() {
      Text(t)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme().textPrimary)
        .layoutWeight(1)
      if (action.length > 0) {
        Text(action)
          .fontSize(12)
          .fontColor(this.theme().primary)
          .onClick((): void => { onAction(); })
      }
    }
    .width('100%')
  }

  @Builder
  line(t: string) {
    Text(t)
      .fontSize(12.5)
      .fontColor(this.theme().textSecondary)
      .width('100%')
  }

  @Builder
  loginCard() {
    Column({ space: 10 }) {
      this.cardTitle('趣智校园账号', '', (): void => {})
      this.line('使用趣智校园账号登录')
      TextInput({ placeholder: '11 位手机号', text: this.phone })
        .type(InputType.PhoneNumber)
        .height(44)
        .fontSize(15)
        .backgroundColor(this.theme().surfaceAlt)
        .borderRadius(10)
        .maxLength(11)
        .onChange((v: string): void => { this.phone = v; })
      Row({ space: 18 }) {
        Text('密码登录')
          .fontSize(13)
          .fontColor(this.loginMode === 0 ? this.theme().primary : this.theme().textSecondary)
          .fontWeight(this.loginMode === 0 ? FontWeight.Medium : FontWeight.Normal)
          .onClick((): void => { this.loginMode = 0; })
        Text('验证码登录')
          .fontSize(13)
          .fontColor(this.loginMode === 1 ? this.theme().primary : this.theme().textSecondary)
          .fontWeight(this.loginMode === 1 ? FontWeight.Medium : FontWeight.Normal)
          .onClick((): void => { this.loginMode = 1; })
      }
      .width('100%')
      if (this.loginMode === 0) {
        TextInput({ placeholder: '趣智校园密码', text: this.password })
          .type(InputType.Password)
          .height(44)
          .fontSize(15)
          .backgroundColor(this.theme().surfaceAlt)
          .borderRadius(10)
          .onChange((v: string): void => { this.password = v; })
      } else {
        Row({ space: 8 }) {
          TextInput({ placeholder: '6 位短信验证码', text: this.smsCode })
            .type(InputType.Number)
            .height(44)
            .fontSize(15)
            .layoutWeight(1)
            .maxLength(6)
            .backgroundColor(this.theme().surfaceAlt)
            .borderRadius(10)
            .onChange((v: string): void => { this.smsCode = v; })
          Button(this.codeText, { type: ButtonType.Capsule })
            .height(44)
            .fontSize(13)
            .enabled(this.codeCooldown === 0)
            .backgroundColor(this.theme().surfaceAlt)
            .fontColor(this.codeCooldown === 0 ? this.theme().primary : this.theme().tabInactive)
            .onClick((): void => { this.sendCode(); })
        }
        .width('100%')
      }
      Button(this.busy ? '登录中…' : '登录', { type: ButtonType.Capsule })
        .width('100%')
        .height(44)
        .enabled(!this.busy)
        .backgroundColor(this.theme().primary)
        .fontColor('#FFFFFF')
        .fontSize(15)
        .onClick((): void => { this.doLogin(); })
      this.line('首次使用请先到趣智校园小程序注册')
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.theme().surface)
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  walletCard() {
    Column({ space: 10 }) {
      this.cardTitle('钱包（只读）', '退出登录', (): void => { this.doLogout(); })
      Row() {
        Column({ space: 2 }) {
          Text(this.walletMoney.length > 0 ? ('¥' + this.walletMoney) : '—')
            .fontSize(26)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
          Text(this.walletGiven.length > 0 ? ('赠送余额 ¥' + this.walletGiven) : '余额')
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
        StatusChip({ text: this.accountName.length > 0 ? this.accountName : '已登录', tone: BadgeTone.Accent })
      }
      .width('100%')
      if (this.campusName.length > 0) {
        this.line('校园账户：' + this.campusName +
          (this.campusNo.length > 0 ? '（' + this.campusNo + '）' : '') +
          (this.campusAmount.length > 0 ? ' · 可用 ¥' + this.campusAmount : ''))
      }
      this.line('充值请到趣智校园小程序')
      Button(this.busy ? '刷新中…' : '刷新余额', { type: ButtonType.Capsule })
        .height(36)
        .fontSize(13)
        .backgroundColor(this.theme().surfaceAlt)
        .fontColor(this.theme().primary)
        .onClick((): void => { this.loadAll(); })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.theme().surface)
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  startCard() {
    Column({ space: 12 }) {
      Text(this.inUse
        ? (this.inUseName.length > 0 ? this.inUseName : '正在用水')
        : '还没有绑定设备')
        .fontSize(17)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.theme().textPrimary)
        .maxLines(2)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
      if (this.inUse) {
        Text('正在用水 · 已用 ' + ShowerPage.fmtDur(this.elapsed))
          .fontSize(13)
          .fontColor(this.theme().textSecondary)
      } else {
        Text('先扫码添加水控')
          .fontSize(13)
          .fontColor(this.theme().textSecondary)
        Text('按实际用量计费')
          .fontSize(13)
          .fontColor(this.theme().textSecondary)
      }
      if (this.inUse) {
        Button(this.busy ? '处理中…' : '结束用水', { type: ButtonType.Capsule })
          .width('100%')
          .height(48)
          .enabled(!this.busy)
          .backgroundColor(this.theme().primary)
          .fontColor('#FFFFFF')
          .fontSize(16)
          .onClick((): void => {
            this.closeValve();
          })
      } else {
        Button(this.busy ? '连接中…' : '扫码', { type: ButtonType.Capsule })
          .width('100%')
          .height(44)
          .enabled(!this.busy)
          .backgroundColor(this.theme().primary)
          .fontColor('#FFFFFF')
          .fontSize(15)
          .onClick((): void => {
            this.scanAndUse();
          })
      }
      if (this.devList.length === 0 && this.scanHint.length > 0) {
        this.line(this.scanHint)
      }
      if (this.lastCost.length > 0) {
        this.line(this.lastCost)
      }
    }
    .width('100%')
    .padding(18)
    .backgroundColor(this.theme().surface)
    .borderRadius(20)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  usingCard() {
    Column({ space: 8 }) {
      Row() {
        Text(this.inUseName.length > 0 ? this.inUseName : '正在用水')
          .fontSize(15)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
        Text(ShowerPage.fmtDur(this.elapsed))
          .fontSize(20)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().primary)
      }
      .width('100%')
      if (this.rateHint.length > 0) {
        this.line(this.rateHint)
      }
      this.line('离开前请点「结束用水」。')
      Button(this.busy ? '处理中…' : '结束用水', { type: ButtonType.Capsule })
        .width('100%')
        .height(44)
        .enabled(!this.busy)
        .backgroundColor(this.theme().primary)
        .fontColor('#FFFFFF')
        .fontSize(15)
        .onClick((): void => { this.closeValve(); })
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.theme().primarySoft)
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  billCard() {
    Column({ space: 14 }) {
      if (this.bills.length === 0) {
        Text('本月还没有消费记录')
          .fontSize(14)
          .fontColor(this.theme().textSecondary)
      } else {
        Row() {
          Text('‹ 上一月')
            .fontSize(13)
            .fontColor(this.theme().primary)
            .onClick((): void => { this.changeMonth(-1); })
          Text(this.month)
            .fontSize(14)
            .fontColor(this.theme().textPrimary)
            .layoutWeight(1)
            .textAlign(TextAlign.Center)
          Text('下一月 ›')
            .fontSize(13)
            .fontColor(this.theme().primary)
            .onClick((): void => { this.changeMonth(1); })
        }
        .width('100%')
        ForEach(this.bills, (b: BillRow): void => {
          Row() {
            Column({ space: 3 }) {
              Text(b.title)
                .fontSize(15)
                .fontColor(this.theme().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text(b.date)
                .fontSize(12)
                .fontColor(this.theme().textSecondary)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Text(b.money.length > 0 ? ('¥' + b.money) : '—')
              .fontSize(15)
              .fontColor(this.theme().textPrimary)
          }
          .width('100%')
        }, (b: BillRow): string => b.orderNo + b.date)
      }
      // 全部账单：整行可点（先把当前月份账单拉全）
      Row() {
        Text('全部账单')
          .fontSize(16)
          .fontColor(this.theme().textPrimary)
          .layoutWeight(1)
        Text('›').fontSize(18).fontColor(this.theme().tabInactive)
      }
      .width('100%')
      .padding({ top: 6 })
      .onClick((): void => { this.loadBills(); })
    }
    .width('100%')
    .padding(18)
    .backgroundColor(this.theme().surface)
    .borderRadius(20)
    .alignItems(HorizontalAlign.Start)
  }

  // 设备：下面是设备信息
  @Builder
  devicesCard() {
    Column({ space: 10 }) {
      if (this.devList.length > 0) {
        ForEach(this.devList, (dev: QzxyDevice): void => {
          Row({ space: 8 }) {
            Column({ space: 3 }) {
              Text(dev.deviceName)
                .fontSize(15)
                .fontColor(this.theme().textPrimary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
              Text((dev.snCode.length > 0 ? dev.snCode : dev.macAddress) +
                (dev.smallTypeName.length > 0 ? ' · ' + dev.smallTypeName : ''))
                .fontSize(12)
                .fontColor(this.theme().textSecondary)
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
        }, (dev: QzxyDevice): string => dev.snCode + dev.macAddress)
      } else {
        Text('还没有绑定设备，先扫码添加水控')
          .fontSize(13)
          .fontColor(this.theme().textSecondary)
      }
      if (this.scanHint.length > 0) {
        this.line(this.scanHint)
      }
    }
    .width('100%')
    .padding(18)
    .backgroundColor(this.theme().surface)
    .borderRadius(20)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  multiCardBar() {
    Row({ space: 8 }) {
      Text('●').fontSize(10).fontColor('#C0453C')
      Text('未开通多卡通,不允许使用')
        .fontSize(13)
        .fontColor(this.isDark ? '#F08A80' : '#C0453C')
        .layoutWeight(1)
        .maxLines(2)
      Text('知道了')
        .fontSize(14)
        .fontColor(this.theme().primary)
        .onClick((): void => {
          this.multiCardBlocked = false;
        })
    }
    .width('100%')
    .padding({ left: 16, right: 16, top: 14, bottom: 14 })
    .backgroundColor(this.isDark ? 'rgba(192,69,60,0.18)' : '#FCE8E8')
    .borderRadius(16)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  errorBar() {
    Row({ space: 8 }) {
      Text('●').fontSize(10).fontColor('#C0453C')
      Text(this.errorText)
        .fontSize(13)
        .fontColor(this.theme().textSecondary)
        .layoutWeight(1)
        .maxLines(2)
      Text('重试')
        .fontSize(14)
        .fontColor(this.theme().primary)
        .onClick((): void => {
          this.errorText = '';
          this.loadAll();
        })
    }
    .width('100%')
    .padding({ left: 18, right: 18, top: 14, bottom: 14 })
    .backgroundColor(this.theme().surfaceAlt)
    .borderRadius(16)
    .alignItems(VerticalAlign.Center)
  }
  build() {
    GlassPage({
      underBar: false,
      title: '淋浴',
      actionLabel: this.loggedIn ? '退出' : '',
      onAction: (): void => { this.doLogout(); },
      pullEnabled: true,
      pull: (done: () => void): void => {
        this.loadAll().then((): void => { done(); }).catch((): void => { done(); });
      }
    }) {
      Scroll() {
        Column({ space: 14 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
          if (!this.loggedIn) {
            this.loginCard()
          } else {
            if (this.multiCardBlocked) {
              this.multiCardBar()
            }
            this.balanceCard()
            this.sectionLabel('开始用水')
            this.startCard()
            this.sectionLabel('最近消费')
            this.billCard()
          }
          if (this.errorText.length > 0) {
            this.errorBar()
          } else if (this.notice.length > 0) {
            Text(this.notice)
              .fontSize(12.5)
              .fontColor(this.theme().textSecondary)
              .width('100%')
              .padding({ left: 4 })
          }
        }
        .width('100%')
        .padding({ left: 20, right: 20, bottom: 28 })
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
      .width('100%')
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .backgroundColor(this.theme().bg)
    }
  }
}
