import { common, ConfigurationConstant } from '@kit.AbilityKit';
import { window } from '@kit.ArkUI';
import { Theme } from './ThemeModel';
import { Prefs } from './Prefs';

// 主题的运行时入口：判断系统深色、把 isDark 写进 AppStorage、顺手把系统栏/窗口底色一起刷掉。
//
// 于是：选「跟随系统」在深色系统上冷启动仍是浅色；切了模式后系统栏颜色也不会跟着变。
// 现在统一从 UIAbilityContext.config.colorMode 取真实系统值，并在切换后立即重刷系统栏。
export class ThemeRuntime {
  static systemDark(ctx: common.UIAbilityContext): boolean {
    try {
      return ctx.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } catch (e) {
      return false;
    }
  }

  // 把「应用自己的外观选择」同步给应用级配置。
  // 系统材质（底部悬浮页签的玻璃背板）是系统画的，它跟的是应用 colorMode，
  // 系统材质跟随应用 colorMode，需同步设置
  static applyColorMode(ctx: common.UIAbilityContext, mode: string): void {
    try {
      const app = ctx.getApplicationContext();
      if (mode === Prefs.THEME_DARK) {
        app.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_DARK);
      } else if (mode === Prefs.THEME_LIGHT) {
        app.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_LIGHT);
      } else {
        app.setColorMode(ConfigurationConstant.ColorMode.COLOR_MODE_NOT_SET);
      }
    } catch (e) {
      // 拿不到应用上下文就只影响系统材质，不阻塞主题切换
    }
  }

  // 切换模式并立刻生效（页面里调用）
  static async setMode(ctx: common.UIAbilityContext, mode: string): Promise<void> {
    Prefs.setString(Prefs.THEME_MODE, mode);
    ThemeRuntime.applyColorMode(ctx, mode);
    const dark: boolean = Prefs.resolveDark(ThemeRuntime.systemDark(ctx));
    AppStorage.setOrCreate<boolean>('isDark', dark);
    await ThemeRuntime.paintBars(ctx, dark);
  }

  // 只重刷系统栏与窗口底色（例如「跟随系统」时系统切了深浅）
  static async paintBars(ctx: common.UIAbilityContext, dark: boolean): Promise<void> {
    try {
      const w: window.Window = await window.getLastWindow(ctx);
      const t = Theme.of(dark);
      await w.setWindowSystemBarProperties({
        statusBarColor: t.statusBar,
        statusBarContentColor: t.statusContent,
        navigationBarColor: t.navBar,
        navigationBarContentColor: t.navContent
      });
      w.setWindowBackgroundColor(t.bg);
    } catch (e) {
      // 拿不到窗口不影响页面内配色，只是系统栏颜色会慢一拍
    }
  }
}
