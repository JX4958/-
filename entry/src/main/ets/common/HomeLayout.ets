import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';

/**
 * 首页布局配置：快捷卡与常用功能的顺序、显隐、尺寸。
 * 配置保存在 Preferences，重装或清除数据后恢复默认。
 */
export class HomeCard {
  readonly id: string;
  readonly label: string;
  readonly icon: string;
  readonly route: string;

  constructor(id: string, label: string, icon: string, route: string) {
    this.id = id;
    this.label = label;
    this.icon = icon;
    this.route = route;
  }

  static readonly SHOWER: HomeCard = new HomeCard('shower', '淋浴', 'shower', 'shower');
  static readonly LIBRARY: HomeCard = new HomeCard('library', '图书馆', 'book', 'library');
  static readonly ELECTRICITY: HomeCard = new HomeCard('electricity', '电费', 'bolt', 'electricity');
  static readonly VCARD: HomeCard = new HomeCard('vcard', '一卡通', 'card', 'vcard');
  static readonly DRINK: HomeCard = new HomeCard('drink', '饮水', 'drink', 'drink');
  // 身份码也是一张可编辑的生活服务卡（带京东/淘宝/顺丰/拼多多四个平台入口）
  static readonly PICKUP: HomeCard = new HomeCard('pickup', '身份码', 'barcode', 'pickup');

  static all(): HomeCard[] {
    return [HomeCard.SHOWER, HomeCard.PICKUP, HomeCard.VCARD, HomeCard.LIBRARY,
      HomeCard.ELECTRICITY, HomeCard.DRINK];
  }

  static ids(): string[] {
    const out: string[] = [];
    const list: HomeCard[] = HomeCard.all();
    for (let i: number = 0; i < list.length; i++) {
      out.push(list[i].id);
    }
    return out;
  }

  static normalizeId(raw: string): string {
    if (raw === 'libic') {
      return HomeCard.LIBRARY.id;
    }
    if (raw === 'wsl/electricity' || raw === 'wsl') {
      return HomeCard.ELECTRICITY.id;
    }
    if (raw === 'wsl/vcard' || raw === 'vcard_wallet' || raw === 'epay') {
      return HomeCard.VCARD.id;
    }
    if (raw === 'zhuli' || raw === 'water' || raw === 'drinking') {
      return HomeCard.DRINK.id;
    }
    return raw;
  }

  static labelOf(id: string): string {
    const list: HomeCard[] = HomeCard.all();
    for (let i: number = 0; i < list.length; i++) {
      if (list[i].id === id) {
        return list[i].label;
      }
    }
    return id;
  }

  static iconOf(id: string): string {
    const list: HomeCard[] = HomeCard.all();
    for (let i: number = 0; i < list.length; i++) {
      if (list[i].id === id) {
        return list[i].icon;
      }
    }
    return 'card';
  }
}

// route 为鸿蒙工程内已注册的子页路由（libic → library、proof → proof）。
export interface FeatureTile {
  key: string;
  name: string;
  icon: string;
  route: string;
}

export const FEATURE_CATALOG: FeatureTile[] = [
  { key: 'wsl', name: '川师微生活', icon: 'shop', route: 'wsl' },
  { key: 'pickup', name: '快递取件', icon: 'list', route: 'pickup' },
  { key: 'classtable', name: '全校班级课表', icon: 'schedule', route: 'classtable' },
  { key: 'roomoccupancy', name: '教室占用', icon: 'seat', route: 'roomoccupancy' },
  { key: 'roomfree', name: '空闲教室', icon: 'door', route: 'roomfree' },
  { key: 'progress', name: '学习进度', icon: 'cap', route: 'progress' },
  { key: 'elect', name: '选课结果', icon: 'check', route: 'elect' },
  { key: 'calendar', name: '校历', icon: 'calendar', route: 'calendar' },
  { key: 'shower', name: '淋浴', icon: 'shower', route: 'shower' },
  { key: 'proof', name: '打印证明', icon: 'printer', route: 'proof' },
  { key: 'libic', name: '图书馆', icon: 'book', route: 'library' }
];

const PREF_NAME: string = 'home_layout_v2';
const KEY_ORDER: string = 'quick_order';
const KEY_HIDDEN: string = 'quick_hidden';
const KEY_FEATURE_ORDER: string = 'feature_order_v1';
const KEY_FEATURE_HIDDEN: string = 'feature_hidden_v1';
const KEY_SMALL: string = 'quick_small';

export class HomeLayout {
  private static prefs: preferences.Preferences | null = null;
  private static orderCache: string[] = HomeCard.ids();
  private static hiddenCache: string[] = [];
  private static smallCache: string[] = [];
  private static featureOrderCache: string[] = HomeLayout.featureIds();
  private static featureHiddenCache: string[] = [];

  private static featureIds(): string[] {
    const out: string[] = [];
    for (let i: number = 0; i < FEATURE_CATALOG.length; i++) {
      out.push(FEATURE_CATALOG[i].key);
    }
    return out;
  }

  // 由 AppState.init 调用一次，把上次的布局读进内存（build() 里要同步拿值）
  static async attach(ctx: common.Context): Promise<void> {
    try {
      HomeLayout.prefs = await preferences.getPreferences(ctx, PREF_NAME);
      const o: preferences.ValueType = await HomeLayout.prefs.get(KEY_ORDER, '');
      const h: preferences.ValueType = await HomeLayout.prefs.get(KEY_HIDDEN, '');
      const fo: preferences.ValueType = await HomeLayout.prefs.get(KEY_FEATURE_ORDER, '');
      const fh: preferences.ValueType = await HomeLayout.prefs.get(KEY_FEATURE_HIDDEN, '');
      const sm: preferences.ValueType = await HomeLayout.prefs.get(KEY_SMALL, '');
      HomeLayout.smallCache = HomeLayout.splitHidden(
        typeof sm === 'string' ? sm as string : '');
      HomeLayout.hiddenCache = HomeLayout.splitHidden(
        typeof h === 'string' ? h as string : '');
      HomeLayout.orderCache = HomeLayout.normalize(
        typeof o === 'string' ? o as string : '', HomeCard.ids(), true,
        HomeLayout.hiddenCache);
      HomeLayout.featureOrderCache = HomeLayout.normalize(
        typeof fo === 'string' ? fo as string : '', HomeLayout.featureIds(), false);
      HomeLayout.featureHiddenCache = HomeLayout.splitHidden(
        typeof fh === 'string' ? fh as string : '');
    } catch (e) {
      HomeLayout.orderCache = HomeCard.ids();
      HomeLayout.hiddenCache = [];
      HomeLayout.smallCache = [];
      HomeLayout.featureOrderCache = HomeLayout.featureIds();
      HomeLayout.featureHiddenCache = [];
    }
    // 小卡集合只保留仍注册的 id
    const known: string[] = HomeCard.ids();
    const sm: string[] = [];
    for (let i: number = 0; i < HomeLayout.smallCache.length; i++) {
      if (known.indexOf(HomeLayout.smallCache[i]) >= 0 && sm.indexOf(HomeLayout.smallCache[i]) < 0) {
        sm.push(HomeLayout.smallCache[i]);
      }
    }
    HomeLayout.smallCache = sm;
    if (HomeLayout.hiddenCache.length >= HomeCard.ids().length) {
      HomeLayout.hiddenCache = HomeLayout.hiddenCache.slice(0, HomeCard.ids().length - 1);
    }
  }

  private static splitHidden(raw: string): string[] {
    if (raw.length === 0) {
      return [];
    }
    const parts: string[] = raw.split(',');
    const out: string[] = [];
    for (let i: number = 0; i < parts.length; i++) {
      if (parts[i].length > 0 && out.indexOf(parts[i]) < 0) {
        out.push(parts[i]);
      }
    }
    return out;
  }

  // 把存下来的顺序补齐/裁剪到当前注册的集合：以后新增项不会因不在旧顺序里就消失；
  // 已被用户移除（在 hidden 里）的项不再自动补回首页。
  private static normalize(raw: string, all: string[], quick: boolean,
                          hidden: string[] = []): string[] {
    const out: string[] = [];
    if (raw.length > 0) {
      const saved: string[] = raw.split(',');
      for (let i: number = 0; i < saved.length; i++) {
        const id: string = quick ? HomeCard.normalizeId(saved[i]) : saved[i];
        if (id.length === 0 || out.indexOf(id) >= 0) {
          continue;
        }
        if (all.indexOf(id) >= 0) {
          out.push(id);
        }
      }
    }
    for (let i: number = 0; i < all.length; i++) {
      if (out.indexOf(all[i]) < 0 && hidden.indexOf(all[i]) < 0) {
        out.push(all[i]);
      }
    }
    return out;
  }

  static order(): string[] {
    return HomeLayout.orderCache.slice(0);
  }

  static hidden(): string[] {
    return HomeLayout.hiddenCache.slice(0);
  }

  static small(): string[] {
    return HomeLayout.smallCache.slice(0);
  }

  static isHidden(id: string): boolean {
    return HomeLayout.hiddenCache.indexOf(id) >= 0;
  }

  static featureOrder(): string[] {
    return HomeLayout.featureOrderCache.slice(0);
  }

  static featureHidden(): string[] {
    return HomeLayout.featureHiddenCache.slice(0);
  }

  static isFeatureHidden(id: string): boolean {
    return HomeLayout.featureHiddenCache.indexOf(id) >= 0;
  }

  private static flush(): void {
    const p: preferences.Preferences | null = HomeLayout.prefs;
    if (p === null) {
      return;
    }
    p.put(KEY_ORDER, HomeLayout.orderCache.join(','))
      .then((): Promise<void> => p.put(KEY_HIDDEN, HomeLayout.hiddenCache.join(',')))
      .then((): Promise<void> => p.put(KEY_SMALL, HomeLayout.smallCache.join(',')))
      .then((): Promise<void> => p.put(KEY_FEATURE_ORDER, HomeLayout.featureOrderCache.join(',')))
      .then((): Promise<void> => p.put(KEY_FEATURE_HIDDEN, HomeLayout.featureHiddenCache.join(',')))
      .then((): Promise<void> => p.flush())
      .catch((): void => {});
  }

  static saveQuick(order: string[], hidden: string[]): void {
    HomeLayout.orderCache = order.slice(0);
    // 至少保留 1 张快捷卡
    HomeLayout.hiddenCache = hidden.slice(0, HomeCard.ids().length - 1);
    HomeLayout.flush();
  }

  static saveSmall(small: string[]): void {
    HomeLayout.smallCache = small.slice(0);
    HomeLayout.flush();
  }

  static saveFeatures(order: string[], hidden: string[]): void {
    HomeLayout.featureOrderCache = order.slice(0);
    HomeLayout.featureHiddenCache = hidden.slice(0);
    HomeLayout.flush();
  }

  static resetToDefault(): string[] {
    const order: string[] = HomeCard.ids();
    HomeLayout.saveQuick(order, []);
    HomeLayout.smallCache = [];
    HomeLayout.flush();
    return order;
  }

  static resetFeatures(): string[] {
    const order: string[] = HomeLayout.featureIds();
    HomeLayout.saveFeatures(order, []);
    return order;
  }

  static tileOf(key: string): FeatureTile | null {
    for (let i: number = 0; i < FEATURE_CATALOG.length; i++) {
      if (FEATURE_CATALOG[i].key === key) {
        return FEATURE_CATALOG[i];
      }
    }
    return null;
  }
}
