@Builder
export function PgcCoverBadges(badge: string, indexShow: string, score: string) {
  Stack({ alignContent: Alignment.BottomStart }) {
    Row()
      .width('100%')
      .height(34)
      .position({ bottom: 0 })
      .linearGradient({
        direction: GradientDirection.Bottom,
        colors: [['#00000000', 0], ['#66000000', 1]]
      })
    if (badge) {
      Text(badge)
        .fontSize(11)
        .fontColor(Color.White)
        .fontWeight(FontWeight.Bold)
        .padding({ left: 7, right: 7, top: 3, bottom: 3 })
        .backgroundColor('#FB7299')
        .borderRadius(4)
        .position({ top: 6, left: 6 })
    }
    if (indexShow) {
      Text(indexShow)
        .fontSize(11)
        .fontColor(Color.White)
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .position({ bottom: 6, right: 6 })
    }
    if (score) {
      Text(score.substring(0, 3))
        .fontSize(12)
        .fontWeight(FontWeight.Bold)
        .fontColor(Color.White)
        .textAlign(TextAlign.Center)
        .padding({ left: 6, right: 6, top: 2, bottom: 2 })
        .position({ top: 6, right: 6 })
    }
  }.width('100%').height('100%').position({ x: 0, y: 0 }).hitTestBehavior(HitTestMode.None)
}
