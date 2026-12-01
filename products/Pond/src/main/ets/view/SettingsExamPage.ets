import { AppLog } from '../data/AppLog';
import { JwxtRepository } from '../data/JwxtRepository';
import { CardDataStore } from '../data/CardDataStore';
import { getContext } from '../net/JwTransport';
import { CloseButton } from './BackButton';
import { frostTopInsetVp } from './FrostBand';
import { ExamAddCandidate, ExamCourseItem, SettingsExamAddEntry, SettingsExamAddList,
  SettingsExamEntry, SettingsExamImportEntry, SettingsExamListCard, SettingsExamShareEntry } from './SettingsExamCards';
import { FinalExamEntry, PlanCategory, PlanCourse, TermStatus } from '../model/JwModels';
import { ExamDateUtils } from '../utils/ExamDateUtils';
import { ExamShareText } from '../utils/ExamShareText';
import { ExamShareLink } from '../utils/ExamShareLink';
import { SettingsExamLogic } from './SettingsExamLogic';
import { subPageEnterEffect } from './SettingsCommon';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { systemShare, harmonyShare } from '@kit.ShareKit';
import { uniformTypeDescriptor as utd } from '@kit.ArkData';

const SETTING_DOMAIN: number = 0x0000;
const SETTING_TAG: string = 'SettingsExamPage';

/**
 * 「期末倒计时」二级页（自 SettingsView 拆出，工单 #5）：
 * 考试课列表/设置考试时间/添加科目/分享（系统分享面板与碰一碰/隔空传送）/导入。
 * 列表构建等纯逻辑见 SettingsExamLogic；UI 与交互自 SettingsView 原样搬移，行为不变。
 * 碰一碰/隔空传送注册随本组件生命周期（可见期间注册、离开注销），与原 @Watch 时序等价。
 */
@Component
export struct SettingsExamPage {
  /** 本学期培养计划（考试课数据源） */
  @StorageProp('jwTrainingPlan') trainingPlan: PlanCategory[] = [];
  /** 当前学期（培养计划按 plannedTerm 与之匹配） */
  @StorageProp('jwTerm') termStatus: TermStatus = new TermStatus();
  /** 各课程期末考试时间设置（按课程名） */
  @StorageProp('jwFinalExams') finalExams: FinalExamEntry[] = [];
  /** 状态栏避让区高度（px）：沉浸式全屏下内容顶部让位计算用 */
  @StorageProp('jwSafeTopPx') safeTopPx: number = 0;
  /** 添加科目弹层显隐（候选列表来自培养计划非考试课） */
  @State showExamAddSheet: boolean = false;
  /** 导入期末倒计时弹层显隐（长按粘贴分享文本，实时解析预览） */
  @State showExamImportSheet: boolean = false;
  /** 导入弹层输入内容（弹层内 TextArea，与「分享期末倒计时」发出的文本同格式） */
  @State examImportText: string = '';
  /** 碰一碰/隔空传送是否已注册（本页可见期间注册，防重复注册） */
  private deviceShareRegistered: boolean = false;
  /** 碰一碰/隔空传送事件回调（注册/注销复用同一引用） */
  private readonly deviceShareCallback: Callback<harmonyShare.SharableTarget> =
    (target: harmonyShare.SharableTarget): void => {
      this.onDeviceShare(target);
    };

  aboutToAppear(): void {
    this.registerDeviceShare();
  }

  aboutToDisappear(): void {
    this.unregisterDeviceShare();
  }

  /** 点击考试课：先选日期再选时间（精确到分钟），确认后写入期末倒计时 */
  private openExamPicker(item: ExamCourseItem): void {
    this.openExamPickerFor(item.courseName, item.examDate);
  }

  /** 按课程名打开日期+时间选择器（精确到分钟），确认后写入期末倒计时 */
  private openExamPickerFor(courseName: string, currentExamDate: string): void {
    const current: Date | null =
      currentExamDate.length > 0 ? ExamDateUtils.parseExamDate(currentExamDate) : null;
    this.getUIContext().showDatePickerDialog({
      selected: current ?? new Date(),
      onDateAccept: (value: Date) => {
        this.getUIContext().showTimePickerDialog({
          selected: current ?? new Date(),
          useMilitaryTime: true,
          onAccept: (time: TimePickerResult) => {
            JwxtRepository.updateFinalExam(courseName,
              ExamDateUtils.toMinuteText(value, time.hour, time.minute));
          }
        });
      }
    });
  }

  /** 清除单门课程的期末考试时间：先弹窗确认，确认后才删除 */
  private clearExamTime(item: ExamCourseItem): void {
    this.getUIContext().showAlertDialog({
      title: '删除期末倒计时',
      message: '将删除「' + item.courseName + '」的考试时间（'
        + ExamDateUtils.formatDisplay(item.examDate) + '），删除后该科目不再显示倒计时。是否删除？',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '删除',
        action: () => {
          JwxtRepository.updateFinalExam(item.courseName, '');
        }
      }
    });
  }

  /** 导入弹层：当前输入文本解析出的待导入条目（与分享文本共用同一解析） */
  private parsedImportEntries(): FinalExamEntry[] {
    return ExamShareText.parse(this.examImportText);
  }

  /** 导入弹层单条倒计时文本（时间非法显示"时间无效"） */
  private importCountdownOf(entry: FinalExamEntry): string {
    const parsed: Date | null = ExamDateUtils.parseExamDate(entry.examDate);
    return parsed !== null ? ExamDateUtils.countdownTextOf(parsed) : '时间无效';
  }

  /** 确认导入：解析输入文本，按课程名合并到本机期末倒计时（与分享面板导入同一链路） */
  private confirmExamImport(): void {
    const entries: FinalExamEntry[] = this.parsedImportEntries();
    if (entries.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '没有可导入的考试时间' });
      return;
    }
    const context: common.UIAbilityContext | null = getContext();
    if (context === null) {
      this.getUIContext().getPromptAction().showToast({ message: '导入失败，请重试' });
      return;
    }
    const changed: number = CardDataStore.importFinalExams(context, entries);
    AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'exam import done, changed: %{public}d', `${changed}`);
    this.showExamImportSheet = false;
    this.getUIContext().getPromptAction().showToast({ message: '已导入 ' + changed + ' 门考试时间' });
  }

  /**
   * 分享期末倒计时：已设考试时间按时间升序拼为可读文本（ExamShareText，与导入解析共用格式），
   * 经系统分享面板（Share Kit）发送到其他设备或应用（华为分享/信息等渠道）。
   */
  private shareExamSchedule(): void {
    const entries: FinalExamEntry[] = SettingsExamLogic.sortedExamEntries(this.finalExams);
    if (entries.length === 0) {
      this.getUIContext().getPromptAction().showToast({ message: '暂无可分享的考试时间' });
      return;
    }
    const context: common.UIAbilityContext | null = JwxtRepository.getUiAbilityContext();
    if (context === null) {
      this.getUIContext().getPromptAction().showToast({ message: '分享失败' });
      return;
    }
    try {
      const data: systemShare.SharedData = new systemShare.SharedData({
        utd: utd.UniformDataType.PLAIN_TEXT,
        title: '期末倒计时',
        content: ExamShareText.buildShareText(entries)
      });
      const controller: systemShare.ShareController = new systemShare.ShareController(data);
      controller.show(context, {
        selectionMode: systemShare.SelectionMode.SINGLE
      })
        .catch((error: BusinessError) => {
          AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'share exam schedule failed: %{public}s', JSON.stringify(error));
          this.getUIContext().getPromptAction().showToast({ message: '分享失败' });
        });
    } catch (error) {
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'share exam schedule threw: %{public}s', `${error}`);
      this.getUIContext().getPromptAction().showToast({ message: '分享失败' });
    }
  }

  /** 注册碰一碰与隔空传送分享（设备支持且尚未注册时）：本页可见期间可经华为分享发送已设考试时间 */
  private registerDeviceShare(): void {
    if (this.deviceShareRegistered || !canIUse('SystemCapability.Collaboration.HarmonyShare')) {
      return;
    }
    let registered: boolean = false;
    try {
      harmonyShare.on('knockShare', this.deviceShareCallback);
      registered = true;
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'knockShare registered');
    } catch (error) {
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'knockShare register failed: %{public}s', `${error}`);
    }
    try {
      harmonyShare.on('gesturesShare', this.deviceShareCallback);
      registered = true;
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'gesturesShare registered');
    } catch (error) {
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'gesturesShare register failed: %{public}s', `${error}`);
    }
    this.deviceShareRegistered = registered;
  }

  /** 注销碰一碰与隔空传送分享 */
  private unregisterDeviceShare(): void {
    if (!this.deviceShareRegistered) {
      return;
    }
    this.deviceShareRegistered = false;
    try {
      harmonyShare.off('knockShare', this.deviceShareCallback);
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'knockShare unregistered');
    } catch (error) {
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'knockShare off failed: %{public}s', `${error}`);
    }
    try {
      harmonyShare.off('gesturesShare', this.deviceShareCallback);
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'gesturesShare unregistered');
    } catch (error) {
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'gesturesShare off failed: %{public}s', `${error}`);
    }
  }

  /**
   * 碰一碰/隔空传送触发（harmonyShare knockShare/gesturesShare 回调）：
   * 按「分享期末倒计时」同一格式经华为分享发送，对端设备接收后经导入页自动合并到本机期末倒计时；
   * 无已设考试时间时以 NO_CONTENT_ERROR 拒绝。
   */
  private onDeviceShare(target: harmonyShare.SharableTarget): void {
    const entries: FinalExamEntry[] = SettingsExamLogic.sortedExamEntries(this.finalExams);
    if (entries.length === 0) {
      target.reject(harmonyShare.SharableErrorCode.NO_CONTENT_ERROR)
        .catch((error: BusinessError) => {
          AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'deviceShare reject failed: %{public}s', JSON.stringify(error));
        });
      return;
    }
    try {
      // 链接类型（HYPERLINK）+ 深链接：接收端系统按 Deep Linking 直达拉起本应用自动导入；
      // 纯文本经碰一碰/隔空传送投递时接收端无打开方式（一步直达规则仅落 txt 文件），故改走链接
      const data: systemShare.SharedData = new systemShare.SharedData({
        utd: utd.UniformDataType.HYPERLINK,
        content: ExamShareLink.build(entries),
        title: '期末倒计时',
        description: `共 ${entries.length} 门考试时间`
      });
      target.share(data)
        .catch((error: BusinessError) => {
          AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'deviceShare send failed: %{public}s', JSON.stringify(error));
        });
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'deviceShare sent, entries: %{public}d', `${entries.length}`);
    } catch (error) {
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'deviceShare build data threw: %{public}s', `${error}`);
    }
  }

  /** 添加科目弹层内容：培养计划非考试课候选列表（点击科目进入日期+时间选择器） */
  @Builder
  examAddSheetContent() {
    Column() {
      Row() {
        Text('添加科目')
          .fontSize(18)
          .fontWeight(FontWeight.Medium)
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
        Blank()
        CloseButton({
          onClose: (): void => {
            this.showExamAddSheet = false;
          }
        })
      }
      .width('100%')

      Text('从本学期培养计划中选择考查课等非考试科目，设置其考试时间')
        .fontSize(12)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width('100%')
        .margin({ top: 4 })
      Scroll() {
        SettingsExamAddList({
          candidates: SettingsExamLogic.examAddCandidates(this.trainingPlan, this.termStatus, this.finalExams),
          emptyText: SettingsExamLogic.examAddEmptyText(this.trainingPlan, this.termStatus),
          onPick: (candidate: ExamAddCandidate): void => {
            this.showExamAddSheet = false;
            this.openExamPickerFor(candidate.courseName, '');
          }
        })
      }
      .layoutWeight(1)
      .scrollBar(BarState.Off)
      .edgeEffect(EdgeEffect.Spring)
      .width('100%')
      .margin({ top: 8 })
    }
    .width('100%')
    .height('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 28, right: 28, top: 12, bottom: 24 })
  }

  /** 导入期末倒计时弹层内容：长按粘贴分享文本，实时解析预览，确认后按课程名合并导入 */
  @Builder
  examImportSheetContent() {
    Column({ space: 16 }) {
      Text('导入期末倒计时')
        .fontSize(18)
        .fontWeight(FontWeight.Medium)
        .fontColor($r('sys.color.ohos_id_color_text_primary'))
        .width('100%')
      Text('长按下方输入框粘贴分享文本，识别「课程名：YYYY-MM-DD HH:mm」格式的考试时间')
        .fontSize(12)
        .fontColor($r('sys.color.ohos_id_color_text_secondary'))
        .width('100%')
      TextArea({ text: this.examImportText, placeholder: '长按粘贴「分享期末倒计时」发出的文本' })
        .fontSize(14)
        .height(110)
        .width('100%')
        .onChange((value: string) => {
          this.examImportText = value;
        })
      if (this.parsedImportEntries().length > 0) {
        Text('识别到 ' + this.parsedImportEntries().length + ' 门考试时间，导入后按课程名合并到本机设置')
          .fontSize(12)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
        Scroll() {
          Column() {
            ForEach(this.parsedImportEntries(), (entry: FinalExamEntry) => {
              Row() {
                Column({ space: 2 }) {
                  Text(entry.courseName)
                    .fontSize(15)
                    .fontWeight(FontWeight.Medium)
                    .fontColor($r('sys.color.ohos_id_color_text_primary'))
                    .maxLines(1)
                    .textOverflow({ overflow: TextOverflow.Ellipsis })
                  Text(ExamDateUtils.formatDisplay(entry.examDate))
                    .fontSize(11)
                    .fontColor($r('sys.color.ohos_id_color_text_secondary'))
                    .maxLines(1)
                }
                .layoutWeight(1)
                .alignItems(HorizontalAlign.Start)

                Text(this.importCountdownOf(entry))
                  .fontSize(12)
                  .fontColor($r('sys.color.ohos_id_color_text_primary_activated'))
              }
              .width('100%')
              .alignItems(VerticalAlign.Center)
              .padding({ top: 8, bottom: 8 })
            }, (entry: FinalExamEntry) => 'examImport' + entry.courseName + ':' + entry.examDate)
          }
          .width('100%')
          .alignItems(HorizontalAlign.Start)
        }
        .width('100%')
        .align(Alignment.Start)
        .constraintSize({ maxHeight: 220 })
        .scrollBar(BarState.Auto)
        .edgeEffect(EdgeEffect.Spring)
      }
      Row({ space: 12 }) {
        Button('取消')
          .layoutWeight(1)
          .backgroundColor($r('sys.color.ohos_id_color_button_normal'))
          .fontColor($r('sys.color.ohos_id_color_text_primary'))
          .onClick(() => {
            this.showExamImportSheet = false;
          })
        Button('导入')
          .layoutWeight(1)
          .enabled(this.parsedImportEntries().length > 0)
          .onClick(() => {
            this.confirmExamImport();
          })
      }
      .width('100%')
    }
    .width('100%')
    .alignItems(HorizontalAlign.Start)
    .padding({ left: 28, right: 28, top: 12, bottom: 36 })
  }

  build() {
    // 「期末倒计时」标题悬浮于顶带返回键旁（由 SettingsIndex 渲染），此处不重复
    Scroll() {
      Column() {
        SettingsExamListCard({
          items: SettingsExamLogic.examCourseItems(this.trainingPlan, this.termStatus, this.finalExams),
          emptyText: SettingsExamLogic.examEmptyText(this.trainingPlan, this.termStatus),
          onPick: (item: ExamCourseItem): void => {
            this.openExamPicker(item);
          },
          onClear: (item: ExamCourseItem): void => {
            this.clearExamTime(item);
          }
        })
        // 弹层须各绑各的宿主节点：同节点链式多个 bindSheet 会错位/失效（builder 与状态配对错乱）
        Column() {
          SettingsExamAddEntry((): void => {
            this.showExamAddSheet = true;
          })
        }
        .bindSheet($$this.showExamAddSheet, this.examAddSheetContent(), {
          height: '80%',
          dragBar: true,
          showClose: false,
          enableOutsideInteractive: false,
          shouldDismiss: (sheetDismiss: SheetDismiss): void => {
            sheetDismiss.dismiss();
          }
        })
        SettingsExamShareEntry((): void => {
          this.shareExamSchedule();
        })
        // 弹层须各绑各的宿主节点：同节点链式多个 bindSheet 会错位/失效（builder 与状态配对错乱）
        Column() {
          SettingsExamImportEntry((): void => {
            AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'open exam import sheet');
            this.showExamImportSheet = true;
          })
        }
        .bindSheet($$this.showExamImportSheet, this.examImportSheetContent(), {
          height: SheetSize.FIT_CONTENT,
          dragBar: true,
          showClose: true
        })
        if (canIUse('SystemCapability.Collaboration.HarmonyShare')) {
          Text('支持碰一碰与隔空传送：两部手机亮屏解锁并开启华为分享，在本页顶部轻碰（或握拳抓握隔空传送）即可发送已设考试时间，对端接收后自动导入。')
            .fontSize(11)
            .fontColor($r('sys.color.ohos_id_color_text_secondary'))
            .width('100%')
            .padding({ left: 4, right: 4, top: 8 })
        }
        Text('考试课来自本学期培养计划（考核方式为"考试"）；点击科目设置考试日期与时间，到点后自动移除；考查课等非考试科目可点"添加科目"从培养计划中选择。')
          .fontSize(11)
          .fontColor($r('sys.color.ohos_id_color_text_secondary'))
          .width('100%')
          .padding({ left: 4, right: 4, top: 8 })
      }
      .padding({ left: 16, right: 16, top: frostTopInsetVp(this.safeTopPx, this.getUIContext()), bottom: 88 })
      .constraintSize({ minWidth: '100%', minHeight: '100%' })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .transition(subPageEnterEffect())
  }
}
