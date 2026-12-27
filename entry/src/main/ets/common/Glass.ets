import { uiMaterial } from '@kit.ArkUI';
import { DiagLog } from './DiagLog';

/**
 * 系统沉浸光感材质封装。
 * 官方限制：组件级材质仅在 Navigation/NavDestination 标题栏和底部 TabBar 生效。
 */
export class Glass {
  private static support: boolean = false;
  private static probed: boolean = false;

  static supported(): boolean {
    if (!Glass.probed) {
      Glass.probed = true;
      try {
        Glass.support = uiMaterial.isImmersiveMaterialSupported();
      } catch (e) {
        Glass.support = false;
      }
      try {
        const info = uiMaterial.getMaterialInfo();
        const lv = uiMaterial.getGlobalMaterialLevel();
        DiagLog.add('材质', 'support=' + Glass.support + ' state=' + info.state + ' type=' + info.type + ' level=' + lv);
      } catch (e) {
        DiagLog.add('材质', '探针失败 support=' + Glass.support);
      }
    }
    return Glass.support;
  }

  static lightColor(isDark: boolean): string {
    return isDark ? '#B3C8E6C9' : '#B3A9DCB8';
  }

  static button(isDark: boolean): uiMaterial.ImmersiveMaterial | undefined {
    if (!Glass.supported()) {
      return undefined;
    }
    const opts: uiMaterial.ImmersiveOptions = {
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: isDark ? '#14000000' : '#00FFFFFF',
      applyShadow: false,
      interactive: true,
      lightEffect: { color: Glass.lightColor(isDark) }
    };
    return new uiMaterial.ImmersiveMaterial(opts);
  }

  static panel(): uiMaterial.ImmersiveMaterial | undefined {
    if (!Glass.supported()) {
      return undefined;
    }
    const opts: uiMaterial.ImmersiveOptions = {
      style: uiMaterial.ImmersiveStyle.ULTRA_THIN,
      materialColor: '#0DFFFFFF',
      applyShadow: false
    };
    return new uiMaterial.ImmersiveMaterial(opts);
  }
}
