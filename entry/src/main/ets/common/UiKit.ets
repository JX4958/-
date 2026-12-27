import { Theme } from './ThemeModel';

// 学分/数字格式化：最多 1 位小数，去掉末尾 .0
export function fmtCredit(n: number): string {
  if (!isFinite(n) || n <= 0) {
    return '0';
  }
  const s: string = n.toFixed(1);
  return s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
}

export enum BadgeTone {
  Neutral = 'neutral',
  Accent = 'accent',
  Muted = 'muted',
  Error = 'error'
}

function pad2(n: number): string {
  return n < 10 ? '0' + n.toString() : n.toString();
}

// 时间戳转「刚刚 / N 分钟前 / MM-DD HH:mm」
export function fmtAgo(ts: number): string {
  if (ts <= 0) {
    return '未加载';
  }
  const diff: number = Date.now() - ts;
  if (diff < 60000) {
    return '刚刚';
  }
  if (diff < 3600000) {
    return Math.floor(diff / 60000).toString() + ' 分钟前';
  }
  const d: Date = new Date(ts);
  return pad2(d.getMonth() + 1) + '-' + pad2(d.getDate()) + ' ' +
    pad2(d.getHours()) + ':' + pad2(d.getMinutes());
}

// 状态面板：加载 / 空态 / 错误
@Component
export struct StatePanel {
  @StorageLink('isDark') isDark: boolean = false;
  title: string = '';
  body: string = '';
  loading: boolean = false;
  isError: boolean = false;
  actionLabel: string = '';
  onAction: () => void = (): void => {};

  build() {
    Column({ space: 12 }) {
      if (this.loading) {
        LoadingProgress()
          .width(34)
          .height(34)
          .color(Theme.of(this.isDark).primary)
      }
      Text(this.title)
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor(this.isError ? '#B23A3A' : Theme.of(this.isDark).textPrimary)
        .textAlign(TextAlign.Center)
      if (this.body.length > 0) {
        Text(this.body)
          .fontSize(12)
          .fontColor(Theme.of(this.isDark).textSecondary)
          .textAlign(TextAlign.Center)
      }
      if (this.actionLabel.length > 0) {
        Button(this.actionLabel, { type: ButtonType.Capsule })
          .height(36)
          .fontSize(13)
          .backgroundColor(Theme.of(this.isDark).primary)
          .fontColor('#FFFFFF')
          .onClick((): void => { this.onAction(); })
      }
    }
    .width('100%')
    .padding(28)
    .alignItems(HorizontalAlign.Center)
    .justifyContent(FlexAlign.Center)
  }
}

// 小徽章
@Component
export struct StatusChip {
  @StorageLink('isDark') isDark: boolean = false;
  text: string = '';
  tone: BadgeTone = BadgeTone.Neutral;

  private fg(): string {
    if (this.tone === BadgeTone.Accent) {
      return Theme.of(this.isDark).primary;
    }
    if (this.tone === BadgeTone.Error) {
      return '#B23A3A';
    }
    return Theme.of(this.isDark).textSecondary;
  }

  private bg(): string {
    return this.tone === BadgeTone.Accent ? Theme.of(this.isDark).primarySoft : Theme.of(this.isDark).surfaceAlt;
  }

  build() {
    Text(this.text)
      .fontSize(11)
      .fontColor(this.fg())
      .padding({ left: 8, right: 8, top: 3, bottom: 3 })
      .backgroundColor(this.bg())
      .borderRadius(6)
  }
}

// 非阻塞提示条
@Component
export struct NoticeBar {
  @StorageLink('isDark') isDark: boolean = false;
  @Prop text: string = '';

  build() {
    Column() {
      if (this.text.length > 0) {
        Text(this.text)
          .fontSize(12)
          .fontColor('#8A6D1F')
          .padding({ left: 16, right: 16, top: 8, bottom: 8 })
          .width('100%')
          .backgroundColor('rgba(227,178,60,0.14)')
      }
    }
    .width('100%')
  }
}
