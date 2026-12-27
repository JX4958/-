import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

// 应用级开关（设置项）的轻量存储：内存缓存保证 build() 能同步读到，
// 写操作异步落 Preferences，重启后还在。
export class Prefs {
  private static p: preferences.Preferences | null = null;
  private static cache: Map<string, boolean> = new Map<string, boolean>();
  private static strings: Map<string, string> = new Map<string, string>();

  // 设置项的默认值集中放这里，避免各处各写一份
  static readonly SHOW_OTHER_WEEK: string = 'showOtherWeek';
  static readonly THEME_MODE: string = 'themeMode';
  static readonly THEME_SYSTEM: string = 'system';
  static readonly THEME_LIGHT: string = 'light';
  static readonly THEME_DARK: string = 'dark';
  // 统一认证登录时间点（登录状态页「票根 · 预计还剩 N 天」用）
  static readonly CAS_LOGIN_AT: string = 'casLoginAt';

  // 同步版：Ability 的 onWindowStageCreate 里必须**在加载页面前**就知道主题模式，
  // 首帧前必须知道主题模式，否则会按默认值渲染
  // getPreferencesSync/getSync 是同步接口，正好满足这个时序。
  static attachSync(ctx: common.Context): void {
    if (Prefs.p !== null) {
      return;
    }
    try {
      Prefs.p = preferences.getPreferencesSync(ctx, { name: 'app_prefs' });
      const v: preferences.ValueType = Prefs.p.getSync(Prefs.SHOW_OTHER_WEEK, true);
      Prefs.cache.set(Prefs.SHOW_OTHER_WEEK, typeof v === 'boolean' ? v as boolean : true);
      const t: preferences.ValueType = Prefs.p.getSync(Prefs.THEME_MODE, Prefs.THEME_SYSTEM);
      Prefs.strings.set(Prefs.THEME_MODE, typeof t === 'string' ? t as string : Prefs.THEME_SYSTEM);
    } catch (e) {
      Prefs.cache.set(Prefs.SHOW_OTHER_WEEK, true);
      Prefs.strings.set(Prefs.THEME_MODE, Prefs.THEME_SYSTEM);
    }
  }

  static async attach(ctx: common.Context): Promise<void> {
    Prefs.attachSync(ctx);
  }

  static getBool(key: string, def: boolean): boolean {
    const v: boolean | undefined = Prefs.cache.get(key);
    if (v !== undefined) {
      return v;
    }
    // 冷启动时 attachSync 只预热了两个设置项，其余键要按需回读，
    // 否则「上次登录的 cookie / 上次读到的身份码」在重启后一律读成空
    const raw: string | undefined = Prefs.readRaw(key);
    if (raw === undefined) {
      return def;
    }
    return raw === 'true';
  }

  static setBool(key: string, value: boolean): void {
    Prefs.cache.set(key, value);
    Prefs.write(key, value);
  }

  static getString(key: string, def: string): string {
    const v: string | undefined = Prefs.strings.get(key);
    if (v !== undefined) {
      return v.length === 0 && def.length > 0 ? def : v;
    }
    const raw: string | undefined = Prefs.readRaw(key);
    return raw === undefined ? def : raw;
  }

  // 缓存里没有就去 Preferences 同步读一次，读到后写回缓存
  private static readRaw(key: string): string | undefined {
    if (Prefs.p === null) {
      return undefined;
    }
    try {
      const v: preferences.ValueType = Prefs.p.getSync(key, '');
      if (typeof v === 'string') {
        Prefs.strings.set(key, v as string);
        return v as string;
      }
      if (typeof v === 'number' || typeof v === 'boolean') {
        const s: string = v.toString();
        Prefs.strings.set(key, s);
        return s;
      }
    } catch (e) {
      return undefined;
    }
    return undefined;
  }

  static setString(key: string, value: string): void {
    Prefs.strings.set(key, value);
    Prefs.write(key, value);
  }

  // 数字一律按字符串落盘：Preferences 的 ValueType 支持 number，但读回来要再判类型，
  // 统一成字符串最省事（时间戳 / 计数这类用途足够）。
  static getNumber(key: string, def: number): number {
    const v: string = Prefs.getString(key, '');
    if (v.length === 0) {
      return def;
    }
    const n: number = Number(v);
    return isNaN(n) ? def : n;
  }

  static setNumber(key: string, value: number): void {
    Prefs.setString(key, value.toString());
  }

  // system → 跟随系统；light / dark → 强制。
  static resolveDark(systemDark: boolean): boolean {
    const mode: string = Prefs.getString(Prefs.THEME_MODE, Prefs.THEME_SYSTEM);
    if (mode === Prefs.THEME_LIGHT) {
      return false;
    }
    if (mode === Prefs.THEME_DARK) {
      return true;
    }
    return systemDark;
  }

  static themeLabel(): string {
    const mode: string = Prefs.getString(Prefs.THEME_MODE, Prefs.THEME_SYSTEM);
    if (mode === Prefs.THEME_LIGHT) {
      return '浅色';
    }
    if (mode === Prefs.THEME_DARK) {
      return '深色';
    }
    return '跟随系统';
  }

  static nextThemeMode(): string {
    const mode: string = Prefs.getString(Prefs.THEME_MODE, Prefs.THEME_SYSTEM);
    if (mode === Prefs.THEME_SYSTEM) {
      return Prefs.THEME_LIGHT;
    }
    if (mode === Prefs.THEME_LIGHT) {
      return Prefs.THEME_DARK;
    }
    return Prefs.THEME_SYSTEM;
  }

  private static write(key: string, value: preferences.ValueType): void {
    const p: preferences.Preferences | null = Prefs.p;
    if (p === null) {
      return;
    }
    p.put(key, value).then((): Promise<void> => p.flush()).catch((): void => {
      // 落盘失败只影响下次启动，不打断交互
    });
  }
}
