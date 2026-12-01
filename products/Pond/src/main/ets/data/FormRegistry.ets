import { preferences } from '@kit.ArkData';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from './AppLog';
import { PREF_NAME, SettingsStore } from './SettingsStore';

const TAG: string = 'FormRegistry';
const DOMAIN: number = 0x0000;
const KEY_FORM_IDS: string = 'formIds';
const KEY_FORM_ENTRIES: string = 'formEntries';
const KEY_EXAM_FORM_IDS: string = 'examFormIds';
/** 课表卡片连续同步失败轮数计数表（L2：formId → 连续失败次数） */
export const KEY_SYNC_FAIL_ROUNDS: string = 'formSyncFailRounds';
/** 期末倒计时卡片连续同步失败轮数计数表（L2：formId → 连续失败次数） */
export const KEY_EXAM_SYNC_FAIL_ROUNDS: string = 'examFormSyncFailRounds';
/** 连续同步失败 N 轮即判定死卡移除登记（卡片不存在 16501001 立即移除，不经计数） */
export const MAX_SYNC_FAIL_ROUNDS: number = 5;

/** 已添加卡片的登记项（记录各自展示的课程数上限） */
export class FormEntry {
  id: string = '';
  max: number = 3;
}

/** 卡片连续同步失败计数项（L2：N 轮失败判定死卡移除登记） */
class SyncFailRound {
  id: string = '';
  n: number = 0;
}

interface SyncFailRoundRaw {
  id?: string;
  n?: number;
}

interface FormEntryRaw {
  id?: string;
  max?: number;
}

/**
 * 卡片登记表（自 CardDataStore 拆出，工单 #4）：
 * 保管已添加课表卡片/期末倒计时卡片的 formId 登记与死卡判定
 * （连续同步失败 N 轮移除登记，卡片不存在 16501001 立即移除）；
 * 方法体自 CardDataStore 原样搬移，行为不变。
 * 原私有 helper（readEntries / 失败计数等）随拆分放开可见性供 CardBinder 刷新链路复用。
 */
export class FormRegistry {
  /** 2*4 卡片最多展示课程数 */
  static readonly MAX_SMALL: number = 3;
  /** 4*4 卡片最多展示课程数 */
  static readonly MAX_LARGE: number = 6;

  static addFormEntry(context: common.Context, formId: string, maxCourses: number): void {
    if (formId.length === 0) {
      return;
    }
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const entries: FormEntry[] = FormRegistry.readEntries(pref);
      const kept: FormEntry[] = entries.filter((e: FormEntry): boolean => e.id !== formId);
      const entry: FormEntry = new FormEntry();
      entry.id = formId;
      entry.max = maxCourses;
      kept.push(entry);
      pref.putSync(KEY_FORM_ENTRIES, JSON.stringify(kept));
      pref.flushSync();
      FormRegistry.resetSyncFailRounds(context, KEY_SYNC_FAIL_ROUNDS, formId);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'addFormEntry failed: %{public}s', `${error}`);
    }
  }

  static removeFormEntry(context: common.Context, formId: string): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const entries: FormEntry[] = FormRegistry.readEntries(pref);
      const kept: FormEntry[] = entries.filter((e: FormEntry): boolean => e.id !== formId);
      pref.putSync(KEY_FORM_ENTRIES, JSON.stringify(kept));
      pref.flushSync();
      FormRegistry.resetSyncFailRounds(context, KEY_SYNC_FAIL_ROUNDS, formId);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'removeFormEntry failed: %{public}s', `${error}`);
    }
  }

  /** 登记已添加的期末倒计时卡片 */
  static addExamFormEntry(context: common.Context, formId: string): void {
    if (formId.length === 0) {
      return;
    }
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const ids: string[] = FormRegistry.readExamFormIds(pref);
      if (ids.indexOf(formId) < 0) {
        ids.push(formId);
        pref.putSync(KEY_EXAM_FORM_IDS, JSON.stringify(ids));
        pref.flushSync();
        FormRegistry.resetSyncFailRounds(context, KEY_EXAM_SYNC_FAIL_ROUNDS, formId);
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'addExamFormEntry failed: %{public}s', `${error}`);
    }
  }

  /** 移除已删除的期末倒计时卡片登记 */
  static removeExamFormEntry(context: common.Context, formId: string): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const ids: string[] = FormRegistry.readExamFormIds(pref);
      const kept: string[] = ids.filter((id: string): boolean => id !== formId);
      pref.putSync(KEY_EXAM_FORM_IDS, JSON.stringify(kept));
      pref.flushSync();
      FormRegistry.resetSyncFailRounds(context, KEY_EXAM_SYNC_FAIL_ROUNDS, formId);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'removeExamFormEntry failed: %{public}s', `${error}`);
    }
  }

  /** 判断卡片操作失败是否因卡片不存在（16501001）：错误码数值判断为准，'does not exist' 子串仅兜底兼容旧系统消息（L8） */
  static isFormNotExistError(error: BusinessError): boolean {
    const code: number = typeof error.code === 'number' ? error.code : -1;
    if (code === 16501001) {
      return true;
    }
    return `${error}`.includes('does not exist');
  }

  static readSyncFailRounds(pref: preferences.Preferences, key: string): SyncFailRound[] {
    const json: string = SettingsStore.readString(pref, key);
    if (json.length === 0) {
      return [];
    }
    try {
      const raw: SyncFailRoundRaw[] = JSON.parse(json) as SyncFailRoundRaw[];
      const rounds: SyncFailRound[] = [];
      for (const item of raw) {
        if (typeof item.id === 'string' && item.id.length > 0) {
          const round: SyncFailRound = new SyncFailRound();
          round.id = item.id;
          round.n = typeof item.n === 'number' && item.n > 0 ? item.n : 1;
          rounds.push(round);
        }
      }
      return rounds;
    } catch (error) {
      return [];
    }
  }

  /** 卡片同步成功：清除其连续失败计数（仅实际存在时才写盘，避免每轮刷新空写） */
  static resetSyncFailRounds(context: common.Context, key: string, formId: string): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const rounds: SyncFailRound[] = FormRegistry.readSyncFailRounds(pref, key);
      const kept: SyncFailRound[] = rounds.filter((r: SyncFailRound): boolean => r.id !== formId);
      if (kept.length !== rounds.length) {
        pref.putSync(key, JSON.stringify(kept));
        pref.flushSync();
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'resetSyncFailRounds failed: %{public}s', `${error}`);
    }
  }

  /**
   * 卡片同步失败（卡片不存在以外的错误）：累计连续失败轮数，达到 N 轮返回 true（判定死卡，调用方移除登记）。
   * 新加卡片计数从 0 起步，仅连续失败 N 轮才移除，不会因「尚无成功记录」被误删。
   */
  static bumpSyncFailRounds(context: common.Context, key: string, formId: string): boolean {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const rounds: SyncFailRound[] = FormRegistry.readSyncFailRounds(pref, key);
      let count: number = 1;
      const kept: SyncFailRound[] = [];
      for (const round of rounds) {
        if (round.id === formId) {
          count = round.n + 1;
        } else {
          kept.push(round);
        }
      }
      if (count < MAX_SYNC_FAIL_ROUNDS) {
        const next: SyncFailRound = new SyncFailRound();
        next.id = formId;
        next.n = count;
        kept.push(next);
      }
      pref.putSync(key, JSON.stringify(kept));
      pref.flushSync();
      return count >= MAX_SYNC_FAIL_ROUNDS;
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'bumpSyncFailRounds failed: %{public}s', `${error}`);
      return false;
    }
  }

  static readExamFormIds(pref: preferences.Preferences): string[] {
    const idsJson: string = SettingsStore.readString(pref, KEY_EXAM_FORM_IDS);
    if (idsJson.length === 0) {
      return [];
    }
    try {
      const rawList: string[] = JSON.parse(idsJson) as string[];
      const ids: string[] = [];
      for (const id of rawList) {
        if (typeof id === 'string' && id.length > 0) {
          ids.push(id);
        }
      }
      return ids;
    } catch (error) {
      return [];
    }
  }

  /**
   * 读取卡片登记表；兼容迁移旧 formIds 记录（默认小卡上限）。
   */
  static readEntries(pref: preferences.Preferences): FormEntry[] {
    const entriesJson: string = SettingsStore.readString(pref, KEY_FORM_ENTRIES);
    if (entriesJson.length > 0) {
      try {
        const rawList: FormEntryRaw[] = JSON.parse(entriesJson) as FormEntryRaw[];
        const entries: FormEntry[] = [];
        for (const item of rawList) {
          if (typeof item.id === 'string' && item.id.length > 0) {
            const entry: FormEntry = new FormEntry();
            entry.id = item.id;
            entry.max = typeof item.max === 'number' && item.max > 0 ? item.max : FormRegistry.MAX_SMALL;
            entries.push(entry);
          }
        }
        if (entries.length > 0) {
          return entries;
        }
      } catch (error) {
        AppLog.error(DOMAIN, TAG, 'parse entries failed: %{public}s', `${error}`);
      }
    }
    const legacyIds: string[] = FormRegistry.readFormIds(pref);
    const entries: FormEntry[] = [];
    for (const id of legacyIds) {
      const entry: FormEntry = new FormEntry();
      entry.id = id;
      entry.max = FormRegistry.MAX_SMALL;
      entries.push(entry);
    }
    if (entries.length > 0) {
      // L2：旧 formIds 仅消费一次——物化到 formEntries 并删除旧键，
      // 防止 formEntries 清空后死卡 id 每次同步重复回灌重试
      try {
        pref.putSync(KEY_FORM_ENTRIES, JSON.stringify(entries));
        pref.deleteSync(KEY_FORM_IDS);
        pref.flushSync();
      } catch (error) {
        AppLog.error(DOMAIN, TAG, 'migrate legacy formIds failed: %{public}s', `${error}`);
      }
    }
    return entries;
  }

  static readFormIds(pref: preferences.Preferences): string[] {
    const idsJson: string = SettingsStore.readString(pref, KEY_FORM_IDS);
    if (idsJson.length === 0) {
      return [];
    }
    try {
      const rawList: string[] = JSON.parse(idsJson) as string[];
      const ids: string[] = [];
      for (const id of rawList) {
        if (typeof id === 'string' && id.length > 0) {
          ids.push(id);
        }
      }
      return ids;
    } catch (error) {
      return [];
    }
  }
}
