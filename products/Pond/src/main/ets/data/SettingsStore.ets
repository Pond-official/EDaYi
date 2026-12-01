import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { AppLog } from './AppLog';
import { LIGHT_EFFECT_DEFAULT } from '../theme/AppColors';
import { SecureStore } from './SecureStore';
import { FinalExamEntry } from '../model/JwModels';

const TAG: string = 'SettingsStore';
const DOMAIN: number = 0x0000;
/** 卡片/设置共享 preferences 实例名（SettingsStore / FormRegistry / CardBinder 共用） */
export const PREF_NAME: string = 'jw_card_data';
const KEY_APP_CACHE: string = 'appCache';
/** 离线缓存归属学号（B1，加密） */
const KEY_CACHE_OWNER_SID: string = 'cacheOwnerSid';
/** 离线缓存归属探针标识（B1，加密；与 KEY_CACHE_OWNER_SID 同步写入/清除） */
const KEY_CACHE_PROBE_UID: string = 'cacheProbeUid';
const KEY_REMINDER_SETTINGS: string = 'reminderSettings';
const KEY_DISABLED_SESSIONS: string = 'reminderDisabledSessions';
const KEY_FINAL_EXAMS: string = 'finalExamDates';
const KEY_PRIVACY_MODE: string = 'privacyMode';
const KEY_DEVELOPER_MODE: string = 'developerMode';
const KEY_LIGHT_EFFECT_COLOR: string = 'lightEffectColor';
const KEY_MATERIAL_LEVEL: string = 'materialLevel';
const KEY_CARD_NIGHT: string = 'cardNightTomorrow';

/** 上课提醒设置 */
export class ReminderSettings {
  enabled: boolean = true;
  advanceMinutes: number = 10;
  /** 代理提醒（系统后台代理发布，应用退出后仍送达）开关 */
  agentEnabled: boolean = true;
}

/** 2*4 课表小卡"晚间显示明日课程"设置 */
export class CardNightSetting {
  enabled: boolean = false;
  /** 每天开始默认展示明日课程的时刻（当日分钟数，0-1439，默认 1200=20:00） */
  minutes: number = 1200;
}

interface ReminderSettingsRaw {
  enabled?: boolean;
  advance?: number;
  agent?: boolean;
}

interface CardNightRaw {
  enabled?: boolean;
  minutes?: number;
}

interface FinalExamRaw {
  course?: string;
  date?: string;
}

/**
 * 应用设置仓库（自 CardDataStore 拆出，工单 #4）：
 * 集中保管提醒设置、期末日期、隐私模式、开发者选项、底栏光效/材质、加密离线缓存
 * 等键值读写；方法体自 CardDataStore 原样搬移，行为不变。
 * CardDataStore 保留门面转调，外部调用点不动。
 */
export class SettingsStore {
  /** 共享 preferences 实例入口（FormRegistry / CardBinder 同实例读写） */
  static store(context: common.Context): preferences.Preferences {
    return preferences.getPreferencesSync(context.getApplicationContext(), { name: PREF_NAME });
  }

  /** 共享字符串读取（缺省空串，FormRegistry / CardBinder 复用） */
  static readString(pref: preferences.Preferences, key: string): string {
    const value: preferences.ValueType = pref.getSync(key, '');
    if (typeof value === 'string') {
      return value;
    }
    return '';
  }

  /** 保存应用内离线缓存（最近一次同步的完整数据 JSON，含学生身份/成绩等，加密落盘），会话过期时供界面回显 */
  static saveAppCache(context: common.Context, cacheJson: string): void {
    try {
      SecureStore.putString(context, KEY_APP_CACHE, cacheJson);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveAppCache failed: %{public}s', `${error}`);
    }
  }

  static loadAppCache(context: common.Context): string {
    try {
      return SecureStore.getString(context, KEY_APP_CACHE);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadAppCache failed: %{public}s', `${error}`);
      return '';
    }
  }

  static clearAppCache(context: common.Context): void {
    try {
      SecureStore.remove(context, KEY_APP_CACHE);
      // 归属键随缓存一并清除：缓存不存在后归属链无意义（B1）
      SecureStore.remove(context, KEY_CACHE_OWNER_SID);
      SecureStore.remove(context, KEY_CACHE_PROBE_UID);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'clearAppCache failed: %{public}s', `${error}`);
    }
  }

  /**
   * 记录离线缓存归属（B1）：ownerSid=同步时的学号，probeUid=同步时教务探针返回的会话用户标识；
   * 回放前与缓存内学号/当前探针比对，换账号后不再回放上一账号的数据。
   */
  static saveCacheOwner(context: common.Context, ownerSid: string, probeUid: string): void {
    try {
      SecureStore.putString(context, KEY_CACHE_OWNER_SID, ownerSid);
      SecureStore.putString(context, KEY_CACHE_PROBE_UID, probeUid);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveCacheOwner failed: %{public}s', `${error}`);
    }
  }

  /** 读缓存归属学号（未记录/降级返回 ''，调用方按无法验证处理） */
  static loadCacheOwnerSid(context: common.Context): string {
    try {
      return SecureStore.getString(context, KEY_CACHE_OWNER_SID);
    } catch (error) {
      return '';
    }
  }

  /** 读缓存归属探针标识（未记录/降级返回 ''） */
  static loadCacheProbeUid(context: common.Context): string {
    try {
      return SecureStore.getString(context, KEY_CACHE_PROBE_UID);
    } catch (error) {
      return '';
    }
  }

  /** 断开缓存归属链（退出登录时调用）：保留缓存供界面继续显示，但不再允许后续回放 */
  static clearCacheOwner(context: common.Context): void {
    try {
      SecureStore.remove(context, KEY_CACHE_OWNER_SID);
      SecureStore.remove(context, KEY_CACHE_PROBE_UID);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'clearCacheOwner failed: %{public}s', `${error}`);
    }
  }

  /** 读取上课提醒设置（未配置时返回默认值：开启、提前 10 分钟） */
  static loadReminderSettings(context: common.Context): ReminderSettings {
    const settings: ReminderSettings = new ReminderSettings();
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const json: string = SettingsStore.readString(pref, KEY_REMINDER_SETTINGS);
      if (json.length > 0) {
        const raw: ReminderSettingsRaw = JSON.parse(json) as ReminderSettingsRaw;
        settings.enabled = typeof raw.enabled === 'boolean' ? raw.enabled : true;
        settings.advanceMinutes =
          typeof raw.advance === 'number' && raw.advance > 0 && raw.advance <= 120 ? raw.advance : 10;
        settings.agentEnabled = typeof raw.agent === 'boolean' ? raw.agent : true;
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadReminderSettings failed: %{public}s', `${error}`);
    }
    return settings;
  }

  /** 保存上课提醒设置 */
  static saveReminderSettings(context: common.Context, enabled: boolean, advanceMinutes: number,
    agentEnabled: boolean): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const payload: ReminderSettingsRaw = { enabled: enabled, advance: advanceMinutes, agent: agentEnabled };
      pref.putSync(KEY_REMINDER_SETTINGS, JSON.stringify(payload));
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveReminderSettings failed: %{public}s', `${error}`);
    }
  }

  /** 读取小卡"晚间显示明日课程"设置（未配置时返回默认值：关闭、20:00） */
  static loadCardNightSetting(context: common.Context): CardNightSetting {
    const setting: CardNightSetting = new CardNightSetting();
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const json: string = SettingsStore.readString(pref, KEY_CARD_NIGHT);
      if (json.length > 0) {
        const raw: CardNightRaw = JSON.parse(json) as CardNightRaw;
        setting.enabled = typeof raw.enabled === 'boolean' ? raw.enabled : false;
        setting.minutes = typeof raw.minutes === 'number' && raw.minutes >= 0 && raw.minutes <= 1439
          ? Math.floor(raw.minutes) : 1200;
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadCardNightSetting failed: %{public}s', `${error}`);
    }
    return setting;
  }

  /** 保存小卡"晚间显示明日课程"设置 */
  static saveCardNightSetting(context: common.Context, enabled: boolean, minutes: number): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const payload: CardNightRaw = { enabled: enabled, minutes: minutes };
      pref.putSync(KEY_CARD_NIGHT, JSON.stringify(payload));
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveCardNightSetting failed: %{public}s', `${error}`);
    }
  }

  /** 读取被单独关闭上课提醒的课程名单（按会话键：课程名|星期|起始节次，默认空 = 全部跟随全局开关） */
  static loadDisabledSessions(context: common.Context): string[] {
    const result: string[] = [];
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const json: string = SettingsStore.readString(pref, KEY_DISABLED_SESSIONS);
      if (json.length > 0) {
        const raw: Object[] = JSON.parse(json) as Object[];
        for (const item of raw) {
          if (typeof item === 'string') {
            result.push(item);
          }
        }
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadDisabledSessions failed: %{public}s', `${error}`);
    }
    return result;
  }

  /** 保存被单独关闭上课提醒的课程名单（按会话键） */
  static saveDisabledSessions(context: common.Context, sessionKeys: string[]): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.putSync(KEY_DISABLED_SESSIONS, JSON.stringify(sessionKeys));
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveDisabledSessions failed: %{public}s', `${error}`);
    }
  }

  /** 清除单课提醒关闭名单（严格隐私模式清理时调用） */
  static clearDisabledSessions(context: common.Context): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.deleteSync(KEY_DISABLED_SESSIONS);
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'clearDisabledSessions failed: %{public}s', `${error}`);
    }
  }

  /** 读取各课程期末考试日期设置（按课程名，默认空 = 未设置） */
  static loadFinalExams(context: common.Context): FinalExamEntry[] {
    const result: FinalExamEntry[] = [];
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const json: string = SettingsStore.readString(pref, KEY_FINAL_EXAMS);
      if (json.length > 0) {
        const raw: FinalExamRaw[] = JSON.parse(json) as FinalExamRaw[];
        for (const item of raw) {
          if (typeof item.course === 'string' && item.course.length > 0
            && typeof item.date === 'string' && item.date.length > 0) {
            const entry: FinalExamEntry = new FinalExamEntry();
            entry.courseName = item.course;
            entry.examDate = item.date;
            result.push(entry);
          }
        }
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadFinalExams failed: %{public}s', `${error}`);
    }
    return result;
  }

  /**
   * 逐出 preferences 缓存实例后从磁盘重读期末倒计时（主应用回前台/重新挂载时调用）：
   * 分享导入在分享面板进程写偏好并 flush 落盘，但 preferences 实例按进程缓存、
   * 已加载实例不感知跨进程写入，直接读仍是旧值（表现为导入后须重启应用才可见）；
   * 先 removePreferencesFromCacheSync 逐出缓存实例，后续 getPreferencesSync 重新从磁盘加载。
   */
  static reloadFinalExams(context: common.Context): FinalExamEntry[] {
    try {
      preferences.removePreferencesFromCacheSync(
        context.getApplicationContext(), { name: PREF_NAME });
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'evict pref cache failed: %{public}s', `${error}`);
    }
    return SettingsStore.loadFinalExams(context);
  }

  /** 保存各课程期末考试日期设置 */
  static saveFinalExams(context: common.Context, exams: FinalExamEntry[]): void {
    try {
      const raw: FinalExamRaw[] = [];
      for (const entry of exams) {
        raw.push({ course: entry.courseName, date: entry.examDate });
      }
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.putSync(KEY_FINAL_EXAMS, JSON.stringify(raw));
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveFinalExams failed: %{public}s', `${error}`);
    }
  }

  /** 读取隐私模式（standard=缓存全部 / restricted=仅课表卡片 / strict=不缓存，未配置默认 standard） */
  static loadPrivacyMode(context: common.Context): string {
    let mode: string = 'standard';
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const stored: string = SettingsStore.readString(pref, KEY_PRIVACY_MODE);
      if (stored === 'standard' || stored === 'restricted' || stored === 'strict') {
        mode = stored;
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadPrivacyMode failed: %{public}s', `${error}`);
    }
    return mode;
  }

  /** 保存隐私模式 */
  static savePrivacyMode(context: common.Context, mode: string): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.putSync(KEY_PRIVACY_MODE, mode);
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'savePrivacyMode failed: %{public}s', `${error}`);
    }
  }

  /** 读取开发者选项是否已开启（连续点击版本号 5 次开启，未配置默认关闭） */
  static loadDeveloperMode(context: common.Context): boolean {
    let enabled: boolean = false;
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const value: preferences.ValueType = pref.getSync(KEY_DEVELOPER_MODE, false);
      if (typeof value === 'boolean') {
        enabled = value;
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadDeveloperMode failed: %{public}s', `${error}`);
    }
    return enabled;
  }

  /** 保存开发者选项开关状态 */
  static saveDeveloperMode(context: common.Context, enabled: boolean): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.putSync(KEY_DEVELOPER_MODE, enabled);
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveDeveloperMode failed: %{public}s', `${error}`);
    }
  }

  /** 读取底栏光效颜色（#RRGGBB 十六进制串，未配置默认白色） */
  static loadLightEffectColor(context: common.Context): string {
    let color: string = LIGHT_EFFECT_DEFAULT;
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const stored: string = SettingsStore.readString(pref, KEY_LIGHT_EFFECT_COLOR);
      if (/^#[0-9A-Fa-f]{6}$/.test(stored)) {
        color = stored;
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadLightEffectColor failed: %{public}s', `${error}`);
    }
    return color;
  }

  /** 保存底栏光效颜色（#RRGGBB 十六进制串） */
  static saveLightEffectColor(context: common.Context, color: string): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.putSync(KEY_LIGHT_EFFECT_COLOR, color);
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveLightEffectColor failed: %{public}s', `${error}`);
    }
  }

  /** 读取底栏材质档位（ADAPTIVE/EXQUISITE/GENTLE/SMOOTH，未配置默认 ADAPTIVE） */
  static loadMaterialLevel(context: common.Context): string {
    let level: string = 'ADAPTIVE';
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const stored: string = SettingsStore.readString(pref, KEY_MATERIAL_LEVEL);
      if (stored === 'ADAPTIVE' || stored === 'EXQUISITE' || stored === 'GENTLE' || stored === 'SMOOTH') {
        level = stored;
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'loadMaterialLevel failed: %{public}s', `${error}`);
    }
    return level;
  }

  /** 保存底栏材质档位（ADAPTIVE/EXQUISITE/GENTLE/SMOOTH） */
  static saveMaterialLevel(context: common.Context, level: string): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.putSync(KEY_MATERIAL_LEVEL, level);
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveMaterialLevel failed: %{public}s', `${error}`);
    }
  }
}
