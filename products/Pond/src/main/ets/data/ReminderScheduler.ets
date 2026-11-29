import { notificationManager } from '@kit.NotificationKit';
import { reminderAgentManager } from '@kit.BackgroundTasksKit';
import { calendarManager } from '@kit.CalendarKit';
import { common } from '@kit.AbilityKit';
import { AppLog } from './AppLog';
import { BusinessError } from '@kit.BasicServicesKit';
import { ScheduleCellInfo, TermStatus } from '../model/JwModels';

const TAG: string = 'ReminderScheduler';
const DOMAIN: number = 0x0000;
/** 旧版（日历方案）专属日历账户名，用于升级后一次性清理 */
const LEGACY_CALENDAR_NAME: string = 'com.example.edaiyi_next.schedule';
/** 设置页测试通知使用的通知 id */
const TEST_NOTIFICATION_ID: number = 999999;
/** 设置页测试代理提醒使用的通知 id */
const TEST_AGENT_NOTIFICATION_ID: number = 999998;
/** 单次重建最多写入系统的代理提醒条数（避免超出系统/云端数量上限触发 1700002） */
const MAX_AGENT_REMINDERS: number = 20;
/** 本应用包名与入口 Ability（点击提醒通知后跳转） */
const APP_PKG_NAME: string = 'com.example.edaiyi_next';
const APP_ABILITY_NAME: string = 'PondAbility';

/** 一次待提醒的上课时间点（提前 N 分钟触发通知） */
class ClassOccurrence {
  fireAt: number = 0;
  startTimeText: string = '';
  courseName: string = '';
  location: string = '';
}

/**
 * 上课提醒调度器（后台代理提醒方案）：
 * 读取用户设置（开关 + 提前分钟数），为本周/下周课表内尚未到提醒时间的
 * 每节课计算提醒时间点，其中单次重建最多向系统写入 20 条后台代理提醒
 * （reminderAgentManager 日历类型，直接指定绝对时间点触发，不写入系统日历）。
 * 应用退到后台、退出或进程被清理后，代理提醒仍由系统服务代理，到点经
 * Notification Kit 弹出系统通知（SOCIAL_COMMUNICATION 通道）。
 * 代理提醒发布失败（未开通权益/超出数量上限等）时同样降级为应用内定时器，
 * 应用存活期间仍可提醒。数据同步、应用启动（含离线缓存回显）与设置
 * 变更时重建。另含旧版日历方案的一次性清理：删除"e大医课表"日历账户及其日程，
 * 无权限或无该账户时静默跳过。
 */
export class ReminderScheduler {
  private static timerIds: number[] = [];
  private static legacyCleaned: boolean = false;
  /** 一次重建是否在途（取消旧提醒与发布代理提醒均为异步） */
  private static scheduling: boolean = false;
  /** 在途期间又有重建请求时置位，完成后合并补跑一次 */
  private static scheduleQueued: boolean = false;
  /** 排队请求挂起的最新参数：补跑按最后一次请求的课表/学期重建（首次参数可能已陈旧） */
  private static pendingCells: ScheduleCellInfo[] = [];
  private static pendingTerm: TermStatus | null = null;
  private static pendingContext: common.UIAbilityContext | null = null;

  /**
    * 重建上课提醒（单飞守卫）：在途时合并后来的请求为一次补跑，
    * 避免两路并发重建互相取消对方刚发布的提醒或重复写入；
    * 补跑使用排队期间最后一次请求的参数（新课表不丢失、已删课程不误发）。
    */
  static async schedule(cells: ScheduleCellInfo[], term: TermStatus,
    context: common.UIAbilityContext | null): Promise<void> {
    if (ReminderScheduler.scheduling) {
      ReminderScheduler.scheduleQueued = true;
      ReminderScheduler.pendingCells = cells;
      ReminderScheduler.pendingTerm = term;
      ReminderScheduler.pendingContext = context;
      return;
    }
    ReminderScheduler.scheduling = true;
    try {
      await ReminderScheduler.doSchedule(cells, term, context);
    } finally {
      ReminderScheduler.scheduling = false;
      if (ReminderScheduler.scheduleQueued) {
        ReminderScheduler.scheduleQueued = false;
        const queuedCells: ScheduleCellInfo[] = ReminderScheduler.pendingCells;
        const queuedTerm: TermStatus | null = ReminderScheduler.pendingTerm;
        const queuedContext: common.UIAbilityContext | null = ReminderScheduler.pendingContext;
        ReminderScheduler.pendingCells = [];
        ReminderScheduler.pendingTerm = null;
        ReminderScheduler.pendingContext = null;
        if (queuedTerm !== null) {
          await ReminderScheduler.schedule(queuedCells, queuedTerm, queuedContext);
        }
      }
    }
  }

  private static async doSchedule(cells: ScheduleCellInfo[], term: TermStatus,
    context: common.UIAbilityContext | null): Promise<void> {
    await ReminderScheduler.cleanupLegacyCalendar(context);
    ReminderScheduler.clearTimers();
    await ReminderScheduler.cancelCourseReminders();
    const enabled: boolean = AppStorage.get<boolean>('jwReminderEnabled') ?? true;
    const advance: number = AppStorage.get<number>('jwReminderAdvance') ?? 10;
    const agentEnabled: boolean = AppStorage.get<boolean>('jwReminderAgentEnabled') ?? true;
    if (!enabled) {
      AppStorage.setOrCreate('jwNextReminder', '');
      AppLog.info(DOMAIN, TAG, 'reminder disabled by settings');
      return;
    }
    await ReminderScheduler.ensureNotificationEnabled(context);
    const occurrences: ClassOccurrence[] = ReminderScheduler.upcomingOccurrences(cells, term, advance);
    let agentCount: number = 0;
    let inAppCount: number = 0;
    let agentAvailable: boolean = true;
    // 循环内复用的提醒时间解析实例：逐条 setTime 重设，避免每条提醒新建 Date
    const fireTime: Date = new Date();
    for (const occurrence of occurrences) {
      const delay: number = occurrence.fireAt - Date.now();
      if (delay <= 0) {
        continue;
      }
      if (agentEnabled && agentAvailable && agentCount < MAX_AGENT_REMINDERS) {
        try {
          await ReminderScheduler.publishAgentReminder(occurrence, advance, fireTime);
          agentCount++;
          continue;
        } catch (error) {
          // 代理提醒不可用（未开通权益/超出数量上限），后续全部降级为应用内定时器
          agentAvailable = false;
          const err: BusinessError = error as BusinessError;
          AppLog.error(DOMAIN, TAG, 'agent reminder publish failed: code=%{public}s msg=%{public}s',
            `${err.code}`, `${err.message}`);
        }
      }
      const notifyId: number = Math.floor(occurrence.fireAt / 60000) % 65536;
      const timerId: number = setTimeout(() => {
        ReminderScheduler.publish(notifyId, occurrence, advance);
      }, delay);
      ReminderScheduler.timerIds.push(timerId);
      inAppCount++;
    }
    if (occurrences.length > 0) {
      AppStorage.setOrCreate('jwNextReminder', ReminderScheduler.formatNext(occurrences[0]));
    } else {
      AppStorage.setOrCreate('jwNextReminder', '');
    }
    AppLog.info(DOMAIN, TAG,
      'reminders armed: agent=%{public}d inApp=%{public}d agentOn=%{public}s advance=%{public}d upcoming=%{public}d',
      agentCount, inAppCount, `${agentEnabled}`, advance, occurrences.length);
  }

  /**
    * 发布一条测试通知（设置页验证通知链路用）：
    * 立即发送一条通知验证通知渠道，另发布一条 60 秒后触发的日历型代理提醒，
    * 用于验证应用退出后的后台代理提醒链路。
    */
  static async publishTest(context: common.UIAbilityContext | null): Promise<void> {
    try {
      await ReminderScheduler.ensureNotificationEnabled(context);
      const request: notificationManager.NotificationRequest = {
        id: TEST_NOTIFICATION_ID,
        notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
        content: {
          notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
          normal: {
            title: '上课提醒',
            text: '这是一条测试通知，提醒功能工作正常',
            additionalText: '60秒后将送达一条测试代理提醒'
          }
        }
      };
      await notificationManager.publish(request);
      AppLog.info(DOMAIN, TAG, 'test notification published');
      try {
        const fireTime: Date = new Date(Date.now() + 60 * 1000);
        const agentTest: reminderAgentManager.ReminderRequestCalendar = {
          reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
          dateTime: {
            year: fireTime.getFullYear(),
            month: fireTime.getMonth() + 1,
            day: fireTime.getDate(),
            hour: fireTime.getHours(),
            minute: fireTime.getMinutes(),
            second: fireTime.getSeconds()
          },
          title: '上课提醒',
          content: '测试代理提醒：应用退出或被清理后，此类提醒仍会准时送达',
      notificationId: TEST_AGENT_NOTIFICATION_ID,
      slotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
      ringDuration: 0,
      wantAgent: {
            pkgName: APP_PKG_NAME,
            abilityName: APP_ABILITY_NAME
          }
        };
        await reminderAgentManager.publishReminder(agentTest);
        AppLog.info(DOMAIN, TAG, 'test agent reminder published, fires in 60s');
      } catch (error) {
        const err: BusinessError = error as BusinessError;
        AppLog.error(DOMAIN, TAG, 'test agent reminder failed: code=%{public}s msg=%{public}s',
          `${err.code}`, `${err.message}`);
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'publishTest failed: %{public}s', `${error}`);
    }
  }

  /** 取消全部上课提醒（后台代理提醒与应用内降级定时器），严格隐私模式清理时调用；
   *  复用 cancelCourseReminders 逐条取消以保留测试代理提醒（notificationId 999998），
   *  避免清理误杀用户刚发起的 60 秒测试链路（该提醒不含课程数据，到期自行完成） */
  static async cancelAll(): Promise<void> {
    ReminderScheduler.clearTimers();
    await ReminderScheduler.cancelCourseReminders();
  }

  /** 发布单条后台代理提醒（日历类型，指定绝对时间点，到点由系统服务代理弹出通知）；
   *  fireTime 为调用方传入的复用实例，进入时重设为本次提醒时间 */
  private static async publishAgentReminder(occurrence: ClassOccurrence, advance: number,
    fireTime: Date): Promise<number> {
    let content: string = occurrence.startTimeText + ' ' + occurrence.courseName;
    if (occurrence.location.length > 0) {
      content += '，地点：' + occurrence.location;
    }
    fireTime.setTime(occurrence.fireAt);
    const request: reminderAgentManager.ReminderRequestCalendar = {
      reminderType: reminderAgentManager.ReminderType.REMINDER_TYPE_CALENDAR,
      dateTime: {
        year: fireTime.getFullYear(),
        month: fireTime.getMonth() + 1,
        day: fireTime.getDate(),
        hour: fireTime.getHours(),
        minute: fireTime.getMinutes(),
        second: fireTime.getSeconds()
      },
      title: '上课提醒 · 还有' + advance + '分钟',
      content: content,
      notificationId: Math.floor(occurrence.fireAt / 60000) % 65536,
      slotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
      ringDuration: 0,
      wantAgent: {
        pkgName: APP_PKG_NAME,
        abilityName: APP_ABILITY_NAME
      }
    };
    return reminderAgentManager.publishReminder(request);
  }

  /**
   * 仅取消课程类后台代理提醒，保留测试代理提醒（notificationId 999998）：
   * 数据同步/设置变更重建提醒时不误杀 60 秒测试链路；严格隐私 cancelAll 清理同样复用本方法。
   * 逐条按 reminderId 取消，同时覆盖应用重启后无法追踪的历史课程提醒。
   */
  private static async cancelCourseReminders(): Promise<void> {
    try {
      const infos: reminderAgentManager.ReminderInfo[] =
        await reminderAgentManager.getAllValidReminders();
      for (const info of infos) {
        if (info.reminderReq.notificationId === TEST_AGENT_NOTIFICATION_ID) {
          continue;
        }
        try {
          await reminderAgentManager.cancelReminder(info.reminderId);
        } catch (error) {
          AppLog.error(DOMAIN, TAG, 'cancelReminder failed: id=%{public}d %{public}s',
            info.reminderId, `${error}`);
        }
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'cancelCourseReminders failed: %{public}s', `${error}`);
    }
  }

  /** 清空全部在途的应用内降级提醒定时器 */
  private static clearTimers(): void {
    for (const timerId of ReminderScheduler.timerIds) {
      clearTimeout(timerId);
    }
    ReminderScheduler.timerIds = [];
  }

  /** 通知开关未授权时经 UIAbilityContext 弹窗申请 */
  private static async ensureNotificationEnabled(context: common.UIAbilityContext | null): Promise<void> {
    try {
      const enabled: boolean = await notificationManager.isNotificationEnabled();
      if (enabled) {
        return;
      }
      if (context === null) {
        AppLog.error(DOMAIN, TAG, 'notification disabled and no UIAbilityContext, skip request');
        return;
      }
      // SDK 为回调+Promise 双重载，eslint 命中 void 重载误判 await-thenable；
      // 先收敛到显式 Promise 类型再 await，规避误报且语义不变
      const enableRequest: Promise<void> = notificationManager.requestEnableNotification(context);
      await enableRequest;
      AppLog.info(DOMAIN, TAG, 'requestEnableNotification done');
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'ensureNotificationEnabled failed: %{public}s', `${error}`);
    }
  }

  /** 到点发布上课提醒通知（应用内降级定时器回调） */
  private static publish(notifyId: number, occurrence: ClassOccurrence, advance: number): void {
    let text: string = occurrence.startTimeText + ' ' + occurrence.courseName;
    if (occurrence.location.length > 0) {
      text += '，地点：' + occurrence.location;
    }
    const request: notificationManager.NotificationRequest = {
      id: notifyId,
      notificationSlotType: notificationManager.SlotType.SOCIAL_COMMUNICATION,
      content: {
        notificationContentType: notificationManager.ContentType.NOTIFICATION_CONTENT_BASIC_TEXT,
        normal: {
          title: '上课提醒',
          text: text,
          additionalText: '还有' + advance + '分钟上课'
        }
      }
    };
    notificationManager.publish(request)
      .then(() => {
        AppLog.info(DOMAIN, TAG, 'notification published: %{public}d %{private}s',
          notifyId, occurrence.courseName);
      })
      .catch((error: BusinessError) => {
        AppLog.error(DOMAIN, TAG, 'publish failed: code=%{public}s msg=%{public}s',
          `${error.code}`, `${error.message}`);
      });
  }

  /**
   * 旧版日历提醒的一次性清理：删除"e大医课表"日历账户及全部日程，
   * 避免升级后残留的日历提醒继续触发。未授权日历权限或账户不存在时静默跳过。
   */
  private static async cleanupLegacyCalendar(context: common.UIAbilityContext | null): Promise<void> {
    if (ReminderScheduler.legacyCleaned) {
      return;
    }
    ReminderScheduler.legacyCleaned = true;
    if (context === null) {
      return;
    }
    try {
      const manager: calendarManager.CalendarManager = calendarManager.getCalendarManager(context);
      const account: calendarManager.CalendarAccount = {
        name: LEGACY_CALENDAR_NAME,
        type: calendarManager.CalendarType.LOCAL,
        displayName: 'e大医课表'
      };
      const calendar: calendarManager.Calendar = await manager.getCalendar(account);
      await manager.deleteCalendar(calendar);
      AppLog.info(DOMAIN, TAG, 'legacy calendar deleted');
    } catch (error) {
      AppLog.info(DOMAIN, TAG, 'legacy calendar cleanup skipped: %{public}s', `${error}`);
    }
  }

  /**
   * 计算本周/下周内提醒时间未过的所有上课时间点。
   * 本周一为锚点，周次按 TermStatus.currentWeek 推算；周位图过滤生效。
   */
  private static upcomingOccurrences(cells: ScheduleCellInfo[], term: TermStatus,
    advanceMinutes: number): ClassOccurrence[] {
    const now: Date = new Date();
    const nowMs: number = now.getTime();
    const todayNum: number = now.getDay() === 0 ? 7 : now.getDay();
    const monday: Date = new Date(now.getFullYear(), now.getMonth(), now.getDate() - (todayNum - 1));
    const currentWeek: number = term.currentWeek;
    const disabledSessions: string[] = AppStorage.get<string[]>('jwReminderDisabledSessions') ?? [];
    const occurrences: ClassOccurrence[] = [];
    for (const cell of cells) {
      if (disabledSessions.indexOf(cell.reminderKey()) >= 0) {
        continue;
      }
      const start: number[] | null = ReminderScheduler.parseTime(cell.startTime);
      if (start === null) {
        continue;
      }
      const weekOffsets: number[] = currentWeek > 0 ? [0, 1] : [0];
      for (const offset of weekOffsets) {
        const week: number = currentWeek + offset;
        if (!cell.activeInWeek(week)) {
          continue;
        }
        const dayDate: Date = new Date(
          monday.getFullYear(), monday.getMonth(),
          monday.getDate() + offset * 7 + (cell.dayOfWeek - 1));
        const classStart: Date = new Date(
          dayDate.getFullYear(), dayDate.getMonth(), dayDate.getDate(),
          start[0], start[1], 0);
        const fireAt: number = classStart.getTime() - advanceMinutes * 60 * 1000;
        if (fireAt <= nowMs) {
          continue;
        }
        const occurrence: ClassOccurrence = new ClassOccurrence();
        occurrence.fireAt = fireAt;
        occurrence.startTimeText = cell.startTime;
        occurrence.courseName = cell.courseName;
        occurrence.location = cell.location;
        occurrences.push(occurrence);
      }
    }
    occurrences.sort((a: ClassOccurrence, b: ClassOccurrence): number => a.fireAt - b.fireAt);
    return occurrences;
  }

  /** 格式化"下次提醒"文案：如 "10月24日 08:20 · 中药鉴别、开发与转化" */
  private static formatNext(occurrence: ClassOccurrence): string {
    const date: Date = new Date(occurrence.fireAt);
    return (date.getMonth() + 1) + '月' + date.getDate() + '日 ' +
      ReminderScheduler.pad(date.getHours()) + ':' + ReminderScheduler.pad(date.getMinutes()) +
      ' · ' + occurrence.courseName;
  }

  private static pad(value: number): string {
    return value < 10 ? '0' + `${value}` : `${value}`;
  }

  /**
   * 解析形如 "8:30" 的时间，非法返回 null。
   */
  private static parseTime(time: string): number[] | null {
    if (time.length === 0) {
      return null;
    }
    const parts: string[] = time.split(':');
    if (parts.length < 2) {
      return null;
    }
    const hour: number = Number(parts[0]);
    const minute: number = Number(parts[1]);
    if (Number.isNaN(hour) || Number.isNaN(minute)) {
      return null;
    }
    if (hour < 0 || hour > 23 || minute < 0 || minute > 59) {
      return null;
    }
    return [hour, minute];
  }
}
