// BrowseContent = 最近使用 + 全部功能；EditContent = ↑↓ 排序 + 眼睛隐藏 + 恢复默认。
// 顺序 / 显隐与首页「常用功能」共用 HomeLayout 的 feature_order_v1 / feature_hidden_v1。
import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { Theme, ThemeColors } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { NoticeBar } from '../common/UiKit';
import { HomeLayout } from '../common/HomeLayout';
import { GlassPage } from '../common/GlassPage';

const RECENT_PREFS: string = 'features_recent';
const RECENT_KEY: string = 'recent_routes';
const RECENT_MAX: number = 4;

interface FeatureItem {
  key: string;
  name: string;
  icon: string;
  route: string;
}

// 图标名可以带后缀（png 位图），不带后缀默认按 svg 取
function iconFileOf(icon: string): string {
  return icon.indexOf('.') >= 0 ? icon : icon + '.svg';
}

const FEATURES: FeatureItem[] = [
  { key: 'wsl', name: '川师微生活', icon: 'shop', route: 'wsl' },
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

@Component
export struct FeaturesPage {
  @StorageLink('isDark') isDark: boolean = false;
  @State hintText: string = '';
  @State keyword: string = '';
  @State recent: string[] = [];
  @State editing: boolean = false;
  @State order: string[] = [];
  @State hidden: string[] = [];
  private prefs: preferences.Preferences | null = null;

  aboutToAppear(): void {
    this.order = HomeLayout.featureOrder();
    this.hidden = HomeLayout.featureHidden();
    this.loadRecent().catch((): void => {});
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private async loadRecent(): Promise<void> {
    try {
      const ctx: common.Context = getContext(this) as common.Context;
      const p: preferences.Preferences = await preferences.getPreferences(ctx, RECENT_PREFS);
      this.prefs = p;
      const v: preferences.ValueType = await p.get(RECENT_KEY, '');
      const raw: string = typeof v === 'string' ? v as string : '';
      const parts: string[] = raw.length === 0 ? [] : raw.split(',');
      const kept: string[] = [];
      for (let i: number = 0; i < parts.length && kept.length < RECENT_MAX; i++) {
        const r: string = parts[i];
        if (r.length > 0 && this.itemOfRoute(r) !== null && kept.indexOf(r) < 0) {
          kept.push(r);
        }
      }
      this.recent = kept;
    } catch (e) {
      this.recent = [];
    }
  }

  private saveRecent(route: string): void {
    const next: string[] = [route];
    for (let i: number = 0; i < this.recent.length && next.length < RECENT_MAX; i++) {
      if (this.recent[i] !== route) {
        next.push(this.recent[i]);
      }
    }
    this.recent = next;
    const p: preferences.Preferences | null = this.prefs;
    if (p === null) {
      return;
    }
    p.put(RECENT_KEY, next.join(','))
      .then((): Promise<void> => p.flush())
      .catch((): void => {});
  }

  private itemOfRoute(route: string): FeatureItem | null {
    for (let i: number = 0; i < FEATURES.length; i++) {
      if (FEATURES[i].route === route) {
        return FEATURES[i];
      }
    }
    return null;
  }

  // 把「最近使用」的 route 还原成目录项；避免在 UI 语句块里写局部变量（ArkTS 不允许）
  private recentItems(): FeatureItem[] {
    const out: FeatureItem[] = [];
    for (let i: number = 0; i < this.recent.length; i++) {
      const item: FeatureItem | null = this.itemOfRoute(this.recent[i]);
      if (item !== null) {
        out.push(item);
      }
    }
    return out;
  }

  private itemOfKey(key: string): FeatureItem | null {
    for (let i: number = 0; i < FEATURES.length; i++) {
      if (FEATURES[i].key === key) {
        return FEATURES[i];
      }
    }
    return null;
  }

  private isHidden(key: string): boolean {
    return this.hidden.indexOf(key) >= 0;
  }

  private allItems(): FeatureItem[] {
    const kw: string = this.keyword.trim();
    const out: FeatureItem[] = [];
    for (let i: number = 0; i < this.order.length; i++) {
      const item: FeatureItem | null = this.itemOfKey(this.order[i]);
      if (item === null) {
        continue;
      }
      if (!this.editing && this.isHidden(item.key)) {
        continue;
      }
      if (kw.length > 0 && item.name.indexOf(kw) < 0) {
        continue;
      }
      out.push(item);
    }
    return out;
  }

  private move(index: number, delta: number): void {
    const target: number = index + delta;
    // 「最近使用」区传的是 -1，那里只做跳转不参与排序
    if (index < 0 || target < 0 || target >= this.order.length) {
      return;
    }
    const next: string[] = this.order.slice(0);
    const tmp: string = next[index];
    next[index] = next[target];
    next[target] = tmp;
    this.order = next;
    HomeLayout.saveFeatures(next, this.hidden);
  }

  private toggleHidden(key: string): void {
    const next: string[] = this.hidden.slice(0);
    const at: number = next.indexOf(key);
    if (at >= 0) {
      next.splice(at, 1);
    } else {
      next.push(key);
    }
    this.hidden = next;
    HomeLayout.saveFeatures(this.order, next);
  }

  private reset(): void {
    this.order = HomeLayout.resetFeatures();
    this.hidden = [];
    this.hintText = '已恢复默认顺序与显示。';
  }

  private tap(item: FeatureItem): void {
    if (this.editing) {
      return;
    }
    this.hintText = '';
    if (item.route.length === 0) {
      this.hintText = item.name + '暂未接入';
      return;
    }
    this.saveRecent(item.route);
    Router.push(item.route);
  }

  @Builder
  featureRow(item: FeatureItem, index: number) {
    Row({ space: 12 }) {
      Image($rawfile('icons/' + iconFileOf(item.icon)))
        .width(26)
        .height(26)
        .objectFit(ImageFit.Contain)
        .interpolation(ImageInterpolation.High)
      Text(item.name)
        .fontSize(15)
        .fontColor(this.theme().textPrimary)
        .layoutWeight(1)
      if (this.editing && index >= 0) {
        Text('↑').fontSize(14).fontColor(this.theme().textSecondary)
          .padding({ left: 6, right: 6 })
          .onClick((): void => { this.move(index, -1); })
        Text('↓').fontSize(14).fontColor(this.theme().textSecondary)
          .padding({ left: 6, right: 6 })
          .onClick((): void => { this.move(index, 1); })
        Text(this.isHidden(item.key) ? '显示' : '隐藏')
          .fontSize(11)
          .fontColor(this.isHidden(item.key) ? '#8A6D1F' : this.theme().primary)
          .padding({ left: 6, right: 6, top: 3, bottom: 3 })
          .borderRadius(6)
          .backgroundColor(this.isHidden(item.key) ? 'rgba(227,178,60,0.16)' : this.theme().surfaceAlt)
          .onClick((): void => { this.toggleHidden(item.key); })
      } else {
        Text('›').fontSize(18).fontColor(this.theme().tabInactive)
      }
    }
    .width('100%')
    .padding({ left: 14, right: 14, top: 14, bottom: 14 })
    .backgroundColor(this.theme().surface)
    .borderRadius(12)
    .opacity(this.isHidden(item.key) && this.editing ? 0.5 : 1)
    .onClick((): void => { this.tap(item); })
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      fixedHead: true,
      underBar: false,
      title: '全部功能',
      actionLabel: this.editing ? '完成' : '编辑',
      onAction: (): void => { this.editing = !this.editing; }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      NoticeBar({ text: this.editing ? '长按顺序可调，点「隐藏」收起，恢复默认回出厂顺序。' : this.hintText })

      Row() {
        TextInput({ placeholder: '搜索功能' })
          .height(38)
          .fontSize(14)
          .backgroundColor(this.theme().surface)
          .borderRadius(10)
          .padding({ top: 12, left: 12, right: 12 })
          .onChange((v: string): void => { this.keyword = v; })
      }
      .width('100%')
      .padding({ left: 16, right: 16, top: 4, bottom: 8 })

      Scroll() {
        
        Column({ space: 16 }) {
          // 最近使用：从 Preferences 恢复，最多 4 项
          Column({ space: 8 }) {
            Text(this.recent.length > 0 ? '最近使用 ' + this.recent.length.toString() + ' 项' : '最近使用')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().textSecondary)
              .width('100%')
            if (this.recent.length === 0) {
              Text('点击下方功能后，这里会记录最近使用的 4 项')
                .fontSize(12)
                .fontColor(this.theme().textSecondary)
                .width('100%')
                .padding({ top: 8, bottom: 8 })
            } else {
              ForEach(this.recentItems(), (item: FeatureItem): void => {
                this.featureRow(item, -1)
              }, (item: FeatureItem): string => 'recent_' + item.key)
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          // 全部功能：按 HomeLayout 保存的顺序
          Column({ space: 8 }) {
            Text('全部功能')
              .fontSize(13)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.theme().textSecondary)
              .width('100%')
            if (this.allItems().length === 0) {
              Text(this.keyword.trim().length > 0 ? '没有匹配的功能'
                : '全部功能都已隐藏，点「编辑」再点「显示」恢复。')
                .fontSize(12)
                .fontColor(this.theme().textSecondary)
                .width('100%')
                .padding({ top: 8, bottom: 8 })
            }
            ForEach(this.allItems(), (item: FeatureItem, i: number): void => {
              this.featureRow(item, i)
            }, (item: FeatureItem): string => 'all_' + item.key)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)

          if (this.editing) {
            Button('恢复默认', { type: ButtonType.Capsule })
              .width('100%')
              .height(42)
              .backgroundColor(this.theme().surfaceAlt)
              .fontColor(this.theme().textPrimary)
              .onClick((): void => { this.reset(); })
          }
        }
        .width('100%')
        .padding({ left: 16, right: 16, top: 8, bottom: 24 })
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
      .scrollBar(BarState.Off)
    }
    .width('100%')
    .height('100%')
    // 子页容器（Index.subPage）已统一补 topPad，这里不再重复补，避免双倍偏移
    .backgroundColor(this.theme().bg)
  }
}
