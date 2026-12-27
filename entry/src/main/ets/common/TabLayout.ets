import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

// 5 个槽位：首页、我的固定，中间 3 个从下方 6 个页面中选择。
export interface TabOption {
  route: string;
  label: string;
}

export const TAB_OPTIONS: TabOption[] = [
  { route: 'schedule', label: '课表' },
  { route: 'scores', label: '成绩' },
  { route: 'exams', label: '考试' },
  { route: 'library', label: '图书馆' },
  { route: 'wsl', label: '微生活' },
  { route: 'features', label: '全部功能' }
];

const HOME: string = 'home';
const PROFILE: string = 'profile';
const PREF_NAME: string = 'scnu_prefs';
const KEY: string = 'tab_prefs_v1';
const DEFAULT: string = 'schedule,scores,exams';

export class TabLayout {
  private static prefs: preferences.Preferences | null = null;
  private static middle: string[] = DEFAULT.split(',');

  static async attach(ctx: common.Context): Promise<void> {
    try {
      TabLayout.prefs = await preferences.getPreferences(ctx, PREF_NAME);
      const v: preferences.ValueType = await TabLayout.prefs.get(KEY, DEFAULT);
      const raw: string = typeof v === 'string' ? v as string : DEFAULT;
      TabLayout.middle = TabLayout.normalize(raw);
    } catch (e) {
      TabLayout.middle = DEFAULT.split(',');
    }
  }

  private static normalize(raw: string): string[] {
    const parts: string[] = raw.split(',');
    const out: string[] = [];
    for (let i: number = 0; i < parts.length && out.length < 3; i++) {
      const r: string = parts[i];
      if (r === 'libic') {
        if (out.indexOf('library') < 0) {
          out.push('library');
        }
        continue;
      }
      if (TabLayout.isOption(r) && out.indexOf(r) < 0) {
        out.push(r);
      }
    }
    const def: string[] = DEFAULT.split(',');
    for (let i: number = 0; i < def.length && out.length < 3; i++) {
      if (out.indexOf(def[i]) < 0) {
        out.push(def[i]);
      }
    }
    return out;
  }

  static isOption(route: string): boolean {
    for (let i: number = 0; i < TAB_OPTIONS.length; i++) {
      if (TAB_OPTIONS[i].route === route) {
        return true;
      }
    }
    return false;
  }

  static middleRoutes(): string[] {
    return TabLayout.middle.slice(0);
  }

  // 完整 5 槽顺序
  static all(): string[] {
    const out: string[] = [HOME];
    const m: string[] = TabLayout.middleRoutes();
    for (let i: number = 0; i < m.length; i++) {
      out.push(m[i]);
    }
    out.push(PROFILE);
    return out;
  }

  static labelOf(route: string): string {
    if (route === HOME) {
      return '首页';
    }
    if (route === PROFILE) {
      return '我的';
    }
    for (let i: number = 0; i < TAB_OPTIONS.length; i++) {
      if (TAB_OPTIONS[i].route === route) {
        return TAB_OPTIONS[i].label;
      }
    }
    return route;
  }

  static iconOf(route: string): string {
    if (route === HOME) {
      return 'ic_tab_home';
    }
    if (route === PROFILE) {
      return 'ic_tab_me';
    }
    if (route === 'schedule') {
      return 'ic_tab_schedule';
    }
    if (route === 'scores') {
      return 'ic_tab_score';
    }
    if (route === 'exams') {
      return 'ic_tab_exam';
    }
    if (route === 'library') {
      return 'ic_tab_library';
    }
    if (route === 'wsl') {
      return 'ic_tab_wsl';
    }
    return 'ic_tab_features';
  }

  // 由 route 反查当前页签下标，供首页「本周课表 / 最近考试」跳页签用
  static indexOf(route: string): number {
    const all: string[] = TabLayout.all();
    for (let i: number = 0; i < all.length; i++) {
      if (all[i] === route) {
        return i;
      }
    }
    return 0;
  }

  static async save(list: string[]): Promise<void> {
    const next: string[] = TabLayout.normalize(list.join(','));
    TabLayout.middle = next;
    // 通知 MainTabs 重画页签
    AppStorage.setOrCreate<number>('tabRoutesTick', Date.now());
    const p: preferences.Preferences | null = TabLayout.prefs;
    if (p === null) {
      return;
    }
    try {
      await p.put(KEY, next.join(','));
      await p.flush();
    } catch (e) {
      // 写盘失败只影响下次启动，不打断交互
    }
  }

  static reset(): string[] {
    const out: string[] = DEFAULT.split(',');
    TabLayout.save(out);
    return out;
  }
}
