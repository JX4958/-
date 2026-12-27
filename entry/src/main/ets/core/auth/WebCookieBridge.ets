import { webview } from '@kit.ArkWeb';
import { CookieStore } from '../net/CookieStore';
import { AppConst } from '../../common/AppConst';

// Web 组件与 JwHttpClient 之间的 Cookie 桥接。
// 只做票据/Cookie 同步，绝不注入读取表单或页面原文的 JS。
// saveCookieSync（旧名 getCookieSync / setCookieSync / removeAllCookiesSync 已不存在）。
export class WebCookieBridge {
  private cookies: CookieStore;

  constructor(cookies: CookieStore) {
    this.cookies = cookies;
  }

  async prepare(): Promise<void> {
    try {
      webview.WebCookieManager.saveCookieSync();
    } catch (e) {
      // 忽略，真正的同步在 syncFromWeb 完成。
    }
  }

  // 登录成功后把 WebView 的 CASTGC 回灌到应用侧 CookieStore。
  async syncFromWeb(url: string): Promise<void> {
    try {
      const raw: string = webview.WebCookieManager.fetchCookieSync(url);
      if (raw.length === 0) {
        return;
      }
      const pairs: string[] = raw.split(';');
      const fake: string[] = [];
      for (let i: number = 0; i < pairs.length; i++) {
        const p: string = pairs[i].trim();
        if (p.length > 0 && p.indexOf('=') > 0) {
          fake.push(p);
        }
      }
      this.cookies.absorb(fake, url);
      await this.cookies.persist();
    } catch (e) {
      // 回灌失败不影响 URL 已判定的登录成功。
    }
  }

  async clearWeb(): Promise<void> {
    try {
      webview.WebCookieManager.deleteEntireCookie();
      webview.WebCookieManager.saveCookieSync();
    } catch (e) {
      // 忽略。
    }
  }

  // 学工域整域禁止注入任何 JS（含布局修补）。
  static canInjectJs(url: string): boolean {
    return url.indexOf(AppConst.BLOCKED_HOST) < 0;
  }
}
