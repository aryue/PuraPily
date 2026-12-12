/** 仅作状态提示，行或按钮负责点击和无障碍播报。 */
@Builder
export function StatusDot(dotId: string, inset: number = 0) {
  Circle({ width: 8, height: 8 }).fill('#E64545').id(dotId)
    .margin({ top: inset, right: inset })
    .accessibilityLevel('no').hitTestBehavior(HitTestMode.None)
}
