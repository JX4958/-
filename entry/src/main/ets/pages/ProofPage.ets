import { webview } from '@kit.ArkWeb';
import { image } from '@kit.ImageKit';
import { promptAction } from '@kit.ArkUI';
import { BusinessError, pasteboard } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { Theme, ThemeColors } from '../common/ThemeModel';
import { AppConst } from '../common/AppConst';
import { AppState } from '../common/AppState';
import { Router } from '../common/Router';
import { NoticeBar } from '../common/UiKit';
import { DiagLog } from '../common/DiagLog';
import { BrowserUtil } from '../util/BrowserUtil';
import { exportImage, exportPdf } from '../util/ProofExport';
import { GlassPage } from '../common/GlassPage';

// ───────────────────── 打印证明（正方教务自助打印）─────────────────────
// 打印证明：不在应用内解析证明内容，每一项都打开正方官方页面生成。
// URL 与 JwRepository.zfUrl 一致：AppConst.ZF_ORIGIN + '/' + path + '?sid=' + sid，
// sid 取 AppState.get().session.getZfSid()，内容由教务系统实时生成。
// 列表页点击后在本页内切换成应用内 ArkWeb（带返回 / 刷新 / 复制 / 失败重试）；
// 拿不到 sid（会话失效）时用 BrowserUtil.openLink 交给系统浏览器打开官方页兜底。

interface ProofEntry {
  name: string;
  path: string;
  desc: string;
}

const PROOF_ITEMS: ProofEntry[] = [
  { name: '成绩证明', path: 'SelfPrint/wp_xsscore.aspx', desc: '在校成绩总表（中文）' },
  { name: '学位证明', path: 'SelfPrint/wp_ywxwz.aspx', desc: '学位证明' },
  { name: '学籍证明(普通)', path: 'SelfPrint/wp_zdzm.aspx', desc: '在读学籍证明' },
  { name: '学籍证明(毕业)', path: 'SelfPrint/wp_byszdzm.aspx', desc: '毕业生学籍证明' },
  { name: '绩点算法证明', path: 'SelfPrint/wp_jd.aspx', desc: '绩点计算方法说明' },
  { name: '成绩证明(英文)', path: 'SelfPrint/wp_yw.aspx', desc: '成绩总表（英文）' },
  { name: '学籍证明(英文)', path: 'SelfPrint/wp_ywzd.aspx', desc: '学籍证明（英文）' },
  { name: '绩点证明(英文)', path: 'SelfPrint/wp_ywjd.aspx', desc: '绩点证明（英文）' },
  { name: '推免生证明', path: 'SelfPrint/wp_byzm.aspx', desc: '推免生资格证明' },
  { name: '学历证明(中英文)', path: 'SelfPrint/wp_xl.aspx', desc: '学历证明（中英文对照）' },
  { name: '毕业证明', path: 'SelfPrint/wp_ywbyz.aspx', desc: '毕业证明' },
  {
    name: '准考证打印',
    path: 'ExamManage/wp_StudentExamCertificate_PrintBySelf.aspx',
    desc: '考试准考证'
  },
  {
    name: '领书明细',
    path: 'BookManage/wp_BookStudentReceive_PrintBySelf.aspx',
    desc: '教材领用明细'
  }
];

@Component
export struct ProofPage {
  @StorageLink('glassBarSpace') glassBarSpace: number = 120;
  @StorageLink('isDark') isDark: boolean = false;
  // 本页内两个视图：证明列表 / 具体证明的应用内 Web
  @State view: 'list' | 'web' = 'list';
  @State sid: string = '';
  @State currentName: string = '';
  @State currentUrl: string = '';
  @State progress: number = 0;
  @State failed: boolean = false;
  @State errText: string = '';
  @State keyword: string = '';
  @State exporting: boolean = false;
  controller: webview.WebviewController = new webview.WebviewController();

  aboutToAppear(): void {
    this.sid = AppState.get().session.getZfSid();
  }

  private theme(): ThemeColors {
    return Theme.of(this.isDark);
  }

  private filtered(): ProofEntry[] {
    const kw: string = this.keyword.trim();
    if (kw.length === 0) {
      return PROOF_ITEMS;
    }
    const out: ProofEntry[] = [];
    for (let i: number = 0; i < PROOF_ITEMS.length; i++) {
      if (PROOF_ITEMS[i].name.indexOf(kw) >= 0 || PROOF_ITEMS[i].desc.indexOf(kw) >= 0) {
        out.push(PROOF_ITEMS[i]);
      }
    }
    return out;
  }

  // 点击条目：sid 有效走应用内 Web；sid 为空说明会话失效，用系统浏览器兜底
  private openItem(item: ProofEntry): void {
    const sid: string = AppState.get().session.getZfSid();
    this.sid = sid;
    const url: string = sid.length > 0
      ? AppConst.ZF_ORIGIN + '/' + item.path + '?sid=' + sid
      : AppConst.ZF_ORIGIN + '/' + item.path;
    if (sid.length === 0) {
      try {
        const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
        BrowserUtil.openLink(ctx, url);
        this.toast('教务会话已失效，已在浏览器打开官方页，请重新登录后重试');
      } catch (e) {
        DiagLog.add('打印证明', '系统浏览器打开失败');
      }
      return;
    }
    this.currentName = item.name;
    this.currentUrl = url;
    this.progress = 0;
    this.failed = false;
    this.errText = '';
    this.view = 'web';
    DiagLog.add('打印证明', '打开 ' + item.name);
  }

  private goBack(): void {
    if (this.view === 'web') {
      this.view = 'list';
      this.failed = false;
      return;
    }
    Router.back();
  }

  // 刷新 / 失败重试都重新加载当前官方页
  private reload(): void {
    this.failed = false;
    this.progress = 0;
    try {
      this.controller.loadUrl(this.currentUrl);
    } catch (e) {
      this.controller.refresh();
    }
  }

  private copyLink(): void {
    try {
      const data: pasteboard.PasteData =
        pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.currentUrl);
      pasteboard.getSystemPasteboard().setDataSync(data);
      DiagLog.add('打印证明', '已复制链接');
      this.toast('链接已复制');
    } catch (e) {
      // 剪贴板不可用时静默，不打断浏览
    }
  }

  private openInBrowser(): void {
    try {
      const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
      BrowserUtil.openLink(ctx, this.currentUrl);
    } catch (e) {
      DiagLog.add('打印证明', '系统浏览器打开失败');
    }
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
    } catch (e) {
      // 提示失败不影响主流程
    }
  }

  // 正方这套打印页有两个只在「打印通道」里才成立的东西：
  // ① 红章 img#imgzhang 是 position:absolute; left:430px; top:550px; z-index:-1，
  //    手机视口下跑到屏幕外，负 z-index 还会被 #divContent 的白底盖住；
  // ② 水印是 LODOP.ADD_PRINT_SETUP_BKIMG 塞进打印背景的 /images/WaterMark.jpg，
  //    网页里根本不存在这张图。
  // 所以把页宽锁成 A4（794 CSS px）、隐藏红字提示与「打印预览」，把章抬到白底之上，
  private injectProofStyle(): void {
    const js: string = "(function(){" +
      "if(window.__ssProof){return;}window.__ssProof=1;" +
      "var m=document.createElement('meta');m.name='viewport';" +
      "m.content='width=794';document.head.appendChild(m);" +
      "var s=document.createElement('style');" +
      "s.textContent=['.div_bg2{display:none !important}'," +
      "'body{margin:0 !important;background:#fff !important}'," +
      "'.PageContainerWrite{background-image:url(\"/images/WaterMark.jpg\") !important;" +
      "background-repeat:repeat !important;background-size:260px 260px !important;" +
      "margin:0 !important;padding:0 !important}'," +
      "'#divContent{width:794px !important;min-height:1123px !important;margin:0 auto !important;" +
      "position:relative !important;background-color:transparent !important;" +
      "padding-bottom:36px !important}'," +
      "'#imgzhang{z-index:2 !important;display:block !important}'].join('');" +
      "document.head.appendChild(s);})();";
    this.controller.runJavaScript(js).catch((): void => {
      DiagLog.add('打印证明', '样式注入失败');
    });
  }

  private dateStamp(): string {
    const d: Date = new Date();
    const p2 = (n: number): string => (n < 10 ? ('0' + n) : ('' + n));
    return '' + d.getFullYear() + p2(d.getMonth() + 1) + p2(d.getDate());
  }

  // 导出按钮 → 先问 PDF 还是图片
  private askExport(): void {
    this.getUIContext().getPromptAction().showDialog({
      title: '导出证明',
      message: '选择导出格式，保存位置在系统文件选择器里选',
      buttons: [
        { text: '导出为 PDF', color: '#2E7D32' },
        { text: '导出为图片', color: '#2E7D32' },
        { text: '取消', color: '#8A8A8A' }
      ]
    }).then((res: promptAction.ShowDialogSuccessResponse): void => {
      if (res.index === 0) {
        this.doExport(true);
      } else if (res.index === 1) {
        this.doExport(false);
      }
    }).catch((): void => {
      DiagLog.add('打印证明', '导出选择框失败');
    });
  }

  // 整页快照（webPageSnapshot 能把视口外的内容一起抓到），PDF / PNG 都用它
  private doExport(asPdf: boolean): void {
    if (this.exporting) {
      return;
    }
    this.exporting = true;
    const base: string = this.currentName.length > 0 ? this.currentName : '证明';
    const safeBase: string = base.replace('(', '（').replace(')', '）');
    const fileName: string = safeBase + '_' + this.dateStamp() + (asPdf ? '.pdf' : '.png');
    const info: webview.SnapshotInfo = {
      id: 'proofExport',
      size: { width: '1588px', height: '2246px' }
    };
    this.controller.webPageSnapshot(info,
      (err: BusinessError, res: webview.SnapshotResult): void => {
        if (err !== null && err !== undefined) {
          this.exporting = false;
          this.toast('导出失败：' + err.message);
          DiagLog.add('打印证明', '快照失败 ' + err.message);
          return;
        }
        const pm: image.PixelMap | undefined = res.imagePixelMap;
        if (pm === undefined) {
          this.exporting = false;
          this.toast('导出失败：没有拿到页面图像');
          DiagLog.add('打印证明', '快照为空');
          return;
        }
        const ctx: common.UIAbilityContext = getContext(this) as common.UIAbilityContext;
        const job: Promise<string> = asPdf ? exportPdf(ctx, pm, fileName) : exportImage(ctx, pm, fileName);
        job.then((uri: string): void => {
          this.exporting = false;
          this.toast(uri.length > 0 ? ('已导出 ' + fileName) : '已取消导出');
          DiagLog.add('打印证明', '导出 ' + (asPdf ? 'PDF' : '图片') + ' → ' + uri);
        }).catch((e: BusinessError): void => {
          this.exporting = false;
          this.toast('保存失败：' + e.message);
          DiagLog.add('打印证明', '保存失败 ' + e.message);
        });
      });
  }

  @Builder
  proofRow(item: ProofEntry) {
    Row({ space: 12 }) {
      Column({ space: 4 }) {
        Text(item.name)
          .fontSize(15)
          .fontColor(this.theme().textPrimary)
        Text(item.desc)
          .fontSize(11)
          .fontColor(this.theme().textSecondary)
      }
      .layoutWeight(1)
      .alignItems(HorizontalAlign.Start)
      Text('›')
        .fontSize(18)
        .fontColor(this.theme().tabInactive)
    }
    .width('100%')
    .padding(16)
    .backgroundColor(this.theme().surface)
    .borderRadius(12)
    .onClick((): void => { this.openItem(item); })
  }

  @Builder
  listBody() {
    Scroll() {
      Column({ space: 12 }) {
        Row().width('100%').height(Math.max(0, this.glassBarSpace - 12))
        NoticeBar({
          text: '证明内容实时读取：以下项目直接打开正方教务官方打印页，内容由教务系统实时生成，本应用不缓存、不改写证明内容。'
        })

        if (this.sid.length === 0) {
          Column({ space: 6 }) {
            Text('教务会话已失效')
              .fontSize(14)
              .fontWeight(FontWeight.Medium)
              .fontColor('#B23A3A')
              .width('100%')
            Text('未取到正方 sid，页面可能提示「登录已超时」。请回到「我的」页重新登录教务系统；点击下方项目会先用系统浏览器打开官方页。')
              .fontSize(12)
              .fontColor(this.theme().textSecondary)
              .width('100%')
          }
          .width('100%')
          .padding(14)
          .backgroundColor(this.theme().surface)
          .borderRadius(14)
          .alignItems(HorizontalAlign.Start)
        } else {
          Text('共 ' + PROOF_ITEMS.length + ' 项，证明内容实时读取')
            .fontSize(12)
            .fontColor(this.theme().textSecondary)
            .width('100%')
        }

        TextInput({ placeholder: '搜索证明' })
          .height(38)
          .fontSize(14)
          .backgroundColor(this.theme().surface)
          .borderRadius(10)
          .padding({ left: 12, right: 12 })
          .onChange((v: string): void => { this.keyword = v; })

        if (this.filtered().length === 0) {
          Column({ space: 4 }) {
            Text('没有匹配的证明')
              .fontSize(14)
              .fontColor(this.theme().textPrimary)
            Text('换个关键词，或清除搜索。')
              .fontSize(11)
              .fontColor(this.theme().textSecondary)
          }
          .width('100%')
          .padding(16)
          .alignItems(HorizontalAlign.Start)
        }

        ForEach(this.filtered(), (item: ProofEntry): void => {
          this.proofRow(item)
        }, (item: ProofEntry, i: number): string => 'proof' + i + item.name)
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

  @Builder
  webBody() {
    Column() {
      NoticeBar({
        text: '如页面提示「登录已超时」，请返回「我的」页重新登录教务系统后再打开。'
      })

      if (this.failed) {
        Column({ space: 12 }) {
          Text('页面没有打开')
            .fontSize(16)
            .fontWeight(FontWeight.Medium)
            .fontColor(this.theme().textPrimary)
          Text(this.errText.length > 0 ? this.errText : '检查网络后重试，或改用系统浏览器打开。')
            .fontSize(12)
            .fontColor(this.theme().textSecondary)
            .textAlign(TextAlign.Center)
          Button('重试', { type: ButtonType.Capsule })
            .width('80%')
            .height(40)
            .backgroundColor(this.theme().primary)
            .fontColor('#FFFFFF')
            .onClick((): void => { this.reload(); })
          Button('在系统浏览器打开', { type: ButtonType.Capsule })
            .width('80%')
            .height(40)
            .backgroundColor(this.theme().surfaceAlt)
            .fontColor(this.theme().textPrimary)
            .onClick((): void => { this.openInBrowser(); })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else {
        Stack() {
          Web({ src: this.currentUrl, controller: this.controller })
            .width('100%')
            .height('100%')
            .domStorageAccess(true)
            .javaScriptAccess(true)
            .mixedMode(MixedMode.All)
            .fileAccess(false)
            .userAgent(AppConst.UA_MOBILE)
            .onProgressChange((e: OnProgressChangeEvent): void => {
              this.progress = e.newProgress;
            })
            .onPageEnd((): void => {
              this.progress = 100;
              // 打印页的红章 / 水印 / A4 页宽都在这里补齐
              this.injectProofStyle();
            })
            .onErrorReceive((e: OnErrorReceiveEvent): void => {
              if (e.request.isMainFrame()) {
                this.failed = true;
                this.errText = '页面加载失败（错误码 ' + e.error.getErrorCode() + '）。';
                DiagLog.add('打印证明', '网页失败 ' + e.error.getErrorCode());
              }
            })

          if (this.progress < 100) {
            Column() {
              LoadingProgress()
                .width(32)
                .height(32)
                .color(this.theme().primary)
            }
            .width('100%')
            .height('100%')
            .justifyContent(FlexAlign.Center)
            .hitTestBehavior(HitTestMode.None)
          }
        }
        .width('100%')
        .layoutWeight(1)
      }
    }
    .layoutWeight(1)
  }

  build() {
    // 整页放进 Navigation 标题栏壳：系统标题栏 + 滚动渐变模糊 + 沉浸光感按钮
    GlassPage({
      fixedHead: this.view === 'web',
      underBar: false,
      title: this.view === 'web' ? this.currentName : '打印证明',
      actionLabel: this.view === 'web' ? '刷新' : '',
      secondLabel: this.view === 'web' ? '复制' : '',
      thirdLabel: this.view === 'web' ? (this.exporting ? '导出中' : '导出') : '',
      onBack: (): void => { this.goBack(); },
      onAction: (): void => { this.reload(); },
      onSecond: (): void => { this.copyLink(); },
      onThird: (): void => { this.askExport(); }
      
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      if (this.view === 'web') {
        this.webBody()
      } else {
        this.listBody()
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor(this.theme().bg)
  }
}
