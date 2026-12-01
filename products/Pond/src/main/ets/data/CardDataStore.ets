import { formBindingData } from '@kit.FormKit';
import { common } from '@kit.AbilityKit';
import { FinalExamEntry } from '../model/JwModels';
import { SettingsStore, ReminderSettings, CardNightSetting } from './SettingsStore';
import { FormRegistry, FormEntry } from './FormRegistry';
import { CardBinder, CardCellItem, CardCourseData, WeekCellData, ExamCardItem } from './CardBinder';

export { CardCellItem };
export { CardCourseData };
export { WeekCellData };
export { ExamCardItem };
export { ReminderSettings };
export { CardNightSetting };
export { FormEntry };

/**
 * 服务卡片数据仓库（工单 #4 拆分后的兼容门面）：
 * 实现已拆至 SettingsStore（设置/缓存读写）、FormRegistry（卡片登记与死卡判定）、
 * CardBinder（卡片数据构建与刷新），本类仅保留原公共 API 一行转调
 * 与 importFinalExams 编排，外部调用点与数据类导入路径不变，行为不变。
 */
export class CardDataStore {
  /** 2*4 卡片最多展示课程数 */
  static readonly MAX_SMALL: number = FormRegistry.MAX_SMALL;
  /** 4*4 卡片最多展示课程数 */
  static readonly MAX_LARGE: number = FormRegistry.MAX_LARGE;

  /** 保存课表数据（JSON），并尝试刷新已添加的卡片 */
  static saveAndRefresh(context: common.Context, payloadJson: string): void {
    CardBinder.saveAndRefresh(context, payloadJson);
  }

  /** 保存应用内离线缓存（加密落盘），会话过期时供界面回显 */
  static saveAppCache(context: common.Context, cacheJson: string): void {
    SettingsStore.saveAppCache(context, cacheJson);
  }

  static loadAppCache(context: common.Context): string {
    return SettingsStore.loadAppCache(context);
  }

  static clearAppCache(context: common.Context): void {
    SettingsStore.clearAppCache(context);
  }

  /** 记录离线缓存归属（B1）：ownerSid=同步时的学号，probeUid=同步时的会话用户标识 */
  static saveCacheOwner(context: common.Context, ownerSid: string, probeUid: string): void {
    SettingsStore.saveCacheOwner(context, ownerSid, probeUid);
  }

  /** 读缓存归属学号（未记录/降级返回 ''，调用方按无法验证处理） */
  static loadCacheOwnerSid(context: common.Context): string {
    return SettingsStore.loadCacheOwnerSid(context);
  }

  /** 读缓存归属探针标识（未记录/降级返回 ''） */
  static loadCacheProbeUid(context: common.Context): string {
    return SettingsStore.loadCacheProbeUid(context);
  }

  /** 断开缓存归属链（退出登录时调用）：保留缓存供界面继续显示，但不再允许后续回放 */
  static clearCacheOwner(context: common.Context): void {
    SettingsStore.clearCacheOwner(context);
  }

  /** 读取上课提醒设置（未配置时返回默认值：开启、提前 10 分钟） */
  static loadReminderSettings(context: common.Context): ReminderSettings {
    return SettingsStore.loadReminderSettings(context);
  }

  /** 保存上课提醒设置 */
  static saveReminderSettings(context: common.Context, enabled: boolean, advanceMinutes: number,
    agentEnabled: boolean): void {
    SettingsStore.saveReminderSettings(context, enabled, advanceMinutes, agentEnabled);
  }

  /** 读取小卡"晚间显示明日课程"设置（未配置时返回默认值：关闭、20:00） */
  static loadCardNightSetting(context: common.Context): CardNightSetting {
    return SettingsStore.loadCardNightSetting(context);
  }

  /** 保存小卡"晚间显示明日课程"设置 */
  static saveCardNightSetting(context: common.Context, enabled: boolean, minutes: number): void {
    SettingsStore.saveCardNightSetting(context, enabled, minutes);
  }

  /** 读取被单独关闭上课提醒的课程名单（按会话键） */
  static loadDisabledSessions(context: common.Context): string[] {
    return SettingsStore.loadDisabledSessions(context);
  }

  /** 保存被单独关闭上课提醒的课程名单（按会话键） */
  static saveDisabledSessions(context: common.Context, sessionKeys: string[]): void {
    SettingsStore.saveDisabledSessions(context, sessionKeys);
  }

  /** 清除单课提醒关闭名单（严格隐私模式清理时调用） */
  static clearDisabledSessions(context: common.Context): void {
    SettingsStore.clearDisabledSessions(context);
  }

  /** 读取各课程期末考试日期设置 */
  static loadFinalExams(context: common.Context): FinalExamEntry[] {
    return SettingsStore.loadFinalExams(context);
  }

  /** 逐出 preferences 缓存实例后从磁盘重读期末倒计时（跨进程写入后调用） */
  static reloadFinalExams(context: common.Context): FinalExamEntry[] {
    return SettingsStore.reloadFinalExams(context);
  }

  /** 保存各课程期末考试日期设置 */
  static saveFinalExams(context: common.Context, exams: FinalExamEntry[]): void {
    SettingsStore.saveFinalExams(context, exams);
  }

  /**
   * 合并导入期末考试时间（分享目标页确认导入时调用）：按课程名 upsert，返回发生变化的条目数。
   * 基线取本机持久化数据（主应用可能未运行，AppStorage 基线可能为空，不能以之为准覆盖落盘）；
   * 始终同步 AppStorage（主应用在运行则页面/卡片即时刷新）；
   * 期末倒计时为用户自建数据，全部隐私模式均持久化并刷新期末倒计时卡片。
   */
  static importFinalExams(context: common.Context, incoming: FinalExamEntry[]): number {
    const merged: FinalExamEntry[] = SettingsStore.loadFinalExams(context);
    let changed: number = 0;
    for (const entry of incoming) {
      const index: number = merged.findIndex((e: FinalExamEntry): boolean => e.courseName === entry.courseName);
      if (index >= 0) {
        if (merged[index].examDate !== entry.examDate) {
          merged[index] = entry;
          changed += 1;
        }
      } else {
        merged.push(entry);
        changed += 1;
      }
    }
    AppStorage.setOrCreate('jwFinalExams', merged);
    SettingsStore.saveFinalExams(context, merged);
    CardBinder.refreshExamCards(context);
    return changed;
  }

  /** 读取隐私模式（standard/restricted/strict，未配置默认 standard） */
  static loadPrivacyMode(context: common.Context): string {
    return SettingsStore.loadPrivacyMode(context);
  }

  /** 保存隐私模式 */
  static savePrivacyMode(context: common.Context, mode: string): void {
    SettingsStore.savePrivacyMode(context, mode);
  }

  /** 读取开发者选项开关（未配置默认关闭） */
  static loadDeveloperMode(context: common.Context): boolean {
    return SettingsStore.loadDeveloperMode(context);
  }

  /** 保存开发者选项开关状态 */
  static saveDeveloperMode(context: common.Context, enabled: boolean): void {
    SettingsStore.saveDeveloperMode(context, enabled);
  }

  /** 读取底栏光效颜色（#RRGGBB，未配置默认白色） */
  static loadLightEffectColor(context: common.Context): string {
    return SettingsStore.loadLightEffectColor(context);
  }

  /** 保存底栏光效颜色（#RRGGBB） */
  static saveLightEffectColor(context: common.Context, color: string): void {
    SettingsStore.saveLightEffectColor(context, color);
  }

  /** 读取底栏材质档位（ADAPTIVE/EXQUISITE/GENTLE/SMOOTH，未配置默认 ADAPTIVE） */
  static loadMaterialLevel(context: common.Context): string {
    return SettingsStore.loadMaterialLevel(context);
  }

  /** 保存底栏材质档位 */
  static saveMaterialLevel(context: common.Context, level: string): void {
    SettingsStore.saveMaterialLevel(context, level);
  }

  /** 清除持久化的卡片课表数据（严格隐私模式启用或退至后台时调用） */
  static clearCardPayload(context: common.Context): void {
    CardBinder.clearCardPayload(context);
  }

  static addFormEntry(context: common.Context, formId: string, maxCourses: number): void {
    FormRegistry.addFormEntry(context, formId, maxCourses);
  }

  static removeFormEntry(context: common.Context, formId: string): void {
    FormRegistry.removeFormEntry(context, formId);
  }

  /** 构建卡片绑定数据（跨周自推算，供卡片展示今日/明日课程与周网格） */
  static buildBindingData(context: common.Context, maxCourses: number,
    payloadJson?: string): formBindingData.FormBindingData {
    return CardBinder.buildBindingData(context, maxCourses, payloadJson);
  }

  /** 为 2*4 课表小卡预约"晚间显示明日课程"到点时刻的下一次卡片刷新 */
  static scheduleNightRefresh(context: common.Context, formId: string): void {
    CardBinder.scheduleNightRefresh(context, formId);
  }

  /** 刷新所有已添加的卡片（数据变更后由主应用调用） */
  static refreshAllCards(context: common.Context, payloadJson?: string): void {
    CardBinder.refreshAllCards(context, payloadJson);
  }

  /** 登记已添加的期末倒计时卡片 */
  static addExamFormEntry(context: common.Context, formId: string): void {
    FormRegistry.addExamFormEntry(context, formId);
  }

  /** 移除已删除的期末倒计时卡片登记 */
  static removeExamFormEntry(context: common.Context, formId: string): void {
    FormRegistry.removeExamFormEntry(context, formId);
  }

  /** 构建期末倒计时卡片绑定数据 */
  static buildExamBindingData(context: common.Context): formBindingData.FormBindingData {
    return CardBinder.buildExamBindingData(context);
  }

  /** 刷新所有已添加的期末倒计时卡片 */
  static refreshExamCards(context: common.Context): void {
    CardBinder.refreshExamCards(context);
  }
}
