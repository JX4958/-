import { window } from '@kit.ArkUI';
import { Context } from '@kit.AbilityKit';

// 读取系统状态栏 / 导航栏高度（vp）。沉浸模式下内容需手动避开这两块区域，
// 让业务内容不被手势指示条与状态栏遮挡。
//
// 底部这里两个都要看：手势导航时 TYPE_SYSTEM 的 bottomRect 经常是 0
// （系统栏被隐藏了），真正的高度在 TYPE_NAVIGATION_INDICATOR 里。
export class SafeAreaUtil {
  static async read(ctx: Context, onResult: (statusH: number, navH: number) => void): Promise<void> {
    try {
      const win: window.Window = await window.getLastWindow(ctx);
      const sys: window.AvoidArea = win.getWindowAvoidArea(window.AvoidAreaType.TYPE_SYSTEM);
      let bottom: number = px2vp(sys.bottomRect.height);
      try {
        const ind: window.AvoidArea =
          win.getWindowAvoidArea(window.AvoidAreaType.TYPE_NAVIGATION_INDICATOR);
        const indH: number = px2vp(ind.bottomRect.height);
        if (indH > bottom) {
          bottom = indH;
        }
      } catch (e) {
        // 老系统没有这个 AvoidAreaType，忽略
      }
      onResult(px2vp(sys.topRect.height), bottom);
    } catch (e) {
      onResult(0, 0);
    }
  }
}
