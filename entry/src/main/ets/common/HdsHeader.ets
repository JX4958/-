import {
  HdsNavigationTitleBarOptions,
  TitleBarContentOptions,
  TitleBarStyleOptions,
  ScrollEffectType,
  BlurStrategy,
  DividerShowType
} from '@kit.UIDesignKit';
import { LengthMetrics } from '@kit.ArkUI';

/**
 * 华为官方 UI Design Kit（HDS）标题栏空间渐变模糊参数。
 * GRADIENT_BLUR 的模糊强度和蒙层底色沿高度由强到弱渐变、下缘柔和消散（应用市场、图库等官方 App 同款），
 * 不再用整框统一半径的 backdropBlur 磨砂板，也没有底部硬分界或分割线。
 */
export class HdsHeader {
  // HdsNavigationTitleMode.MINI 标题行高度（vp），位于状态栏下方
  static readonly BAR_H: number = 56;
  // maskExtraHeight：模糊蒙层向正文额外延伸的高度（vp），延伸区平滑衰减到透明/清晰。
  // 实测 32vp 会把消散线拉到 y≈460px（官方应用市场参考图消散线在 y≈396px），
  // 调到 14vp 后消散末端约在 y≈397px，首内容紧贴其下起排，静止时紧凑且不被模糊盖到。
  static readonly FADE_H: number = 14;

  private static veil(isDark: boolean): string {
    return isDark ? '#660E1411' : '#59FFFFFF';
  }

  static options(isDark: boolean, titleColor: ResourceColor, subColor: ResourceColor,
    stack: CustomBuilder, bottom?: CustomBuilder, bottomH: number = 0): HdsNavigationTitleBarOptions {
    const content: TitleBarContentOptions = {
      // 标题与按钮由 stackBuilder 自绘，这里 mainTitle 置空，避免系统默认标题叠字
      title: { mainTitle: '' },
      divider: { showType: DividerShowType.OFF },
      stackBuilder: stack
    };
    if (bottom !== undefined && bottomH > 0) {
      content.bottomBuilder = {
        builder: bottom,
        height: bottomH
      };
    }
    const style: TitleBarStyleOptions = {
      // ADAPTIVE 在部分档位会关闭模糊，这里显式强制开启模糊
      blurStrategy: BlurStrategy.ENABLE,
      scrollEffectOpts: {
        // 直接常驻生效渐变模糊，不依赖列表 Scroller 绑定，也不随下拉刷新改变透明度
        enableScrollEffect: false,
        scrollEffectType: ScrollEffectType.GRADIENT_BLUR,
        enableRefreshOffsetChange: false
      },
      originalStyle: {
        backgroundStyle: {
          // GRADIENT_BLUR 下该颜色由系统生成自上而下衰减的线性渐变薄纱
          backgroundColor: HdsHeader.veil(isDark),
          blurRadius: 22,
          maskExtraHeight: HdsHeader.FADE_H
        },
        contentStyle: {
          titleStyle: {
            mainTitleColor: titleColor,
            subTitleColor: subColor
          }
        }
      }
    };
    return {
      padding: { start: LengthMetrics.vp(0), end: LengthMetrics.vp(0) },
      // 标题栏内容（stackBuilder / bottomBuilder）主动避让状态栏，背板仍向上铺满状态栏区域
      avoidLayoutSafeArea: true,
      // 标题栏不占组件级安全区，内容可以铺到标题栏下方穿透
      enableComponentSafeArea: false,
      style: style,
      content: content
    };
  }
}
