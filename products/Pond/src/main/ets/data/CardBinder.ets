import { preferences } from '@kit.ArkData';
import { formBindingData, formProvider } from '@kit.FormKit';
import { common } from '@kit.AbilityKit';
import { BusinessError } from '@kit.BasicServicesKit';
import { AppLog } from './AppLog';
import { SecureStore } from './SecureStore';
import { FinalExamEntry } from '../model/JwModels';
import { ExamDateUtils } from '../utils/ExamDateUtils';
import { TermWeekUtils } from '../utils/TermWeekUtils';
import { NightSwitchUtils } from '../utils/NightSwitchUtils';
import { SettingsStore, CardNightSetting } from './SettingsStore';
import {
  FormRegistry,
  FormEntry,
  MAX_SYNC_FAIL_ROUNDS,
  KEY_SYNC_FAIL_ROUNDS,
  KEY_EXAM_SYNC_FAIL_ROUNDS
} from './FormRegistry';

const TAG: string = 'CardBinder';
const DOMAIN: number = 0x0000;
const KEY_PAYLOAD: string = 'payload';

/** 持久化的课表单元格（紧凑字段，整学期数据，按周位图过滤展示） */
export class CardCellItem {
  d: number = 1;
  s: number = 1;
  e: number = 1;
  n: string = '';
  p: string = '';
  t: string = '';
  w: string = '';
  c: string = '';
  r: string = '';
}

/** 下发给卡片的课程条目 */
export class CardCourseData {
  time: string = '';
  name: string = '';
  place: string = '';
}

/** 下发给卡片周网格的课程格 */
export class WeekCellData {
  d: number = 1;
  s: number = 1;
  e: number = 1;
  n: string = '';
  p: string = '';
  r: string = '';
  c: string = '';
}

/** 下发给期末倒计时卡片的条目（紧凑字段） */
export class ExamCardItem {
  n: string = '';
  d: string = '';
  t: string = '';
  x: number = 0;
}

/** 构建期末卡片数据时的中间项（已解析的考试时刻与距考日历天数） */
class ExamUpcomingItem {
  entry: FinalExamEntry = new FinalExamEntry();
  /** 已解析的考试时刻（精确到分钟） */
  date: Date = new Date();
  days: number = 0;
}

interface CardPayloadRaw {
  week?: number;
  anchor?: string;
  cells?: CardCellItem[];
}

/**
 * 卡片数据构建与刷新（自 CardDataStore 拆出，工单 #4）：
 * 解析持久化课表构建卡片绑定数据（按周一锚点自推算周次）、刷新已登记卡片
 * （含死卡移除与"晚间显示明日课程"到点刷新预约）；
 * 方法体自 CardDataStore 原样搬移，行为不变。
 * 原私有 helper（cellInWeek / toCourseData / toGridCells）随拆分放开可见性供单测覆盖。
 */
export class CardBinder {
  /**
   * 保存课表数据（JSON），并尝试刷新已添加的卡片。
   * 课表卡片数据为高频同步读路径（加卡/每小时刷新/前台跨天），不加密落盘以消除卡片链路解密开销。
   */
  static saveAndRefresh(context: common.Context, payloadJson: string): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.putSync(KEY_PAYLOAD, payloadJson);
      pref.flushSync();
      // C1：直接把原串传下去，避免刷新循环每张卡重复读回同一份课表
      CardBinder.refreshAllCards(context, payloadJson);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'saveAndRefresh failed: %{public}s', `${error}`);
    }
  }

  /** 清除持久化的卡片课表数据（严格隐私模式启用或退至后台时调用） */
  static clearCardPayload(context: common.Context): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      pref.deleteSync(KEY_PAYLOAD);
      pref.flushSync();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'clearCardPayload failed: %{public}s', `${error}`);
    }
  }

  /** buildBindingData 复用取时实例：系统周期触发（约每小时）串行调用，进入时 setTime 重设；
   *  仅在同一线程同步窗口内读取，无并发共享风险 */
  private static readonly nowScratch: Date = new Date();

  /** scheduleNightRefresh 复用取时实例：refreshAllCards 循环内逐小卡同步调用，进入时 setTime 重设 */
  private static readonly scheduleScratch: Date = new Date();

  /**
   * 构建卡片绑定数据：解析持久化的整学期课表，按周一锚点自推算当前周次
   * （卡片更新不依赖打开应用，跨周时与主应用同规则推进），
   * 计算今日/明日课程（按卡片上限截断，超出记余量）
   * 与本周/下周周网格数据（供卡片切换查看下周、明天）。
   * @param payloadJson 调用方已持有的课表原文（C1：批量刷新时传入避免逐卡重复读取），未传则自行读取
   */
  static buildBindingData(context: common.Context, maxCourses: number,
    payloadJson?: string): formBindingData.FormBindingData {
    if (SettingsStore.loadPrivacyMode(context) === 'strict') {
      const disabled: Record<string, string> = {
        'weekText': '',
        'coursesJson': '[]',
        'moreText': '',
        'emptyText': '',
        'tomorrowJson': '[]',
        'tomorrowMoreText': '',
        'tomorrowEmptyText': '',
        'tomorrowWeekText': '',
        'weekCellsJson': '[]',
        'nextWeekCellsJson': '[]',
        'nextWeekText': '',
        'todayD': '0',
        'tomorrowDefault': 'false',
        'privacyDisabledText': '当前隐私设置无法使用卡片'
      };
      return formBindingData.createFormBindingData(disabled);
    }
    let week: number = 0;
    let anchor: string = '';
    let cells: CardCellItem[] = [];
    try {
      let storedPayload: string = payloadJson ?? '';
      if (storedPayload.length === 0) {
        const pref: preferences.Preferences = SettingsStore.store(context);
        storedPayload = SettingsStore.readString(pref, KEY_PAYLOAD);
      }
      // 旧版本曾加密本键：迁移完成前读到密文按未同步处理（主应用 hydrate 后自动转明文），不误报"无课"
      if (storedPayload.length > 0 && !SecureStore.isEnvelopeValue(storedPayload)) {
        const raw: CardPayloadRaw = JSON.parse(storedPayload) as CardPayloadRaw;
        week = raw.week ?? 0;
        anchor = raw.anchor ?? '';
        cells = raw.cells ?? [];
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'read payload failed: %{public}s', `${error}`);
    }
    // 跨周自推进：卡片更新由系统周期触发（约每小时），不依赖打开应用；
    // 以最近同步的周一锚点推算经过的整周数，与应用内 advanceTermWeek 同规则
    const now: Date = CardBinder.nowScratch;
    now.setTime(Date.now());
    if (anchor.length > 0) {
      const advanced: number | null = TermWeekUtils.weeksBetween(anchor, now);
      if (advanced !== null && advanced > 0) {
        week += advanced;
      }
    }
    const day: number = now.getDay();
    const today: number = day === 0 ? 7 : day;
    const tomorrow: number = today === 7 ? 1 : today + 1;
    const tomorrowWeek: number = today === 7 ? week + 1 : week;
    // 设置页"晚间显示明日课程"：到设定时刻后下发 tomorrowDefault=true，卡片据此默认展示明日课程
    const night: CardNightSetting = SettingsStore.loadCardNightSetting(context);
    const nowMinutes: number = now.getHours() * 60 + now.getMinutes();
    const tomorrowDefault: boolean = night.enabled && nowMinutes >= night.minutes;
    const todayCells: CardCellItem[] = cells
      .filter((c: CardCellItem): boolean => c.d === today && CardBinder.cellInWeek(c, week))
      .sort((a: CardCellItem, b: CardCellItem): number => a.s - b.s);
    const tomorrowCells: CardCellItem[] = cells
      .filter((c: CardCellItem): boolean => c.d === tomorrow && CardBinder.cellInWeek(c, tomorrowWeek))
      .sort((a: CardCellItem, b: CardCellItem): number => a.s - b.s);
    const more: number = Math.max(0, todayCells.length - maxCourses);
    const tomorrowMore: number = Math.max(0, tomorrowCells.length - maxCourses);
    AppLog.info(DOMAIN, TAG,
      'buildBindingData max:%{public}d week:%{public}d cells:%{public}d todayCells:%{public}d tomorrowCells:%{public}d',
      maxCourses, week, cells.length, todayCells.length, tomorrowCells.length);
    const courseData: CardCourseData[] =
      CardBinder.toCourseData(todayCells.slice(0, maxCourses));
    const tomorrowData: CardCourseData[] =
      CardBinder.toCourseData(tomorrowCells.slice(0, maxCourses));
    const gridCells: WeekCellData[] = CardBinder.toGridCells(
      cells.filter((c: CardCellItem): boolean => CardBinder.cellInWeek(c, week)));
    const nextGridCells: WeekCellData[] = CardBinder.toGridCells(
      cells.filter((c: CardCellItem): boolean => CardBinder.cellInWeek(c, week + 1)));
    // 区分"从未同步"（无周次信息）与"已同步但今日无课"：前者引导登录同步，后者提示无课
    const neverSynced: boolean = week <= 0;
    const data: Record<string, string> = {
      'weekText': week > 0 ? '第' + week + '周' : '',
      'coursesJson': JSON.stringify(courseData),
      'moreText': more > 0 ? '还有' + more + '门课' : '',
      'emptyText': neverSynced ? '登录教务系统后同步课表'
        : (todayCells.length === 0 ? '今天没有课程安排' : ''),
      'tomorrowJson': JSON.stringify(tomorrowData),
      'tomorrowMoreText': tomorrowMore > 0 ? '还有' + tomorrowMore + '门课' : '',
      'tomorrowEmptyText': neverSynced ? '登录教务系统后同步课表'
        : (tomorrowCells.length === 0 ? '明天没有课程安排' : ''),
      'tomorrowWeekText': week > 0 ? '第' + tomorrowWeek + '周' : '',
      'weekCellsJson': JSON.stringify(gridCells),
      'nextWeekCellsJson': JSON.stringify(nextGridCells),
      'nextWeekText': week > 0 ? '第' + (week + 1) + '周' : '',
      'todayD': `${today}`,
      'tomorrowDefault': tomorrowDefault ? 'true' : 'false',
      'privacyDisabledText': ''
    };
    return formBindingData.createFormBindingData(data);
  }

  static toCourseData(shown: CardCellItem[]): CardCourseData[] {
    const courseData: CardCourseData[] = [];
    for (const cell of shown) {
      const course: CardCourseData = new CardCourseData();
      course.time = cell.t;
      course.name = cell.n;
      course.place = cell.p;
      courseData.push(course);
    }
    return courseData;
  }

  static toGridCells(weekCells: CardCellItem[]): WeekCellData[] {
    const gridCells: WeekCellData[] = [];
    for (const cell of weekCells) {
      const grid: WeekCellData = new WeekCellData();
      grid.d = cell.d;
      grid.s = cell.s;
      grid.e = cell.e;
      grid.n = cell.n;
      grid.p = cell.p;
      grid.r = cell.r;
      grid.c = cell.c;
      gridCells.push(grid);
    }
    return gridCells;
  }

  /**
   * 为 2*4 课表小卡预约"晚间显示明日课程"到点时刻的下一次卡片刷新
   * （formProvider.setFormNextRefreshTime，仅对开启该设置的小卡生效）：
   * 到点由系统触发 ScheduleFormAbility.onUpdateForm -> refreshAllCards 重建数据
   * （此时已过设定时刻，tomorrowDefault=true 即默认展示明日）并再次预约明日同刻；
   * 设置变更经 updateCardNightSetting -> refreshAllCards 重新预约，旧预约被覆盖。
   */
  static scheduleNightRefresh(context: common.Context, formId: string): void {
    if (formId.length === 0) {
      return;
    }
    const night: CardNightSetting = SettingsStore.loadCardNightSetting(context);
    if (!night.enabled) {
      return;
    }
    const now: Date = CardBinder.scheduleScratch;
    now.setTime(Date.now());
    const deltaMs: number = NightSwitchUtils.nextSwitchDelayMs(now, night.minutes);
    const minutes: number = NightSwitchUtils.toScheduleMinutes(deltaMs);
    formProvider.setFormNextRefreshTime(formId, minutes).then(() => {
      AppLog.info(DOMAIN, TAG, 'night switch refresh %{public}s scheduled in %{public}d min', formId, minutes);
    }).catch((error: Error) => {
      AppLog.error(DOMAIN, TAG, 'setFormNextRefreshTime %{public}s failed: %{public}s', formId, `${error}`);
    });
  }

  /**
   * 刷新所有已添加的卡片（数据变更后由主应用调用）。
   * @param payloadJson 调用方已持有的课表原文（C1：批量刷新时传入避免逐卡重复读取），未传则各卡自行读取
   */
  static refreshAllCards(context: common.Context, payloadJson?: string): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const entries: FormEntry[] = FormRegistry.readEntries(pref);
      if (entries.length === 0) {
        return;
      }
      for (const entry of entries) {
        const binding: formBindingData.FormBindingData =
          CardBinder.buildBindingData(context, entry.max, payloadJson);
        formProvider.updateForm(entry.id, binding).then(() => {
          FormRegistry.resetSyncFailRounds(context, KEY_SYNC_FAIL_ROUNDS, entry.id);
        }).catch((error: BusinessError) => {
          AppLog.error(DOMAIN, TAG, 'updateForm %{public}s failed: %{public}s', entry.id, `${error}`);
          if (FormRegistry.isFormNotExistError(error)) {
            FormRegistry.removeFormEntry(context, entry.id);
            return;
          }
          if (FormRegistry.bumpSyncFailRounds(context, KEY_SYNC_FAIL_ROUNDS, entry.id)) {
            AppLog.info(DOMAIN, TAG, 'drop dead form %{public}s after %{public}d failed rounds',
              entry.id, `${MAX_SYNC_FAIL_ROUNDS}`);
            FormRegistry.removeFormEntry(context, entry.id);
          }
        });
        // 2*4 小卡预约"晚间显示明日课程"到点即切，不再依赖最长约一小时的周期更新
        if (entry.max === FormRegistry.MAX_SMALL) {
          CardBinder.scheduleNightRefresh(context, entry.id);
        }
      }
      AppLog.info(DOMAIN, TAG, 'refresh cards: %{public}s', `${entries.length}`);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'refreshAllCards failed: %{public}s', `${error}`);
    }
  }

  /**
   * 构建期末倒计时卡片绑定数据：
   * 读取持久化的期末日期（用户自建数据，全部隐私模式均落盘可用），
   * 过滤已结束科目，按考试时间从近到远
   * 取最近 10 条（含距考天数驱动的徽配色信息），卡片按自身高度自适应
   * 展示尽可能多的条目，无数据时返回空态文案。
   */
  static buildExamBindingData(context: common.Context): formBindingData.FormBindingData {
    const exams: FinalExamEntry[] = SettingsStore.loadFinalExams(context);
    const upcoming: ExamUpcomingItem[] = [];
    for (const entry of exams) {
      const parsed: Date | null = ExamDateUtils.parseExamDate(entry.examDate);
      if (parsed === null) {
        continue;
      }
      if (ExamDateUtils.remainingMs(parsed) <= 0) {
        continue;
      }
      const item: ExamUpcomingItem = new ExamUpcomingItem();
      item.entry = entry;
      item.date = parsed;
      item.days = ExamDateUtils.calendarDaysFrom(parsed);
      upcoming.push(item);
    }
    upcoming.sort((a: ExamUpcomingItem, b: ExamUpcomingItem): number => a.date.getTime() - b.date.getTime());
    const shown: ExamUpcomingItem[] = upcoming.slice(0, 10);
    const items: ExamCardItem[] = [];
    for (const item of shown) {
      const card: ExamCardItem = new ExamCardItem();
      card.n = item.entry.courseName;
      card.d = ExamDateUtils.formatDisplay(item.entry.examDate);
      card.t = ExamDateUtils.countdownTextOf(item.date);
      card.x = item.days;
      items.push(card);
    }
    let emptyText: string = '';
    if (upcoming.length === 0) {
      emptyText = exams.length > 0 ? '暂无即将到来的期末考试' : '在"设置-期末倒计时"中设置考试时间';
    }
    AppLog.info(DOMAIN, TAG, 'buildExamBindingData exams:%{public}d upcoming:%{public}d shown:%{public}d',
      exams.length, upcoming.length, shown.length);
    const data: Record<string, string> = {
      'examsJson': JSON.stringify(items),
      'totalText': upcoming.length > 0 ? '共' + upcoming.length + '场考试' : '',
      'emptyText': emptyText,
      'privacyDisabledText': ''
    };
    return formBindingData.createFormBindingData(data);
  }

  /** 刷新所有已添加的期末倒计时卡片（期末日期变更、隐私模式切换或系统周期更新时调用） */
  static refreshExamCards(context: common.Context): void {
    try {
      const pref: preferences.Preferences = SettingsStore.store(context);
      const ids: string[] = FormRegistry.readExamFormIds(pref);
      if (ids.length === 0) {
        return;
      }
      const binding: formBindingData.FormBindingData = CardBinder.buildExamBindingData(context);
      for (const id of ids) {
        formProvider.updateForm(id, binding).then(() => {
          FormRegistry.resetSyncFailRounds(context, KEY_EXAM_SYNC_FAIL_ROUNDS, id);
        }).catch((error: BusinessError) => {
          AppLog.error(DOMAIN, TAG, 'exam updateForm %{public}s failed: %{public}s', id, `${error}`);
          if (FormRegistry.isFormNotExistError(error)) {
            FormRegistry.removeExamFormEntry(context, id);
            return;
          }
          if (FormRegistry.bumpSyncFailRounds(context, KEY_EXAM_SYNC_FAIL_ROUNDS, id)) {
            AppLog.info(DOMAIN, TAG, 'drop dead exam form %{public}s after %{public}d failed rounds',
              id, `${MAX_SYNC_FAIL_ROUNDS}`);
            FormRegistry.removeExamFormEntry(context, id);
          }
        });
      }
      AppLog.info(DOMAIN, TAG, 'refresh exam cards: %{public}s', `${ids.length}`);
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'refreshExamCards failed: %{public}s', `${error}`);
    }
  }

  static cellInWeek(cell: CardCellItem, week: number): boolean {
    // 无位图时无法判断，保守视为有课；有位图但周次未知（<=0）时不可归入本周，宁可不放行
    if (cell.w.length === 0) {
      return true;
    }
    if (week <= 0) {
      return false;
    }
    const idx: number = week - 1;
    if (idx >= cell.w.length) {
      return false;
    }
    return cell.w.charAt(idx) === '1';
  }
}
