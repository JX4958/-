import { Theme } from '../common/ThemeModel';
import { Router } from '../common/Router';
import { GlassPage } from '../common/GlassPage';
import { WslApi } from '../core/wsl/WslApi';
import { RepairApi, RepairNode, RepairOrder, RepairDetail, RepairStep } from '../core/wsl/RepairApi';
import { photoAccessHelper } from '@kit.MediaLibraryKit';
import { fileIo as fs } from '@kit.CoreFileKit';
import { common } from '@kit.AbilityKit';
import { LengthMetrics } from '@kit.ArkUI';

// 报修服务：我的工单 / 工单详情 / 新报修，三页全部原生。

export class RepairTarget {
  static id: number = 0;
}

@Component
export struct RepairListPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  // 提交报修成功后 Compose 侧更新这个值，列表自动刷新
  @StorageLink('repairTick') @Watch('onTick') repairTick: number = 0;
  @State bound: boolean = false;
  @State loading: boolean = false;
  @State err: string = '';
  @State orders: RepairOrder[] = [];
  private done: (() => void) | null = null;

  aboutToAppear(): void {
    this.bound = WslApi.isBound();
    if (this.bound) {
      this.load();
    }
  }

  onTick(): void {
    if (this.bound && !this.loading) {
      this.load();
    }
  }

  private async load(): Promise<void> {
    if (this.loading) {
      return;
    }
    this.loading = true;
    this.err = '';
    try {
      this.orders = await RepairApi.orders(1, 20);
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
      title: '我的工单',
      subtitle: '报修服务',
      actionLabel: this.bound ? '新建' : '',
      actionEnabled: this.bound,
      onAction: (): void => { Router.push('repair_new'); },
      pullEnabled: true,
      pull: (done: () => void): void => {
        this.done = done;
        this.load();
      }
    }) {
      Column() {
        if (!this.bound) {
          Text('还没有绑定微生活身份').fontSize(14)
            .fontColor(Theme.of(this.isDark).textPrimary)
            .padding({ left: 20, top: this.glassBarSpace + 12 })
        } else {
          Scroll() {
            Column({ space: 12 }) {
              Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
              if (this.err.length > 0) {
                Text(this.err).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                  .width('100%').padding({ left: 2 })
              }
              if (this.loading && this.orders.length === 0) {
                Text('正在读取报修单…').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
                  .width('100%').padding({ top: 6 })
              }
              if (!this.loading && this.orders.length === 0 && this.err.length === 0) {
                Column({ space: 6 }) {
                  Text('还没有报修记录').fontSize(15)
                    .fontColor(Theme.of(this.isDark).textPrimary)
                  Text('提交后会在这里看到处理进度。').fontSize(12)
                    .fontColor(Theme.of(this.isDark).textSecondary)
                }
                .width('100%').padding({ top: 48 }).alignItems(HorizontalAlign.Center)
              }
              ForEach(this.orders, (o: RepairOrder): void => {
                this.card(o)
              })
              Blank().height(72)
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
  card(o: RepairOrder) {
    Column({ space: 8 }) {
      Row({ space: 8 }) {
        Text(o.number.length > 0 ? '工单 #' + o.number : '工单 #' + o.id.toString())
          .fontSize(13).fontColor(Theme.of(this.isDark).textPrimary).layoutWeight(1)
          .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(o.statusDesc)
          .fontSize(10)
          .fontColor(o.closed ? Theme.of(this.isDark).tabInactive : Theme.of(this.isDark).primary)
          .padding({ left: 6, right: 6, top: 2, bottom: 2 })
          .backgroundColor(o.closed ? Theme.of(this.isDark).surfaceAlt : Theme.of(this.isDark).primarySoft)
          .borderRadius(4)
      }
      .width('100%')

      Text(o.content)
        .fontSize(14).fontColor(Theme.of(this.isDark).textPrimary)
        .lineHeight(21).maxLines(3).textOverflow({ overflow: TextOverflow.Ellipsis })
        .width('100%')

      Row({ space: 6 }) {
        Text(o.areaName + (o.address.length > 0 ? ' · ' + o.address : ''))
          .fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
          .layoutWeight(1).maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
        Text(o.updateTime).fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
      }
      .width('100%')
    }
    .width('100%').padding(14)
    .alignItems(HorizontalAlign.Start)
    .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
    .onClick((): void => {
      RepairTarget.id = o.id;
      Router.push('repair_detail');
    })
  }
}

@Component
export struct RepairDetailPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State loading: boolean = true;
  @State err: string = '';
  @State detail: RepairDetail | null = null;

  aboutToAppear(): void {
    this.load();
  }

  private async load(): Promise<void> {
    try {
      this.detail = await RepairApi.detail(RepairTarget.id);
    } catch (e) {
      this.err = WslApi.errText(e);
    }
    this.loading = false;
  }

  build() {
    GlassPage({ underBar: false, title: '报修详情', subtitle: '' }) {
      Column() {
        if (this.loading) {
          Text('正在读取详情…').fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
            .padding({ top: this.glassBarSpace + 12, left: 20 })
        } else if (this.err.length > 0) {
          Text(this.err).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary)
            .padding({ top: this.glassBarSpace + 12, left: 20 })
        } else if (this.detail !== null) {
          Scroll() {
            Column({ space: 12 }) {
              Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
              this.baseCard(this.detail)
              if (this.detail.order.content.length > 0) {
                this.block('报修内容', this.detail.order.content)
              }
              if (this.detail.images.length > 0) {
                Column({ space: 8 }) {
                  Text('现场照片').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary)
                    .width('100%')
                  ForEach(this.detail.images, (u: string): void => {
                    Image(u).width('100%').borderRadius(10).objectFit(ImageFit.Contain)
                  })
                }
                .width('100%').padding(14).alignItems(HorizontalAlign.Start)
                .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
              }
              Column({ space: 10 }) {
                Text('处理进度').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary)
                  .width('100%')
                if (this.detail.steps.length === 0) {
                  Text('暂无处理节点').fontSize(12).fontColor(Theme.of(this.isDark).tabInactive)
                    .width('100%')
                }
                ForEach(this.detail.steps, (s: RepairStep): void => {
                  this.step(s)
                })
              }
              .width('100%').padding(14).alignItems(HorizontalAlign.Start)
              .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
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
  baseCard(d: RepairDetail) {
    Column({ space: 10 }) {
      Text('基本信息').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary)
        .width('100%')
      this.kv('类别', d.order.typeName)
      this.kv('位置', d.order.areaName + (d.order.address.length > 0 ? ' · ' + d.order.address : ''))
      this.kv('提交时间', d.createTime.length > 0 ? d.createTime : d.order.updateTime)
      this.kv('报修人', d.reporter)
      if (d.order.fee.length > 0) {
        this.kv('维修费', '¥' + d.order.fee)
      }
      Row({ space: 6 }) {
        Text(d.order.statusDesc)
          .fontSize(11).fontColor(Theme.of(this.isDark).primary)
          .padding({ left: 8, right: 8, top: 3, bottom: 3 })
          .backgroundColor(Theme.of(this.isDark).primarySoft).borderRadius(5)
      }
      .width('100%')
    }
    .width('100%').padding(14).alignItems(HorizontalAlign.Start)
    .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
  }

  @Builder
  kv(k: string, v: string) {
    Row({ space: 12 }) {
      Text(k).fontSize(12).fontColor(Theme.of(this.isDark).textSecondary).width(64)
      Text(v.length > 0 ? v : '—').fontSize(13).fontColor(Theme.of(this.isDark).textPrimary)
        .layoutWeight(1)
    }
    .width('100%')
  }

  @Builder
  block(title: string, body: string) {
    Column({ space: 8 }) {
      Text(title).fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
      Text(body).fontSize(14).fontColor(Theme.of(this.isDark).textPrimary)
        .lineHeight(21).width('100%')
    }
    .width('100%').padding(14).alignItems(HorizontalAlign.Start)
    .backgroundColor(Theme.of(this.isDark).surface).borderRadius(14)
  }

  @Builder
  step(s: RepairStep) {
    Row({ space: 10 }) {
      Column()
        .width(6).height(6).borderRadius(3)
        .backgroundColor(Theme.of(this.isDark).primary)
        .margin({ top: 6 })
      Column({ space: 4 }) {
        Row({ space: 8 }) {
          Text(s.name.length > 0 ? s.name : '处理节点')
            .fontSize(13).fontColor(Theme.of(this.isDark).textPrimary).layoutWeight(1)
          Text(s.time).fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
        }
        .width('100%')
        if (s.content.length > 0) {
          Text(s.content).fontSize(13).fontColor(Theme.of(this.isDark).textSecondary)
            .lineHeight(20).width('100%')
        }
        if (s.operator.length > 0) {
          Text(s.operator).fontSize(11).fontColor(Theme.of(this.isDark).tabInactive).width('100%')
        }
      }
      .alignItems(HorizontalAlign.Start).layoutWeight(1)
    }
    .width('100%').alignItems(VerticalAlign.Top)
  }
}

@Component
export struct RepairNewPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  @State types: RepairNode[] = [];
  @State areas: RepairNode[] = [];
  @State typePath: RepairNode[] = [];
  @State areaPath: RepairNode[] = [];
  @State address: string = '';
  @State name: string = '';
  @State phone: string = '';
  @State content: string = '';
  @State sending: boolean = false;
  @State err: string = '';
  @State photos: string[] = [];
  @State fileIds: string[] = [];
  @State uploading: boolean = false;

  aboutToAppear(): void {
    // 缓存命中就先铺出来，再静默拉一次
    const t: RepairNode[] = RepairApi.cachedTypes();
    const a: RepairNode[] = RepairApi.cachedAreas();
    if (t.length > 0) {
      this.types = t;
    }
    if (a.length > 0) {
      this.areas = a;
    }
    this.fetch();
  }

  private async fetch(): Promise<void> {
    try {
      const t: RepairNode[] = await RepairApi.types();
      this.types = t;
      const a: RepairNode[] = await RepairApi.areas();
      this.areas = a;
    } catch (e) {
      this.err = WslApi.errText(e);
    }
  }

  private static firstSelectable(list: RepairNode[], path: RepairNode[]): RepairNode[] {
    if (list.length === 0) {
      return path;
    }
    const p: RepairNode[] = path.concat([list[0]]);
    if (list[0].children.length === 0) {
      return p;
    }
    return RepairNewPage.firstSelectable(list[0].children, p);
  }

  private typeKids(): RepairNode[] {
    if (this.typePath.length === 0) {
      return this.types;
    }
    return this.typePath[this.typePath.length - 1].children;
  }

  private areaKids(): RepairNode[] {
    if (this.areaPath.length === 0) {
      return this.areas;
    }
    return this.areaPath[this.areaPath.length - 1].children;
  }

  private areaLeaf(): RepairNode | null {
    if (this.areaPath.length === 0) {
      return null;
    }
    return this.areaPath[this.areaPath.length - 1];
  }

  private typeLeaf(): RepairNode | null {
    for (let i: number = 0; i < this.typePath.length; i++) {
      const n: RepairNode = this.typePath[i];
      if (n.children.length === 0) {
        return n;
      }
    }
    return null;
  }

  // 现场照片：相册选图 → 拷到应用缓存 → 传 /api/wechat/upload 拿 fileId
  private async addPhotos(): Promise<void> {
    if (this.uploading || this.photos.length >= 4) {
      return;
    }
    let uris: string[] = [];
    try {
      const picker: photoAccessHelper.PhotoViewPicker = new photoAccessHelper.PhotoViewPicker();
      const res: photoAccessHelper.PhotoSelectResult = await picker.select({
        MIMEType: photoAccessHelper.PhotoViewMIMETypes.IMAGE_TYPE,
        maxSelectNumber: 4 - this.photos.length
      });
      uris = res.photoUris;
    } catch (e) {
      return;
    }
    if (uris.length === 0) {
      return;
    }
    this.uploading = true;
    const cache: string = (getContext(this) as common.UIAbilityContext).cacheDir;
    for (let i: number = 0; i < uris.length; i++) {
      const dst: string = cache + '/repair_' + Date.now().toString() + '_' + i.toString() + '.jpg';
      try {
        const f: fs.File = fs.openSync(uris[i], fs.OpenMode.READ_ONLY);
        fs.copyFileSync(f.fd, dst);
        fs.closeSync(f);
        const fid: string = await RepairApi.uploadPhoto(dst, 'repair.jpg');
        this.photos = this.photos.concat([dst]);
        this.fileIds = this.fileIds.concat([fid]);
      } catch (e) {
        this.toast(WslApi.errText(e));
      }
    }
    this.uploading = false;
  }

  private removePhoto(index: number): void {
    const p: string[] = [];
    const f: string[] = [];
    for (let i: number = 0; i < this.photos.length; i++) {
      if (i !== index) {
        p.push(this.photos[i]);
        f.push(this.fileIds[i]);
      }
    }
    this.photos = p;
    this.fileIds = f;
  }

  private async submit(): Promise<void> {
    if (this.sending) {
      return;
    }
    const t: RepairNode | null = this.typeLeaf();
    const a: RepairNode | null = this.areaLeaf();
    if (t === null) {
      this.toast('请选择类别');
      return;
    }
    if (a === null) {
      this.toast('请选择楼栋');
      return;
    }
    if (this.name.trim().length === 0) {
      this.toast('填写姓名');
      return;
    }
    if (!/^1\d{10}$/.test(this.phone.trim())) {
      this.toast('11 位手机号');
      return;
    }
    if (this.content.trim().length === 0) {
      this.toast('写清现象，便于派单');
      return;
    }
    if (this.fileIds.length === 0) {
      this.toast('请至少上传一张图片');
      return;
    }
    if (this.uploading) {
      this.toast('图片上传中，请稍候…');
      return;
    }
    this.sending = true;
    try {
      let areaName: string = '';
      for (let i: number = 0; i < this.areaPath.length; i++) {
        if (this.areaPath[i].children.length === 0) {
          areaName = this.areaPath[i].name;
        }
      }
      await RepairApi.submit(t.id, t.name, '0', a.id, areaName,
        this.address.trim(), this.content.trim(), this.name.trim(), this.phone.trim(),
        this.fileIds.join(','));
      AppStorage.setOrCreate<number>('repairTick', Date.now());
      this.toast('已提交报修');
      Router.back();
    } catch (e) {
      this.err = WslApi.errText(e);
      this.toast(this.err);
    }
    this.sending = false;
  }

  private toast(msg: string): void {
    this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
  }

  build() {
    GlassPage({
      underBar: false,
      title: '提交报修',
      subtitle: '报修服务',
      actionLabel: this.sending ? '提交中' : '提交',
      actionEnabled: !this.sending,
      onAction: (): void => { this.submit(); }
    }) {
      Column() {
        Scroll() {
          Column({ space: 14 }) {
            Row().width('100%').height(Math.max(0, this.glassBarSpace - 14))
            // 类别：一级一行，点开下一级
            Column({ space: 8 }) {
              Text('类别').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              Column({ space: 0 }) {
                if (this.types.length === 0) {
                  Text('正在读取类别…').fontSize(12).fontColor(Theme.of(this.isDark).tabInactive)
                    .width('100%').padding(14)
                } else {
                  ForEach(this.types, (n: RepairNode): void => {
                    this.typeRow(n, 0)
                  })
                  if (this.typePath.length > 0 && this.typePath[0].children.length > 0) {
                    ForEach(this.typePath[0].children, (n: RepairNode): void => {
                      this.typeRow(n, 1)
                    })
                  }
                }
              }
              .width('100%').backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
            }
            .width('100%').alignItems(HorizontalAlign.Start)

            // 位置：校区 → 苑 → 楼栋
            Column({ space: 8 }) {
              Text('报修位置').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              Column({ space: 0 }) {
                if (this.areas.length === 0) {
                  Text('正在读取楼栋…').fontSize(12).fontColor(Theme.of(this.isDark).tabInactive)
                    .width('100%').padding(14)
                } else {
                  ForEach(this.areas, (n: RepairNode): void => {
                    this.areaRow(n, 0)
                  })
                  if (this.areaPath.length > 0 && this.areaPath[0].children.length > 0) {
                    ForEach(this.areaPath[0].children, (n: RepairNode): void => {
                      this.areaRow(n, 1)
                    })
                  }
                  if (this.areaPath.length > 1 && this.areaPath[1].children.length > 0) {
                    ForEach(this.areaPath[1].children, (n: RepairNode): void => {
                      this.areaRow(n, 2)
                    })
                  }
                }
              }
              .width('100%').backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
            }
            .width('100%').alignItems(HorizontalAlign.Start)

            Column({ space: 8 }) {
              Text('详细地址').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              TextInput({ placeholder: '楼栋 + 房间', text: this.address })
                .width('100%').height(44).fontSize(14)
                .backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
                .onChange((v: string): void => { this.address = v; })
            }
            .width('100%').alignItems(HorizontalAlign.Start)

            Column({ space: 8 }) {
              Row({ space: 8 }) {
                Text('现场照片').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary)
                Text('至少 1 张').fontSize(11).fontColor(Theme.of(this.isDark).tabInactive)
              }
              .width('100%')
              Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(10), cross: LengthMetrics.vp(10) } }) {
                ForEach(this.photos, (p: string, i: number): void => {
                  Stack({ alignContent: Alignment.TopEnd }) {
                    Image(p).width(88).height(88).borderRadius(10).objectFit(ImageFit.Cover)
                    Text('×').fontSize(12).fontColor('#FFFFFF')
                      .width(20).height(20).textAlign(TextAlign.Center)
                      .borderRadius(10).backgroundColor('#8C8C8C')
                      .onClick((): void => { this.removePhoto(i); })
                  }
                  .width(88).height(88)
                })
                if (this.uploading || this.photos.length < 4) {
                  Column({ space: 4 }) {
                    Text(this.uploading ? '上传中' : '+').fontSize(this.uploading ? 12 : 22)
                      .fontColor(Theme.of(this.isDark).primary)
                    if (!this.uploading) {
                      Text('添加照片').fontSize(11).fontColor(Theme.of(this.isDark).textSecondary)
                    }
                  }
                  .width(88).height(88).justifyContent(FlexAlign.Center)
                  .backgroundColor(Theme.of(this.isDark).surface).borderRadius(10)
                  .onClick((): void => { this.addPhotos(); })
                }
              }
              .width('100%')
            }
            .width('100%').alignItems(HorizontalAlign.Start)

            Column({ space: 8 }) {
              Text('联系人与描述').fontSize(13).fontColor(Theme.of(this.isDark).textSecondary).width('100%')
              Row({ space: 10 }) {
                TextInput({ placeholder: '填写姓名', text: this.name })
                  .layoutWeight(1).height(44).fontSize(14)
                  .backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
                  .onChange((v: string): void => { this.name = v; })
                TextInput({ placeholder: '手机号', text: this.phone })
                  .layoutWeight(1).height(44).fontSize(14)
                  .type(InputType.PhoneNumber)
                  .backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
                  .onChange((v: string): void => { this.phone = v; })
              }
              .width('100%')
              TextArea({ placeholder: '写清现象，便于派单', text: this.content })
                .width('100%').height(140).fontSize(14)
                .backgroundColor(Theme.of(this.isDark).surface).borderRadius(12)
                .onChange((v: string): void => { this.content = v; })
            }
            .width('100%').alignItems(HorizontalAlign.Start)

            Text('提交后不能撤销')
              .fontSize(11).fontColor(Theme.of(this.isDark).tabInactive).width('100%')

            Button(this.sending ? '提交中' : '提交报修', { type: ButtonType.Capsule })
              .width('100%').height(46)
              .backgroundColor(Theme.of(this.isDark).primary).fontColor('#FFFFFF')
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
  typeRow(n: RepairNode, depth: number) {
    Row({ space: 8 }) {
      Text(n.name)
        .fontSize(13.5)
        .fontColor(this.typePath.length > depth && this.typePath[depth].id === n.id
          ? Theme.of(this.isDark).primary : Theme.of(this.isDark).textPrimary)
        .layoutWeight(1)
        .padding({ left: 14, right: 8, top: 12, bottom: 12 })
      if (this.typePath.length > depth && this.typePath[depth].id === n.id) {
        Text('✓').fontSize(14).fontColor(Theme.of(this.isDark).primary)
          .padding({ right: 14 })
      } else if (n.children.length > 0) {
        Text('›').fontSize(15).fontColor(Theme.of(this.isDark).tabInactive)
          .padding({ right: 14 })
      }
    }
    .width('100%')
    .backgroundColor(this.typePath.length > depth && this.typePath[depth].id === n.id
      ? Theme.of(this.isDark).primarySoft : Color.Transparent)
    .onClick((): void => {
      const p: RepairNode[] = this.typePath.slice(0, depth);
      p.push(n);
      this.typePath = p;
    })
  }

  @Builder
  areaRow(n: RepairNode, depth: number) {
    Row({ space: 8 }) {
      Text(n.name)
        .fontSize(13.5)
        .fontColor(this.areaPath.length > depth && this.areaPath[depth].id === n.id
          ? Theme.of(this.isDark).primary : Theme.of(this.isDark).textPrimary)
        .layoutWeight(1)
        .padding({ left: 14, right: 8, top: 12, bottom: 12 })
      if (this.areaPath.length > depth && this.areaPath[depth].id === n.id) {
        Text('✓').fontSize(14).fontColor(Theme.of(this.isDark).primary)
          .padding({ right: 14 })
      } else if (n.children.length > 0) {
        Text('›').fontSize(15).fontColor(Theme.of(this.isDark).tabInactive)
          .padding({ right: 14 })
      }
    }
    .width('100%')
    .backgroundColor(this.areaPath.length > depth && this.areaPath[depth].id === n.id
      ? Theme.of(this.isDark).primarySoft : Color.Transparent)
    .onClick((): void => {
      const p: RepairNode[] = this.areaPath.slice(0, depth);
      p.push(n);
      this.areaPath = p;
    })
  }
}
