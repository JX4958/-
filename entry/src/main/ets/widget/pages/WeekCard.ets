interface WDay {
  label: string;
  date: string;
  today: boolean;
}

interface WSec {
  n: number;
  a: string;
  b: string;
}

interface WBlock {
  day: number;
  start: number;
  span: number;
  name: string;
  room: string;
  teacher: string;
  color: string;
  skipped: boolean;
}

type WRec = Record<string, Object>;

let weekStorage: LocalStorage = new LocalStorage();

// 上面是第 N 周 + 周一~周日（带日期，今天高亮），左边是节次时间轴，
// 中间按「星期 × 节次」铺课块，课块里是课程名 / 教室 / 老师。
@Entry(weekStorage)
@Component
struct WeekCard {
  @LocalStorageProp('payload') @Watch('onPayload') payload: string = '';
  @State week: string = '';
  @State range: string = '';
  @State days: WDay[] = [];
  @State secs: WSec[] = [];
  @State blocks: WBlock[] = [];
  @State empty: boolean = true;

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
    let root : WRec = {};
    try {
      root = JSON.parse(this.payload) as WRec;
    } catch (e) {
      return;
    }
    this.week = typeof root['week'] === 'string' ? (root['week'] as string) : '';
    this.range = typeof root['range'] === 'string' ? (root['range'] as string) : '';
    const days: WDay[] = [];
    const dra: Object | undefined = root['days'];
    if (Array.isArray(dra)) {
      const a: Object[] = dra as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const o : WRec = a[i] as WRec;
        const d: WDay = {
          label: typeof o['label'] === 'string' ? (o['label'] as string) : '',
          date: typeof o['date'] === 'string' ? (o['date'] as string) : '',
          today: typeof o['today'] === 'boolean' ? (o['today'] as boolean) : false
        };
        days.push(d);
      }
    }
    this.days = days;
    const secs: WSec[] = [];
    const sra: Object | undefined = root['secs'];
    if (Array.isArray(sra)) {
      const a: Object[] = sra as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const o : WRec = a[i] as WRec;
        const s: WSec = {
          n: typeof o['n'] === 'number' ? (o['n'] as number) : i + 1,
          a: typeof o['a'] === 'string' ? (o['a'] as string) : '',
          b: typeof o['b'] === 'string' ? (o['b'] as string) : ''
        };
        secs.push(s);
      }
    }
    this.secs = secs;
    const blocks: WBlock[] = [];
    const bra: Object | undefined = root['wblocks'];
    if (Array.isArray(bra)) {
      const a: Object[] = bra as Object[];
      for (let i: number = 0; i < a.length; i++) {
        const o : WRec = a[i] as WRec;
        const b: WBlock = {
          day: typeof o['day'] === 'number' ? (o['day'] as number) : 0,
          start: typeof o['start'] === 'number' ? (o['start'] as number) : 1,
          span: typeof o['span'] === 'number' ? (o['span'] as number) : 1,
          name: typeof o['name'] === 'string' ? (o['name'] as string) : '',
          room: typeof o['room'] === 'string' ? (o['room'] as string) : '',
          teacher: typeof o['teacher'] === 'string' ? (o['teacher'] as string) : '',
          color: typeof o['color'] === 'string' ? (o['color'] as string) : '#2F9E6E',
          skipped: typeof o['skipped'] === 'boolean' ? (o['skipped'] as boolean) : false
        };
        blocks.push(b);
      }
    }
    this.blocks = blocks;
    this.empty = blocks.length === 0;
  }

  private colOf(day: number): WBlock[] {
    const out: WBlock[] = [];
    for (let i: number = 0; i < this.blocks.length; i++) {
      if (this.blocks[i].day === day) {
        out.push(this.blocks[i]);
      }
    }
    return out;
  }

  private topOf(b: WBlock): string {
    const total: number = this.secs.length > 0 ? this.secs.length : 8;
    return (((b.start - 1) * 100) / total).toFixed(2) + '%';
  }

  private hOf(b: WBlock): string {
    const total: number = this.secs.length > 0 ? this.secs.length : 8;
    return ((b.span * 100) / total).toFixed(2) + '%';
  }

  @Builder
  head() {
    Row() {
      Column({ space: 1 }) {
        Row({ space: 6 }) {
          Text('我的课表')
            .fontSize(13)
            .fontWeight(FontWeight.Medium)
            .fontColor($r('app.color.card_text'))
          Text(this.week.length > 0 ? this.week : '')
            .fontSize(11)
            .fontColor($r('app.color.card_primary'))
        }
        Text(this.range)
          .fontSize(8)
          .fontColor($r('app.color.card_sub'))
      }
      .alignItems(HorizontalAlign.Start)
      .layoutWeight(1)
    }
    .width('100%')
    .padding({ left: 11, right: 11, top: 8, bottom: 4 })
  }

  @Builder
  dayHeader() {
    Row() {
      Column()
        .width(26)
      ForEach(this.days, (d: WDay): void => {
        Column({ space: 1 }) {
          Text(d.label)
            .fontSize(8.5)
            .fontWeight(d.today ? FontWeight.Medium : FontWeight.Normal)
            .fontColor(d.today ? $r('app.color.card_primary') : $r('app.color.card_text'))
          Text(d.date)
            .fontSize(7)
            .fontColor(d.today ? $r('app.color.card_primary') : $r('app.color.card_sub'))
        }
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding({ top: 3, bottom: 3 })
        .backgroundColor(d.today ? $r('app.color.card_chip_bg') : Color.Transparent)
        .borderRadius(6)
      }, (d: WDay): string => d.label)
    }
    .width('100%')
    .padding({ left: 6, right: 6 })
  }

  build() {
    Column() {
      this.head()
      this.dayHeader()
      Row() {
        // 左边节次 + 上下课时间（和课表页左轴同一套时间）
        Column() {
          ForEach(this.secs, (s: WSec): void => {
            Column({ space: 0 }) {
              Text(s.n.toString())
                .fontSize(7.5)
                .fontWeight(FontWeight.Medium)
                .fontColor($r('app.color.card_text'))
              Text(s.a)
                .fontSize(6.5)
                .fontColor($r('app.color.card_sub'))
              Text(s.b)
                .fontSize(6.5)
                .fontColor($r('app.color.card_sub'))
            }
            .width('100%')
            .layoutWeight(1)
            .alignItems(HorizontalAlign.Start)
            .justifyContent(FlexAlign.Center)
            .padding({ left: 4 })
          }, (s: WSec): string => s.n.toString())
        }
        .width(26)
        .height('100%')
        .alignItems(HorizontalAlign.Start)

        ForEach(this.days, (d: WDay, idx: number): void => {
          Stack({ alignContent: Alignment.TopStart }) {
            Column()
              .width('100%')
              .height('100%')
              .backgroundColor(d.today ? $r('app.color.card_chip_bg') : Color.Transparent)
            // 横线：每节课一条
            Column() {
              ForEach(this.secs, (s: WSec): void => {
                Divider()
                  .strokeWidth(0.5)
                  .color($r('app.color.card_divider'))
                  .layoutWeight(1)
              }, (s: WSec): string => s.n.toString())
            }
            .width('100%')
            .height('100%')

            ForEach(this.colOf(idx + 1), (b: WBlock): void => {
              Column({ space: 1 }) {
                Text(b.name)
                  .fontSize(7.5)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Color.White)
                  .maxLines(3)
                  .textOverflow({ overflow: TextOverflow.Ellipsis })
                if (b.room.length > 0) {
                  Text(b.room)
                    .fontSize(6.5)
                    .fontColor(Color.White)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
                if (b.teacher.length > 0 && b.span >= 2) {
                  Text(b.teacher)
                    .fontSize(6.5)
                    .fontColor(Color.White)
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                }
              }
              .width('96%')
              .height(this.hOf(b))
              .alignItems(HorizontalAlign.Start)
              .justifyContent(FlexAlign.Start)
              .padding({ left: 3, right: 2, top: 2 })
              .backgroundColor(b.skipped ? '#9CA59F' : b.color)
              .borderRadius(5)
              .position({ x: '2%', y: this.topOf(b) })
              .clip(true)
            }, (b: WBlock): string =>
              b.day.toString() + '-' + b.start.toString() + b.name + (b.skipped ? 's' : '0'))
          }
          .layoutWeight(1)
          .height('100%')
          .padding({ left: 1, right: 1 })
        }, (d: WDay): string => d.label)
      }
      .width('100%')
      .layoutWeight(1)
      .padding({ left: 2, right: 6, bottom: 14 })

      if (this.empty) {
        Row() {
          Text(this.week.length > 0 ? '本周没有课' : '打开狮山通同步一次课表')
            .fontSize(8)
            .fontColor($r('app.color.card_sub'))
        }
        .width('100%')
        .height(10)
        .justifyContent(FlexAlign.Center)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('app.color.card_bg'))
    .borderRadius(16)
    .clip(true)
    .onClick(() => {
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
