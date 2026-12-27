import { Theme } from './ThemeModel';

// 半透明页面底色与轻模糊参数。
export class Frost {
  private static tint(hex: string, alpha: string): string {
    const raw: string = hex.startsWith('#') ? hex.substring(1) : hex;
    const rgb: string = raw.length === 8 ? raw.substring(2) : raw;
    return '#' + alpha + rgb;
  }

  // 悬浮页头底色：43%（深色 50%）半透明主题色 + 独立 backdropBlur，不用 backgroundEffect 叠色压糊
  static barBg(isDark: boolean): string {
    return Frost.tint(Theme.of(isDark).bg, isDark ? '80' : '6E');
  }

  static barBgZero(isDark: boolean): string {
    return Frost.tint(Theme.of(isDark).bg, '00');
  }

  static effect(isDark: boolean): BackgroundEffectOptions {
    const o: BackgroundEffectOptions = {
      radius: 14,
      saturation: 1.15,
      color: Frost.barBg(isDark)
    };
    return o;
  }

  static none(): BackgroundEffectOptions {
    const o: BackgroundEffectOptions = {
      radius: 0,
      saturation: 1,
      color: '#00000000'
    };
    return o;
  }

  static glass(isDark: boolean): string {
    return isDark ? '#59FFFFFF' : '#A6FFFFFF';
  }
}
