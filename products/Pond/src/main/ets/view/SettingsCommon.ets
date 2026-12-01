/** 二级页推入/弹出转场时长（毫秒） */
export const PAGE_PUSH_DURATION: number = 380;

/** 设置二级页：主页 / 期末倒计时 / 开发者选项 / 关于应用 */
export enum SettingsSubPage {
  Main,
  ExamSchedule,
  Developer,
  About
}

/** 二级页转场：从右侧滑入并淡入，退出时滑回右侧并淡出 */
export function subPageEnterEffect(): TransitionEffect {
  return TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: '100%' }))
    .animation({ duration: 300, curve: Curve.EaseOut });
}

/** 主页转场：从左侧滑回并淡入，退出时向左滑出让位并淡出 */
export function mainPageEnterEffect(): TransitionEffect {
  return TransitionEffect.OPACITY.combine(TransitionEffect.translate({ x: '-25%' }))
    .animation({ duration: 300, curve: Curve.EaseOut });
}
