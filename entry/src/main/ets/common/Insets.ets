// 屏幕安全区与底部导航尺寸（vp）。
export const HEAD_GAP: number = 8;

export function topInset(topPad: number): number {
  const pad: number = topPad > 0 ? Math.round(topPad) : 0;
  return pad + HEAD_GAP;
}

export function headOffset(measuredY: number, statusH: number): number {
  if (measuredY < 0 || isNaN(measuredY)) {
    return topInset(statusH);
  }
  const need: number = statusH - measuredY;
  return need > 0 ? Math.round(need) + HEAD_GAP : HEAD_GAP;
}

export const TABBAR_H: number = 56;
export const TABBAR_SIDE: number = 30;
export const BAR_GAP: number = 20;
