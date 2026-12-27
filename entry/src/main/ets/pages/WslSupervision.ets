import { Theme } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { GlassPage } from '../common/GlassPage';
import { WslApi } from '../core/wsl/WslApi';
import { SupervisionApi, SupType, SupPost, SupDetail, SupReply } from '../core/wsl/SupervisionApi';
import { DiagLog } from '../common/DiagLog';

// 服务监督：列表 / 详情 / 发帖三页，全部走原生接口，不再套 H5。

export class SupTarget {
  static id: number = 0;
  static post: SupPost | null = null;
}

@Component
export struct SupListPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  // 发帖成功后 Compose 页把这个值 +1，列表页据此自动刷新
  @StorageLink('supTick') @Watch('onTick') supTick: number = 0;
  @State bound: boolean = false;
  @State loading: boolean = false;
  @State err: string = '';
  @State types: SupType[] = [];
  @State typeId: number = 0;
  @State mine: boolean = false;
  @State posts: SupPost[] = [];
  @State page: number = 1;
  @State noMore: boolean = false;
  private done: (() => void) | null = null;

  aboutToAppear(): void {
    this.bound = WslApi.isBound();
    if (this.bound) {
      this.load(true);
    }
  }

  onTick(): void {
    if (this.bound && !this.loading) {
      this.load(true);
    }
  }

  private async loadTypes(): Promise<void> {
    try {
      this.types = await SupervisionApi.types();
    } catch (e) {
      DiagLog.add('服务监督', '分类读取失败：' + WslApi.errText(e));
    }
  }

  private async load(first: boolean): Promise<void> {
    if (this.loading) {
      return;
    }
    if (first) {
      this.err = '';
      this.page = 1;
      this.noMore = false;
    }
    this.loading = true;
    try {
      if (this.types.length === 0) {
        await this.loadTypes();
      }
      const list: SupPost[] = await SupervisionApi.posts(this.typeId, this.page, 20, this.mine);
      if (first) {
        this.posts = list;
      } else {
        this.posts = this.posts.concat(list);
      }
      this.noMore = list.length < 20;
      if (this.noMore === false) {
        this.page = this.page + 1;
      }
    } catch (e) {
      this.err = WslApi.errText(e);
    }
    this.loading = false;
    if (this.done !== null) {
      this.done();
      this.done = null;
    }
  }

  build() {
    GlassPage({
      underBar: false,
      title: '服务监督',
      subtitle: '后勤服务大厅',
      actionLabel: this.bound ? '发帖' : '',
      actionEnabled: this.bound,
      secondLabel: this.bound ? (this.mine ? '看全部' : '我的发布') : '',
      onSecond: (): void => {
        this.mine = !this.mine;
        this.load(true);
      },
      onAction: (): void => { Router.push('wsl_sup_compose'); },
      pullEnabled: true,
      pull: (done: () => void): void => {
        this.done = done;
        this.load(true);
      }
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      if (!this.bound) {
        this.unbound()
      } else {
        Scroll() {
          Column({ space: 12 }) {
            Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
            this.chips()
            if (this.err.length > 0) {
              Text(this.err)
                .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                .width('100%').padding({ left: 20, top: 4 })
            }
            if (this.loading && this.posts.length === 0) {
              Text('正在读取…')
                .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                .width('100%').padding({ left: 20, top: 6 })
            }
            if (!this.loading && this.posts.length === 0 && this.err.length === 0) {
              Text(this.mine ? '还没有发帖' : '这个分类暂时没有内容')
                .fontSize(13).fontColor(Theme.of(this.isDark).tabInactive)
                .width('100%').padding({ top: 40 })
                .textAlign(TextAlign.Center)
            }
            ForEach(this.posts, (p: SupPost): void => {
              this.card(p)
            })
            if (this.posts.length > 0) {
              Text(this.noMore ? '到底了' : '上滑加载更多')
                .fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
                .width('100%').padding({ top: 4, bottom: 10 })
                .textAlign(TextAlign.Center)
                .onClick((): void => {
                  if (!this.noMore && !this.loading) {
                    this.load(false);
                  }
                })
            }
            Blank().height(72)
          }
          .width('100%')
          .padding({ left: 16, right: 16 })
        }
        .width('100%')
        .layoutWeight(1)
        .scrollBar(BarState.Off)
        .align(Alignment.Top)
      }
    }
    .width('100%')
    .height('100%')
  }

  @Builder
  chips() {
    Scroll() {
      Row({ space: 8 }) {
        this.chip('全部', this.typeId === 0, (): void => {
          this.typeId = 0;
          this.load(true);
        })
        ForEach(this.types, (t: SupType): void => {
          this.chip(t.name, this.typeId === t.id, (): void => {
            this.typeId = t.id;
            this.load(true);
          })
        })
      }
      .padding({ top: 6, bottom: 2 })
    }
    .scrollable(ScrollDirection.Horizontal)
    .scrollBar(BarState.Off)
    .width('100%')
  }

  @Builder
  chip(label: string, on: boolean, tap: () => void) {
    Text(label)
      .fontSize(13)
      .fontColor(on ? '#FFFFFF' : Theme.of(this.isDark).textPrimary)
      .padding({ left: 14, right: 14, top: 7, bottom: 7 })
      .backgroundColor(on ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surface)
      .borderRadius(16)
      .onClick(tap)
  }

  @Builder
  card(p: SupPost) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        if (p.avatar.length > 0) {
          Image(p.avatar)
            .width(26).height(26).borderRadius(13)
            .objectFit(ImageFit.Cover)
        } else {
          Text('匿')
            .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
            .width(26).height(26).borderRadius(13)
            .backgroundColor(Theme.of(this.isDark).surfaceAlt)
            .textAlign(TextAlign.Center)
        }
        Text(p.addUserName.length > 0 ? p.addUserName : '匿名用户')
          .fontSize(13).fontColor(Theme.of(this.isDark).textPrimary)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
          .layoutWeight(1)
        Text(p.addTime)
          .fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
      }
      .width('100%')

      Text(p.content)
        .fontSize(14)
        .fontColor(Theme.of(this.isDark).textPrimary)
        .lineHeight(21)
        .maxLines(4)
        .textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      Row({ space: 6 }) {
        Text(p.topTypeName + (p.typeName.length > 0 ? ' · ' + p.typeName : ''))
          .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
          .layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        if (p.category.length > 0) {
          Text(p.category)
            .fontSize(10).fontColor(Theme.of(this.isDark).primary)
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .backgroundColor(Theme.of(this.isDark).primarySoft)
            .borderRadius(4)
        }
        Text(p.statusDesc)
          .fontSize(10)
          .fontColor(p.status === 4 ? '#B26A00' : Theme.of(this.isDark).primary)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor(p.status === 4 ? '#FFF3DF' : Theme.of(this.isDark).primarySoft)
          .borderRadius(4)
        if (p.commentCount > 0) {
          Text('回复 ' + p.commentCount.toString())
            .fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
        }
      }
      .width('100%')
    }
    .width('100%')
    .padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(Theme.of(this.isDark).surface)
    .borderRadius(14)
    .onClick((): void => {
      SupTarget.id = p.id;
      SupTarget.post = p;
      Router.push('wsl_sup_detail');
    })
  }

  @Builder
  unbound() {
    Column({ space: 12 }) {
      Text('还没有绑定微生活身份')
        .fontSize(16).fontColor(Theme.of(this.isDark).textPrimary)
      Text('绑定后才能看服务监督的帖子，也能发帖。')
        .fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
      Button('去绑定', { type: ButtonType.Capsule })
        .height(40)
        .backgroundColor(Theme.of(this.isDark).primary)
        .fontColor('#FFFFFF')
        .onClick((): void => { Router.push('wsl_bind'); })
    }
    .width('100%').padding(24).margin({ top: this.glassBarSpace }).alignItems(HorizontalAlign.Start)
  }
}

@Component
export struct SupDetailPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State detail: SupDetail | null = null;
  @State loading: boolean = true;
  @State err: string = '';

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    try {
      this.detail = await SupervisionApi.detail(SupTarget.id);
    } catch (e) {
      this.err = WslApi.errText(e);
    }
    this.loading = false;
  }

  build() {
    GlassPage({
      underBar: false,
      title: '监督详情',
      subtitle: ''
    }) {
      Column() {
        if (this.loading) {
          Text('正在读取…').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
            .padding({ top: this.glassBarSpace + 12, left: 20 })
        } else if (this.err.length > 0) {
          Text(this.err).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
            .padding({ top: this.glassBarSpace + 12, left: 20 })
        } else if (this.detail !== null) {
          Scroll() {
            Column({ space: 12 }) {
              Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
              this.postCard(this.detail.post)
              if (this.detail.replies.length > 0) {
                Text('回复 ' + this.detail.replies.length.toString())
                  .fontSize(13).fontColor(Theme.of(this.isDark).textSecondary)
                  .width('100%').padding({ left: 4, top: 4 })
                ForEach(this.detail.replies, (r: SupReply): void => {
                  this.replyCard(r)
                })
              } else {
                Text('还没有回复').fontSize(12).fontColor(Theme.of(this.isDark).tabInactive)
                  .width('100%').padding({ top: 16 }).textAlign(TextAlign.Center)
              }
              Blank().height(40)
            }
            .padding({left: 16, right: 16})
            .width('100%')
          }
          .width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
        }
      }
      .width('100%').height('100%')
    }
  }

  @Builder
  postCard(p: SupPost) {
    Column({ space: 10 }) {
      Row({ space: 8 }) {
        if (p.avatar.length > 0) {
          Image(p.avatar).width(28).height(28).borderRadius(14).objectFit(ImageFit.Cover)
        }
        Text(p.addUserName.length > 0 ? p.addUserName : '匿名用户')
          .fontSize(13).fontColor(Theme.of(this.isDark).textPrimary).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(p.addTime).fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
      }
      .width('100%')

      Text(p.content)
        .fontSize(14).fontColor(Theme.of(this.isDark).textPrimary)
        .lineHeight(21).width('100%')

      ForEach(p.files, (u: string): void => {
        Image(u).width('100%').borderRadius(10).objectFit(ImageFit.Contain)
      })

      Row({ space: 6 }) {
        Text(p.topTypeName + (p.typeName.length > 0 ? ' · ' + p.typeName : ''))
          .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary).layoutWeight(1)
        Text(p.statusDesc)
          .fontSize(10)
          .fontColor(p.status === 4 ? '#B26A00' : Theme.of(this.isDark).primary)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor(p.status === 4 ? '#FFF3DF' : Theme.of(this.isDark).primarySoft)
          .borderRadius(4)
      }
      .width('100%')
    }
    .width('100%').padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
  }

  @Builder
  replyCard(r: SupReply) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(r.name.length > 0 ? r.name : '后勤部门')
          .fontSize(13).fontColor(Theme.of(this.isDark).primary)
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(r.time).fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
      }
      .width('100%')
      Text(r.content)
        .fontSize(13.5).fontColor(Theme.of(this.isDark).textPrimary)
        .lineHeight(20).width('100%')
    }
    .width('100%').padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(Theme.of(this.isDark).surfaceAlt).borderRadius(14)
  }
}

@Component
export struct SupComposePage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State types: SupType[] = [];
  @State typeId: number = 0;
  @State secondId: number = 0;
  @State kind: number = 1;
  @State anonymous: boolean = false;
  @State content: string = '';
  @State sending: boolean = false;
  @State err: string = '';

  aboutToAppear(): void {
    this.loadTypes();
  }

  private async loadTypes(): Promise<void> {
    try {
      const list: SupType[] = await SupervisionApi.types();
      // gettypes 里带 id=0 的「全部」，发帖要选到具体分类，这里去掉
      const real: SupType[] = [];
      for (let i: number = 0; i < list.length; i++) {
        if (list[i].id > 0) {
          real.push(list[i]);
        }
      }
      this.types = real;
      if (real.length > 0) {
        this.typeId = real[0].id;
        if (real[0].children.length > 0) {
          this.secondId = real[0].children[0].id;
        }
      }
    } catch (e) {
      this.err = WslApi.errText(e);
    }
  }

  private kids(): SupType[] {
    for (let i: number = 0; i < this.types.length; i++) {
      if (this.types[i].id === this.typeId) {
        return this.types[i].children;
      }
    }
    return [];
  }

  private async submit(): Promise<void> {
    if (this.sending) {
      return;
    }
    const text: string = this.content.trim();
    if (text.length === 0) {
      this.toast('先写点内容');
      return;
    }
    if (this.typeId <= 0) {
      this.toast('先选分类');
      return;
    }
    this.sending = true;
    try {
      await SupervisionApi.publish(this.kind, this.typeId, this.secondId, text, this.anonymous);
      AppStorage.setOrCreate<number>('supTick', Date.now());
      this.toast('发布成功');
      Router.back();
    } catch (e) {
      this.err = WslApi.errText(e);
      this.toast('发布失败：' + this.err);
    }
    this.sending = false;
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
  }

  build() {
    GlassPage({
      underBar: false,
      title: '发帖',
      subtitle: '服务监督',
      actionLabel: this.sending ? '发布中' : '发布',
      actionEnabled: !this.sending,
      onAction: (): void => { this.submit(); }
    }) {
      Column() {
        Scroll() {
          Column({ space: 14 }) {
            Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
            Column({ space: 8 }) {
              Text('分类').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              Scroll() {
                Row({ space: 8 }) {
                  ForEach(this.types, (t: SupType): void => {
                    Text(t.name)
                      .fontSize(13)
                      .fontColor(this.typeId === t.id ? '#FFFFFF' : Theme.of(this.isDark).textPrimary)
                      .padding({ left: 13, right: 13, top: 7, bottom: 7 })
                      .backgroundColor(this.typeId === t.id ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                      .borderRadius(15)
                      .onClick((): void => {
                        this.typeId = t.id;
                        this.secondId = t.children.length > 0 ? t.children[0].id : 0;
                      })
                  })
                }
              }
              .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
            }
            .width('100%').alignItems(HorizontalAlign.Start)

            if (this.kids().length > 0) {
              Column({ space: 8 }) {
                Text('具体地点').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
                Scroll() {
                  Row({ space: 8 }) {
                    ForEach(this.kids(), (t: SupType): void => {
                      Text(t.name)
                        .fontSize(13)
                        .fontColor(this.secondId === t.id ? '#FFFFFF' : Theme.of(this.isDark).textPrimary)
                        .padding({ left: 13, right: 13, top: 7, bottom: 7 })
                        .backgroundColor(this.secondId === t.id ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
                        .borderRadius(15)
                        .onClick((): void => { this.secondId = t.id; })
                    })
                  }
                }
                .scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off)
              }
              .width('100%').alignItems(HorizontalAlign.Start)
            }

            Column({ space: 8 }) {
              Text('性质').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              Row({ space: 8 }) {
                this.kindChip('投诉', 1)
                this.kindChip('建议', 2)
              }
            }
            .width('100%').alignItems(HorizontalAlign.Start)

            Column({ space: 8 }) {
              Text('内容').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              TextArea({ placeholder: '写下你的意见或建议', text: this.content })
                .width('100%').height(160)
                .fontSize(14)
                .backgroundColor(Theme.of(this.isDark).surface)
                .borderRadius(14)
                .onChange((v: string): void => { this.content = v; })
            }
            .width('100%').alignItems(HorizontalAlign.Start)

            Row() {
              Column({ space: 2 }) {
                Text('匿名发布').fontSize(14).fontColor(Theme.of(this.isDark).textPrimary)
                Text('匿名后不显示头像和姓名').fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
              }
              .alignItems(HorizontalAlign.Start).layoutWeight(1)
              Toggle({ type: ToggleType.Switch, isOn: this.anonymous })
                .selectedColor(Theme.of(this.isDark).primary)
                .onChange((on: boolean): void => { this.anonymous = on; })
            }
            .width('100%').padding(14)
            .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)

            Text('发布后所有师生可见')
              .fontSize(11).fontColor(Theme.of(this.isDark).tabInactive).width('100%')

            Button(this.sending ? '发布中' : '发布', { type: ButtonType.Capsule })
              .width('100%').height(46)
              .backgroundColor(Theme.of(this.isDark).primary)
              .fontColor('#FFFFFF')
              .enabled(!this.sending)
              .onClick((): void => { this.submit(); })
            Blank().height(30)
          }
          .padding({left: 16, right: 16})
          .width('100%')
        }
        .width('100%').layoutWeight(1).scrollBar(BarState.Off).align(Alignment.Top)
      }
      .width('100%').height('100%')
    }
  }

  @Builder
  kindChip(label: string, v: number) {
    Text(label)
      .fontSize(13)
      .fontColor(this.kind === v ? '#FFFFFF' : Theme.of(this.isDark).textPrimary)
      .padding({ left: 16, right: 16, top: 7, bottom: 7 })
      .backgroundColor(this.kind === v ? Theme.of(this.isDark).primary : Theme.of(this.isDark).surfaceAlt)
      .borderRadius(15)
      .onClick((): void => { this.kind = v; })
  }
}
