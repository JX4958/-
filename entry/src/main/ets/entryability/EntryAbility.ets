import { AbilityConstant, UIAbility, Want, Configuration, ConfigurationConstant, bundleManager } from '@kit.AbilityKit';
import { hilog } from '@kit.PerformanceAnalysisKit';
import { window } from '@kit.ArkUI';
import { Theme } from '../common/ThemeModel';
import { Prefs } from '../common/Prefs';
import { ThemeRuntime } from '../common/ThemeRuntime';
import { CardData } from '../common/CardData';
import { TabLayout } from '../common/TabLayout';

/**
 * 应用入口：初始化主题、窗口全屏与系统栏配色，并处理桌面卡片跳转。
 */
export default class EntryAbility extends UIAbility {
  private mainWindow: window.Window | null = null;
  // 桌面备用图标只在系统深浅色变化时切换
  private lastIconDark: boolean | null = null;

  onCreate(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    hilog.info(0x0000, 'ScnuJw', '%{public}s', 'EntryAbility onCreate');
    // 首帧前同步读取主题设置
    Prefs.attachSync(this.context);
    this.syncSystemIcon(this.systemDark());
    // 同步应用 colorMode，保证系统材质与页面配色一致
    ThemeRuntime.applyColorMode(this.context, Prefs.getString(Prefs.THEME_MODE, Prefs.THEME_SYSTEM));
    // 预建路由键和顶部偏移，避免首帧读取不到
    AppStorage.setOrCreate<string>('navRoute', '');
    AppStorage.setOrCreate<number>('topPad', 0);
    this.applyWantTab(want);
  }

  // 桌面卡片跳转：按 TabLayout 反查课表页签下标
  private applyWantTab(want: Want): void {
    try {
      const p: Record<string, Object> | undefined = want.parameters;
      if (p === undefined || p === null) {
        return;
      }
      const tab: Object | undefined = p['tab'];
      if (typeof tab !== 'string' || (tab as string) !== 'schedule') {
        return;
      }
      const idx: number = TabLayout.indexOf('schedule');
      AppStorage.setOrCreate<number>('tabIndex', idx);
      AppStorage.set<number>('tabIndex', idx);
      // 清空子页路由，并通知课表页收起详情
      AppStorage.set<string>('navRoute', '');
      const base: Object | undefined = AppStorage.get<number>('scheduleFocus');
      const next: number = typeof base === 'number' ? (base as number) + 1 : 1;
      AppStorage.setOrCreate<number>('scheduleFocus', next);
      AppStorage.set<number>('scheduleFocus', next);
    } catch (e) {
      hilog.error(0x0000, 'ScnuJw', 'applyWantTab failed: %{public}s', JSON.stringify(e));
    }
  }

  // 应用已在后台时点卡片走 onNewWant，同样要切到课表页
  onNewWant(want: Want, launchParam: AbilityConstant.LaunchParam): void {
    this.applyWantTab(want);
  }

  onDestroy(): void {
    hilog.info(0x0000, 'ScnuJw', '%{public}s', 'EntryAbility onDestroy');
  }

  // 系统配置变化时刷新主题和系统栏
  onConfigurationUpdate(newConfig: Configuration): void {
    const systemDark: boolean = newConfig.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    this.syncSystemIcon(systemDark);
    const isDark: boolean = Prefs.resolveDark(systemDark);
    AppStorage.set('isDark', isDark);
    this.applyBars(isDark);
    if (this.mainWindow !== null) {
      this.mainWindow.setWindowBackgroundColor(Theme.of(isDark).bg);
    }
  }

  onWindowStageCreate(windowStage: window.WindowStage): void {
    try {
      this.mainWindow = windowStage.getMainWindowSync();
      // 读取真实系统配色，保证「跟随系统」在深色系统上首帧正确
      const initialDark: boolean = Prefs.resolveDark(this.systemDark());
      this.mainWindow.setWindowBackgroundColor(Theme.of(initialDark).bg);
      this.mainWindow.setWindowLayoutFullScreen(true)
        .then((): void => {
          AppStorage.setOrCreate('isDark', initialDark);
          this.applyBars(initialDark);
          // 再兜一层：部分系统版本只认这个新接口，不认上面的 setWindowLayoutFullScreen。
          try {
            this.mainWindow?.setImmersiveModeEnabledState(true);
          } catch (e) {
            hilog.error(0x0000, 'ScnuJw', 'setImmersiveModeEnabledState failed');
          }
          this.logImmersive('after-fullscreen');
        })
        .catch((err: BusinessError): void => {
          hilog.error(0x0000, 'ScnuJw', 'setWindowLayoutFullScreen failed: %{public}s', JSON.stringify(err));
          AppStorage.setOrCreate('isDark', initialDark);
        });
    } catch (e) {
      AppStorage.setOrCreate('isDark', Prefs.resolveDark(this.systemDark()));
    }

    windowStage.loadContent('pages/Index', (err: BusinessError): void => {
      if (err.code) {
        hilog.error(0x0000, 'ScnuJw', 'loadContent failed: %{public}d', err.code);
        return;
      }
      hilog.info(0x0000, 'ScnuJw', '%{public}s', 'loadContent succeeded');
      // 系统可能在加载后重置窗口布局，再应用一次全屏
      this.applyFullScreen('after-load');
    });
  }

  onWindowStageDestroy(): void {
    this.mainWindow = null;
  }

  onForeground(): void {
    // 回前台时复检会话，并刷新桌面卡片
    this.syncSystemIcon(this.systemDark());
    CardData.push(this.context.filesDir).catch((): void => {});
  }

  onBackground(): void {
  }

  // 当前系统是否处于深色模式
  private systemDark(): boolean {
    try {
      return this.context.config.colorMode === ConfigurationConstant.ColorMode.COLOR_MODE_DARK;
    } catch (e) {
      return false;
    }
  }

  // 桌面图标跟随系统深浅色：浅色用默认图标，深色切到 app.json5 里配置的 dark 备用图标。
  // API 26 的备用图标由系统 Launcher 刷新，因此只在模式真正变化时调用一次。
  private syncSystemIcon(systemDark: boolean): void {
    if (this.lastIconDark === systemDark) {
      return;
    }
    this.lastIconDark = systemDark;
    try {
      bundleManager.setAlternateIcon(systemDark ? 'dark' : '').then((): void => {
        hilog.info(0x0000, 'ScnuJw', 'desktop icon switched, dark=%{public}s', String(systemDark));
      }).catch((err: BusinessError): void => {
        this.lastIconDark = null;
        hilog.error(0x0000, 'ScnuJw', 'setAlternateIcon failed: %{public}s', JSON.stringify(err));
      });
    } catch (e) {
      this.lastIconDark = null;
      hilog.error(0x0000, 'ScnuJw', 'setAlternateIcon exception: %{public}s', JSON.stringify(e));
    }
  }

  // 全屏布局单独抽出来，便于在 loadContent 之后、回到前台时重复施加。
  private applyFullScreen(tag: string): void {
    if (this.mainWindow === null) {
      return;
    }
    const w = this.mainWindow;
    const isDark: boolean = Prefs.resolveDark(this.systemDark());
    w.setWindowLayoutFullScreen(true)
      .then((): void => {
        this.applyBars(isDark);
        this.logImmersive(tag);
      })
      .catch((err: BusinessError): void => {
        hilog.error(0x0000, 'ScnuJw', 'fullscreen(%{public}s) failed: %{public}s',
          tag, JSON.stringify(err));
      });
  }

  private logImmersive(tag: string): void {
    if (this.mainWindow === null) {
      return;
    }
    try {
      const on: boolean = this.mainWindow.getImmersiveModeEnabledState();
      hilog.info(0x0000, 'ScnuJw', 'immersive=%{public}s at %{public}s', String(on), tag);
      AppStorage.setOrCreate<boolean>('immersiveOn', on);
    } catch (e) {
      hilog.error(0x0000, 'ScnuJw', 'immersive query failed at %{public}s', tag);
    }
  }

  // 让系统导航栏 / 状态栏与 App 表面同色，达成沉浸「光感」无缝融合。
  private applyBars(isDark: boolean): void {
    if (this.mainWindow === null) {
      return;
    }
    const t = Theme.of(isDark);
    this.mainWindow.setWindowSystemBarProperties({
      // 状态栏必须全透明：页头的模糊带要连到状态栏，中间不能有一块实色背板
      statusBarColor: '#00000000',
      statusBarContentColor: t.statusContent,
      navigationBarColor: t.navBar,
      navigationBarContentColor: t.navContent
    }).catch((): void => {});
  }
}
