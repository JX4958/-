import { Theme, ThemeColors } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { StatusChip, BadgeTone, fmtCredit, fmtAgo, NoticeBar, StatePanel } from '../common/UiKit';
import { AppConst } from '../common/AppConst';
import { BuildProfile } from '../common/BuildProfile';
import { JwDataStore } from '../common/JwDataStore';
import { AppState } from '../common/AppState';
import { AuthSystem } from '../core/auth/AuthSystem';
import { JwRepository } from '../core/jw/JwRepository';
import { CreditCategory, LearnCourse, UsualCourse, UsualItem, ElectRow } from '../core/jw/ZfParsers';
import { SelectOption } from '../core/jw/ZfForm';
import { DiagLog } from '../common/DiagLog';
import { Campus, Building, RoomSimple, TimeUnit, FreeRoom, FreeListParam, emptyFreeParam, RoomFreeApi } from '../core/jwcxk/RoomFreeApi';
import { ScheduleResult, currentWeekOf } from '../core/jwcxk/ScheduleParser';
import { AcademicCalendar, CalSemester, CalPhase, CalendarParser } from '../core/calendar/AcademicCalendar';
import { fileIo, picker } from '@kit.CoreFileKit';
import { pasteboard } from '@kit.BasicServicesKit';
import { http } from '@kit.NetworkKit';
import { common } from '@kit.AbilityKit';
import { BrowserUtil } from '../util/BrowserUtil';
import { LibraryStore, LibraryStatus } from '../core/libic/LibraryStore';
import { Prefs } from '../common/Prefs';
import { GlassPage } from '../common/GlassPage';

// 单个学分模块最多展示的课程条数（服务端模块内可能上百条，全展开会拖慢首帧）
const MAX_COURSE_ROWS: number = 30;

// ───────────────────────── 学习进度 Progress ─────────────────────────
@Component
export struct ProgressPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State cats: CreditCategory[] = [];
  @State totalEarned: number = 0;
  @State totalRequired: number = 0;
  @State totalRatio: number = 0;
  @State loading: boolean = false;
  @State err: string = '';
  @State updatedAt: number = 0;
  @State expanded: number = -1;

  aboutToAppear(): void {
    this.sync();
    if (this.cats.length === 0) {
      this.reload();
    }
  }

  private sync(): void {
    const s: JwDataStore = JwDataStore.get();
    this.cats = s.progress === null ? [] : s.progress.categories;
    this.totalEarned = s.progress === null ? 0 : s.progress.totalEarned;
    this.totalRequired = s.progress === null ? 0 : s.progress.totalRequired;
    this.totalRatio = s.progress === null ? 0 : s.progress.totalRatio;
    this.updatedAt = s.lastProgressTs;
    this.err = s.progressError;
  }

  private async reload(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    await JwRepository.refreshProgress();
    this.sync();
    this.loading = false;
  }

  private pct(): number {
    return Math.round(this.totalRatio * 100);
  }

  private gap(): number {
    const g: number = this.totalRequired - this.totalEarned;
    return g > 0 ? g : 0;
  }

  private markCount(c: CreditCategory, fail: boolean): number {
    let n: number = 0;
    for (let i: number = 0; i < c.courses.length; i++) {
      const isFail: boolean = c.courses[i].score === '×' || c.courses[i].score.length === 0;
      if (isFail === fail) {
        n++;
      }
    }
    return n;
  }

  private allMarkCount(fail: boolean): number {
    let n: number = 0;
    for (let i: number = 0; i < this.cats.length; i++) {
      n += this.markCount(this.cats[i], fail);
    }
    return n;
  }

  private courseSum(c: CreditCategory): number {
    let s: number = 0;
    for (let i: number = 0; i < c.courses.length; i++) {
      if (c.courses[i].hasCredit) {
        s += c.courses[i].credit;
      }
    }
    return s;
  }

  private stamp(): string {
    if (this.updatedAt <= 0) {
      return '实时';
    }
    const d: Date = new Date(this.updatedAt);
    const mo: string = (d.getMonth() + 1) < 10 ? '0' + (d.getMonth() + 1) : (d.getMonth() + 1).toString();
    const da: string = d.getDate() < 10 ? '0' + d.getDate() : d.getDate().toString();
    const hh: string = d.getHours() < 10 ? '0' + d.getHours() : d.getHours().toString();
    const mm: string = d.getMinutes() < 10 ? '0' + d.getMinutes() : d.getMinutes().toString();
    return mo + '-' + da + ' ' + hh + ':' + mm;
  }

  @Builder
  totalCard() {
    Stack() {
      Image($rawfile('icons/school_seal.png'))
        .width(150)
        .height(150)
        .opacity(0.16)
        .margin({ right: -6 })

      Column() {
        Text('总学分进度')
          .fontSize(13)
          .fontColor('#DDEBDD')
          .width('100%')

        Row() {
          Text(this.pct().toString())
            .fontSize(40)
            .fontWeight(FontWeight.Bold)
            .fontColor('#F4ED9B')
          Text('%')
            .fontSize(18)
            .fontColor('#F4ED9B')
            .margin({ left: 2, bottom: 6 })
        }
        .width('100%')
        .margin({ top: 4 })

        Text('已修 ' + fmtCredit(this.totalEarned) + ' / 应修 ' + fmtCredit(this.totalRequired) + ' 学分')
          .fontSize(14)
          .fontColor('#E7F1E7')
          .width('100%')
          .margin({ top: 6 })

        Row() {
          Row()
            .width(Math.min(100, this.pct()) + '%')
            .height(8)
            .backgroundColor('#93C4A2')
            .borderRadius(4)
        }
        .width('100%')
        .height(8)
        .backgroundColor('#3F6B4C')
        .borderRadius(4)
        .margin({ top: 12 })

        Text('已修 ' + this.allMarkCount(false) + ' 门    未修 ' + this.allMarkCount(true) + ' 门')
          .fontSize(13)
          .fontColor('#D8E6D8')
          .width('100%')
          .margin({ top: 12 })

        Text(this.gap() > 0
          ? '还差 ' + fmtCredit(this.gap()) + ' 学分达到最低要求'
          : '已满足最低学分要求')
          .fontSize(13)
          .fontColor('#CFDECF')
          .width('100%')
          .margin({ top: 6 })
      }
      .width('100%')
      .alignItems(HorizontalAlign.Start)
    }
    .width('100%')
    .padding({ left: 20, right: 20, top: 20, bottom: 20 })
    .borderRadius(20)
    .linearGradient({ angle: 160, colors: [['#2B5A3B', 0], ['#173321', 1]] })
    .clip(true)
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '学习进度',
      actionLabel: this.loading ? '读取中' : '刷新',
      actionEnabled: !this.loading,
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      if (this.loading && this.cats.length === 0) {
        StatePanel({ loading: true, title: '正在读取学分进度…', body: '教务页面较大，首次约需数秒' })
          .margin({ top: this.glassBarSpace })
      } else if (this.cats.length === 0) {
        StatePanel({
          title: '暂无学分数据',
          body: this.err.length > 0 ? this.err : '登录后点击刷新，从教务系统读取培养方案学分',
          isError: this.err.length > 0,
          actionLabel: '重新加载',
          onAction: (): void => { this.reload(); }
        })
        .margin({ top: this.glassBarSpace })
      } else {
        Scroll() {
          
        Column({ space: 14 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
            // 状态胶囊：● 实时 / 缓存 11-17 20:09
            Row() {
              Row() {
                Row()
                  .width(6).height(6).borderRadius(3)
                  .backgroundColor(Theme.of(this.isDark).primary)
                Text((this.updatedAt > 0 ? '缓存 ' + this.stamp() : '实时'))
                  .fontSize(11)
                  .fontColor(Theme.of(this.isDark).textSecondary)
                  .margin({ left: 6 })
                Text('↻')
                  .fontSize(12)
                  .fontColor(Theme.of(this.isDark).textSecondary)
                  .margin({ left: 6 })
              }
              .padding({ left: 10, right: 10, top: 4, bottom: 4 })
              .backgroundColor(Theme.of(this.isDark).surfaceAlt)
              .borderRadius(12)
              .onClick((): void => { this.reload(); })
              .layoutWeight(1)
              .justifyContent(FlexAlign.Start)
            }
            .width('100%')
            .justifyContent(FlexAlign.Start)

            this.totalCard()

            Row() {
              Text('分类学分')
                .fontSize(20)
                .fontWeight(FontWeight.Bold)
                .fontColor(Theme.of(this.isDark).textPrimary)
              Text(this.cats.length + ' 类')
                .fontSize(12)
                .fontColor(Theme.of(this.isDark).textSecondary)
                .margin({ left: 8 })
            }
            .width('100%')
            .padding({ left: 2 })

            ForEach(this.cats, (c: CreditCategory, idx: number): void => {
              Column() {
                Row({ space: 10 }) {
                  Column() {
                    Text(c.name)
                      .fontSize(15)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Theme.of(this.isDark).textPrimary)
                      .width('100%')
                      .maxLines(2)
                    Text('已修 ' + fmtCredit(c.earned) +
                      (c.hasRequired ? ' / 应修 ' + fmtCredit(c.required) : '') + ' 学分')
                      .fontSize(12.5)
                      .fontColor(Theme.of(this.isDark).textSecondary)
                      .width('100%')
                      .margin({ top: 4 })
                    if (this.expanded !== idx) {
                      Text('已修 ' + this.markCount(c, false) + ' 门    未修 ' + this.markCount(c, true) + ' 门')
                        .fontSize(12.5)
                        .fontColor(Theme.of(this.isDark).textSecondary)
                        .width('100%')
                        .margin({ top: 3 })
                    }
                  }
                  .alignItems(HorizontalAlign.Start)
                  .layoutWeight(1)

                  Row({ space: 7 }) {
                    Text(c.hasRequired
                      ? Math.round(c.required === 0 ? 0 : Math.min(1, c.earned / c.required) * 100).toString() + '%'
                      : '—')
                      .fontSize(21)
                      .fontWeight(FontWeight.Medium)
                      .fontColor(Theme.of(this.isDark).textSecondary)
                    // 自绘倒三角，展开时旋转 180°；开角约 90°，比窄字符箭头更协调
                    Path({ width: 15, height: 9, commands: 'M1 1.5 L14 1.5 L7.5 8 Z' })
                      .fill(Theme.of(this.isDark).textSecondary)
                      .stroke(Theme.of(this.isDark).textSecondary)
                      .strokeWidth(1.2)
                      .strokeLineJoin(LineJoinStyle.Round)
                      .rotate({ angle: this.expanded === idx ? 180 : 0 })
                  }
                  .alignItems(VerticalAlign.Center)
                }
                .width('100%')
                .alignItems(VerticalAlign.Top)

                Row() {
                  Row()
                    .width(Math.min(100, Math.round(c.hasRequired && c.required > 0
                      ? c.earned / c.required * 100 : 0)) + '%')
                    .height(7)
                    .backgroundColor(Theme.of(this.isDark).primary)
                    .borderRadius(4)
                }
                .width('100%')
                .height(7)
                .backgroundColor(Theme.of(this.isDark).surfaceAlt)
                .borderRadius(4)
                .margin({ top: 12 })

                if (this.expanded === idx) {
                  Divider().color(Theme.of(this.isDark).divider).margin({ top: 14 })
                  Row() {
                    Text('未修 ')
                      .fontSize(12.5)
                      .fontColor(Theme.of(this.isDark).textSecondary)
                    Text(this.markCount(c, true).toString())
                      .fontSize(15)
                      .fontColor(Theme.of(this.isDark).textPrimary)
                    Text('门')
                      .fontSize(12.5)
                      .fontColor(Theme.of(this.isDark).textSecondary)
                      .margin({ left: 2 })
                    Blank()
                    Text('小计 ' + fmtCredit(this.courseSum(c)) + ' 学分')
                      .fontSize(12.5)
                      .fontColor(Theme.of(this.isDark).textSecondary)
                  }
                  .width('100%')
                  .margin({ top: 12 })

                  Column() {
                    ForEach(c.courses.slice(0, MAX_COURSE_ROWS), (k: LearnCourse, i: number): void => {
                      Column() {
                        Row() {
                          Text(k.name)
                            .fontSize(14)
                            .fontColor(Theme.of(this.isDark).textPrimary)
                            .layoutWeight(1)
                            .maxLines(2)
                            .textOverflow({ overflow: TextOverflow.Ellipsis })
                          Text((k.hasCredit ? fmtCredit(k.credit) + ' 学分' : '—'))
                            .fontSize(13)
                            .fontColor(Theme.of(this.isDark).textPrimary)
                            .margin({ left: 8 })
                          Text('×')
                            .fontSize(13)
                            .fontColor(Theme.of(this.isDark).textSecondary)
                            .margin({ left: 8 })
                        }
                        .width('100%')
                        Text(k.term.length > 0 ? '学期 ' + k.term : '')
                          .fontSize(11)
                          .fontColor(Theme.of(this.isDark).textSecondary)
                          .width('100%')
                          .margin({ top: 2 })
                        Divider()
                          .color(Theme.of(this.isDark).divider)
                          .margin({ top: 8 })
                      }
                      .width('100%')
                      .padding({ top: 10 })
                    }, (k: LearnCourse, i: number): string => k.code + k.name + i)
                    if (c.courses.length > MAX_COURSE_ROWS) {
                      Text('共 ' + c.courses.length + ' 门，仅显示前 ' + MAX_COURSE_ROWS + ' 门')
                        .fontSize(11)
                        .fontColor(Theme.of(this.isDark).textSecondary)
                        .margin({ top: 6 })
                    }
                  }
                  .width('100%')
                }
              }
              .width('100%')
              .padding({ left: 18, right: 18, top: 16, bottom: 16 })
              .backgroundColor(Theme.of(this.isDark).surface)
              .borderRadius(18)
              .onClick((): void => { this.expanded = this.expanded === idx ? -1 : idx })
            }, (c: CreditCategory, idx: number): string => c.name + idx.toString())

            if (this.err.length > 0) {
              NoticeBar({ text: this.err })
            }
          }
          .width('100%')
          .padding({left: 16, right: 16, bottom: 24})
        }
        .edgeEffect(EdgeEffect.None)
        .onScrollEdge((side: Edge) => {
          if (side === Edge.End) {
            AppStorage.setOrCreate('edgeSquash', 0.962);
            animateTo({ duration: 380, curve: Curve.FastOutSlowIn }, (): void => {
              AppStorage.setOrCreate('edgeSquash', 1);
            });
          }
        })
        .align(Alignment.Top)
        .layoutWeight(1)
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(Theme.of(this.isDark).bg)
  }
}


// ───────────────────────── 平时成绩 UsualScore ─────────────────────────
@Component
export struct UsualScorePage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State courses: UsualCourse[] = [];
  @State termLabels: string[] = [];
  @State termSel: string = '';
  @State loading: boolean = false;
  @State err: string = '';
  @State updatedAt: number = 0;

  aboutToAppear(): void {
    this.sync();
    if (this.courses.length === 0) {
      this.reload('');
    }
  }

  private sync(): void {
    const s: JwDataStore = JwDataStore.get();
    this.courses = s.usualCourses;
    this.termLabels = s.usualTermLabels();
    this.updatedAt = s.lastUsualTs;
    this.err = s.usualError;
    if (this.termSel.length > 0 && this.termLabels.indexOf(this.termSel) < 0) {
      this.termSel = '';
    }
  }

  private async reload(term: string): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    await JwRepository.refreshUsual(term);
    this.sync();
    this.loading = false;
  }

  private shown(): UsualCourse[] {
    if (this.termSel.length === 0) {
      return this.courses;
    }
    const out: UsualCourse[] = [];
    for (let i: number = 0; i < this.courses.length; i++) {
      if (this.courses[i].termLabel === this.termSel) {
        out.push(this.courses[i]);
      }
    }
    return out;
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '平时成绩',
      actionLabel: this.loading ? '读取中' : '刷新',
      actionEnabled: !this.loading,
      onAction: (): void => { this.reload(''); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      if (this.loading && this.courses.length === 0) {
        StatePanel({ loading: true, title: '正在读取平时成绩…', body: '换学期需整页重渲染，可能较慢' })
          .margin({ top: this.glassBarSpace })
      } else if (this.courses.length === 0) {
        StatePanel({
          title: '暂无平时成绩',
          body: this.err.length > 0 ? this.err : '登录后点击刷新，从教务系统读取各项平时分构成',
          isError: this.err.length > 0,
          actionLabel: '重新加载',
          onAction: (): void => { this.reload(''); }
        })
        .margin({ top: this.glassBarSpace })
      } else {
        Scroll() {
          Column({ space: 10 }) {
            Row().width('100%').height(Math.max(0, this.glassBarSpace - 10))
            if (this.termLabels.length > 1) {
              Scroll() {
                Row({ space: 8 }) {
                  Text('全部')
                    .fontSize(12)
                    .fontColor(this.termSel.length === 0 ? '#FFFFFF' : Theme.of(this.isDark).textSecondary)
                    .backgroundColor(this.termSel.length === 0
                      ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                    .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                    .borderRadius(14)
                    .onClick((): void => { this.termSel = ''; })
                  ForEach(this.termLabels, (t: string): void => {
                    Text(t)
                      .fontSize(12)
                      .fontColor(this.termSel === t ? '#FFFFFF' : Theme.of(this.isDark).textSecondary)
                      .backgroundColor(this.termSel === t
                        ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                      .borderRadius(14)
                      .onClick((): void => { this.termSel = this.termSel === t ? '' : t; })
                  }, (t: string): string => t)
                }
                .padding({ right: 4 })
              }.align(Alignment.Top)
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            Row() {
              Text('共 ' + this.shown().length + ' 门课程')
                .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                .layoutWeight(1)
              Text(fmtAgo(this.updatedAt))
                .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
            }
            .width('100%')
            .padding({ left: 4, right: 4 })

            ForEach(this.shown(), (c: UsualCourse, ci: number): void => {
              Column() {
                Text(c.name)
                  .fontSize(15).fontWeight(FontWeight.Medium).fontColor(Theme.of(this.isDark).textPrimary)
                  .width('100%')
                Text(this.meta(c))
                  .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
                  .margin({ top: 4 }).width('100%')
                if (c.items.length > 0) {
                  Column({ space: 4 }) {
                    ForEach(c.items, (it: UsualItem, i: number): void => {
                      Row() {
                        Text(it.name + (it.full.length > 0 ? '（' + it.full + '）' : ''))
                          .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).layoutWeight(1)
                        Text(it.score.length > 0 ? it.score : '—')
                          .fontSize(15).fontWeight(FontWeight.Bold)
                          .fontColor(Theme.of(this.isDark).primary)
                      }
                      .width('100%')
                      .padding({ top: 5, bottom: 5 })
                    }, (it: UsualItem, i: number): string => it.name + i.toString())
                  }
                  .width('100%')
                  .margin({ top: 10 })
                  .padding({ top: 4 })
                }
                if (c.termLabel.length > 0) {
                  Row() {
                    StatusChip({ text: c.termLabel, tone: BadgeTone.Neutral })
                  }
                  .width('100%')
                  .margin({ top: 8 })
                }
              }
              .width('100%')
              .padding(16)
              .backgroundColor(Theme.of(this.isDark).surface)
              .borderRadius(12)
            }, (c: UsualCourse, ci: number): string => c.code + c.name + ci.toString())

            if (this.err.length > 0) {
              NoticeBar({ text: this.err })
            }
          }
          .width('100%')
          .padding({left: 16, right: 16, bottom: 24})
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
      }
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }

  private meta(c: UsualCourse): string {
    const parts: string[] = [];
    if (c.code.length > 0) {
      parts.push(c.code);
    }
    if (c.teacher.length > 0) {
      parts.push(c.teacher);
    }
    if (c.college.length > 0) {
      parts.push(c.college);
    }
    if (c.category.length > 0) {
      parts.push(c.category);
    }
    return parts.join(' · ');
  }
}

// ───────────────────────── 我的选课结果 Elect ─────────────────────────
@Component
export struct ElectPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State rows: ElectRow[] = [];
  @State total: number = 0;
  @State termOpts: SelectOption[] = [];
  @State sourceOpts: SelectOption[] = [];
  @State termSel: string = '';
  @State sourceSel: string = '';
  @State loading: boolean = false;
  @State err: string = '';
  @State updatedAt: number = 0;

  aboutToAppear(): void {
    this.sync();
    if (this.rows.length === 0) {
      this.reload('', '');
    }
  }

  private sync(): void {
    const s: JwDataStore = JwDataStore.get();
    this.rows = s.electRows;
    this.total = s.electTotalCount > 0 ? s.electTotalCount : s.electRows.length;
    this.termOpts = s.electTermOptions;
    this.sourceOpts = s.electSourceOptions;
    this.termSel = s.electSelectedTerm;
    this.sourceSel = s.electSelectedSource;
    this.updatedAt = s.lastElectTs;
    this.err = s.electError;
  }

  private async reload(term: string, source: string): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    await JwRepository.refreshElect(term, source);
    this.sync();
    this.loading = false;
  }

  private credits(): number {
    let s: number = 0;
    for (let i: number = 0; i < this.rows.length; i++) {
      s += this.rows[i].credit;
    }
    return s;
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '我的选课结果',
      actionLabel: this.loading ? '读取中' : '刷新',
      actionEnabled: !this.loading,
      onAction: (): void => { this.reload('', ''); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      if (this.loading && this.rows.length === 0) {
        StatePanel({ loading: true, title: '正在读取选课结果…' })
          .margin({ top: this.glassBarSpace })
      } else if (this.rows.length === 0) {
        StatePanel({
          title: '暂无选课记录',
          body: this.err.length > 0 ? this.err : '登录后点击刷新，从教务系统读取本学期选课结果',
          isError: this.err.length > 0,
          actionLabel: '重新加载',
          onAction: (): void => { this.reload('', ''); }
        })
        .margin({ top: this.glassBarSpace })
      } else {
        Scroll() {
          Column({ space: 10 }) {
            Row().width('100%').height(Math.max(0, this.glassBarSpace - 10))
            Row({ space: 10 }) {
              Column() {
                Text(this.rows.length.toString()).fontSize(24).fontWeight(FontWeight.Bold)
                  .fontColor(Theme.of(this.isDark).textPrimary)
                Text(this.total > this.rows.length ? '已加载 / 共 ' + this.total + ' 门' : '课程数')
                  .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
              }.layoutWeight(1).alignItems(HorizontalAlign.Center).padding(14)
              .backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
              Column() {
                Text(fmtCredit(this.credits())).fontSize(24).fontWeight(FontWeight.Bold)
                  .fontColor(Theme.of(this.isDark).primary)
                Text('学分合计').fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
              }.layoutWeight(1).alignItems(HorizontalAlign.Center).padding(14)
              .backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
            }.width('100%')

            if (this.termOpts.length > 1) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.termOpts, (o: SelectOption): void => {
                    Text(o.label)
                      .fontSize(12)
                      .fontColor(this.termSel === o.value ? '#FFFFFF' : Theme.of(this.isDark).textSecondary)
                      .backgroundColor(this.termSel === o.value
                        ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                      .borderRadius(14)
                      .onClick((): void => {
                        this.termSel = o.value;
                        this.reload(o.value, this.sourceSel);
                      })
                  }, (o: SelectOption): string => o.value)
                }
                .padding({ right: 4 })
              }.align(Alignment.Top)
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            if (this.sourceOpts.length > 1) {
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.sourceOpts, (o: SelectOption): void => {
                    Text(o.label)
                      .fontSize(12)
                      .fontColor(this.sourceSel === o.value ? '#FFFFFF' : Theme.of(this.isDark).textSecondary)
                      .backgroundColor(this.sourceSel === o.value
                        ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                      .padding({ left: 12, right: 12, top: 7, bottom: 7 })
                      .borderRadius(14)
                      .onClick((): void => {
                        this.sourceSel = o.value;
                        this.reload(this.termSel, o.value);
                      })
                  }, (o: SelectOption): string => o.value)
                }
                .padding({ right: 4 })
              }.align(Alignment.Top)
              .scrollable(ScrollDirection.Horizontal)
              .scrollBar(BarState.Off)
              .width('100%')
            }

            Row() {
              Text(fmtAgo(this.updatedAt))
                .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
                .layoutWeight(1)
            }
            .width('100%').padding({ left: 4, right: 4 })

            ForEach(this.rows, (c: ElectRow, i: number): void => {
              Column() {
                Row() {
                  Column() {
                    Text(c.name).fontSize(15).fontWeight(FontWeight.Medium)
                      .fontColor(Theme.of(this.isDark).textPrimary)
                      .maxLines(2).textOverflow({ overflow: TextOverflow.Ellipsis })
                    Text(this.meta(c)).fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
                      .margin({ top: 4 })
                  }.layoutWeight(1).alignItems(HorizontalAlign.Start)
                  if (c.status.length > 0) {
                    StatusChip({
                      text: c.status,
                      tone: c.status.indexOf('待') === 0 || c.status.indexOf('未') === 0
                        ? BadgeTone.Muted : BadgeTone.Accent
                    })
                  }
                }.width('100%')

                if (c.schedules.length > 0) {
                  Column({ space: 3 }) {
                    ForEach(c.schedules, (s: string, si: number): void => {
                      Text(s).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                        .width('100%')
                    }, (s: string, si: number): string => s + si.toString())
                  }
                  .width('100%')
                  .margin({ top: 8 })
                } else if (c.timePlace.length > 0) {
                  Text(c.timePlace).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                    .margin({ top: 8 }).width('100%')
                }

                Row() {
                  Text(c.campus.length > 0 ? c.campus : '')
                    .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary).layoutWeight(1)
                  if (c.hasStudents) {
                    Text('选课人数 ' + c.students)
                      .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary).margin({ right: 10 })
                  }
                  Text(fmtCredit(c.credit) + ' 学分')
                    .fontSize(12).fontWeight(FontWeight.Medium).fontColor(Theme.of(this.isDark).textPrimary)
                }.width('100%').margin({ top: 8 })
              }
              .width('100%').padding(16).backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
            }, (c: ElectRow, i: number): string => c.code + c.name + i.toString())

            if (this.err.length > 0) {
              NoticeBar({ text: this.err })
            }
          }
          .width('100%').padding({left: 16, right: 16, bottom: 24})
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
      }
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }

  private meta(c: ElectRow): string {
    const parts: string[] = [];
    if (c.code.length > 0) {
      parts.push(c.code);
    }
    if (c.teacher.length > 0) {
      parts.push(c.teacher);
    }
    if (c.category.length > 0) {
      parts.push(c.category);
    }
    return parts.join(' · ');
  }
}

// ───────────────────────── 空闲教室 RoomFree ─────────────────────────
// 日期 + 星期，按节次|按时间，节次）→ 查询。全部走 jwcxk 真实接口，没有演示数据。
const WEEKDAY_NAMES: string[] = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];

class DropOption {
  key: string = '';
  text: string = '';
  constructor(key: string, text: string) {
    this.key = key;
    this.text = text;
  }
}

@Component
export struct RoomFreePage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  // 从「课表登录」回来时重跑一次；否则页面停在空列表上，要手动退出重进。
  @StorageLink('jwReload') @Watch('onJwReload') jwReload: number = 0;
  @State campusList: Campus[] = [];
  @State campusIdx: number = 0;
  @State buildings: Building[] = [];
  @State buildingId: string = '';
  @State roomsOfBuilding: RoomSimple[] = [];
  @State roomId: string = '';
  @State seatGte: number = -1;
  @State units: TimeUnit[] = [];
  @State unitValue: string = '';
  // 时间维度：byWeek=false → 按日期；true → 按教学周
  @State byWeek: boolean = false;
  // 节次维度：byTime=false → 按节次；true → 按时间段
  @State byTime: boolean = false;
  // 按教学周模式下的星期（数字 1=周一 … 7=周日）
  @State weekday: number = 1;
  @State weekNo: number = 1;
  // 按日期模式选中的那一天（当天 00:00 的时间戳）；星期由它推导，不再单独选
  @State dateMs: number = 0;
  @State loading: boolean = false;
  @State searched: boolean = false;
  @State rooms: FreeRoom[] = [];
  @State err: string = '';
  private static ssoTried: boolean = false;

  aboutToAppear(): void {
    this.weekday = RoomFreePage.today();
    this.weekNo = this.currentWeek();
    this.dateMs = RoomFreePage.startOfDay(new Date()).getTime();
    this.loadCampus();
  }

  onJwReload(): void {
    this.err = '';
    this.searched = false;
    this.rooms = [];
    RoomFreePage.ssoTried = false;
    this.loadCampus();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private static today(): number {
    const d: number = new Date().getDay();
    return d === 0 ? 7 : d;
  }

  private currentWeek(): number {
    const s: ScheduleResult | null = JwDataStore.get().schedule;
    if (s !== null) {
      return currentWeekOf(s);
    }
    return 1;
  }

  private maybeGoSso(msg: string): void {
    // 不要自动跳登录页：页面自己弹走会像闪退。错误留着，由下面的「去完成课表登录」按钮决定。
    DiagLog.add('空闲教室', '会话不可用：' + msg);
  }

  private async loadCampus(): Promise<void> {
    this.loading = true;
    this.err = '';
    try {
      DiagLog.add('空闲教室', '开始读取校区');
      this.campusList = await RoomFreeApi.campuses();
      this.campusIdx = 0;
      DiagLog.add('空闲教室', '校区 ' + this.campusList.length + ' 个');
      await this.loadBuildings();
      await this.loadUnits();
      DiagLog.add('空闲教室', '楼栋 ' + this.buildings.length + ' 个 / 节次 ' + this.units.length + ' 个');
    } catch (e) {
      this.err = (e instanceof Error) ? e.message : '校区读取失败';
      DiagLog.add('空闲教室', '读取失败：' + this.err);
      this.maybeGoSso(this.err);
    }
    this.loading = false;
    DiagLog.add('空闲教室', '读取结束 loading=false');
  }

  private async loadBuildings(): Promise<void> {
    this.buildings = [];
    this.buildingId = '';
    this.roomsOfBuilding = [];
    this.roomId = '';
    if (this.campusList.length === 0) {
      return;
    }
    try {
      this.buildings = await RoomFreeApi.buildings(this.campusList[this.campusIdx].id);
    } catch (e) {
      this.buildings = [];
      DiagLog.add('空闲教室', '楼栋读取失败：' + ((e instanceof Error) ? e.message : '未知'));
    }
  }

  private async loadRooms(): Promise<void> {
    this.roomsOfBuilding = [];
    this.roomId = '';
    if (this.buildingId.length === 0) {
      return;
    }
    try {
      this.roomsOfBuilding = await RoomFreeApi.rooms(this.buildingId);
    } catch (e) {
      this.roomsOfBuilding = [];
    }
  }

  private async loadUnits(): Promise<void> {
    if (this.campusList.length === 0) {
      return;
    }
    try {
      this.units = await RoomFreeApi.units(this.campusList[this.campusIdx].id);
      // 接口要求必须选一个节次（空的 units 服务端直接不返回），默认先选第一个
      this.unitValue = this.units.length > 0 ? this.units[0].value : '';
    } catch (e) {
      this.units = [];
      DiagLog.add('空闲教室', '节次读取失败：' + ((e instanceof Error) ? e.message : '未知'));
    }
  }

  // ── 下拉菜单 ──
  private menuOf(options: DropOption[], field: string): MenuElement[] {
    const out: MenuElement[] = [];
    for (let i: number = 0; i < options.length; i++) {
      const opt: DropOption = options[i];
      out.push({
        value: opt.text,
        action: (): void => { this.pick(field, opt.key); }
      });
    }
    return out;
  }

  private pick(field: string, key: string): void {
    if (field === 'building') {
      this.buildingId = key;
      this.loadRooms();
    } else if (field === 'room') {
      this.roomId = key;
    } else if (field === 'unit') {
      this.unitValue = key;
    } else if (field === 'seat') {
      this.seatGte = Number(key);
    } else if (field === 'weekday') {
      this.weekday = Number(key);
    } else if (field === 'week') {
      this.weekNo = Number(key);
    }
    // 条件变了，上一次的结果就不作数了，避免旧列表顶着新条件显示
    this.searched = false;
    this.rooms = [];
    this.err = '';
  }

  private static startOfDay(d: Date): Date {
    return new Date(d.getFullYear(), d.getMonth(), d.getDate());
  }

  private selectedDate(): Date {
    return new Date(this.dateMs);
  }

  // 按日期模式的星期：由选中日期推导，日期一换星期跟着换
  private dateWeekday(): number {
    const w: number = this.selectedDate().getDay();
    return w === 0 ? 7 : w;
  }

  private weekdayNameOf(w: number): string {
    return w >= 1 && w <= 7 ? WEEKDAY_NAMES[w - 1] : '周一';
  }

  // 打开系统日期选择器，随便选哪一天，星期自动同步
  private openDatePicker(): void {
    DiagLog.add('空闲教室', '打开日期选择器');
    const cur: Date = this.selectedDate();
    this.getUIContext().showDatePickerDialog({
      start: new Date(2000, 0, 1),
      end: new Date(2035, 11, 31),
      selected: cur,
      onDateAccept: (value: Date): void => {
        this.dateMs = RoomFreePage.startOfDay(value).getTime();
        // 换日期就是换条件，旧结果清掉，避免旧列表顶着新日期显示
        this.searched = false;
        this.rooms = [];
        this.err = '';
        DiagLog.add('空闲教室', '选中日期 ' + RoomFreePage.ymd(this.selectedDate()));
      }
    });
  }

  private allUnitValues(): string[] {
    const out: string[] = [];
    for (let i: number = 0; i < this.units.length; i++) {
      out.push(this.units[i].value);
    }
    if (out.length > 0) {
      return out;
    }
    // 节次接口没取到时兜底：学校当前作息就是 1–15 节
    for (let i: number = 1; i <= 15; i++) {
      out.push(i.toString());
    }
    return out;
  }

  private campusOptions(): DropOption[] {
    const out: DropOption[] = [];
    for (let i: number = 0; i < this.campusList.length; i++) {
      out.push(new DropOption(this.campusList[i].id, this.campusList[i].nameZh));
    }
    return out;
  }

  private buildingOptions(): DropOption[] {
    const out: DropOption[] = [new DropOption('', '全部')];
    for (let i: number = 0; i < this.buildings.length; i++) {
      out.push(new DropOption(this.buildings[i].id, this.buildings[i].nameZh));
    }
    return out;
  }

  private roomOptions(): DropOption[] {
    const out: DropOption[] = [new DropOption('', '全部')];
    for (let i: number = 0; i < this.roomsOfBuilding.length; i++) {
      out.push(new DropOption(this.roomsOfBuilding[i].id, this.roomsOfBuilding[i].nameZh));
    }
    return out;
  }

  private unitOptions(): DropOption[] {
    const out: DropOption[] = [new DropOption('', '全天')];
    for (let i: number = 0; i < this.units.length; i++) {
      out.push(new DropOption(this.units[i].value, this.units[i].name));
    }
    return out;
  }

  private seatOptions(): DropOption[] {
    const out: DropOption[] = [new DropOption('-1', '不限')];
    out.push(new DropOption('30', '30 座以上'));
    out.push(new DropOption('60', '60 座以上'));
    out.push(new DropOption('100', '100 座以上'));
    return out;
  }

  private weekdayOptions(): DropOption[] {
    const out: DropOption[] = [];
    for (let i: number = 0; i < WEEKDAY_NAMES.length; i++) {
      out.push(new DropOption((i + 1).toString(), WEEKDAY_NAMES[i]));
    }
    return out;
  }

  private weekOptions(): DropOption[] {
    const out: DropOption[] = [];
    for (let i: number = 1; i <= 20; i++) {
      out.push(new DropOption(i.toString(), '第 ' + i + ' 周'));
    }
    return out;
  }

  private dayOptions(): DropOption[] {
    return [new DropOption('0', '今天'), new DropOption('1', '明天'), new DropOption('2', '后天')];
  }

  // 当前选项的文字（下拉右边显示）
  private textOf(options: DropOption[], key: string): string {
    for (let i: number = 0; i < options.length; i++) {
      if (options[i].key === key) {
        return options[i].text;
      }
    }
    return options.length > 0 ? options[0].text : '';
  }

  private weekdayText(): string {
    return this.weekdayNameOf(this.byWeek ? this.weekday : this.dateWeekday());
  }

  private dateText(): string {
    const d: Date = this.selectedDate();
    return (d.getMonth() + 1) + '月' + d.getDate() + '日';
  }

  private static ymd(d: Date): string {
    const m: string = (d.getMonth() + 1) < 10 ? '0' + (d.getMonth() + 1) : (d.getMonth() + 1).toString();
    const day: string = d.getDate() < 10 ? '0' + d.getDate() : d.getDate().toString();
    return d.getFullYear() + '-' + m + '-' + day;
  }

  private async query(): Promise<void> {
    DiagLog.add('空闲教室', '点击查询 loading=' + this.loading + ' campus=' + this.campusList.length +
      ' units=' + this.units.length);
    if (this.loading || this.campusList.length === 0) {
      return;
    }
    // 基础数据（楼栋/节次）本身就没读到，是会话失效：直接给登录引导，别发一个必然 500 的请求。
    if (this.buildings.length === 0 && this.units.length === 0 &&
      (this.err.indexOf('失效') >= 0 || this.err.indexOf('登录') >= 0)) {
      this.err = '需要先登录课表系统';
      this.searched = false;
      return;
    }
    this.loading = true;
    this.err = '';
    try {
      const p: FreeListParam = emptyFreeParam(this.campusList[this.campusIdx].id);
      p.buildingId = this.buildingId;
      p.roomId = this.roomId;
      p.seatsForLessonGte = this.seatGte;
      p.byWeek = this.byWeek;
      p.byTime = this.byTime;
      if (this.byWeek) {
        p.weekdays = [this.weekday.toString()];
        p.weeks = [this.weekNo.toString()];
      } else {
        p.weekdays = [this.dateWeekday().toString()];
        p.startDateTime = RoomFreePage.ymd(this.selectedDate());
        p.endDateTime = RoomFreePage.ymd(this.selectedDate());
      }
      if (this.byTime) {
        p.startTime = '08:00';
        p.endTime = '21:00';
      } else {
        // 服务端要求 units 不能为空：少这个字段直接 NullPointerException → 500。
        // 「全天」= 所有节次都要空，就把当前校区的全部节次发上去。
        p.units = this.unitValue.length > 0 ? [this.unitValue] : this.allUnitValues();
      }
      this.rooms = await RoomFreeApi.query(p);
      this.searched = true;
    } catch (e) {
      this.searched = true;
      this.rooms = [];
      this.err = (e instanceof Error) ? e.message : '查询失败';
      // 会话失效时服务端返回的是错误页（HTTP 500 / 登录页），不是可读的业务失败。
      if (this.err.indexOf('500') >= 0 || this.err.indexOf('失效') >= 0 ||
        this.err.indexOf('登录') >= 0) {
        this.err = '需要先登录课表系统';
      }
      this.maybeGoSso(this.err);
    }
    this.loading = false;
  }

  @Builder
  sectionTitle(t: string) {
    Text(t)
      .fontSize(15)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.theme().textPrimary)
      .width('100%')
      .margin({ bottom: 10 })
  }

  // 下拉行：左边标签，右边「值 ▾」，点了弹原生菜单
  @Builder
  drop(label: string, value: string, options: DropOption[], field: string) {
    Row() {
      Text(label)
        .fontSize(12.5)
        .fontColor(this.theme().textSecondary)
      Blank()
      Text(value + '  ▾')
        .fontSize(12.5)
        .fontColor(this.theme().textPrimary)
    }
    .width('100%')
    .height(40)
    .padding({ left: 2, right: 2 })
    .bindMenu(this.menuOf(options, field))
  }

  // 分段控件（field 决定改哪个开关；闭包参数在 @Builder 里不可靠，这里用字段名分发）
  @Builder
  segment(field: string, left: string, right: string) {
    Row() {
      Text(left)
        .fontSize(12.5)
        .fontColor(this.segRight(field) ? this.theme().textSecondary : '#FFFFFF')
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .height(34)
        .borderRadius(9)
        .backgroundColor(this.segRight(field) ? Color.Transparent : this.theme().primary)
        .onClick((): void => { this.setSeg(field, false); })
      Text(right)
        .fontSize(12.5)
        .fontColor(this.segRight(field) ? '#FFFFFF' : this.theme().textSecondary)
        .textAlign(TextAlign.Center)
        .layoutWeight(1)
        .height(34)
        .borderRadius(9)
        .backgroundColor(this.segRight(field) ? this.theme().primary : Color.Transparent)
        .onClick((): void => { this.setSeg(field, true); })
    }
    .width('100%')
    .padding(3)
    .backgroundColor(this.theme().surfaceAlt)
    .borderRadius(11)
    .margin({ bottom: 6 })
  }

  private segRight(field: string): boolean {
    return field === 'week' ? this.byWeek : this.byTime;
  }

  private setSeg(field: string, right: boolean): void {
    if (field === 'week') {
      this.byWeek = right;
    } else {
      this.byTime = right;
    }
  }

  // 切换日期/教学周、节次/时间：条件变了，旧结果不能继续顶在下面
  private switchMode(byWeek: boolean): void {
    if (this.byWeek !== byWeek) {
      this.byWeek = byWeek;
      this.searched = false;
      this.rooms = [];
      this.err = '';
    }
  }

  private switchTime(byTime: boolean): void {
    if (this.byTime !== byTime) {
      this.byTime = byTime;
      this.searched = false;
      this.rooms = [];
      this.err = '';
    }
  }

  // 下拉当前值的文字。必须由 build() 直接调用（不能塞进带参数的 @Builder 里，
  // 那样 ArkUI 会把首次渲染的值缓存住，状态变了也不刷新）。
  private buildingText(): string {
    return this.textOf(this.buildingOptions(), this.buildingId);
  }

  private roomText(): string {
    return this.textOf(this.roomOptions(), this.roomId);
  }

  private seatText(): string {
    return this.seatGte < 0 ? '不限' : (this.seatGte + ' 座以上');
  }

  private weekText(): string {
    return this.textOf(this.weekOptions(), this.weekNo.toString());
  }

  private unitText(): string {
    return this.textOf(this.unitOptions(), this.unitValue);
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '空闲教室',
      actionLabel: this.loading ? '读取中' : '刷新',
      actionEnabled: !this.loading,
      onAction: (): void => { this.loadCampus(); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 14 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
          if (this.campusList.length === 0 && !this.loading) {
            StatePanel({
              title: '需要先登录课表系统',
              body: '登录后自动加载校区与教室类型。',
              isError: this.err.length > 0,
              actionLabel: '去完成课表登录',
              onAction: (): void => { Router.push('jwcxk_login'); }
            })
          }

          // 教室
          Column() {
            this.sectionTitle('教室')
            Row({ space: 8 }) {
              ForEach(this.campusList, (c: Campus, i: number): void => {
                Text(c.nameZh)
                  .fontSize(12)
                  .fontColor(this.campusIdx === i ? '#FFFFFF' : this.theme().textSecondary)
                  .backgroundColor(this.campusIdx === i ? this.theme().primary : this.theme().surfaceAlt)
                  .padding({ left: 12, right: 12, top: 6, bottom: 6 })
                  .borderRadius(13)
                  .onClick((): void => {
                    this.campusIdx = i;
                    this.searched = false;
                    this.rooms = [];
                    this.loadBuildings();
                    this.loadUnits();
                  })
              }, (c: Campus): string => c.id)
            }
            .width('100%')
            .margin({ bottom: 6 })

            Row() {
              Text('教学楼')
                .fontSize(12.5)
                .fontColor(this.theme().textSecondary)
              Blank()
              Text(this.buildingText() + '  ▾')
                .fontSize(12.5)
                .fontColor(this.theme().textPrimary)
            }
            .width('100%')
            .height(40)
            .padding({ left: 2, right: 2 })
            .bindMenu(this.menuOf(this.buildingOptions(), 'building'))

            Row() {
              Text('教室')
                .fontSize(12.5)
                .fontColor(this.theme().textSecondary)
              Blank()
              Text(this.roomText() + '  ▾')
                .fontSize(12.5)
                .fontColor(this.theme().textPrimary)
            }
            .width('100%')
            .height(40)
            .padding({ left: 2, right: 2 })
            .bindMenu(this.menuOf(this.roomOptions(), 'room'))

            Row() {
              Text('座位与类型')
                .fontSize(12.5)
                .fontColor(this.theme().textSecondary)
              Blank()
              Text(this.seatText() + '  ▾')
                .fontSize(12.5)
                .fontColor(this.theme().textPrimary)
            }
            .width('100%')
            .height(40)
            .padding({ left: 2, right: 2 })
            .bindMenu(this.menuOf(this.seatOptions(), 'seat'))
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.theme().surface)
          .borderRadius(16)
          .alignItems(HorizontalAlign.Start)

          // 时间
          Column() {
            this.sectionTitle('时间')
            // 按日期 / 按教学周（分段控件内联，避免 Builder 参数缓存导致选中态不刷新）
            Row() {
              Text('按日期')
                .fontSize(12.5)
                .fontColor(this.byWeek ? this.theme().textSecondary : '#FFFFFF')
                .textAlign(TextAlign.Center)
                .layoutWeight(1)
                .height(34)
                .borderRadius(9)
                .backgroundColor(this.byWeek ? Color.Transparent : this.theme().primary)
                .onClick((): void => { this.switchMode(false); })
              Text('按教学周')
                .fontSize(12.5)
                .fontColor(this.byWeek ? '#FFFFFF' : this.theme().textSecondary)
                .textAlign(TextAlign.Center)
                .layoutWeight(1)
                .height(34)
                .borderRadius(9)
                .backgroundColor(this.byWeek ? this.theme().primary : Color.Transparent)
                .onClick((): void => { this.switchMode(true); })
            }
            .width('100%')
            .padding(3)
            .backgroundColor(this.theme().surfaceAlt)
            .borderRadius(11)
            .margin({ bottom: 6 })

            if (this.byWeek) {
              Row({ space: 10 }) {
                Column() {
                  Row() {
                    Text('周次')
                      .fontSize(12.5)
                      .fontColor(this.theme().textSecondary)
                    Blank()
                    Text(this.weekText() + '  ▾')
                      .fontSize(12.5)
                      .fontColor(this.theme().textPrimary)
                  }
                  .width('100%')
                  .height(40)
                  .bindMenu(this.menuOf(this.weekOptions(), 'week'))
                }.layoutWeight(1)
                Column() {
                  Row() {
                    Text('星期')
                      .fontSize(12.5)
                      .fontColor(this.theme().textSecondary)
                    Blank()
                    Text(this.weekdayText() + '  ▾')
                      .fontSize(12.5)
                      .fontColor(this.theme().textPrimary)
                  }
                  .width('100%')
                  .height(40)
                  .bindMenu(this.menuOf(this.weekdayOptions(), 'weekday'))
                }.layoutWeight(1)
              }.width('100%')
            } else {
              // 按日期：点日期弹系统日期选择器，星期由选中的日期推导（只读），两者永远同步
              Row() {
                Text('日期')
                  .fontSize(12.5)
                  .fontColor(this.theme().textSecondary)
                Blank()
                Text(this.dateText() + '  ' + this.weekdayText() + '  ▾')
                  .fontSize(12.5)
                  .fontColor(this.theme().textPrimary)
              }
              .width('100%')
              .height(40)
              .padding({ left: 2, right: 2 })
              .onClick((): void => { this.openDatePicker(); })

              Row() {
                Text('星期')
                  .fontSize(12.5)
                  .fontColor(this.theme().textSecondary)
                Blank()
                Text(this.weekdayText())
                  .fontSize(12.5)
                  .fontColor(this.theme().textPrimary)
              }
              .width('100%')
              .height(40)
              .padding({ left: 2, right: 2 })
            }

            // 按节次 / 按时间
            Row() {
              Text('按节次')
                .fontSize(12.5)
                .fontColor(this.byTime ? this.theme().textSecondary : '#FFFFFF')
                .textAlign(TextAlign.Center)
                .layoutWeight(1)
                .height(34)
                .borderRadius(9)
                .backgroundColor(this.byTime ? Color.Transparent : this.theme().primary)
                .onClick((): void => { this.switchTime(false); })
              Text('按时间')
                .fontSize(12.5)
                .fontColor(this.byTime ? '#FFFFFF' : this.theme().textSecondary)
                .textAlign(TextAlign.Center)
                .layoutWeight(1)
                .height(34)
                .borderRadius(9)
                .backgroundColor(this.byTime ? this.theme().primary : Color.Transparent)
                .onClick((): void => { this.switchTime(true); })
            }
            .width('100%')
            .padding(3)
            .backgroundColor(this.theme().surfaceAlt)
            .borderRadius(11)
            .margin({ bottom: 6 })

            if (this.byTime) {
              Row() {
                Text('时段')
                  .fontSize(12.5)
                  .fontColor(this.theme().textSecondary)
                Blank()
                Text('08:00 - 21:00')
                  .fontSize(12.5)
                  .fontColor(this.theme().textPrimary)
              }
              .width('100%')
              .height(40)
              .padding({ left: 2, right: 2 })
            } else {
              Row() {
                Text('节次')
                  .fontSize(12.5)
                  .fontColor(this.theme().textSecondary)
                Blank()
                Text(this.unitText() + '  ▾')
                  .fontSize(12.5)
                  .fontColor(this.theme().textPrimary)
              }
              .width('100%')
              .height(40)
              .padding({ left: 2, right: 2 })
              .bindMenu(this.menuOf(this.unitOptions(), 'unit'))
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.theme().surface)
          .borderRadius(16)
          .alignItems(HorizontalAlign.Start)

          Button(this.loading ? '查询中…' : '查询', { type: ButtonType.Capsule })
            .width('100%')
            .height(46)
            .enabled(!this.loading)
            .backgroundColor(this.theme().primary)
            .fontColor('#FFFFFF')
            .fontSize(15)
            .onClick((): void => { this.query(); })

          if (this.err.length > 0) {
            Column({ space: 8 }) {
              Text((this.err.indexOf('登录') >= 0 || this.err.indexOf('失效') >= 0)
                ? '需要先登录课表系统' : this.err)
                .fontSize(12)
                .fontColor('#B23A3A')
                .width('100%')
              if (this.err.indexOf('登录') >= 0 || this.err.indexOf('失效') >= 0) {
                Button('去完成课表登录', { type: ButtonType.Capsule })
                  .height(34)
                  .fontSize(13)
                  .backgroundColor(this.theme().primary)
                  .fontColor('#FFFFFF')
                  .onClick((): void => { Router.push('jwcxk_login'); })
              }
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)
          }

          if (this.searched) {
            Text(this.err.length === 0
              ? ('空闲 ' + this.rooms.length + ' 间 · ' + this.campusList[this.campusIdx].nameZh +
                 ' · ' + this.weekdayText() +
                 (this.byWeek ? (' · 第 ' + this.weekNo + ' 周') : (' · ' + this.dateText())) +
                 (this.byTime ? ' · 08:00 - 21:00' : (' · ' + this.unitText())))
              : '')
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
              .width('100%')
          }

          if (this.searched && this.rooms.length === 0 && this.err.length === 0) {
            StatePanel({ title: '这段时间没有空教室', body: '换一天，或把节次放宽到全天。' })
          }

          ForEach(this.rooms, (r: FreeRoom): void => {
            Row({ space: 12 }) {
              Column({ space: 3 }) {
                Text(r.nameZh)
                  .fontSize(15)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(this.theme().textPrimary)
                Text(r.buildingName + (r.floor > 0 ? ' · ' + r.floor + ' 楼' : ''))
                  .fontSize(11.5)
                  .fontColor(this.theme().textSecondary)
              }
              .layoutWeight(1)
              .alignItems(HorizontalAlign.Start)
              Text((r.seatsForLesson > 0 ? r.seatsForLesson + ' 座' : '') +
                (r.roomTypeName.length > 0 ? ' · ' + r.roomTypeName : ''))
                .fontSize(11.5)
                .fontColor(this.theme().primary)
            }
            .width('100%')
            .padding({ left: 14, right: 14, top: 12, bottom: 12 })
            .backgroundColor(this.theme().surface)
            .borderRadius(14)
          }, (r: FreeRoom): string => 'fr' + r.id + r.nameZh)
        }
        .width('100%')
        .padding({left: 16, right: 16, bottom: 24})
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

// ───────────────────────── 登录状态 ─────────────────────────
// ＋ 最近验证时间），下面依次「统一认证票据」「业务系统」「图书馆空间」，最后三个按钮。
// 数据全部来自本机真实会话状态，不做「全部正常」的假卡。
class SysChip {
  name: string = '';
  ok: boolean = false;
  lib: boolean = false;
  constructor(name: string, ok: boolean, lib: boolean) {
    this.name = name;
    this.ok = ok;
    this.lib = lib;
  }
}

class SysLine {
  key: string = '';
  name: string = '';
  ok: boolean = false;
  constructor(key: string, name: string, ok: boolean) {
    this.key = key;
    this.name = name;
    this.ok = ok;
  }
}

@Component
export struct LoginStatusPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State zfOk: boolean = false;
  @State jwOk: boolean = false;
  @State zhOk: boolean = false;
  @State libOk: boolean = false;
  @State busy: boolean = false;
  @State msg: string = '';
  @State lastAt: number = 0;

  aboutToAppear(): void {
    this.refreshState();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private pad2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  private agoText(ts: number): string {
    if (ts <= 0) {
      return '—';
    }
    const d: Date = new Date(ts);
    return (d.getMonth() + 1) + '-' + this.pad2(d.getDate()) + ' ' +
      this.pad2(d.getHours()) + ':' + this.pad2(d.getMinutes());
  }

  private refreshState(): void {
    const app: AppState = AppState.get();
    this.zfOk = app.session.getZfSid().length > 0 || app.cookies.hasSessionFor(AppConst.ZF_ORIGIN);
    this.jwOk = app.cookies.hasSessionFor(AppConst.JWCXK_ORIGIN);
    this.zhOk = app.cookies.hasSessionFor(AppConst.ZHXG_ORIGIN);
    const lib: LibraryStatus | null = LibraryStore.status();
    this.libOk = lib !== null && lib.ok;
    this.lastAt = app.session.lastVisitAt();
  }

  private chips(): SysChip[] {
    return [
      new SysChip('教务', this.zfOk, false),
      new SysChip('课表', this.jwOk, false),
      new SysChip('学工', this.zhOk, false),
      new SysChip('图书馆', this.libOk, true)
    ];
  }

  private okCount(): number {
    let n: number = 0;
    const list: SysChip[] = this.chips();
    for (let i: number = 0; i < list.length; i++) {
      if (list[i].ok) {
        n++;
      }
    }
    return n;
  }

  private needCount(): number {
    return this.chips().length - this.okCount();
  }

  private summaryText(): string {
    return this.needCount().toString() + ' 个需验证，' + this.okCount().toString() + ' 个可用';
  }

  // 票根剩余按「统一认证 14 天有效期」估算（只在本地记了登录时间点，不猜服务端票据）
  private ticketDaysLeft(): string {
    const at: number = Prefs.getNumber(Prefs.CAS_LOGIN_AT, 0);
    if (at <= 0) {
      return '';
    }
    const days: number = Math.max(0, 14 - Math.floor((Date.now() - at) / 86400000));
    return '预计还剩 ' + days.toString() + ' 天';
  }

  private lines(): SysLine[] {
    return [
      new SysLine('zf', '教务系统', this.zfOk),
      new SysLine('jw', '课表系统', this.jwOk),
      new SysLine('zh', '智慧学工', this.zhOk)
    ];
  }

  private async verify(): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    this.msg = '';
    const app: AppState = AppState.get();
    let ok: number = 0;
    const systems: AuthSystem[] = [AuthSystem.ZF, AuthSystem.JWCXK, AuthSystem.ZHXG];
    for (let i: number = 0; i < systems.length; i++) {
      try {
        await app.session.require(systems[i]);
        ok++;
      } catch (e) {
        DiagLog.add('登录状态', '复检失败 ' + systems[i] + '：' + ((e instanceof Error) ? e.message : ''));
      }
    }
    this.refreshState();
    this.msg = ok === systems.length ? '统一认证有效，可点「刷新状态」再看一次'
      : ('统一认证已失效（' + ok + '/' + systems.length + ' 可用），点「验证」重新登录');
    this.busy = false;
  }

  private go(key: string): void {
    if (key === 'zf' || key === 'jw') {
      Router.push('jwcxk_login');
    } else if (key === 'zh') {
      Router.push('zhxg');
    } else {
      Router.push('library');
    }
  }

  private quit(): void {
    AppState.get().session.logout();
    JwDataStore.get().clearZf();
    Router.back();
  }

  @Builder
  section(title: string) {
    Text(title)
      .fontSize(13)
      .fontColor(this.theme().textSecondary)
      .width('100%')
      .padding({ left: 4, top: 6 })
  }

  @Builder
  dot(ok: boolean) {
    Row()
      .width(9)
      .height(9)
      .borderRadius(5)
      .backgroundColor(ok ? this.theme().primary : '#E0736A')
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false, title: '登录状态' 
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 10 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 10))
          // ① 汇总卡
          Column({ space: 12 }) {
            Text(this.summaryText())
              .fontSize(19)
              .fontWeight(FontWeight.Medium)
              .fontColor(this.needCount() > 0 ? '#E08A5E' : this.theme().textPrimary)
            Flex({ wrap: FlexWrap.Wrap }) {
              ForEach(this.chips(), (c: SysChip): void => {
                Text(c.name + ' · ' + (c.ok ? '可用' : (c.lib ? '已过期' : '需验证')))
                  .fontSize(11)
                  .fontColor(c.ok ? this.theme().primary : '#E0736A')
                  .padding({ left: 9, right: 9, top: 3, bottom: 3 })
                  .margin({ right: 8, bottom: 6 })
                  .backgroundColor(c.ok ? this.theme().primarySoft : this.theme().surfaceAlt)
                  .borderRadius(9)
              }, (c: SysChip): string => 'chip-' + c.name + (c.ok ? '1' : '0'))
            }
            .width('100%')
            Text('最近验证 · ' + this.agoText(this.lastAt))
              .fontSize(11.5)
              .fontColor(this.theme().textSecondary)
          }
          .width('100%')
          .padding(16)
          .backgroundColor(this.theme().surface)
          .borderRadius(20)
          .alignItems(HorizontalAlign.Start)

          if (this.msg.length > 0) {
            Text(this.msg)
              .fontSize(11.5)
              .fontColor(this.theme().textSecondary)
              .width('100%')
          }

          // ② 统一认证票据
          this.section('统一认证票据')
          Row() {
            Column({ space: 4 }) {
              Text('票根')
                .fontSize(14.5)
                .fontColor(this.theme().textPrimary)
              Text((this.ticketDaysLeft().length > 0 ? this.ticketDaysLeft() + ' · ' : '') +
                '最近复检 ' + this.agoText(this.lastAt))
                .fontSize(11.5)
                .fontColor(this.theme().textSecondary)
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
          }
          .width('100%')
          .padding({ left: 16, right: 16, top: 14, bottom: 14 })
          .backgroundColor(this.theme().surface)
          .borderRadius(16)

          // ③ 业务系统（教务 / 课表 / 学工，统一认证覆盖的三套）
          this.section('业务系统')
          Column() {
            ForEach(this.lines(), (l: SysLine, i: number): void => {
              Row({ space: 10 }) {
                this.dot(l.ok)
                Text(l.name)
                  .fontSize(14.5)
                  .fontColor(this.theme().textPrimary)
                  .layoutWeight(1)
                Text(l.ok ? '可用' : '需登录')
                  .fontSize(12)
                  .fontColor(l.ok ? this.theme().primary : '#E0736A')
                Text('验证')
                  .fontSize(12)
                  .fontColor(this.theme().primary)
                  .padding({ left: 8, right: 8, top: 3, bottom: 3 })
                  .backgroundColor(this.theme().primarySoft)
                  .borderRadius(6)
                  .onClick((): void => { this.go(l.key); })
              }
              .width('100%')
              .padding({ left: 14, right: 14, top: 13, bottom: 13 })
              .alignItems(VerticalAlign.Center)

              if (i < this.lines().length - 1) {
                Divider().color(this.theme().divider).margin({ left: 34, right: 14 })
              }
            }, (l: SysLine): string => 'sys-' + l.key + (l.ok ? '1' : '0'))
          }
          .width('100%')
          .backgroundColor(this.theme().surface)
          .borderRadius(16)

          // ④ 图书馆空间（独立账号）
          this.section('图书馆空间')
          Row({ space: 10 }) {
            this.dot(this.libOk)
            Text('图书馆空间')
              .fontSize(14.5)
              .fontColor(this.theme().textPrimary)
              .layoutWeight(1)
            Text(this.libOk ? '可用' : '已过期')
              .fontSize(12)
              .fontColor(this.libOk ? this.theme().primary : '#E0736A')
            Text('去登录')
              .fontSize(12)
              .fontColor(this.theme().primary)
              .onClick((): void => { this.go('lib'); })
          }
          .width('100%')
          .padding({ left: 14, right: 14, top: 14, bottom: 14 })
          .backgroundColor(this.theme().surface)
          .borderRadius(16)
          .alignItems(VerticalAlign.Center)

          Text('二次验证在应用内完成，不保存密码。')
            .fontSize(11)
            .fontColor(this.theme().textSecondary)
            .width('100%')
            .padding({ left: 4, top: 4 })

          // ⑤ 底部按钮
          Row({ space: 10 }) {
            Text(this.busy ? '刷新中…' : '刷新状态')
              .fontSize(13)
              .fontColor('#FFFFFF')
              .padding({ left: 18, right: 18, top: 9, bottom: 9 })
              .backgroundColor(this.theme().primary)
              .borderRadius(20)
              .onClick((): void => { this.verify(); })
            Text('登录诊断')
              .fontSize(13)
              .fontColor(this.theme().textPrimary)
              .layoutWeight(1)
              .textAlign(TextAlign.Center)
              .onClick((): void => { Router.push('diag'); })
            Text('退出登录')
              .fontSize(13)
              .fontColor('#E0736A')
              .padding({ left: 10, right: 10, top: 9, bottom: 9 })
              .onClick((): void => { this.quit(); })
          }
          .width('100%')
          .padding({ top: 8 })
        }
        .width('100%')
        .padding({left: 16, right: 16, bottom: 24})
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

// ───────────────────────── 诊断日志 Diag ─────────────────────────
// 全部来自本机真实捕获：每次抓页、解析、登录、失败都写一行，页面响应只留头部片段。
@Component
export struct DiagPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State lines: string[] = [];
  @State total: number = 0;
  @State diagOn: boolean = DiagLog.isEnabled();
  @State hint: string = '';
  @State logsExpanded: boolean = false;
  private copiedShown: number = 0;

  aboutToAppear(): void {
    this.reload();
  }

  private reload(): void {
    this.total = DiagLog.count();
    this.lines = DiagLog.tail(400);
    this.diagOn = DiagLog.isEnabled();
  }

  private p2(n: number): string {
    return n < 10 ? '0' + n.toString() : n.toString();
  }

  private fileName(): string {
    const d: Date = new Date();
    return '狮山通诊断日志_' + d.getFullYear().toString() + this.p2(d.getMonth() + 1)
      + this.p2(d.getDate()) + '_' + this.p2(d.getHours()) + this.p2(d.getMinutes())
      + this.p2(d.getSeconds()) + '.txt';
  }

  // 系统文件选择器：由用户自己决定保存目录，不再固定落到应用私有目录。
  private async exportToFile(): Promise<void> {
    try {
      const ctx: common.Context = getContext(this) as common.Context;
      const p: picker.DocumentViewPicker = new picker.DocumentViewPicker(ctx);
      const opt: picker.DocumentSaveOptions = { newFileNames: [this.fileName()] };
      const uris: string[] = await p.save(opt);
      if (uris === undefined || uris.length === 0) {
        this.hint = '已取消导出';
        return;
      }
      const f: fileIo.File = fileIo.openSync(uris[0],
        fileIo.OpenMode.READ_WRITE | fileIo.OpenMode.CREATE | fileIo.OpenMode.TRUNC);
      try {
        fileIo.writeSync(f.fd, DiagLog.exportText());
      } finally {
        fileIo.closeSync(f.fd);
      }
      this.hint = '已导出（已脱敏），已保存到所选位置';
    } catch (e) {
      this.hint = '导出失败或已取消';
    }
  }

  // 剪贴板对单次文本长度有限制，先保最新的日志；能全量就全量，超限时只带最新的一段。
  private buildCopyText(limit: number): string {
    const total: number = this.lines.length;
    const headBase: string = '狮山通 诊断日志（已脱敏）\n导出于 ' + this.p2(new Date().getMonth() + 1)
      + '-' + this.p2(new Date().getDate()) + ' ' + this.p2(new Date().getHours())
      + ':' + this.p2(new Date().getMinutes()) + ':' + this.p2(new Date().getSeconds())
      + '\n共 ' + total + ' 条';
    const bodyLimit: number = limit > headBase.length + 80 ? limit - headBase.length - 80 : 200;
    const picked: string[] = [];
    let size: number = 0;
    for (let i: number = total - 1; i >= 0; i--) {
      const line: string = this.lines[i];
      const need: number = line.length + 1;
      if (picked.length === 0 && need > bodyLimit) {
        picked.push(line.substring(0, Math.max(0, bodyLimit - 2)) + '…');
        break;
      }
      if (size + need > bodyLimit) {
        break;
      }
      picked.push(line);
      size += need;
    }
    this.copiedShown = picked.length;
    let head: string = headBase + '\n（时间倒序，最新在前';
    if (picked.length < total) {
      head += '；剪贴板长度有限，仅含最新 ' + picked.length + ' 条';
    }
    head += '）\n----------------------------------------\n';
    // picked 本身按新→旧收集；目标 App 粘贴时若再截断，留在开头的是最新日志。
    return head + picked.join('\n') + '\n';
  }

  private copyAll(): void {
    try {
      if (this.total === 0) {
        this.hint = '暂无日志可复制';
        return;
      }
      const data: pasteboard.PasteData = pasteboard.createData(
        pasteboard.MIMETYPE_TEXT_PLAIN, this.buildCopyText(10000));
      pasteboard.getSystemPasteboard().setData(data).then((): void => {
        if (this.copiedShown < this.lines.length) {
          this.hint = '已复制最新 ' + this.copiedShown + ' 条（共 ' + this.lines.length + ' 条）';
        } else {
          this.hint = '已复制全部 ' + this.copiedShown + ' 条（最新在前）';
        }
      }).catch((): void => {
        this.hint = '复制失败';
      });
    } catch (e) {
      this.hint = '复制失败';
    }
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false,
      title: '诊断日志',
      // 下拉刷新：系统 Refresh 自带的转圈动画
      pullEnabled: true,
      pull: (done: () => void): void => { this.reload(); setTimeout((): void => { done(); }, 900); },
      onAction: (): void => { this.reload(); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 10 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 10))
          Row() {
            Column() {
              Text('记录诊断日志')
                .fontSize(15)
                .fontColor(Theme.of(this.isDark).textPrimary)
              Text('只存本机 · 不联网 · 导出前自动脱敏')
                .fontSize(11)
                .fontColor(Theme.of(this.isDark).textSecondary)
                .margin({ top: 4 })
            }
            .alignItems(HorizontalAlign.Start)
            .layoutWeight(1)
            Toggle({ type: ToggleType.Switch, isOn: this.diagOn })
              .selectedColor(Theme.of(this.isDark).primary)
              .onChange((on: boolean): void => {
                DiagLog.setEnabled(on);
                this.reload();
              })
          }
          .width('100%')
          .padding(16)
          .backgroundColor(Theme.of(this.isDark).surface)
          .borderRadius(12)

          Text('日志')
            .fontSize(12)
            .fontColor(Theme.of(this.isDark).textSecondary)
            .width('100%')
            .padding({ left: 4 })

          Column({ space: 14 }) {
            Column({ space: 4 }) {
              Text('已记录')
                .fontSize(12)
                .fontColor(Theme.of(this.isDark).textSecondary)
              Row({ space: 10 }) {
                Text(this.total + ' 条')
                  .fontSize(22)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.of(this.isDark).textPrimary)
                if (this.total > 0) {
                  Text(this.logsExpanded ? '收起' : '展开')
                    .fontSize(12)
                    .fontColor(Theme.of(this.isDark).primary)
                }
              }
              .onClick((): void => {
                if (this.total > 0) {
                  this.logsExpanded = !this.logsExpanded;
                }
              })
            }
            .width('100%')
            .alignItems(HorizontalAlign.Start)

            Row({ space: 10 }) {
              Button('复制', { type: ButtonType.Capsule })
                .layoutWeight(1).height(44)
                .backgroundColor(Theme.of(this.isDark).surfaceAlt)
                .fontColor(Theme.of(this.isDark).textPrimary)
                .onClick((): void => { this.copyAll(); })

              Button('导出日志', { type: ButtonType.Capsule })
                .layoutWeight(1).height(44)
                .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
                .onClick((): void => { this.exportToFile(); })

              Text('清空')
                .fontSize(13)
                .fontColor('#B23A3A')
                .padding({ left: 4, right: 2 })
                .onClick((): void => {
                  DiagLog.clear();
                  this.logsExpanded = false;
                  this.hint = '已清空';
                  this.reload();
                })
            }
            .width('100%')

            if (this.hint.length > 0) {
              Text(this.hint)
                .fontSize(11)
                .fontColor(Theme.of(this.isDark).primary)
                .width('100%')
            }
          }
          .width('100%')
          .padding(16)
          .backgroundColor(Theme.of(this.isDark).surface)
          .borderRadius(12)

          if (this.total === 0) {
            StatePanel({ title: '暂无日志', body: '登录并刷新一次数据后，这里会出现真实的抓页与解析记录。' })
          } else if (this.logsExpanded) {
            Column() {
              ForEach(this.lines, (l: string, i: number): void => {
                Text(l)
                  .fontSize(10)
                  .fontColor(Theme.of(this.isDark).textSecondary)
                  .width('100%')
                  .padding({ top: 3, bottom: 3 })
              }, (l: string, i: number): string => i.toString() + l.length.toString())
            }
            .width('100%')
            .padding(14)
            .backgroundColor(Theme.of(this.isDark).surface)
            .borderRadius(12)
          }
        }
        .width('100%').padding({left: 16, right: 16, bottom: 24})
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
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }
}

// ───────────────────────── 智慧学工 Zhxg ─────────────────────────
interface ZhxgEntry { label: string; sub: string; route: string; }

// 只保留已落地的 1 项，避免整页都是「暂未开放」的空入口。
const ZHXG_ENTRIES: ZhxgEntry[] = [
  { label: '假期去向登记', sub: '离校 / 留校 / 返校状态与历史', route: 'zhxg_holiday' }
];

@Component
export struct ZhxgPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;

  private open(): void {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    BrowserUtil.openLink(ctx, AppConst.ZHXG_ORIGIN);
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false, title: '智慧学工' 
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 8 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 8))
          NoticeBar({ text: '学工域页面不做抓取解析（与上游客户端一致的隐私策略）。下面每项都会在官方页面里办理，登录态沿用系统浏览器。' })
          ForEach(ZHXG_ENTRIES, (e: ZhxgEntry): void => {
            Row() {
              Column() {
                Text(e.label).fontSize(15).fontColor(Theme.of(this.isDark).textPrimary)
                Text(e.sub).fontSize(11).fontColor(Theme.of(this.isDark).textSecondary).margin({ top: 4 })
              }.layoutWeight(1).alignItems(HorizontalAlign.Start)
              Text('↗').fontSize(16).fontColor(Theme.of(this.isDark).tabInactive)
            }
            .width('100%').padding(16).backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
            .onClick((): void => { Router.push(e.route); })
          }, (e: ZhxgEntry): string => e.label)

          Button('打开智慧学工', { type: ButtonType.Capsule })
            .width('100%').height(44)
            .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
            .margin({ top: 8 })
            .onClick((): void => { this.open(); })
        }
        .width('100%').padding({left: 16, right: 16, bottom: 24})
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
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }
}

// ───────────────────────── 假期去向 Holiday ─────────────────────────
@Component
export struct HolidayPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;

  private open(): void {
    const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
    BrowserUtil.openLink(ctx, AppConst.SERVICE_ZHXG);
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false, title: '假期去向登记' 
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
          NoticeBar({ text: '登记表单在智慧学工系统内，本应用不转发、不缓存你填的内容，也不读取同校其他学生的信息。' })
          StatePanel({
            title: '在官方系统内登记',
            body: '点击下方按钮进入智慧学工（统一身份认证），办理「假期去向登记」。\n登记结果以学校系统为准。'
          })
          Button('去智慧学工登记', { type: ButtonType.Capsule })
            .width('100%').height(44)
            .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
            .onClick((): void => { this.open(); })
        }
        .width('100%').padding({left: 16, right: 16, bottom: 24})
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
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }
}

// ───────────────────────── 更新中心 Update ─────────────────────────
@Component
export struct UpdatePage {
  @StorageLink('isDark') isDark: boolean = false;
  @State checking: boolean = false;
  @State result: string = '';

  private check(): void {
    // 未配置更新清单时直接提示未启用
    if (!BuildProfile.updateEnabled()) {
      this.result = '本构建未配置更新清单，应用内检查已关闭。可从开源仓库获取新版本。';
      return;
    }
    this.checking = true;
    this.result = '';
    this.fetchManifest();
  }

  private fetchManifest(): void {
    try {
      const req: http.HttpRequest = http.createHttp();
      req.request(BuildProfile.UPDATE_MANIFEST_URL, { method: http.RequestMethod.GET, connectTimeout: 8000,
        readTimeout: 8000 }).then((resp: http.HttpResponse): void => {
        req.destroy();
        this.checking = false;
        this.result = '清单已获取（HTTP ' + resp.responseCode + '），请在下载页安装新版本。';
      }).catch((e: Error): void => {
        req.destroy();
        this.checking = false;
        this.result = '检查失败：' + e.message;
      });
    } catch (e) {
      this.checking = false;
      this.result = '检查失败：网络模块不可用';
    }
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      fixedHead: true,
      underBar: false, title: '更新中心' 
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Column({ space: 14 }) {
        Text('当前版本').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
        Text('狮山通 v' + AppConst.VERSION_NAME + '（' + AppConst.VERSION_CODE + '）')
          .fontSize(16).fontWeight(FontWeight.Medium).fontColor(Theme.of(this.isDark).textPrimary).width('100%')
        Button(this.checking ? '正在检查…' : '检查更新', { type: ButtonType.Capsule })
          .width('100%').height(42)
          .enabled(!this.checking)
          .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
          .onClick((): void => { this.check(); })
        if (this.result.length > 0) {
          Text(this.result).fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
        }
        if (BuildProfile.updateEnabled()) {
          Button('打开下载页', { type: ButtonType.Capsule })
            .width('100%').height(42)
            .backgroundColor(Theme.of(this.isDark).surfaceAlt).fontColor(Theme.of(this.isDark).textPrimary)
            .onClick((): void => {
              const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
              BrowserUtil.openLink(ctx, BuildProfile.DOWNLOAD_PAGE_URL);
            })
        }
        Button('打开项目仓库', { type: ButtonType.Capsule })
          .width('100%').height(42)
          .backgroundColor(Theme.of(this.isDark).surfaceAlt).fontColor(Theme.of(this.isDark).textPrimary)
          .onClick((): void => {
            const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
            BrowserUtil.openLink(ctx, BuildProfile.REPO_URL);
          })
        Blank().layoutWeight(1)
      }
      .width('100%').layoutWeight(1).padding(20)
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }
}

// ───────────────────────── 校历 Calendar ─────────────────────────
// 数据随包内置（rawfile/academic_calendar.json，来自学校 2026—2027 学年校历），
// 不联网、不推断；下方会明确标出数据截止日期。
@Component
export struct CalendarPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State cal: AcademicCalendar | null = null;
  @State weekNow: number = 0;
  @State activeSem: number = 0;

  aboutToAppear(): void {
    const ctx: Context = getContext(this) as Context;
    const c: AcademicCalendar | null = CalendarParser.loadFromRawfile(ctx);
    this.cal = c;
    if (c !== null && c.years.length > 0) {
      const sems: CalSemester[] = c.years[0].semesters;
      for (let i: number = 0; i < sems.length; i++) {
        const w: number = CalendarParser.weekOf(sems[i], new Date());
        if (w > 0) {
          this.activeSem = i;
          this.weekNow = w;
          break;
        }
      }
    }
  }

  private semesters(): CalSemester[] {
    return this.cal === null || this.cal.years.length === 0 ? [] : this.cal.years[0].semesters;
  }

  private sem(): CalSemester | null {
    const list: CalSemester[] = this.semesters();
    return this.activeSem < list.length ? list[this.activeSem] : null;
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      underBar: false, title: '校历' 
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      Scroll() {
        Column({ space: 12 }) {
          Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
          if (this.cal === null) {
            StatePanel({
              title: '校历数据缺失',
              body: '安装包内的校历文件没有读到。\n重装应用或换一个完整包再试。'
            })
          } else {
            Text(this.cal.source)
              .fontSize(13)
              .fontColor(Theme.of(this.isDark).textPrimary)
              .width('100%')
            Text('数据更新至 ' + this.cal.updatedAt)
              .fontSize(11)
              .fontColor(Theme.of(this.isDark).textSecondary)
              .width('100%')

            // 学期切换
            Row({ space: 8 }) {
              ForEach(this.semesters(), (sm: CalSemester, i: number): void => {
                Text(sm.name)
                  .fontSize(12)
                  .fontColor(this.activeSem === i ? '#FFFFFF' : Theme.of(this.isDark).textSecondary)
                  .backgroundColor(this.activeSem === i ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                  .padding({ left: 14, right: 14, top: 8, bottom: 8 })
                  .borderRadius(16)
                  .onClick((): void => {
                    this.activeSem = i;
                    this.weekNow = CalendarParser.weekOf(sm, new Date());
                  })
              }, (sm: CalSemester): string => sm.id)
            }
            .width('100%')
            .margin({ top: 4 })

            if (this.sem() !== null) {
              Column() {
                Text(this.sem()!.fullName)
                  .fontSize(16)
                  .fontWeight(FontWeight.Medium)
                  .fontColor(Theme.of(this.isDark).textPrimary)
                  .width('100%')
                Text('开学 ' + CalendarParser.prettyDate(this.sem()!.startDate) +
                  ' · 共 ' + this.sem()!.weekCount + ' 周')
                  .fontSize(12)
                  .fontColor(Theme.of(this.isDark).textSecondary)
                  .width('100%')
                  .margin({ top: 6 })
                if (this.weekNow > 0) {
                  Text('现在是第 ' + this.weekNow + ' 周')
                    .fontSize(13)
                    .fontColor(Theme.of(this.isDark).primary)
                    .width('100%')
                    .margin({ top: 8 })
                }
              }
              .width('100%')
              .padding(16)
              .backgroundColor(Theme.of(this.isDark).surface)
              .borderRadius(12)
              .alignItems(HorizontalAlign.Start)

              // 阶段：教学 / 复习 / 假期
              Column({ space: 6 }) {
                ForEach(this.sem()!.phases, (p: CalPhase): void => {
                  Row() {
                    Text(p.label)
                      .fontSize(13)
                      .fontColor(Theme.of(this.isDark).textPrimary)
                      .width(64)
                    Text('第 ' + p.fromWeek + '–' + p.toWeek + ' 周')
                      .fontSize(12)
                      .fontColor(Theme.of(this.isDark).textSecondary)
                      .layoutWeight(1)
                    Text((this.weekNow >= p.fromWeek && this.weekNow <= p.toWeek) ? '当前' : '')
                      .fontSize(11)
                      .fontColor(Theme.of(this.isDark).primary)
                  }
                  .width('100%')
                  .padding({ top: 6, bottom: 6 })
                }, (p: CalPhase): string => p.label + p.fromWeek.toString())
              }
              .width('100%')
              .padding(16)
              .backgroundColor(Theme.of(this.isDark).surface)
              .borderRadius(12)

              // 备注
              Column({ space: 8 }) {
                ForEach(this.sem()!.notes, (n: string, i: number): void => {
                  Text('· ' + n)
                    .fontSize(12)
                    .fontColor(Theme.of(this.isDark).textSecondary)
                    .width('100%')
                }, (n: string, i: number): string => i.toString() + n.length.toString())
              }
              .width('100%')
              .padding(16)
              .backgroundColor(Theme.of(this.isDark).surface)
              .borderRadius(12)
            }

            if (this.cal.notes.length > 0) {
              Column({ space: 6 }) {
                ForEach(this.cal.notes, (n: string, i: number): void => {
                  Text(n)
                    .fontSize(11)
                    .fontColor(Theme.of(this.isDark).textSecondary)
                    .width('100%')
                }, (n: string, i: number): string => 'g' + i.toString())
              }
              .width('100%')
              .padding(14)
              .backgroundColor(Theme.of(this.isDark).surfaceAlt)
              .borderRadius(12)
            }
          }
        }
        .width('100%').padding({left: 16, right: 16, bottom: 24})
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
    }
    .width('100%').height('100%').backgroundColor(Theme.of(this.isDark).bg)
  }
}

