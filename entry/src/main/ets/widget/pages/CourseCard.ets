interface CardCourse {
  a: string;
  b: string;
  name: string;
  room: string;
  sec: string;
  teacher: string;
  state: string;
  hot: boolean;
  skipped: boolean;
}

type Raw = Record<string, Object>;

let storage: LocalStorage = new LocalStorage();

// 桌面「今日课程」卡片（2*2 / 2*4 / 4*4）：第 N 周 + 星期 + 当天每节课
//（时间 / 课程 / 教室 / 第x-y节 / 任课老师）。点卡片直达 App 的课表页，不是首页。
// 数据由 EntryFormAbility 从应用缓存的课表算好，塞进 payload 这个字符串里。
@Entry(storage)
@Component
struct CourseCard {
  // payload 由 FormExtensionAbility 通过 formBindingData 塞进来。第一次数据是挂载后才到的，
  // 所以必须用 @Watch 重新解析，不能只在 aboutToAppear 里读一次。
  @LocalStorageProp('payload') @Watch('onPayload') payload: string = '';
  @State courses: CardCourse[] = [];
  @State rows: CardCourse[] = [];
  @State week: string = '';
  @State day: string = '';
  @State date: string = '';
  @State count: number = 0;
  @State compact: boolean = false;
  @State square: boolean = false;
  @State empty: boolean = true;
  @State synced: boolean = false;
  @State done: boolean = false;
  @State nextLabel: string = '明天';
  @State nextCount: number = 0;
  @State nextRows: CardCourse[] = [];

  aboutToAppear(): void {
    this.parse();
  }

  onPayload(): void {
    this.parse();
  }

  private parse(): void {
    if (this.payload.length === 0) {
      return;
    }
    let root: Raw = {};
    try {
      root = JSON.parse(this.payload) as Raw;
    } catch (e) {
      return;
    }
    this.week = typeof root['week'] === 'string' ? (root['week'] as string) : '';
    this.day = typeof root['day'] === 'string' ? (root['day'] as string) : '';
    this.date = typeof root['date'] === 'string' ? (root['date'] as string) : '';
    this.count = typeof root['count'] === 'number' ? (root['count'] as number) : 0;
    this.empty = typeof root['empty'] === 'boolean' ? (root['empty'] as boolean) : true;
    const hasSyncedFlag: boolean = typeof root['synced'] === 'boolean';
    const dim: number = typeof root['dim'] === 'number' ? (root['dim'] as number) : 3;
    this.square = dim === 2;
    this.compact = dim === 1 || dim === 2 || dim === 3;
    const list: CardCourse[] = [];
    const raw: Object | undefined = root['courses'];
    if (Array.isArray(raw)) {
      const arr: Object[] = raw as Object[];
      for (let i: number = 0; i < arr.length; i++) {
        const o: Raw = arr[i] as Raw;
        const c: CardCourse = {
          a: typeof o['a'] === 'string' ? (o['a'] as string) : '',
          b: typeof o['b'] === 'string' ? (o['b'] as string) : '',
          name: typeof o['name'] === 'string' ? (o['name'] as string) : '',
          room: typeof o['room'] === 'string' ? (o['room'] as string) : '',
          sec: typeof o['sec'] === 'string' ? (o['sec'] as string) : '',
          teacher: typeof o['teacher'] === 'string' ? (o['teacher'] as string) : '',
          state: typeof o['state'] === 'string' ? (o['state'] as string) : '',
          hot: typeof o['hot'] === 'boolean' ? (o['hot'] as boolean) : false,
          skipped: typeof o['skipped'] === 'boolean' ? (o['skipped'] as boolean) : false
        };
        list.push(c);
      }
    }
    this.courses = list;
    this.done = typeof root['done'] === 'boolean' ? (root['done'] as boolean) : false;
    this.nextLabel = typeof root['nextLabel'] === 'string' ? (root['nextLabel'] as string) : '明天';
    this.nextCount = typeof root['nextCount'] === 'number' ? (root['nextCount'] as number) : 0;
    const nextList: CardCourse[] = [];
    const rawNext: Object | undefined = root['nextCourses'];
    if (Array.isArray(rawNext)) {
      const arr: Object[] = rawNext as Object[];
      for (let i: number = 0; i < arr.length; i++) {
        const o: Raw = arr[i] as Raw;
        const c: CardCourse = {
          a: typeof o['a'] === 'string' ? (o['a'] as string) : '',
          b: typeof o['b'] === 'string' ? (o['b'] as string) : '',
          name: typeof o['name'] === 'string' ? (o['name'] as string) : '',
          room: typeof o['room'] === 'string' ? (o['room'] as string) : '',
          sec: typeof o['sec'] === 'string' ? (o['sec'] as string) : '',
          teacher: typeof o['teacher'] === 'string' ? (o['teacher'] as string) : '',
          state: typeof o['state'] === 'string' ? (o['state'] as string) : '',
          hot: typeof o['hot'] === 'boolean' ? (o['hot'] as boolean) : false,
          skipped: typeof o['skipped'] === 'boolean' ? (o['skipped'] as boolean) : false
        };
        nextList.push(c);
      }
    }
    this.nextRows = nextList;
    // 所有尺寸都用完整列表（由 List 滚动承接），不再按 cap 截断导致“只能看到一节课”。
    this.rows = list;
    this.synced = hasSyncedFlag ? (root['synced'] as boolean)
      : (this.week.length > 0 || list.length > 0 || nextList.length > 0);
  }

  // 课程名下面那行小字：教室 · 第x-y节 · 任课老师
  private subtitle(c: CardCourse): string {
    const parts: string[] = [];
    if (c.room.length > 0) {
      parts.push(c.room);
    }
    if (c.sec.length > 0) {
      parts.push(c.sec);
    }
    if (c.teacher.length > 0) {
      parts.push(c.teacher);
    }
    return parts.join(' · ');
  }

  @Builder
  headerRow() {
    Row() {
      Column({ space: 1 }) {
        Row({ space: 4 }) {
          Text(this.week.length > 0 ? this.week : '今日课程')
            .fontSize(this.square ? 11 : (this.compact ? 12 : 14))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.card_text'))
          Text(this.day)
            .fontSize(this.square ? 11 : (this.compact ? 12 : 14))
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.card_text'))
        }
        if (!this.compact && !this.square) {
          Text(this.date)
            .fontSize(9)
            .fontColor($r('app.color.card_sub'))
        }
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)

      Text(this.done ? '已完成' : (this.count.toString() + ' 节'))
        .fontSize(this.square ? 8 : 9)
        .fontColor($r('app.color.card_chip_text'))
        .padding({ left: 5, right: 5, top: 1, bottom: 1 })
        .backgroundColor($r('app.color.card_chip_bg'))
        .borderRadius(7)
    }
    .width('100%')
    .padding({
      left: this.square ? 9 : 12,
      right: this.square ? 9 : 12,
      top: this.square ? 7 : 9,
      bottom: this.square ? 3 : 6
    })
  }

  // 2*2 方形卡：一次露两节，剩下的在卡片里上下滑
  @Builder
  squareList() {
    List() {
      ForEach(this.rows, (c: CardCourse, idx: number): void => {
        ListItem() {
          Column({ space: 2 }) {
            Text((c.skipped ? '本周不上 · ' : '') + c.name)
              .fontSize(12)
              .fontWeight(FontWeight.Medium)
              .fontColor(c.skipped ? $r('app.color.card_sub') : $r('app.color.card_text'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            Text(c.a + '–' + c.b)
              .fontSize(9.5)
              .fontWeight(FontWeight.Medium)
              .fontColor(c.skipped ? $r('app.color.card_sub') : $r('app.color.card_text'))
              .maxLines(1)
            Text((c.room.length > 0 ? (c.room + '  ') : '') + c.sec)
              .fontSize(8.5)
              .fontColor($r('app.color.card_sub'))
              .maxLines(1)
              .textOverflow({ overflow: TextOverflow.Ellipsis })
            if (c.teacher.length > 0) {
              Text(c.teacher)
                .fontSize(8.5)
                .fontColor(c.skipped ? $r('app.color.card_sub') : $r('app.color.card_primary'))
                .maxLines(1)
                .textOverflow({ overflow: TextOverflow.Ellipsis })
            }
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
          .padding({ left: 8, right: 8, top: 4, bottom: 4 })
          .borderRadius(8)
          .backgroundColor(c.hot && !c.skipped ? $r('app.color.card_chip_bg') : Color.Transparent)
          .opacity(c.skipped ? 0.72 : 1)
        }
        .height(58)
      }, (c: CardCourse, idx: number): string =>
        c.a + c.name + idx.toString() + (c.skipped ? 's' : '0'))
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: 8, right: 8, bottom: 2 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  // 2*4 / 4*4 横向卡：列表同样可以上下滑动，完整展示当天所有课程（置顶当前/下一节）
  @Builder
  wideList() {
    List() {
      ForEach(this.rows, (c: CardCourse, idx: number): void => {
        ListItem() {
          this.courseRow(c)
        }
        .width('100%')
      }, (c: CardCourse, idx: number): string =>
        c.a + c.name + idx.toString() + (c.skipped ? 's' : '0'))
    }
    .width('100%')
    .layoutWeight(1)
    .padding({ left: this.compact ? 8 : 10, right: this.compact ? 8 : 10, top: 1, bottom: 3 })
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
  }

  @Builder
  courseRow(c: CardCourse) {
    Row({ space: 8 }) {
      Column({ space: 0 }) {
        Text(c.a)
          .fontSize(this.compact ? 12 : 13)
          .fontWeight(FontWeight.Medium)
          .fontColor(c.skipped ? $r('app.color.card_sub') : $r('app.color.card_text'))
        Text(c.b)
          .fontSize(this.compact ? 9.5 : 9)
          .fontColor($r('app.color.card_sub'))
      }
      .width(this.compact ? 40 : 42)
      .alignItems(HorizontalAlign.Start)

      Column({ space: 2 }) {
        Text(c.name)
          .fontSize(this.compact ? 12 : 12.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(c.skipped ? $r('app.color.card_sub') : $r('app.color.card_text'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text((c.skipped ? '本周不上 · ' : '') + this.subtitle(c))
          .fontSize(this.compact ? 9 : 9)
          .fontColor($r('app.color.card_sub'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      if (c.state.length > 0 && !this.compact && !c.skipped) {
        Text(c.state)
          .fontSize(8.5)
          .fontColor($r('app.color.card_chip_text'))
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .backgroundColor($r('app.color.card_chip_bg'))
          .borderRadius(6)
      }
    }
    .width('100%')
    .height(this.compact ? 38 : 44)
    .padding({ left: this.compact ? 8 : 10, right: this.compact ? 8 : 10 })
    .borderRadius(10)
    .backgroundColor(c.hot && !c.skipped ? $r('app.color.card_chip_bg') : Color.Transparent)
    .opacity(c.skipped ? 0.72 : 1)
    .alignItems(VerticalAlign.Center)
  }

  @Builder
  nextRow(c: CardCourse) {
    Row({ space: 6 }) {
      Column({ space: 1 }) {
        Text(c.name)
          .fontSize(this.square ? 11 : 12)
          .fontWeight(FontWeight.Medium)
          .fontColor(c.skipped ? $r('app.color.card_sub') : $r('app.color.card_text'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
        Text((c.skipped ? '本周不上 · ' : '') + this.subtitle(c))
          .fontSize(this.square ? 8 : 8.5)
          .fontColor($r('app.color.card_sub'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)

      Column({ space: 1 }) {
        Text(c.a)
          .fontSize(this.square ? 9 : 9.5)
          .fontWeight(FontWeight.Medium)
          .fontColor(c.skipped ? $r('app.color.card_sub') : $r('app.color.card_text'))
        Text(c.b)
          .fontSize(this.square ? 8 : 8.5)
          .fontColor($r('app.color.card_sub'))
      }
      .alignItems(HorizontalAlign.End)
    }
    .width('100%')
    .height(this.square ? 44 : 38)
    .padding({ left: this.square ? 8 : 10, right: this.square ? 8 : 10 })
    .borderRadius(8)
    .backgroundColor(c.hot && !c.skipped ? $r('app.color.card_chip_bg') : Color.Transparent)
    .opacity(c.skipped ? 0.72 : 1)
    .alignItems(VerticalAlign.Center)
  }

  // 今天没课或已全部上完：显示「今日无课程 / 今日课程已结束」+ 明天课程列表（所有尺寸都能上下滑）
  @Builder
  nextView() {
    Column() {
      Text(this.empty ? '今日无课程' : '今日课程已结束')
        .fontSize(this.square ? 9.5 : 11)
        .fontColor($r('app.color.card_sub'))
        .width('100%')
        .textAlign(TextAlign.Center)
        .padding({ top: 2, bottom: 2 })

      Row({ space: 4 }) {
        Text(this.nextLabel)
          .fontSize(this.square ? 10.5 : 12)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('app.color.card_text'))
        Text(this.nextCount.toString())
          .fontSize(this.square ? 8 : 9)
          .fontColor($r('app.color.card_chip_text'))
          .padding({ left: 5, right: 5, top: 1, bottom: 1 })
          .backgroundColor($r('app.color.card_chip_bg'))
          .borderRadius(7)
        Blank()
      }
      .width('100%')
      .padding({ left: this.square ? 9 : 12, right: this.square ? 9 : 12, top: 0, bottom: 2 })

      List() {
        ForEach(this.nextRows, (c: CardCourse, idx: number): void => {
          ListItem() {
            this.nextRow(c)
          }
          .width('100%')
        }, (c: CardCourse, idx: number): string =>
        c.a + c.name + idx.toString() + (c.skipped ? 's' : '0'))
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: this.square ? 4 : 6, right: this.square ? 4 : 6, bottom: 2 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
    }
    .width('100%')
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
  }

  // 今明两天都没有课
  @Builder
  noCourses() {
    Column() {
      Text('暂无课程')
        .fontSize(this.square ? 10 : 12)
        .fontColor($r('app.color.card_sub'))
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  // 还没有缓存过课表
  @Builder
  syncPrompt() {
    Column() {
      Text('打开狮山通同步一次课表')
        .fontSize(this.square ? 9 : 11)
        .fontColor($r('app.color.card_sub'))
        .textAlign(TextAlign.Center)
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
  }

  build() {
    Column() {
      this.headerRow()
      Divider()
        .strokeWidth(0.5)
        .color($r('app.color.card_divider'))
        .margin({ left: 12, right: 12 })
      if (!this.synced) {
        this.syncPrompt()
      } else if (this.empty || this.done) {
        if (this.nextCount > 0) {
          this.nextView()
        } else {
          this.noCourses()
        }
      } else if (this.square) {
        this.squareList()
      } else {
        this.wideList()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.card_bg'))
    .borderRadius(this.square ? 12 : 16)
    .clip(true)
    .onClick(() => {
      // 点卡片直达课表页（tabIndex=1），不是首页
      postCardAction(this, {
        action: 'router',
        abilityName: 'EntryAbility',
        params: {
          'tab': 'schedule'
        }
      });
    })
  }
}
