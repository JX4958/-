import { webview } from '@kit.ArkWeb';
import { image } from '@kit.ImageKit';
import { generateBarcode, scanCore } from '@kit.ScanKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { Theme } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { DiagLog } from '../common/DiagLog';
import { NoticeBar, StatePanel } from '../common/UiKit';
import { WslApi, WslSession, WslMenuCategory, WslMenuItem } from '../core/wsl/WslApi';
import { QrCode } from '../core/wsl/QrCode';
import { WslBindServer } from '../core/wsl/WslBindServer';
import { GlassPage } from '../common/GlassPage';

// 跳转参数（Router 只承载路由名）
export class WslTarget {
  static url: string = '';
  static title: string = '';
  static inject: boolean = true;
}

// 服务项图标统一使用应用图标集
function wslIconName(n: string): string {
  const t: string = n;
  if (t.indexOf('报修') >= 0) { return 'wrench'; }
  if (t.indexOf('用电') >= 0 || t.indexOf('电费') >= 0) { return 'bolt'; }
  if (t.indexOf('公车') >= 0 || t.indexOf('出行') >= 0) { return 'bus'; }
  if (t.indexOf('监督') >= 0) { return 'check'; }
  if (t.indexOf('座位') >= 0) { return 'seat'; }
  if (t.indexOf('公寓') >= 0 || t.indexOf('住宿') >= 0) { return 'bed'; }
  if (t.indexOf('门禁') >= 0) { return 'door'; }
  if (t.indexOf('巡检') >= 0 || t.indexOf('预警') >= 0) { return 'shield'; }
  if (t.indexOf('医院') >= 0) { return 'hospital'; }
  if (t.indexOf('云印') >= 0 || t.indexOf('打印') >= 0) { return 'printer'; }
  if (t.indexOf('洗衣') >= 0) { return 'washer'; }
  if (t.indexOf('云餐') >= 0 || t.indexOf('餐饮') >= 0) { return 'bowl'; }
  if (t.indexOf('跳蚤') >= 0 || t.indexOf('市场') >= 0 || t.indexOf('商城') >= 0) { return 'shop'; }
  if (t.indexOf('一卡通') >= 0 || t.indexOf('校园卡') >= 0) { return 'card'; }
  // 不能被「卡」这个字误判成校园卡
  if (t.indexOf('热水') >= 0 || t.indexOf('淋浴') >= 0) { return 'shower'; }
  if (t.indexOf('卡') >= 0) { return 'card'; }
  if (t.indexOf('教室') >= 0) { return 'door'; }
  if (t.indexOf('课表') >= 0) { return 'schedule'; }
  if (t.indexOf('校历') >= 0) { return 'calendar'; }
  if (t.indexOf('AI') >= 0 || t.indexOf('狮') >= 0) { return 'cloud'; }
  return 'cloud';
}

// ───────────────────── 川师微生活 · 后勤服务大厅 ─────────────────────
// 原生页面，不是 WebView 壳：目录来自 /api/wap/vcard/menu/list，绑定一次后
// 电费 / 座位 / 报修 / 监督都认这个身份。绑定状态、解绑都在本页完成。
@Component
export struct WslHomePage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State bound: boolean = false;
  @State loading: boolean = false;
  @State err: string = '';
  @State cats: WslMenuCategory[] = [];
  @State userName: string = '';
  @State balance: string = '';

  aboutToAppear(): void {
    this.syncBound();
    // 通知首页 / 我的页刷新绑定状态标签
    AppStorage.setOrCreate('wslTick', Date.now());
    if (this.bound) {
      this.load();
    }
  }

  private syncBound(): void {
    const s: WslSession | null = WslApi.current();
    this.bound = WslApi.isBound();
    this.userName = s === null ? '' : s.userName;
    this.balance = s === null ? '' : WslApi.balanceOf(s.userInfo);
  }

  private async load(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    try {
      this.cats = WslHomePage.groupAsAndroid(await WslApi.fetchMenu());
      if (this.cats.length === 0) {
        this.err = '目录是空的。绑定可能已过期，重新绑定一次再试。';
      }
    } catch (e) {
      this.err = (e instanceof Error) ? e.message : '目录读取失败';
    }
    this.loading = false;
  }

  private static groupAsAndroid(raw: WslMenuCategory[]): WslMenuCategory[] {
    const all: WslMenuItem[] = [];
    for (let i: number = 0; i < raw.length; i++) {
      for (let j: number = 0; j < raw[i].items.length; j++) {
        all.push(raw[i].items[j]);
      }
    }
    const order: string[] = ['报修', '用电', '座位', '监督'];
    const g1: WslMenuItem[] = [];
    for (let k: number = 0; k < order.length; k++) {
      for (let j: number = 0; j < all.length; j++) {
        if (all[j].name.indexOf(order[k]) >= 0 || (order[k] === '用电' && all[j].name.indexOf('电费') >= 0)) {
          g1.push(all[j]);
        }
      }
    }
    const g2: WslMenuItem[] = [];
    const g3: WslMenuItem[] = [];
    for (let j: number = 0; j < all.length; j++) {
      const n: string = all[j].name;
      if (n.indexOf('智能洗衣') >= 0) {
        continue;
      }
      if (n.indexOf('一卡通') >= 0 || n.indexOf('洗衣') >= 0 || n.indexOf('云餐') >= 0 ||
        n.indexOf('餐饮') >= 0 || n.indexOf('跳蚤') >= 0 || n.indexOf('市场') >= 0 ||
        n.indexOf('热水') >= 0 || n.indexOf('淋浴') >= 0) {
        g2.push(all[j]);
      } else if (n.indexOf('教室') >= 0 || n.indexOf('课表') >= 0 || n.indexOf('校历') >= 0) {
        g3.push(all[j]);
      }
    }
    const out: WslMenuCategory[] = [];
    if (g1.length > 0) {
      out.push({ id: 'g-services', name: '智慧服务', items: g1 });
    }
    if (g2.length > 0) {
      out.push({ id: 'g-life', name: '智慧生活', items: g2 });
    }
    if (g3.length > 0) {
      out.push({ id: 'g-class', name: '智慧教室', items: g3 });
    }
    return out;
  }

  private openItem(item: WslMenuItem): void {
    if (item.name.indexOf('监督') >= 0) {
      Router.push('wsl_sup');
      return;
    }
    if (item.name.indexOf('智能用电') >= 0 || item.name.indexOf('电费') >= 0) {
      Router.push('electricity');
      return;
    }
    if (item.name.indexOf('报修') >= 0) {
      Router.push('repair');
      return;
    }
    // 座位预约：原生自习室预约（楼栋 → 自习室 → 选座 → 我的预约），不再套 H5
    if (item.name.indexOf('座位') >= 0) {
      Router.push('seat');
      return;
    }
    const url: string = WslApi.itemUrl(item);
    if (url.length === 0) {
      // 微信小程序类入口（app_type=2），H5 容器打不开，别假装能开
      this.err = '「' + item.name + '」是微信小程序，需要在微信「川师微生活」里打开。';
      return;
    }
    WslTarget.title = item.name;
    WslTarget.url = url;
    WslTarget.inject = true;
    Router.push('wsl_web');
  }

  private openSite(): void {
    WslTarget.title = '川师微生活 网页版';
    WslTarget.url = 'https://saas-wap.sicnu.edu.cn/';
    WslTarget.inject = true;
    Router.push('wsl_web');
  }

  // 菜单里找「座位预约」这个入口，找不到就退回网页版
  private seatItem(): WslMenuItem | null {
    for (let i: number = 0; i < this.cats.length; i++) {
      const items: WslMenuItem[] = this.cats[i].items;
      for (let k: number = 0; k < items.length; k++) {
        if (items[k].name.indexOf('座位预约') >= 0) {
          return items[k];
        }
      }
    }
    return null;
  }

  private goSeat(): void {
    const it: WslMenuItem | null = this.seatItem();
    if (it !== null) {
      this.openItem(it);
    } else {
      this.openSite();
    }
  }

  private unbind(): void {
    const ctx: Context = getContext(this) as Context;
    WslApi.unbind(ctx).then((): void => {
      this.cats = [];
      this.syncBound();
      AppStorage.setOrCreate('wslTick', Date.now());
    });
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '川师微生活',
      subtitle: '后勤服务大厅',
      // 未绑定时显示「绑定」，已绑定时显示刷新
      secondLabel: this.bound ? '' : '绑定',
      actionIcon: this.bound ? 'refresh' : '',
      actionEnabled: !this.loading,
      onSecond: (): void => { Router.push('wsl_bind'); },
      onAction: (): void => {
        if (this.bound) {
          this.load();
        } else {
          Router.push('wsl_bind');
        }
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
          // 内容从标题栏下面起排（GlassPage 已让出状态栏 + 标题栏），这里不再补留白
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
          if (!this.bound) {
            Column({ space: 12 }) {
              Text('还没有绑定微生活身份')
                .fontSize(16)
                .fontWeight(FontWeight.Medium)
                .fontColor(Theme.of(this.isDark).textPrimary)
                .width('100%')
              Text('微信扫码授权一次，之后智能用电、座位预约、报修、服务监督都在应用内直接用。')
                .fontSize(12)
                .fontColor(Theme.of(this.isDark).textSecondary)
                .width('100%')
              Button('微信扫码绑定', { type: ButtonType.Capsule })
                .width('100%').height(44)
                .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
                .onClick((): void => { Router.push('wsl_bind'); })
            }
            .width('100%')
            .padding(18)
            .margin({ left: 16, right: 16 })
            .backgroundColor(Theme.of(this.isDark).surface)
            .borderRadius(16)
            .alignItems(HorizontalAlign.Start)
          } else {
          }

          if (this.err.length > 0) {
            NoticeBar({ text: this.err })
          }

          if (this.loading && this.cats.length === 0) {
            Text('正在读取服务目录…')
              .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
              .padding({ left: 20, top: 6 })
          }

          // 分组列表：「智慧服务 5 项」标题 + 一行一项 + 左侧方形图标 + 右侧箭头
          ForEach(this.cats, (c: WslMenuCategory): void => {
            Column({ space: 8 }) {
              Row() {
                Text(c.name)
                  .fontSize(13).fontWeight(FontWeight.Medium)
                  .fontColor(Theme.of(this.isDark).textSecondary)
                  .layoutWeight(1)
                Text(c.items.length + ' 项')
                  .fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
              }
              .width('100%')
              .padding({ left: 4, right: 4 })

              Column() {
                ForEach(c.items, (it: WslMenuItem, idx: number): void => {
                  Row({ space: 12 }) {
                    if (it.name.indexOf('监督') >= 0 && it.logo.length > 0) {
                      Image(it.logo)
                        .width(30)
                        .height(30)
                        .objectFit(ImageFit.Contain)
                    } else {
                      Image($rawfile('icons/' + wslIconName(it.name) + '.svg'))
                        .width(30)
                        .height(30)
                        .objectFit(ImageFit.Contain)
                        .interpolation(ImageInterpolation.High)
                    }
                    Text(it.name)
                      .fontSize(14.5)
                      .fontColor(Theme.of(this.isDark).textPrimary)
                      .layoutWeight(1)
                      .maxLines(1)
                      .textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text('›')
                      .fontSize(18)
                      .fontColor(Theme.of(this.isDark).tabInactive)
                  }
                  .width('100%')
                  .height(54)
                  .onClick((): void => { this.openItem(it); })

                  if (idx < c.items.length - 1) {
                    Divider()
                      .color(Theme.of(this.isDark).divider)
                      .margin({ left: 42 })
                  }
                }, (it: WslMenuItem): string => it.id + it.name)
              }
              .width('100%')
              .padding({ left: 14, right: 14 })
              .backgroundColor(Theme.of(this.isDark).surface)
              .borderRadius(16)
            }
            .width('100%')
            .padding({ left: 16, right: 16 })
          }, (c: WslMenuCategory): string => c.id + c.name)

          if (this.bound) {
            Text('解绑微生活')
              .fontSize(12)
              .fontColor(Theme.of(this.isDark).textSecondary)
              .width('100%')
              .textAlign(TextAlign.Center)
              .padding({ top: 8 })
              .onClick((): void => { this.unbind(); })
          }
        }
        .width('100%')
        .padding({bottom: 24})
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
      .layoutWeight(1)
      .contentEndOffset(124)
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }
}

// 二维码内容是 /api/wechat/auth 链接，frontUrl 指向本机局域网回调端口；
// 微信扫码授权完成后 302 打回手机，code 自动到手并立刻换成微生活身份。
@Component
export struct WslBindPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State phase: number = 0;   // 0 准备 / 1 等扫码 / 2 换身份 / 3 成功 / -1 失败
  @State qr: image.PixelMap | undefined = undefined;
  @State link: string = '';
  @State hint: string = '';
  @State err: string = '';
  @State manual: string = '';
  @State showManual: boolean = false;
  @State busy: boolean = false;
  @State useWebFront: boolean = false;

  aboutToAppear(): void {
    this.begin();
  }

  aboutToDisappear(): void {
    WslBindServer.stop();
  }

  private async begin(): Promise<void> {
    this.phase = 0;
    this.err = '';
    this.hint = '';
    this.qr = undefined;
    this.busy = true;
    this.useWebFront = false;
    // 起本机回调服务；端口全被占时用兜底地址，二维码依然指向 127.0.0.1，
    // 扫出来是白页但地址栏带 code，复制回来照样能绑（不能退回 saas-wap）。
    const front: string = await WslBindServer.start((code: string): Promise<boolean> => {
      return this.consume(code);
    });
    const target: string = front.length > 0 ? front : WslBindServer.fallbackUrl();
    this.link = WslApi.authUrlFor(target);
    this.qr = await this.makeQr(this.link);
    if (front.length === 0) {
      this.showManual = true;
      this.hint = (WslBindServer.lastError().length > 0 ? WslBindServer.lastError() : '无法自动接收回调') +
        '，扫码后请把那条 127.0.0.1 链接复制回来粘贴';
    }
    if (this.qr === undefined) {
      //（WslBindScreen：二维码生成失败，请使用「分享到微信」或「复制链接」）。
      this.showManual = true;
    }
    this.phase = 1;
    this.busy = false;
  }

  // 所以按「完整参数 → 精简参数 → 只给类型」三档降级，并把每次失败原因写进诊断日志。
  // 文本超出自带编码器容量时再退回系统 generateBarcode。
  private async makeQr(text: string): Promise<image.PixelMap | undefined> {
    try {
      const own: image.PixelMap | undefined = await QrCode.pixelMap(text, 6);
      if (own !== undefined) {
        return own;
      }
      DiagLog.add('二维码', '自带编码器容量不足（文本 ' + text.length.toString() + ' 字符），改用系统接口');
    } catch (e) {
      DiagLog.add('二维码', '自带编码器异常：' + WslApi.errText(e));
    }
    const tries: string[] = ['full', 'small'];
    for (let i: number = 0; i < tries.length; i++) {
      try {
        if (i === 0) {
          const a: image.PixelMap = await generateBarcode.createBarcode(text, {
            scanType: scanCore.ScanType.QR_CODE,
            width: 520,
            height: 520,
            margin: 2,
            level: generateBarcode.ErrorCorrectionLevel.LEVEL_M
          });
          return a;
        }
        const b: image.PixelMap = await generateBarcode.createBarcode(text, {
          scanType: scanCore.ScanType.QR_CODE,
          width: 256,
          height: 256
        });
        return b;
      } catch (e) {
        DiagLog.add('二维码', '第 ' + (i + 1).toString() + ' 档失败：' + WslApi.errText(e) +
          ' · 文本长度 ' + text.length.toString());
      }
    }
    this.err = '二维码生成失败，请用下方「复制链接」在微信里打开（或手动粘贴授权码）。';
    return undefined;
  }

  // 扫码回调收到 code 后换身份；返回是否成功，供回调服务决定回哪张网页
  // （成功 =「授权已完成」，失败 =「绑定未完成，授权码没换成身份」）。
  private async consume(code: string): Promise<boolean> {
    if (this.busy) {
      return false;
    }
    this.busy = true;
    this.phase = 2;
    this.err = '';
    const ctx: Context = getContext(this) as Context;
    try {
      const s: WslSession = await WslApi.bindByCode(ctx, code);
      this.phase = 3;
      this.hint = '绑定成功' + (s.userName.length > 0 ? '：' + s.userName : '');
      WslBindServer.stop();
      setTimeout((): void => { Router.back(); }, 700);
      return true;
    } catch (e) {
      this.phase = -1;
      // BusinessError 不是 Error 子类，e.message 可能是空串 —— 用 errText 兜底
      this.err = WslApi.errText(e);
      DiagLog.add('微生活绑定', '换身份失败：' + this.err);
      this.busy = false;
      return false;
    }
  }

  private submitManual(): void {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.phase = 2;
    this.err = '';
    const ctx: Context = getContext(this) as Context;
    WslApi.bind(ctx, this.manual).then((s: WslSession): void => {
      this.phase = 3;
      this.hint = '绑定成功' + (s.userName.length > 0 ? '：' + s.userName : '');
      setTimeout((): void => { Router.back(); }, 700);
    }).catch((e: Error): void => {
      this.phase = -1;
      this.err = WslApi.errText(e);
      this.busy = false;
    });
  }

  private copyLink(): void {
    const data: pasteboard.PasteData = pasteboard.createData(
      pasteboard.MIMETYPE_TEXT_PLAIN, this.link);
    pasteboard.getSystemPasteboard().setData(data).then((): void => {
      this.hint = '链接已复制，可在微信里粘贴打开';
    }).catch((): void => {
      this.hint = '复制失败，可长按上方链接手动选择';
    });
  }

  private phaseText(): string {
    if (this.phase === 2) {
      return '已收到微信授权码，正在换取微生活身份…';
    }
    if (this.phase === 3) {
      return '绑定完成';
    }
    if (this.phase < 0) {
      return '绑定失败';
    }
    if (this.phase === 0) {
      return '正在准备二维码…';
    }
    return '用微信扫一扫，授权后自动完成';
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '绑定川师微生活',
      actionLabel: '换一张',
      actionEnabled: this.phase === 1,
      onAction: (): void => { this.begin(); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
          NoticeBar({
            text: '只保存微生活身份（openid）用于调用学校后勤接口，不接触你的微信账号与密码。'
          })

          // 二维码卡
          Column({ space: 12 }) {
            Text('川师微生活微信授权二维码')
              .fontSize(13).fontWeight(FontWeight.Medium)
              .fontColor(Theme.of(this.isDark).textSecondary)

            Stack() {
              if (this.qr !== undefined) {
                Image(this.qr)
                  .width(200)
                  .height(200)
                  .objectFit(ImageFit.Contain)
                  .borderRadius(8)
              } else {
                Column({ space: 8 }) {
                  if (this.err.length === 0) {
                    LoadingProgress().width(30).height(30).color(Theme.of(this.isDark).primary)
                  } else {
                    Text('二维码不可用').fontSize(12)
                      .fontColor(Theme.of(this.isDark).textSecondary)
                  }
                }
                .width(200).height(200).justifyContent(FlexAlign.Center)
                .backgroundColor(Theme.of(this.isDark).surfaceAlt)
                .borderRadius(8)
              }
            }

            Text(this.phaseText())
              .fontSize(12)
              .fontColor(this.phase === 3 ? Theme.of(this.isDark).primary
                : Theme.of(this.isDark).textSecondary)

            Text('微信「扫一扫」→ 允许授权。授权后微信会跳到一个 127.0.0.1 的页面（多半是空白），' +
              '这是本机回调地址：正常的话本页会自动完成绑定；没自动完成就把那条链接复制回来粘到下面。')
              .fontSize(11)
              .fontColor(Theme.of(this.isDark).tabInactive)
              .textAlign(TextAlign.Center)
              .maxLines(4)
          }
          .width('100%')
          .padding(18)
          .backgroundColor(Theme.of(this.isDark).surface)
          .borderRadius(16)

          if (this.err.length > 0) {
            Text(this.err).fontSize(12).fontColor('#B23A3A').width('100%')
              .padding({ left: 4 })
          }
          if (this.hint.length > 0) {
            Text(this.hint).fontSize(12).fontColor(Theme.of(this.isDark).primary).width('100%')
              .padding({ left: 4 })
          }

          // 兜底：扫码不成（没连 Wi-Fi / 端口被占 / 用另一台手机扫码）时手动粘链接
          Row() {
            Text(this.showManual ? '收起手动绑定' : '扫码不成功？用手动方式')
              .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
            Blank()
            Text(this.showManual ? '收起' : '展开')
              .fontSize(12).fontColor(Theme.of(this.isDark).primary)
          }
          .width('100%')
          .padding({ left: 4, right: 4, top: 6, bottom: 6 })
          .onClick((): void => { this.showManual = !this.showManual; })

          if (this.showManual) {
            Column({ space: 10 }) {
              Text(this.useWebFront
                ? '① 复制下面这条授权链接，在微信里发给「文件传输助手」再点开（或直接粘贴到微信输入框打开）；\n' +
                  '② 微信里允许授权后，会停在 saas-wap 的页面上，这是正常的；\n' +
                  '③ 点右上角「…」复制那个页面的链接（含 code=），整条粘到下面提交。'
                : '① 复制下面这条授权链接，在微信里发给「文件传输助手」再点开（或直接粘贴到微信输入框打开）；\n' +
                  '② 微信里允许授权后，会跳到一个 127.0.0.1 开头的空白页，这是正常的；\n' +
                  '③ 把那条 127.0.0.1 链接（含 code=）整条复制回来，粘到下面提交。')
                .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width('100%')

              Text(this.link.length > 0 ? this.link : WslApi.authUrl())
                .fontSize(10)
                .fontColor(Theme.of(this.isDark).primary)
                .width('100%')
                .padding(12)
                .backgroundColor(Theme.of(this.isDark).surfaceAlt)
                .borderRadius(10)
                .copyOption(CopyOptions.LocalDevice)

              // 本机回调要同网段 + App 在前台，一旦不成立就靠这条「网页版回调」链接：
              // frontUrl 指 saas-wap 首页，微信授权后会落在能复制地址栏的普通页面上。
              Button(this.useWebFront ? '已是网页版回调链接' : '换成网页版回调链接（不用扫码）',
                { type: ButtonType.Capsule })
                .width('100%').height(36)
                .fontSize(12)
                .enabled(!this.useWebFront)
                .backgroundColor(this.useWebFront ? Theme.of(this.isDark).surfaceAlt
                  : Theme.of(this.isDark).primary)
                .fontColor(this.useWebFront ? Theme.of(this.isDark).textSecondary : '#FFFFFF')
                .onClick((): void => {
                  this.useWebFront = true;
                  this.link = WslApi.authUrl();
                  this.hint = '链接已换成网页版回调：在微信里打开并授权后，微信会停在 saas-wap 的页面上，' +
                    '把那个带 code= 的地址整条复制回来粘到下面。';
                })

              Button('复制授权链接', { type: ButtonType.Capsule })
                .width('100%').height(40)
                .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
                .onClick((): void => { this.copyLink(); })

              TextArea({ placeholder: '把微信里最终打开的链接整条粘进来（会自动取 code）' })
                .height(84)
                .fontSize(12)
                .backgroundColor(Theme.of(this.isDark).surfaceAlt)
                .onChange((v: string): void => { this.manual = v; })

              Button(this.busy ? '正在校验…' : '提交绑定', { type: ButtonType.Capsule })
                .width('100%').height(44)
                .enabled(!this.busy && this.manual.trim().length > 0)
                .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
                .onClick((): void => { this.submitManual(); })
            }
            .width('100%')
            .padding(16)
            .backgroundColor(Theme.of(this.isDark).surface)
            .borderRadius(14)
          }
        }
        .width('100%')
        .padding({left: 16, right: 16, bottom: 24})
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
      .layoutWeight(1)
      .contentEndOffset(124)
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }
}

// ───────────────────── 微生活 H5（身份随 URL + 页面上下文一起带进去）─────────────────────
// 三件事，缺一页面就是白的：
//   1. URL 上带 userCode / tenantCode（校外那几个子系统只认这个，见 WslApi.itemUrl）
//   2. document-start 注入 localStorage 五键（saas-wap 启动时只读一次）
//   3. document-end 打排版补丁（页头被 WebView 挤掉后正文白盒会错位）
@Component
export struct WslWebPage {
  @StorageLink('isDark') isDark: boolean = false;
  @State progress: number = 0;
  @State failed: boolean = false;
  @State ready: boolean = false;
  controller: webview.WebviewController = new webview.WebviewController();
  private seed: string = '';
  private patched: number = 0;

  aboutToAppear(): void {
    const s: WslSession | null = WslApi.current();
    if (s !== null && WslTarget.inject) {
      this.seed = WslApi.injectScript(s);
    }
    this.ready = true;
  }

  // 排版补丁：单页应用路由跳转不会触发 onPageEnd，所以每次进度 100 都补一次，
  // 但同一次加载里只补 3 次，避免和页面自己的动画打架。
  private patchLayout(): void {
    if (this.patched > 3) {
      return;
    }
    this.patched++;
    try {
      this.controller.runJavaScript(WslApi.layoutPatchScript());
    } catch (e) {
      // 页面还没建好，忽略
    }
  }

  build() {
    // 进到具体功能（H5）也沿用同一套页头：系统标题栏 + 沉浸光感按钮 + 顶部动态模糊
    GlassPage({
      fixedHead: true,
      title: WslTarget.title.length > 0 ? WslTarget.title : '川师微生活',
      subtitle: '',
      showBack: true,
      // 微生活的功能页也都是白底 H5：内容铺到 y=0、页头转浅色，避免深色色带压在白页上
      underBar: false,
      lightBar: true,
      actionIcon: 'refresh',
      onAction: (): void => {
        this.patched = 0;
        this.controller.refresh();
      },
      secondLabel: '复制',
      onSecond: (): void => {
        const data: pasteboard.PasteData =
          pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, WslTarget.url);
        pasteboard.getSystemPasteboard().setDataSync(data);
        DiagLog.add('微生活H5', '已复制链接');
      }
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {

      if (this.failed) {
        StatePanel({
          title: '页面打不开',
          body: '检查网络后重试。',
          actionLabel: '重试',
          onAction: (): void => {
            this.failed = false;
            this.progress = 0;
            this.patched = 0;
            this.controller.refresh();
          }
        })
      } else {
        Stack() {
          if (this.ready) {
            Web({ src: WslTarget.url, controller: this.controller })
              .width('100%').height('100%')
              .domStorageAccess(true)
              .javaScriptAccess(true)
              .mixedMode(MixedMode.All)
              .fileAccess(false)
              .userAgent('Mozilla/5.0 (Linux; Android 13; PJZ110) AppleWebKit/537.36 (KHTML, like Gecko) ' +
                'Chrome/114.0.0.0 Mobile Safari/537.36 XWEB/1140179 MMWEBSDK/20240301 MicroMessenger/8.0.49')
              // 只能救 saas-wap，外链子系统根本不看 localStorage，而且已经白屏了才刷新
              .javaScriptOnDocumentStart(this.seed.length > 0
                ? [{ script: this.seed, scriptRules: ['*'] }]
                : [])
              .onProgressChange((e: OnProgressChangeEvent): void => {
                this.progress = e.newProgress;
                if (e.newProgress >= 100) {
                  this.patchLayout();
                }
              })
              .onPageEnd((): void => {
                this.progress = 100;
                this.patchLayout();
                DiagLog.add('微生活H5', '已打开 ' + WslTarget.url);
              })
              .onErrorReceive((e: OnErrorReceiveEvent): void => {
                if (e.request.isMainFrame()) {
                  this.failed = true;
                  DiagLog.add('微生活H5失败', e.error.getErrorCode() + ' ' + WslTarget.url);
                }
              })
          }

          if (this.progress < 100) {
            Column() {
              LoadingProgress()
                .width(32).height(32)
                .color(Theme.of(this.isDark).primary)
            }
            .width('100%').height('100%')
            .justifyContent(FlexAlign.Center)
            .hitTestBehavior(HitTestMode.None)
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .width('100%').height('100%').backgroundColor('#FFFFFF')
  }
}
