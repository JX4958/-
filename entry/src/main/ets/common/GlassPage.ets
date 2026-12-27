import { Router } from './Router';
import { Theme } from './ThemeModel';
import { Glass } from './Glass';
import { SafeAreaUtil } from './SafeArea';
import { HdsHeader } from './HdsHeader';
import { HdsNavigation, HdsNavigationTitleMode } from '@kit.UIDesignKit';

/**
 * 统一的沉浸式页面容器。
 * 页头采用华为官方 UI Design Kit（HDS）HdsNavigation 的 GRADIENT_BLUR 空间渐变模糊：
 * 内容可穿透到页头与状态栏下方，模糊强度与浅色薄纱向下柔和衰减，没有整框磨砂分界。
 */
@Component
export struct GlassPage {
  @StorageLink('isDark') isDark: boolean = false;
  @Prop title: string = '';
  @Prop subtitle: string = '';
  @Prop showBack: boolean = true;
  @Prop underBar: boolean = false;
  @StorageLink('topPad') topPadPx: number = 0;

  @Prop actionLabel: string = '';
  @Prop actionIcon: string = '';
  @Prop actionEnabled: boolean = true;
  @Prop secondLabel: string = '';
  @Prop secondIcon: string = '';
  @Prop secondGlyph: string = '';
  @Prop thirdGlyph: string = '';
  @Prop fourthGlyph: string = '';
  @Prop fourthIcon: string = '';
  @Prop extraLabel: string = '';
  @Prop actionFilled: boolean = false;
  @Prop thirdLabel: string = '';
  @Prop thirdIcon: string = '';
  @Prop lightBar: boolean = false;

  @Prop pullEnabled: boolean = false;
  // fixedHead = true：内容视口固定在标题栏下方（适用于 Web 网页、静态短卡、顶部带固定搜索框/Tab 的页），
  // 不随上滑穿透进页头模糊区，但顶部留白走紧凑公式（不再含额外 32vp 死空白）。
  // fixedHead = false（默认）：内容视口铺满全屏，由内部 Scroll/List 的 contentStartOffset(glassBarSpace) 让静止首内容落在标题栏下沿下方，
  // 上滑时内容滚入页头渐变模糊柔和消散。
  @Prop fixedHead: boolean = false;

  @State pulling: boolean = false;
  @State pullOffset: number = 0;
  @State @Watch('onBarTopChange') statusBarH: number = 36;
  @StorageLink('edgeSquash') edgeSquash: number = 1;

  pull: (done: () => void) => void = (done: () => void): void => { done(); };
  onBack: () => void = (): void => { Router.back(); };
  onAction: () => void = (): void => {};
  onSecond: () => void = (): void => {};
  onExtra: () => void = (): void => {};
  onThird: () => void = (): void => {};
  onFourth: () => void = (): void => {};
  @BuilderParam body: () => void = this.emptyBody;

  @Builder
  emptyBody() {
  }

  @Builder
  emptyPullSlot() {
    // 空自定义 builder：替代系统默认圆环（避免它在状态栏挖孔下方画出被模糊的圆团），实际转圈由外层 Stack 浮层绘制
    Row()
      .width('100%')
      .height(1)
      .opacity(0)
  }

  private spinnerTopVp(): number {
    // 模糊消散线实测在 y≈380px（约 108vp），转圈中心放在 topPad + 72vp（约 y≈425px）的干净正文区
    return this.topPadVp() + 72;
  }

  private spinnerVisible(): boolean {
    return this.pulling || (this.pullEnabled && !this.fixedHead && this.pullOffset > 4);
  }

  private spinnerOpacity(): number {
    if (this.pulling) {
      return 1;
    }
    return Math.min(1, Math.max(0, (this.pullOffset - 4) / 48));
  }

  aboutToAppear(): void {
    // topPad 在 AppStorage 里实际是 vp（SafeAreaUtil 做过 px2vp），这里直接读真实状态栏高度（vp）
    AppStorage.setOrCreate('glassBarSpace', this.bodyTopPad());
    const ctx: Context = getContext(this) as Context;
    SafeAreaUtil.read(ctx, (statusH: number): void => {
      if (statusH > 0) {
        this.statusBarH = statusH;
      }
    });
    AppStorage.setOrCreate('glassBarSpace', this.bodyTopPad());
  }

  private onBarTopChange(): void {
    AppStorage.setOrCreate('glassBarSpace', this.bodyTopPad());
  }

  headerHeight(): number {
    return HdsHeader.BAR_H;
  }

  fadeH(): number {
    return HdsHeader.FADE_H;
  }

  bodyTopPad(): number {
    // 静止首内容起点：标题行底（topPad + 56vp）再往下 14vp 呼吸间距，刚好落在模糊消散线之下
    return this.topPadVp() + this.headerHeight() + 14;
  }

  topPadVp(): number {
    return this.statusBarH > 0 ? this.statusBarH : Math.max(this.topPadPx, 36);
  }

  titleColor(): string {
    return this.lightBar ? '#141A16' : Theme.of(this.isDark).textPrimary;
  }

  subColor(): string {
    return this.lightBar ? '#5F6B62' : Theme.of(this.isDark).textSecondary;
  }

  iconColor(): string {
    return Theme.of(this.isDark).primary;
  }

  btnDark(): boolean {
    return this.lightBar ? false : this.isDark;
  }

  @Builder
  circleButton(icon: string, glyph: string, onTap: () => void) {
    Stack() {
      if (glyph.length > 0) {
        Text(glyph)
          .fontSize(20)
          .fontColor(this.iconColor())
      } else {
        Image($rawfile('icons/' + icon + '.svg'))
          .width(19)
          .height(19)
          .fillColor(this.iconColor())
          .objectFit(ImageFit.Contain)
      }
    }
    .width(38)
    .height(38)
    .borderRadius(19)
    .clip(true)
    .backgroundColor(Color.Transparent)
    .systemMaterial(Glass.button(this.btnDark()))
    .onClick((): void => { onTap(); })
  }

  @Builder
  pillButton(label: string, enabled: boolean, onTap: () => void) {
    Stack() {
      Text(label)
        .fontSize(14)
        .fontColor(enabled ? Theme.of(this.isDark).primary : Theme.of(this.isDark).tabInactive)
        .padding({ left: 18, right: 18, top: 9, bottom: 9 })
    }
    .height(36)
    .borderRadius(18)
    .clip(true)
    .backgroundColor(Color.Transparent)
    .systemMaterial(Glass.button(this.btnDark()))
    .onClick((): void => { if (enabled) { onTap(); } })
  }

  // 放进 HDS stackBuilder 的标题内容：高度对齐 MINI 行（56vp），位置交给官方标题栏布局
  @Builder
  barContent() {
    Row() {
      if (this.showBack) {
        Stack() {
          SymbolGlyph($r('sys.symbol.chevron_left'))
            .fontSize(19)
            .fontColor([this.titleColor()])
        }
        .width(38)
        .height(38)
        .borderRadius(19)
        .clip(true)
        .backgroundColor(Color.Transparent)
        .systemMaterial(Glass.button(this.btnDark()))
        .margin({ left: 2, right: 8 })
        .onClick((): void => { this.onBack(); })
      } else {
        Blank().width(8)
      }

      if (this.subtitle.length > 0) {
        Column({ space: 1 }) {
          Text(this.title)
            .fontSize(25)
            .fontWeight(FontWeight.Bold)
            .fontColor(this.titleColor())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
          Text(this.subtitle)
            .fontSize(12.5)
            .fontColor(this.subColor())
            .maxLines(1)
            .textOverflow({ overflow: TextOverflow.Ellipsis })
        }
        .alignItems(HorizontalAlign.Start)
        .layoutWeight(1)
      } else {
        Text(this.title)
          .fontSize(25)
          .fontWeight(FontWeight.Bold)
          .fontColor(this.titleColor())
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
      }

      Row({ space: 8 }) {
        if (this.secondGlyph.length > 0) {
          this.circleButton('', this.secondGlyph, (): void => { this.onSecond(); })
        } else if (this.secondIcon.length > 0) {
          this.circleButton(this.secondIcon, '', (): void => { this.onSecond(); })
        } else if (this.secondLabel.length > 0) {
          this.pillButton(this.secondLabel, true, (): void => { this.onSecond(); })
        }
        if (this.extraLabel.length > 0) {
          this.pillButton(this.extraLabel, true, (): void => { this.onExtra(); })
        }
        if (this.actionIcon.length > 0) {
          if (this.actionIcon === 'refresh') {
            this.circleButton('', '↻', (): void => { if (this.actionEnabled) { this.onAction(); } })
          } else {
            this.circleButton(this.actionIcon, '', (): void => { if (this.actionEnabled) { this.onAction(); } })
          }
        } else if (this.actionLabel.length > 0) {
          if (this.actionLabel === '刷新' || this.actionLabel === '重试') {
            this.circleButton('', '↻', (): void => { if (this.actionEnabled) { this.onAction(); } })
          } else if (this.actionFilled) {
            Text(this.actionLabel)
              .fontSize(14)
              .fontColor('#FFFFFF')
              .padding({ left: 18, right: 18 })
              .height(36)
              .borderRadius(18)
              .clip(true)
              .backgroundColor(Theme.of(this.isDark).primary)
              .onClick((): void => { if (this.actionEnabled) { this.onAction(); } })
          } else {
            this.pillButton(this.actionLabel, this.actionEnabled, (): void => { this.onAction(); })
          }
        }
        if (this.thirdGlyph.length > 0) {
          this.circleButton('', this.thirdGlyph, (): void => { this.onThird(); })
        } else if (this.thirdIcon.length > 0) {
          this.circleButton(this.thirdIcon, '', (): void => { this.onThird(); })
        } else if (this.thirdLabel.length > 0) {
          this.pillButton(this.thirdLabel, true, (): void => { this.onThird(); })
        }
        if (this.fourthGlyph.length > 0) {
          this.circleButton('', this.fourthGlyph, (): void => { this.onFourth(); })
        } else if (this.fourthIcon.length > 0) {
          this.circleButton(this.fourthIcon, '', (): void => { this.onFourth(); })
        }
      }
    }
    .width('100%')
    .height(HdsHeader.BAR_H)
    .padding({ left: 12, right: 16 })
    .alignItems(VerticalAlign.Center)
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Navigation() {
        NavDestination() {
          HdsNavigation() {
            Column() {
              if (this.pullEnabled && this.fixedHead) {
                // 固定留白 + 下拉刷新（如带固定 Tab 的身份码页）：Refresh 顶边已在标题栏下方，系统默认圆环落在正文区
                Column() {
                  Refresh({ refreshing: $$this.pulling }) {
                    Column() {
                      this.body()
                    }
                    .width('100%')
                    .height('100%')
                    .scale({ y: this.edgeSquash, centerX: '50%', centerY: '0%' })
                  }
                  .width('100%')
                  .height('100%')
                  .refreshOffset(56)
                  .pullDownRatio(0.5)
                  .maxPullDownDistance(96)
                  .onRefreshing((): void => {
                    this.pulling = true;
                    this.pull((): void => { this.pulling = false; });
                  })
                }
                .width('100%')
                .height('100%')
                .padding({ top: this.bodyTopPad() })
              } else if (this.pullEnabled) {
                // 全屏穿透 + 下拉刷新：Refresh 不设自定义 builder（原生 translate 跟手动画），
                // 转圈由外层 Stack 浮层按 onOffsetChange 距离渐显、固定在模糊消散线下方 y≈425px 处。
                Refresh({ refreshing: $$this.pulling, builder: this.emptyPullSlot }) {
                  Column() {
                    this.body()
                  }
                  .width('100%')
                  .height('100%')
                  .scale({ y: this.edgeSquash, centerX: '50%', centerY: '0%' })
                }
                .width('100%')
                .height('100%')
                .refreshOffset(80)
                .pullDownRatio(0.65)
                .maxPullDownDistance(120)
                .onOffsetChange((offset: number): void => {
                  this.pullOffset = offset;
                })
                .onRefreshing((): void => {
                  this.pulling = true;
                  this.pull((): void => {
                    this.pulling = false;
                    this.pullOffset = 0;
                  });
                })
              } else {
                Column() {
                  this.body()
                }
                .width('100%')
                .height('100%')
                .padding({ top: (this.underBar || !this.fixedHead) ? 0 : this.bodyTopPad() })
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
          .titleBar(HdsHeader.options(this.isDark, this.titleColor(), this.subColor(),
            (): void => { this.barContent(); }))
          .width('100%')
          .height('100%')
          .backgroundColor(this.lightBar ? '#FFFFFF' : Theme.of(this.isDark).bg)
        }
        .hideTitleBar(true)
        .hideBackButton(true)
        .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
        .onBackPressed((): boolean => { this.onBack(); return true; })
        .hideToolBar(true)
        .backgroundColor(this.lightBar ? '#FFFFFF' : Theme.of(this.isDark).bg)
      }
      .mode(NavigationMode.Stack)
      .hideTitleBar(true)
      .hideToolBar(true)
      .hideBackButton(true)
      .backgroundColor(this.lightBar ? '#FFFFFF' : Theme.of(this.isDark).bg)
      .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP])
      Row() {
        if (this.spinnerVisible()) {
          LoadingProgress()
            .width(30)
            .height(30)
            .color(Theme.of(this.isDark).primary)
            .opacity(this.spinnerOpacity())
        }
      }
      .width('100%')
      .height(44)
      .justifyContent(FlexAlign.Center)
      .alignItems(VerticalAlign.Center)
      .margin({ top: this.spinnerTopVp() - 22 })
      .hitTestBehavior(HitTestMode.None)
    }
  }
}
