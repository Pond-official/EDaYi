import { display, window } from '@kit.ArkUI';
import { GradeCategory, GradeEntry } from '../model/JwModels';
import { JwxtRepository } from '../data/JwxtRepository';
import { FrostBand, FROST_BAND_HEIGHT, frostTopInsetVp } from './FrostBand';
import { GradeSummaryCard, GradeTrainingPlanEntry, GradeSection, GradeOfflineBanner, GradeFilterRow, GradeEmptyText, gradeSectionFingerprint } from './GradeCards';

const TERM_ALL: string = '全部';
/** 课程性质/考核方式筛选的「全部」项（与培养计划页筛选保持一致） */
const FILTER_ALL: string = '全部';

/** 成绩分组渲染数据（筛选后的快照，随筛选与数据变化重算） */
interface GradeSectionData {
  title: string;
  grades: GradeEntry[];
}

/**
 * 成绩页：学分绩点汇总卡 + 筛选（学期/课程性质/考核方式，与培养计划页保持一致）
 * + 培养方案分类成绩（专业基础课/专业课/公共课/实习 + 其他成绩，原生 Row/Column 布局）。
 * 平板/电脑横屏（lg/xl 且横屏方向）双列布局：培养计划入口及以上
 * （离线横幅、汇总卡、培养计划入口）在左列固定不随滚动，
 * 筛选与分类成绩在右列独立滚动，与综评页保持一致。
 * 无成绩（未出分）与成绩为 0 的科目在数据层已自动隐藏。
 */
@Component
export struct GradeView {
  @StorageProp('jwGrades') @Watch('onGradesChanged') grades: GradeEntry[] = [];
  @StorageProp('jwGradeCategories') @Watch('onGradesChanged') gradeCategories: GradeCategory[] = [];
  @StorageProp('jwDataMode') dataMode: string = 'preview';
  @StorageLink('mainBreakpoint') currentBreakpoint: string = 'md';
  @State selectedTerm: string = TERM_ALL;
  @State termChips: string[] = [TERM_ALL];
  /** 课程性质筛选（必修/限选/选修…按数据出现顺序去重，与培养计划页筛选一致） */
  @State selectedNature: string = FILTER_ALL;
  @State natureChips: string[] = [FILTER_ALL];
  /** 考核方式筛选（考试/考查…按数据出现顺序去重，与培养计划页筛选一致） */
  @State selectedExamType: string = FILTER_ALL;
  @State examChips: string[] = [FILTER_ALL];
  /** 按当前筛选（学期/性质/考核）过滤后的分组快照（@Builder 按值传参不随状态刷新，故经 @State 驱动重建） */
  @State visibleSections: GradeSectionData[] = [];
  @State isRefreshing: boolean = false;
  /** 状态栏避让区高度（px）：沉浸式全屏下内容顶部让位计算用 */
  @StorageProp('jwSafeTopPx') safeTopPx: number = 0;
  /** Refresh 布局高度：初始取屏幕高度，旋转后由窗口尺寸事件刷新（display 快照在旋转瞬间滞后） */
  @State refreshHeight: Length = '100%';
  /** 窗口宽高（px）：横竖屏方向判定；启动时取 display 快照，旋转后由窗口尺寸事件刷新 */
  @State winWidthPx: number = 0;
  @State winHeightPx: number = 0;
  /** 离线横幅实测组件高（vp）：宽屏双列行高按横幅块高扣减用 */
  @State bannerHeightVp: number = 0;
  /** 用户是否已切换过筛选：置位后分组不再重播启动级联上滑（降级为纯透明度过渡） */
  @State termTouched: boolean = false;
  /** 窗口尺寸变化回调：持有引用便于精准解绑，避免 off 误伤其他视图的监听 */
  private readonly onWinSizeChanged = (size: window.Size): void => {
    // 旋转：状态更新包进 animateTo，驱动单列/双列分支 geometryTransition 飞行与高度渐变
    this.getUIContext().animateTo({ duration: 420, curve: Curve.Friction }, () => {
      this.applyWindowSize(size.width, size.height);
    });
  };

  aboutToAppear(): void {
    this.initWindowDims();
    this.refreshHeight = this.refreshHeightVp();
    this.bindWindowHeight();
    JwxtRepository.ensureLoaded();
    this.rebuildChips();
  }

  aboutToDisappear(): void {
    this.unbindWindowHeight();
  }

  onGradesChanged(): void {
    this.rebuildChips();
  }

  private allGrades(): GradeEntry[] {
    const all: GradeEntry[] = [];
    for (const category of this.gradeCategories) {
      for (const grade of category.grades) {
        all.push(grade);
      }
    }
    for (const grade of this.grades) {
      all.push(grade);
    }
    return all;
  }

  private rebuildChips(): void {
    const terms: string[] = [];
    const natures: string[] = [];
    const examTypes: string[] = [];
    for (const grade of this.allGrades()) {
      if (grade.termCode.length > 0 && terms.indexOf(grade.termCode) < 0) {
        terms.push(grade.termCode);
      }
      if (grade.natureText.length > 0 && natures.indexOf(grade.natureText) < 0) {
        natures.push(grade.natureText);
      }
      if (grade.examTypeText.length > 0 && examTypes.indexOf(grade.examTypeText) < 0) {
        examTypes.push(grade.examTypeText);
      }
    }
    // 学期倒序：最新学期排在最前；性质/考核按数据出现顺序去重（与培养计划页一致）
    terms.sort((a: string, b: string): number => a < b ? 1 : (a > b ? -1 : 0));
    this.termChips = [TERM_ALL].concat(terms);
    this.natureChips = [FILTER_ALL].concat(natures);
    this.examChips = [FILTER_ALL].concat(examTypes);
    if (this.selectedTerm !== TERM_ALL && terms.indexOf(this.selectedTerm) < 0) {
      this.selectedTerm = TERM_ALL;
    }
    if (this.selectedNature !== FILTER_ALL && this.natureChips.indexOf(this.selectedNature) < 0) {
      this.selectedNature = FILTER_ALL;
    }
    if (this.selectedExamType !== FILTER_ALL && this.examChips.indexOf(this.selectedExamType) < 0) {
      this.selectedExamType = FILTER_ALL;
    }
    this.rebuildSections();
  }

  /** 重算三项筛选后的分组快照：分类成绩 + 其他成绩，空分组剔除 */
  private rebuildSections(): void {
    const sections: GradeSectionData[] = [];
    for (const category of this.gradeCategories) {
      const filtered: GradeEntry[] = this.filteredGrades(category.grades);
      if (filtered.length > 0) {
        sections.push({ title: category.name, grades: filtered });
      }
    }
    const others: GradeEntry[] = this.filteredGrades(this.grades);
    if (others.length > 0) {
      // 有分类时 grades 为方案外课程（其他成绩）；教务升级后分类为空、grades 为全部成绩
      const othersTitle: string = this.gradeCategories.length > 0 ? '其他成绩' : '全部成绩';
      sections.push({ title: othersTitle, grades: others });
    }
    this.visibleSections = sections;
  }

  /** 分组入场延迟：启动级联错峰（前 5 组），用户切换筛选后返回 -1 降级为纯透明度过渡 */
  private sectionEnterDelay(index: number): number {
    if (this.termTouched) {
      return -1;
    }
    return 270 + Math.min(index, 4) * 60;
  }

  /** 学期码转显示文案："2025-2026-1" → "2025-2026学年1学期"，非该格式原样返回 */
  private formatTermLabel(termCode: string): string {
    const parts: string[] = termCode.split('-');
    if (parts.length === 3) {
      return parts[0] + '-' + parts[1] + '学年' + parts[2] + '学期';
    }
    return termCode;
  }

  /** 学期下拉按键选项列表（全部 + 学期倒序） */
  private termOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (const chip of this.termChips) {
      options.push({ value: this.formatTermLabel(chip) });
    }
    return options;
  }

  /** 当前选中学期在下拉列表中的索引 */
  private selectedTermIndex(): number {
    const index: number = this.termChips.indexOf(this.selectedTerm);
    return index < 0 ? 0 : index;
  }

  /** 当前选中学期显示文案 */
  private selectedTermLabel(): string {
    return this.formatTermLabel(this.selectedTerm);
  }

  /** 课程性质下拉选项（全部 + 数据出现顺序去重） */
  private natureOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (const chip of this.natureChips) {
      options.push({ value: chip });
    }
    return options;
  }

  /** 当前选中课程性质在下拉列表中的索引 */
  private selectedNatureIndex(): number {
    const index: number = this.natureChips.indexOf(this.selectedNature);
    return index < 0 ? 0 : index;
  }

  /** 考核方式下拉选项（全部 + 数据出现顺序去重） */
  private examTypeOptions(): SelectOption[] {
    const options: SelectOption[] = [];
    for (const chip of this.examChips) {
      options.push({ value: chip });
    }
    return options;
  }

  /** 当前选中考核方式在下拉列表中的索引 */
  private selectedExamTypeIndex(): number {
    const index: number = this.examChips.indexOf(this.selectedExamType);
    return index < 0 ? 0 : index;
  }

  private matchTerm(grade: GradeEntry): boolean {
    return this.selectedTerm === TERM_ALL || grade.termCode === this.selectedTerm;
  }

  /** 课程性质与考核方式筛选（与培养计划页 matchCourse 语义一致） */
  private filteredGrades(items: GradeEntry[]): GradeEntry[] {
    return items.filter((grade: GradeEntry): boolean => {
      if (!this.matchTerm(grade)) {
        return false;
      }
      if (this.selectedNature !== FILTER_ALL && grade.natureText !== this.selectedNature) {
        return false;
      }
      if (this.selectedExamType !== FILTER_ALL && grade.examTypeText !== this.selectedExamType) {
        return false;
      }
      return true;
    });
  }

  private totalCredit(): number {
    let sum: number = 0;
    for (const grade of this.allGrades()) {
      if (grade.passed) {
        sum += grade.credit;
      }
    }
    return sum;
  }

  private averageGpa(): number {
    let weighted: number = 0;
    let credits: number = 0;
    for (const grade of this.allGrades()) {
      if (grade.passed) {
        weighted += grade.gpaPoint * grade.credit;
        credits += grade.credit;
      }
    }
    if (credits === 0) {
      return 0;
    }
    return Math.round(weighted / credits * 100) / 100;
  }

  private contentMaxWidth(): number {
    if (this.currentBreakpoint === 'sm') {
      return 600;
    }
    if (this.isWide()) {
      return 1200;
    }
    return 1000;
  }

  private bottomInset(): number {
    return 88;
  }

  /** 平板/电脑横屏（lg/xl 且窗口为横屏方向）双列布局，切换逻辑与综评页保持一致 */
  private isWide(): boolean {
    if (this.currentBreakpoint !== 'lg' && this.currentBreakpoint !== 'xl') {
      return false;
    }
    // 大屏平板竖屏宽度也可能达到 lg（如 13 寸平板竖屏 960vp）：处于竖屏（宽 ≤ 高）时仍用单列纵向排版
    if (this.winWidthPx > 0 && this.winHeightPx > 0 && this.winWidthPx <= this.winHeightPx) {
      return false;
    }
    return true;
  }

  /** 离线横幅块高（实测组件高 + 底边距）：宽屏双列时横幅横跨双列上方，行高按其扣减使外层恰好不滚 */
  private bannerBlockVp(): number {
    if (this.dataMode !== 'offlineCache') {
      return 0;
    }
    return this.bannerHeightVp > 0 ? this.bannerHeightVp + 12 : 0;
  }

  /**
   * 横屏双列行高：外层滚动视口高 − 顶带让位高 − 离线横幅块高，使外层 Scroll 恰好不滚
   * （左列固定不动、右列独立滚动）；窗口高度未知时回退 100%。
   */
  private wideRowHeight(): Length {
    if (this.winHeightPx <= 0) {
      return '100%';
    }
    const viewportVp: number = this.getUIContext().px2vp(this.winHeightPx);
    const insetVp: number = frostTopInsetVp(this.safeTopPx, this.getUIContext());
    return Math.max(viewportVp - insetVp - this.bannerBlockVp(), 0);
  }

  /**
   * Refresh 组件会接管子组件几何并吞掉其 expandSafeArea，导致内部 Scroll 的
   * 滚动视口无法扩展进安全避让区（内容永远裁剪在避让区上方）。
   * 因此不给 Refresh 走 expandSafeArea，而是显式把它的布局高度设为整屏高度
   * （窗口沉浸式全屏，布局从屏幕顶部开始），使 Refresh 与内部 Scroll
   * 的布局本身覆盖状态栏与底部手势区，滚动视口随布局自然延伸。
   */
  private refreshHeightVp(): Length {
    let screenHeightPx: number = 0;
    try {
      screenHeightPx = display.getDefaultDisplaySync().height;
    } catch (err) {
      screenHeightPx = 0;
    }
    if (screenHeightPx <= 0) {
      return '100%';
    }
    return this.getUIContext().px2vp(screenHeightPx);
  }

  /** 启动时同步读取 display 宽高：用于初始横竖屏方向判定（启动时 display 快照是准确的） */
  private initWindowDims(): void {
    try {
      const disp: display.Display = display.getDefaultDisplaySync();
      this.winWidthPx = disp.width;
      this.winHeightPx = disp.height;
    } catch (err) {
      // 读取失败保持 0，留给窗口尺寸事件回填
    }
  }

  /** 按窗口尺寸（px）刷新 Refresh 布局高度与横竖屏方向判定数据 */
  private applyWindowSize(widthPx: number, heightPx: number): void {
    if (widthPx > 0 && heightPx > 0) {
      this.winWidthPx = widthPx;
      this.winHeightPx = heightPx;
      this.refreshHeight = this.getUIContext().px2vp(heightPx);
    }
  }

  /** 组件销毁标志：bind 回调晚于 aboutToDisappear 到达时不再注册窗口监听，防监听泄漏 */
  private destroyed: boolean = false;

  /** 绑定主窗口尺寸变化：旋转后以窗口事件数据刷新 Refresh 高度与方向判定（display 快照可能滞后）；
   *  异步回调前组件已销毁（destroyed）则不再注册，避免监听泄漏到已销毁组件 */
  private bindWindowHeight(): void {
    const ctx = this.getUIContext().getHostContext();
    if (ctx === undefined) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      if (this.destroyed) {
        return;
      }
      const rect: window.Rect = win.getWindowProperties().windowRect;
      this.applyWindowSize(rect.width, rect.height);
      win.on('windowSizeChange', this.onWinSizeChanged);
    }).catch(() => {
    });
  }

  /** 解绑窗口尺寸变化监听（getHostContext 为弃用全局 getContext 的替代） */
  private unbindWindowHeight(): void {
    this.destroyed = true;
    const ctx = this.getUIContext().getHostContext();
    if (ctx === undefined) {
      return;
    }
    window.getLastWindow(ctx).then((win: window.Window) => {
      win.off('windowSizeChange', this.onWinSizeChanged);
    }).catch(() => {
    });
  }

  /** 打开培养计划页（培养计划入口点击） */
  private goTrainingPlan(): void {
    this.getUIContext().getRouter().pushUrl({ url: 'pages/TrainingPlanIndex' });
  }

  private goLogin(): void {
    this.getUIContext().getRouter().pushUrl({ url: 'pages/LoginIndex' });
  }

  /** 下拉刷新：已连接教务系统时在线刷新；未登录时提示先登录并立即收起刷新动画 */
  private doRefresh(): void {
    if (this.dataMode !== 'online') {
      this.isRefreshing = false;
      try {
        this.getUIContext().getPromptAction()
          .showToast({ message: '请先登录教务系统后再刷新', duration: 1500 });
      } catch (error) {
      }
      return;
    }
    JwxtRepository.reload().then((ok: boolean) => {
      this.isRefreshing = false;
      if (!ok) {
        try {
          this.getUIContext().getPromptAction()
            .showToast({ message: '刷新失败，请稍后重试', duration: 1500 });
        } catch (error) {
        }
      }
    });
  }

  /**
    * 平板横屏双列布局：汇总卡与培养计划入口在左列固定不随滚动，
    * 筛选与分类成绩在右列独立滚动；离线横幅不在此处渲染，
    * 由外层内容顶部横跨双列全宽展示。
    * 双列行高按外层滚动视口与横幅块高精确计算，使外层 Scroll 恰好不滚（左列保持不动），
    * 内层滚动经 SELF_FIRST 延伸到外层，下拉刷新仍然可用，与综评页保持一致。
    */
  @Builder
  wideContent() {
    Row() {
      Scroll() {
        Column() {
          GradeSummaryCard({ gpaText: String(this.averageGpa()), creditText: String(this.totalCredit()),
            countText: String(this.allGrades().length) })
          GradeTrainingPlanEntry((): void => {
            this.goTrainingPlan();
          })
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ bottom: 16 })
      }
      .width(360)
      .height('100%')
      .align(Alignment.Top)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })

      Scroll() {
        Column() {
          GradeFilterRow({
            term: {
              options: this.termOptions(), selectedIndex: this.selectedTermIndex(),
              selectedLabel: this.selectedTermLabel(),
              onSelect: (index: number): void => {
                if (index >= 0 && index < this.termChips.length) {
                  this.termTouched = true;
                  this.selectedTerm = this.termChips[index];
                  this.rebuildSections();
                }
              }
            },
            nature: {
              options: this.natureOptions(), selectedIndex: this.selectedNatureIndex(),
              selectedLabel: this.selectedNature,
              onSelect: (index: number): void => {
                if (index >= 0 && index < this.natureChips.length) {
                  this.termTouched = true;
                  this.selectedNature = this.natureChips[index];
                  this.rebuildSections();
                }
              }
            },
            examType: {
              options: this.examTypeOptions(), selectedIndex: this.selectedExamTypeIndex(),
              selectedLabel: this.selectedExamType,
              onSelect: (index: number): void => {
                if (index >= 0 && index < this.examChips.length) {
                  this.termTouched = true;
                  this.selectedExamType = this.examChips[index];
                  this.rebuildSections();
                }
              }
            }
          })
          ForEach(this.visibleSections, (section: GradeSectionData, index: number) => {
            GradeSection(section.title, section.grades, this.sectionEnterDelay(index))
          }, (section: GradeSectionData) => section.title + '|' + gradeSectionFingerprint(section.grades))
          if (this.allGrades().length === 0) {
            GradeEmptyText({ mode: this.dataMode })
          }
        }
        .width('100%')
        .alignItems(HorizontalAlign.Start)
        .padding({ bottom: this.bottomInset() })
      }
      .layoutWeight(1)
      .height('100%')
      .align(Alignment.Top)
      .padding({ left: 16 })
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .nestedScroll({ scrollForward: NestedScrollMode.SELF_FIRST, scrollBackward: NestedScrollMode.SELF_FIRST })
    }
    .width('100%')
    .height(this.wideRowHeight())
    .alignItems(VerticalAlign.Top)
    .constraintSize({ maxWidth: 1200 })
    .alignSelf(ItemAlign.Center)
  }

  build() {
    Stack({ alignContent: Alignment.Top }) {
      Refresh({ refreshing: $$this.isRefreshing }) {
      Scroll() {
        Column() {
          // 离线横幅恒在外层内容顶部：单列全宽，双列横跨左右两列上方全宽；
          // 宽屏行高按实测横幅块高扣减（wideRowHeight），外层 Scroll 仍恰好不滚
          if (this.dataMode === 'offlineCache') {
            GradeOfflineBanner((vp: number): void => {
              this.bannerHeightVp = vp;
            }, (): void => {
              this.goLogin();
            })
          }
          if (this.isWide()) {
            this.wideContent()
          } else {
            GradeSummaryCard({ gpaText: String(this.averageGpa()), creditText: String(this.totalCredit()),
              countText: String(this.allGrades().length) })
            GradeTrainingPlanEntry((): void => {
              this.goTrainingPlan();
            })
            GradeFilterRow({
              term: {
                options: this.termOptions(), selectedIndex: this.selectedTermIndex(),
                selectedLabel: this.selectedTermLabel(),
                onSelect: (index: number): void => {
                  if (index >= 0 && index < this.termChips.length) {
                    this.termTouched = true;
                    this.selectedTerm = this.termChips[index];
                    this.rebuildSections();
                  }
                }
              },
              nature: {
                options: this.natureOptions(), selectedIndex: this.selectedNatureIndex(),
                selectedLabel: this.selectedNature,
                onSelect: (index: number): void => {
                  if (index >= 0 && index < this.natureChips.length) {
                    this.termTouched = true;
                    this.selectedNature = this.natureChips[index];
                    this.rebuildSections();
                  }
                }
              },
              examType: {
                options: this.examTypeOptions(), selectedIndex: this.selectedExamTypeIndex(),
                selectedLabel: this.selectedExamType,
                onSelect: (index: number): void => {
                  if (index >= 0 && index < this.examChips.length) {
                    this.termTouched = true;
                    this.selectedExamType = this.examChips[index];
                    this.rebuildSections();
                  }
                }
              }
            })
            ForEach(this.visibleSections, (section: GradeSectionData, index: number) => {
              GradeSection(section.title, section.grades, this.sectionEnterDelay(index))
            }, (section: GradeSectionData) => section.title + '|' + gradeSectionFingerprint(section.grades))
            if (this.allGrades().length === 0) {
              GradeEmptyText({ mode: this.dataMode })
            }
          }
        }
        .padding({ left: 16, right: 16, top: frostTopInsetVp(this.safeTopPx, this.getUIContext()), bottom: this.isWide() ? 0 : this.bottomInset() })
        .alignItems(HorizontalAlign.Start)
        .constraintSize({ minWidth: '100%', maxWidth: this.contentMaxWidth() })
      }
      .width('100%')
      .height('100%')
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      }
      .onRefreshing(() => {
        this.doRefresh();
      })
      .width('100%')
      .height(this.refreshHeight)

      FrostBand() {
        Row({ space: 8 }) {
          Text('成绩')
            .fontSize(20)
            .fontWeight(FontWeight.Bold)
            .fontColor($r('sys.color.ohos_id_color_text_primary'))
        }
        .width('100%')
        .height(FROST_BAND_HEIGHT)
        .alignItems(VerticalAlign.Center)
        .padding({ left: 16, right: 16 })
      }
    }
    .width('100%')
    .height('100%')
    .backgroundColor($r('sys.color.ohos_id_color_sub_background'))
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
  }
}
