import { GradeEntry } from '../model/JwModels';
import { GRADE_DEFAULT_BG, GRADE_DEFAULT_TEXT, GRADE_EXCELLENT_TEXT, GRADE_GOOD_BG,
  GRADE_GOOD_TEXT, GRADE_INSPECT_BG, GRADE_INSPECT_TEXT, GRADE_MEDIUM_TEXT, PASS_BG,
  REVIEW_BG, TAG_DEFAULT_BG } from '../theme/AppColors';
import { cardEnterEffect, cardFadeEffect } from './CardEnter';

/** 分组内容指纹：课程名+性质+考核+成绩+学分+绩点拼接，内容变化时 ForEach key 变化以重建分组 */
export function gradeSectionFingerprint(items: GradeEntry[]): string {
  let fp: string = String(items.length);
  for (const grade of items) {
    fp += '|' + grade.courseName + grade.natureText + grade.examTypeText
      + grade.scoreView + grade.credit + grade.gpaPoint;
  }
  return fp;
}

/** 成绩数字色（优秀绿/良好蓝/中等橙/其他灰） */
export function gradeScoreColor(score: string): string {
  if (score === '优秀') {
    return GRADE_EXCELLENT_TEXT;
  }
  if (score === '良好') {
    return GRADE_GOOD_TEXT;
  }
  if (score === '中等') {
    return GRADE_MEDIUM_TEXT;
  }
  return GRADE_DEFAULT_TEXT;
}

export function gradeScoreBackground(score: string): string {
  if (score === '优秀') {
    return PASS_BG;
  }
  if (score === '良好') {
    return GRADE_GOOD_BG;
  }
  if (score === '中等') {
    return REVIEW_BG;
  }
  return GRADE_DEFAULT_BG;
}

/** 课程性质标签色（必修蓝/限选橙/选修及其他灰，兼容“必修课”等带后缀文案） */
export function gradeNatureTagColor(nature: string): string {
  if (nature.startsWith('必修')) {
    return GRADE_GOOD_TEXT;
  }
  if (nature.startsWith('限选')) {
    return GRADE_MEDIUM_TEXT;
  }
  return GRADE_DEFAULT_TEXT;
}

export function gradeNatureTagBackground(nature: string): string {
  if (nature.startsWith('必修')) {
    return GRADE_GOOD_BG;
  }
  if (nature.startsWith('限选')) {
    return REVIEW_BG;
  }
  return TAG_DEFAULT_BG;
}

/** 考核方式标签色（考试绿/考查紫/其他灰） */
export function gradeExamTagColor(examType: string): string {
  if (examType === '考试') {
    return GRADE_EXCELLENT_TEXT;
  }
  if (examType === '考查') {
    return GRADE_INSPECT_TEXT;
  }
  return GRADE_DEFAULT_TEXT;
}

export function gradeExamTagBackground(examType: string): string {
  if (examType === '考试') {
    return PASS_BG;
  }
  if (examType === '考查') {
    return GRADE_INSPECT_BG;
  }
  return TAG_DEFAULT_BG;
}

/** 汇总卡参数（单参对象按引用传递，避免 @Builder 按值传参冻结） */
export interface GradeSummaryCardParams {
  /** 平均绩点文本 */
  gpaText: string;
  /** 通过学分文本 */
  creditText: string;
  /** 课程门数文本 */
  countText: string;
}

/** 学分绩点汇总卡（自 GradeView 拆出；单元格直接内联，避免嵌套按值子 Builder 冻结） */
@Builder
export function GradeSummaryCard(params: GradeSummaryCardParams) {
  Row() {
    Column({ space: 4 }) {
      Text(params.gpaText)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.ohos_id_color_text_primary_activated'))
      Text('平均绩点')
        .fontSize(11)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    Column()
      .width(1)
      .height(32)
      .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
    Column({ space: 4 }) {
      Text(params.creditText)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.ohos_id_color_text_primary_activated'))
      Text('通过学分')
        .fontSize(11)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
    Column()
      .width(1)
      .height(32)
      .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
    Column({ space: 4 }) {
      Text(params.countText)
        .fontSize(22)
        .fontWeight(FontWeight.Bold)
        .fontColor($r('sys.color.ohos_id_color_text_primary_activated'))
      Text('课程门数')
        .fontSize(11)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Center)
  }
  .width('100%')
  .justifyContent(FlexAlign.SpaceEvenly)
  .alignItems(VerticalAlign.Center)
  .padding({ top: 16, bottom: 16 })
  .borderRadius(16)
  .backgroundColor($r('app.color.card_background'))
  .geometryTransition('grade-summary')
  .transition(cardEnterEffect(0))
}

/** 培养计划入口（位于成绩汇总卡下方，自 GradeView 拆出） */
@Builder
export function GradeTrainingPlanEntry(onOpen: () => void) {
  Row({ space: 12 }) {
    Column({ space: 2 }) {
      Text('培养计划')
        .fontSize(15)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
      Text('方案内课程、学分与开课学期')
        .fontSize(12)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)

    SymbolGlyph($r('sys.symbol.chevron_right'))
      .fontSize(16)
      .fontColor([$r('sys.color.ohos_id_color_text_secondary')])
  }
  .width('100%')
  .padding(16)
  .borderRadius(16)
  .backgroundColor($r('app.color.card_background'))
  .margin({ top: 12 })
  .geometryTransition('grade-plan')
  .transition(cardEnterEffect(90))
  .onClick(() => {
    onOpen();
  })
}

/** 单条成绩行（自 GradeView 拆出） */
@Builder
export function GradeRow(grade: GradeEntry) {
  Row() {
    Column({ space: 4 }) {
      Row({ space: 6 }) {
        Text(grade.courseName)
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .maxLines(1)
          .textOverflow({ overflow: TextOverflow.Ellipsis })
          .flexShrink(1)
        if (grade.natureText.length > 0) {
          Text(grade.natureText)
            .fontSize(10)
            .fontColor(gradeNatureTagColor(grade.natureText))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor(gradeNatureTagBackground(grade.natureText))
        }
        if (grade.examTypeText.length > 0) {
          Text(grade.examTypeText)
            .fontSize(10)
            .fontColor(gradeExamTagColor(grade.examTypeText))
            .padding({ left: 6, right: 6, top: 2, bottom: 2 })
            .borderRadius(8)
            .backgroundColor(gradeExamTagBackground(grade.examTypeText))
        }
      }
      .width('100%')
      Text(grade.credit + '学分 · 绩点' + grade.gpaPoint)
        .fontSize(11)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .layoutWeight(1)
    .alignItems(HorizontalAlign.Start)
    Text(grade.scoreView)
      .fontSize(13)
      .fontWeight(FontWeight.Bold)
      .fontColor(gradeScoreColor(grade.scoreView))
      .padding({ left: 12, right: 12, top: 6, bottom: 6 })
      .borderRadius(12)
      .backgroundColor(gradeScoreBackground(grade.scoreView))
      .margin({ left: 12 })
  }
  .width('100%')
  .justifyContent(FlexAlign.SpaceBetween)
  .alignItems(VerticalAlign.Center)
  .padding({ top: 10, bottom: 10 })
}

/** 分类成绩分组卡片（自 GradeView 拆出；enterDelayMs 为启动入场延迟，-1 表示不重播上滑） */
@Builder
export function GradeSection(title: string, items: GradeEntry[], enterDelayMs: number) {
  if (items.length > 0) {
    Column() {
      Row() {
        Text(title)
          .fontSize(15)
          .fontWeight(FontWeight.Bold)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        Blank()
        Text(items.length + '门')
          .fontSize(11)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
      }
      .width('100%')
      .padding({ bottom: 4 })
      ForEach(items, (grade: GradeEntry) => {
        GradeRow(grade)
      }, (grade: GradeEntry) => grade.termCode + grade.courseName + grade.natureText + grade.examTypeText
        + grade.scoreView + ':' + grade.credit + ':' + grade.gpaPoint)
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .margin({ top: 12 })
    .padding({ left: 16, right: 16, top: 12, bottom: 8 })
    .borderRadius(16)
    .backgroundColor($r('app.color.card_background'))
    .geometryTransition('grade-sec-' + title)
    .transition(enterDelayMs >= 0 ? cardEnterEffect(enterDelayMs) : cardFadeEffect())
  }
}

/** 离线数据提示条（自 GradeView 拆出；onHeight 回传实测组件高，onLogin 跳登录） */
@Builder
export function GradeOfflineBanner(onHeight: (vp: number) => void, onLogin: () => void) {
  Row({ space: 10 }) {
    SymbolGlyph($r('sys.symbol.exclamationmark_circle'))
      .fontSize(20)
      .fontColor([$r('sys.color.ohos_id_color_warning')])
    Column({ space: 2 }) {
      Text('正在使用离线数据')
        .fontSize(14)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
      Text('当前展示本地缓存，重新登录后自动更新')
        .fontSize(11)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    }
    .alignItems(HorizontalAlign.Start)
    .layoutWeight(1)
    Text('去登录')
      .fontSize(13)
      .fontWeight(FontWeight.Medium)
      .fontColor($r('sys.color.ohos_id_color_text_primary_activated'))
  }
  .width('100%')
  .alignItems(VerticalAlign.Center)
  .padding({ left: 14, right: 14, top: 10, bottom: 10 })
  .borderRadius(12)
  .backgroundColor($r('sys.color.comp_background_tertiary'))
  .margin({ bottom: 12 })
  .geometryTransition('grade-banner')
  .transition(TransitionEffect.OPACITY)
  .onAreaChange((oldArea: Area, newArea: Area) => {
    onHeight(typeof newArea.height === 'number' ? newArea.height : 0);
  })
  .onClick(() => {
    onLogin();
  })
}

/** 单个筛选下拉参数（选项/选中索引/显示文本/选中回调） */
export interface GradeFilterItemParams {
  /** 下拉选项 */
  options: SelectOption[];
  /** 当前选中索引 */
  selectedIndex: number;
  /** 当前选中展示文本 */
  selectedLabel: string;
  /** 选中回调（回传选中的选项索引） */
  onSelect: (index: number) => void;
}

/** 成绩筛选行参数（单参对象按引用传递）：学期 + 课程性质 + 考核方式三组下拉 */
export interface GradeFilterRowParams {
  term: GradeFilterItemParams;
  nature: GradeFilterItemParams;
  examType: GradeFilterItemParams;
}

/** 单个筛选下拉：标签 + Select（样式与培养计划页筛选保持一致） */
@Builder
export function GradeFilterSelect(label: string, item: GradeFilterItemParams) {
  Text(label)
    .fontSize(13)
    .fontColor($r('sys.color.ohos_id_color_text_secondary'))
  Select(item.options)
    .selected(item.selectedIndex)
    .value(item.selectedLabel)
    .font({ size: 13 })
    .fontColor($r('sys.color.ohos_id_color_text_primary'))
    .optionFont({ size: 13 })
    .optionFontColor($r('sys.color.ohos_id_color_text_primary'))
    .selectedOptionFontColor($r('sys.color.ohos_id_color_text_primary_activated'))
    .selectedOptionBgColor($r('sys.color.ohos_id_color_button_normal'))
    .optionWidth(232)
    .onSelect((index: number) => {
      item.onSelect(index);
    })
}

/** 成绩筛选行：学期 + 课程性质 + 考核方式三组下拉（与培养计划页筛选保持一致；onSelect 回传选中的选项索引） */
@Builder
export function GradeFilterRow(params: GradeFilterRowParams) {
  Flex({ wrap: FlexWrap.Wrap, alignItems: ItemAlign.Center }) {
    Row({ space: 6 }) {
      GradeFilterSelect('学期', params.term)
    }
    .alignItems(VerticalAlign.Center)
    .margin({ right: 12, bottom: 4 })
    Row({ space: 6 }) {
      GradeFilterSelect('课程性质', params.nature)
    }
    .alignItems(VerticalAlign.Center)
    .margin({ right: 12, bottom: 4 })
    Row({ space: 6 }) {
      GradeFilterSelect('考核方式', params.examType)
    }
    .alignItems(VerticalAlign.Center)
    .margin({ bottom: 4 })
  }
  .width('100%')
  .margin({ top: 16, bottom: 4 })
  .transition(cardEnterEffect(180))
}

/** 无成绩空态提示参数（单参对象按引用传递） */
export interface GradeEmptyTextParams {
  /** 数据模式（online/offlineCache/其他） */
  mode: string;
}

/** 无成绩空态提示（自 GradeView 拆出） */
@Builder
export function GradeEmptyText(params: GradeEmptyTextParams) {
  Text(params.mode === 'online' ? '暂无成绩数据' :
    (params.mode === 'offlineCache' ? '暂无缓存成绩' : '登录教务系统后可查看成绩'))
    .fontSize(12)
    .fontColor($r('sys.color.ohos_id_color_text_secondary'))
    .padding({ top: 24, bottom: 24 })
    .geometryTransition('grade-empty')
    .transition(TransitionEffect.OPACITY)
}
