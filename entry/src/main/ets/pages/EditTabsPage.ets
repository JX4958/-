import { Theme, ThemeColors } from '../common/ThemeModel';
import { NoticeBar } from '../common/UiKit';
import { TabLayout, TAB_OPTIONS, TabOption } from '../common/TabLayout';
import { Router } from '../common/Router';
import { GlassPage } from '../common/GlassPage';

// 首页、我的固定；中间 3 个从 6 个页面里挑，重复选择时自动与占用槽位对调。
@Component
export struct EditTabsPage {
  @StorageLink('isDark') isDark: boolean = false;
  @State slots: string[] = [];
  @State hint: string = '';

  aboutToAppear(): void {
    this.slots = TabLayout.middleRoutes();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private pick(slot: number, route: string): void {
    const next: string[] = this.slots.slice(0);
    const at: number = next.indexOf(route);
    if (at >= 0 && at !== slot) {
      next[at] = next[slot];
    }
    next[slot] = route;
    this.slots = next;
    this.hint = '';
  }

  private isPicked(slot: number, route: string): boolean {
    return this.slots.length > slot && this.slots[slot] === route;
  }

  private async save(): Promise<void> {
    await TabLayout.save(this.slots);
    this.hint = '已保存，返回即可看到新的底栏。';
  }

  private reset(): void {
    this.slots = TabLayout.reset();
    this.hint = '已恢复默认：课表 / 成绩 / 考试。';
  }

  @Builder
  slotRow(slot: number) {
    Column({ space: 8 }) {
      Row() {
        Text('中间第 ' + (slot + 1).toString() + ' 个')
          .fontSize(13)
          .fontWeight(FontWeight.Medium)
          .fontColor(this.theme().textPrimary)
        Blank()
        Text(this.slots.length > slot ? TabLayout.labelOf(this.slots[slot]) : '')
          .fontSize(12)
          .fontColor(this.theme().primary)
      }
      .width('100%')

      Flex({ wrap: FlexWrap.Wrap }) {
        ForEach(TAB_OPTIONS, (o: TabOption): void => {
          Text(o.label)
            .fontSize(12)
            .fontColor(this.isPicked(slot, o.route) ? '#FFFFFF' : this.theme().textSecondary)
            .padding({ left: 12, right: 12, top: 6, bottom: 6 })
            .margin({ right: 8, bottom: 8 })
            .borderRadius(14)
            .backgroundColor(this.isPicked(slot, o.route)
              ? this.theme().primary : this.theme().surfaceAlt)
            .onClick((): void => { this.pick(slot, o.route); })
        }, (o: TabOption): string => 'opt-' + slot.toString() + '-' + o.route)
      }
      .width('100%')
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.theme().surface)
    .borderRadius(16)
    .alignItems(HorizontalAlign.Start)
  }

  @Builder
  preview() {
    Row({ space: 4 }) {
      Text('首页').fontSize(11).fontColor(this.theme().textSecondary)
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(this.theme().surfaceAlt).borderRadius(12)
      ForEach(this.slots, (r: string): void => {
        Text(TabLayout.labelOf(r))
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
          .padding({ left: 10, right: 10, top: 6, bottom: 6 })
          .backgroundColor(this.theme().surfaceAlt)
          .borderRadius(12)
      }, (r: string): string => 'pv-' + r)
      Text('我的').fontSize(11).fontColor(this.theme().textSecondary)
        .padding({ left: 10, right: 10, top: 6, bottom: 6 })
        .backgroundColor(this.theme().surfaceAlt).borderRadius(12)
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ top: 6, bottom: 10 })
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      fixedHead: true,
      underBar: false,
      title: '编辑底栏',
      subtitle: '首页与「我的」固定，中间 3 个可自定义',
      actionLabel: '恢复默认',
      onAction: (): void => { this.reset(); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      NoticeBar({ text: this.hint })

      Scroll() {
        
        Column({ space: 12 }) {
          Text('预览')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textSecondary)
            .width('100%')
          this.preview()

          this.slotRow(0)
          this.slotRow(1)
          this.slotRow(2)

          Text('点选一个页面放到对应槽位；若该页面已被其它槽位占用，两个槽位会自动对调。')
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
            .width('100%')

          Button('保存', { type: ButtonType.Capsule })
            .width('100%')
            .height(44)
            .backgroundColor(this.theme().primary)
            .fontColor('#FFFFFF')
            .onClick((): void => { this.save(); })

          Button('返回', { type: ButtonType.Capsule })
            .width('100%')
            .height(42)
            .backgroundColor(this.theme().surfaceAlt)
            .fontColor(this.theme().textPrimary)
            .onClick((): void => { Router.back(); })
        }
        .width('100%')
        .padding({ top: 12, left: 16, right: 16, bottom: 24 })
        .alignItems(HorizontalAlign.Start)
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
    .backgroundColor(this.theme().bg)
  }
}
