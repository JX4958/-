import { common, Want } from '@kit.AbilityKit';

// 系统浏览器打开外链（开源入口、更新下载页）。应用内不下载、不安装任何包。
export class BrowserUtil {
  static openLink(context: common.UIAbilityContext, url: string): void {
    if (url.length === 0) {
      return;
    }
    const want: Want = {
      action: 'ohos.want.action.viewData',
      entities: ['entity.system.default'],
      uri: url,
      type: 'text/plain'
    };
    try {
      context.startAbility(want);
    } catch (e) {
      // 无浏览器可处理时静默失败，不阻塞主流程。
    }
  }
}
