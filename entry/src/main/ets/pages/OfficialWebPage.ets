import { webview } from '@kit.ArkWeb';
import { pasteboard } from '@kit.BasicServicesKit';
import { Theme } from '../common/ThemeModel';
import { DiagLog } from '../common/DiagLog';
import { GlassPage } from '../common/GlassPage';

// 「官方页面」容器：电费 / 热水 / 图书馆座位这些服务由学校的 WSL 与图书馆系统提供，
// 鉴权绑在微信「川师微生活」，鸿蒙侧拿不到那个授权码，所以不做接口仿写，
// 直接用 ArkWeb 载入官方 H5，用户在里面自己登录，数据不经过本应用。

// 目标地址由调用方在跳转前塞进来（Router 只承载路由名，不承载参数）。
export class WebTarget {
  static url: string = '';
  static title: string = '';
}

@Component
export struct OfficialWebPage {
  @StorageLink('isDark') isDark: boolean = false;
  @State progress: number = 0;
  @State url: string = '';
  @State title: string = '';
  @State failed: boolean = false;
  @State errText: string = '';
  controller: webview.WebviewController = new webview.WebviewController();

  aboutToAppear(): void {
    this.url = WebTarget.url;
    this.title = WebTarget.title.length > 0 ? WebTarget.title : '官方页面';
    DiagLog.add('官方页', '打开 ' + this.url);
  }

  build() {
    // 与全应用同一套页头：系统标题栏 + 沉浸光感玻璃按钮 + 顶部动态模糊
    GlassPage({
      fixedHead: true,
      title: this.title,
      subtitle: '',
      showBack: true,
      // 学校这些 H5 都是白底：内容铺到 y=0 从标题栏下面滑过，页头也跟着用浅色，
      // 不再出现「白色页面顶上压一条深色色带」
      underBar: false,
      lightBar: true,
      actionIcon: 'refresh',
      onAction: (): void => {
        try {
          this.controller.refresh();
        } catch (e) {
          // 刷新失败不影响当前页面。
        }
      },
      secondLabel: '复制',
      onSecond: (): void => {
        const data: pasteboard.PasteData =
          pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, this.url);
        pasteboard.getSystemPasteboard().setDataSync(data);
        this.toast('链接已复制');
      }
    }) {
      this.inner()
    }
  }

  @Builder
  inner() {
    Column() {
      if (this.failed) {
        Column({ space: 12 }) {
          Text('页面没有打开')
            .fontSize(16)
            .fontColor(Theme.of(this.isDark).textPrimary)
          Text(this.errText)
            .fontSize(12)
            .fontColor(Theme.of(this.isDark).textSecondary)
            .textAlign(TextAlign.Center)
          Button('重试', { type: ButtonType.Capsule })
            .height(40)
            .backgroundColor(Theme.of(this.isDark).primary)
            .fontColor('#FFFFFF')
            .onClick((): void => {
              this.failed = false;
              this.errText = '';
              try {
                this.controller.loadUrl(this.url);
              } catch (e) {
                this.failed = true;
                this.errText = '仍无法加载，请检查网络。';
              }
            })
        }
        .width('100%')
        .layoutWeight(1)
        .justifyContent(FlexAlign.Center)
        .padding(24)
      } else {
        Stack() {
          Web({ src: this.url, controller: this.controller })
            .width('100%')
            .height('100%')
            .domStorageAccess(true)
            .javaScriptAccess(true)
            .mixedMode(MixedMode.All)
            .fileAccess(false)
            .onProgressChange((e: OnProgressChangeEvent): void => {
              this.progress = e.newProgress;
            })
            .onPageEnd((): void => {
              this.progress = 100;
            })
            .onErrorReceive((e: OnErrorReceiveEvent): void => {
              // 主文档失败才算打不开；子资源 404 不打断整页。
              if (e.request.isMainFrame()) {
                this.failed = true;
                this.errText = 'HTTP ' + e.error.getErrorCode() + ' · ' + (e.error.getErrorInfo() ?? '');
                DiagLog.add('官方页失败', this.url + ' ' + e.error.getErrorCode());
              }
            })
            .userAgent('Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 (KHTML, like Gecko) ' +
              'Chrome/114.0.0.0 Mobile Safari/537.36')

          // 首屏加载用原生转圈，而不是浏览器那种顶部进度条
          if (this.progress < 100) {
            Column() {
              LoadingProgress()
                .width(32)
                .height(32)
                .color(Theme.of(this.isDark).primary)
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
    .width('100%')
    .height('100%')
    .backgroundColor('#FFFFFF')
  }

  private toast(msg: string): void {
    try {
      this.getUIContext().getPromptAction().showToast({ message: msg, duration: 1500 });
    } catch (e) {
      // 提示失败不影响主流程
    }
  }
}
