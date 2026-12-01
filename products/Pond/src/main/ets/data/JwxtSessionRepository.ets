import { AppLog } from './AppLog';
// 冷启动优化 ③：Cookie 读写收口到 WebCookieOps（内部才 import webview），lazy 使 ArkWeb 不进冷启动模块图
import lazy { WebCookieOps } from '../net/WebCookieOps';
import { BusinessError } from '@kit.BasicServicesKit';
import { common } from '@kit.AbilityKit';
import { CardDataStore, CardNightSetting, ReminderSettings } from './CardDataStore';
import { SecureStore } from './SecureStore';
import { ReminderScheduler } from './ReminderScheduler';
import { GradeCategory, GradeEntry, PlanCategory, ScheduleCellInfo, SectionTimeInfo, StudentProfile, TermStatus } from '../model/JwModels';
import { CurrentUserRaw, GradeEnvelopeRaw, GradeReportRaw, ScheduleEnvelopeRaw, ScoreEnvelopeRaw, StudentEnvelopeRaw, TermQueryRaw, TermRowRaw } from '../model/JwRawModels';
import { parseScheduleCells, parseSections } from '../jwxt/parsers/ScheduleParser';
import { parseGrades, parseGradeCategories, parseScoreRows } from '../jwxt/parsers/GradeParser';
import { parseTrainingPlan, extractPyfadm } from '../jwxt/parsers/TrainingPlanParser';
import { parseStudent } from '../jwxt/parsers/StudentParser';
import { TermWeekUtils } from '../utils/TermWeekUtils';
import { withSoftTimeout } from '../utils/SoftTimeout';
import { ZcpRepository } from './ZcpRepository';
import { PrivacyController } from './PrivacyController';
import { JwxtCacheStore } from './JwxtCacheStore';
import { EhallRepository } from './EhallRepository';
import { LibraryRepository } from './LibraryRepository';
import { AppPreloader } from './AppPreloader';
import { JW_APP_ROOT, postForm, getForm, getContext, attachContext as transportAttachContext, clearLastCookie } from '../net/JwTransport';
import { CrossDomainSession } from '../net/CrossDomainSession';
import { DOMAIN_JW } from '../net/DomainSpec';

const JW_LOGIN_URL: string = JW_APP_ROOT + '/sys/homeapp/index.do';
const JW_CURRENT_USER: string = '/sys/homeapp/api/home/currentUser.do';
const JW_ROLE_ID: string = '211f2678b90149c395a84fe610a3f9cd';
const JW_SET_APP_ROLE: string = '/sys/jwpubapp/pub/setJwCommonAppRole.do';
const JW_SCHEDULE_DETAIL: string = '/sys/kbapp/api/wdkbcx/getMyScheduleDetail.do';
const JW_SCHEDULE_SECTIONS: string = '/sys/kbapp/api/wdkbcx/getMySectionList.do';
const JW_QUERY_GRADES: string = '/sys/byshapp/api/grbg/queryXyzhbx.do';
const JW_QUERY_SCORES_ALL: string = '/sys/cjzhcxapp/modules/wdcj/cxwdcj.do';
const JW_QUERY_STUDENT: string = '/sys/byshapp/api/grbg/queryXsjbxx.do';
const JW_QUERY_CURRENT_TERM: string = '/sys/jwpubapp/modules/gg/cxmrxnxq.do';
const TAG: string = 'JwxtRepository';
const DOMAIN: number = 0x0000;
/** CAS 静默续票软超时（工单 #2）：到点先回放离线缓存，换票任务后台继续，成功后 reload() 升级在线；
 * 只作用于调用侧等待，不取消换票任务本身（DOMAIN_JW.timeoutMs 保持不变） */
const CAS_SOFT_TIMEOUT_MS: number = 4000;

/** 教务探针三态：会话有效 / 服务端应答但未登录（会话过期，可尝试 CAS 静默续票）/ 请求未达服务端（网络故障） */
enum ProbeOutcome {
  LOGGED_IN,
  EXPIRED,
  NETWORK
}

/**
 * 教务会话仓库（自 JwxtRepository 拆出）：
 * 持有加载状态（currentLoad/loadedOnce/pendingReload），
 * 负责会话探测、登录地址与 Cookie 获取、在线同步加载周期、
 * 退出登录（按隐私模式分级处理）与上课提醒调度。
 */
export class JwxtSessionRepository {
  private static currentLoad: Promise<boolean> | null = null;
  private static loadedOnce: boolean = false;
  private static pendingReload: boolean = false;
  /** 最近一次教务探针成功的会话用户标识（B1：离线缓存归属校验用；进程内有效，退出登录时复位） */
  private static probeUserId: string = '';

  /** 供 UI 层获取主 Ability 上下文（如 openLink 拉起浏览器）；未注入时返回 null */
  static getUiAbilityContext(): common.UIAbilityContext | null {
    return getContext();
  }

  /**
   * 注入主 Ability 上下文（PondAbility 启动时调用），
   * 用于服务卡片/离线缓存持久化与通知授权弹窗；
   * 同时把持久化的上课提醒设置载入 AppStorage。
   */
  static attachContext(context: common.UIAbilityContext): void {
    transportAttachContext(context);
    // appCache 等敏感缓存仍加密落盘，尽早异步解包数据密钥（runLoadCycle 回放前会等待就绪）；
    // 课表/期末/提醒名单已降级明文，直接同步载入
    SecureStore.hydrate(context);
    const settings: ReminderSettings = CardDataStore.loadReminderSettings(context);
    AppStorage.setOrCreate('jwReminderEnabled', settings.enabled);
    AppStorage.setOrCreate('jwReminderAdvance', settings.advanceMinutes);
    AppStorage.setOrCreate('jwReminderAgentEnabled', settings.agentEnabled);
    AppStorage.setOrCreate('jwReminderDisabledSessions', CardDataStore.loadDisabledSessions(context));
    // 进程存活而主 Ability 被销毁（如从最近任务划掉）期间可能发生分享导入，
    // 重新挂载时逐出 preferences 缓存实例再从磁盘重读，防读到旧值
    AppStorage.setOrCreate('jwFinalExams', CardDataStore.reloadFinalExams(context));
    const night: CardNightSetting = CardDataStore.loadCardNightSetting(context);
    AppStorage.setOrCreate('jwCardNightEnabled', night.enabled);
    AppStorage.setOrCreate('jwCardNightMinutes', night.minutes);
    AppStorage.setOrCreate('jwPrivacyMode', CardDataStore.loadPrivacyMode(context));
    AppStorage.setOrCreate('jwDeveloperMode', CardDataStore.loadDeveloperMode(context));
    AppStorage.setOrCreate('jwLightEffectColor', CardDataStore.loadLightEffectColor(context));
    AppStorage.setOrCreate('jwMaterialLevel', CardDataStore.loadMaterialLevel(context));
  }

  /** 更新底栏光效自定义（开发者选项）：立即写入 AppStorage 并持久化 */
  static updateLightEffectSettings(color: string, level: string): void {
    AppStorage.setOrCreate('jwLightEffectColor', color);
    AppStorage.setOrCreate('jwMaterialLevel', level);
    const context: common.UIAbilityContext | null = getContext();
    if (context !== null) {
      CardDataStore.saveLightEffectColor(context, color);
      CardDataStore.saveMaterialLevel(context, level);
    }
  }

  /** 更新小卡"晚间显示明日课程"设置：写入 AppStorage、持久化并立即刷新桌面课表卡片 */
  static updateCardNightSetting(enabled: boolean, minutes: number): void {
    AppStorage.setOrCreate('jwCardNightEnabled', enabled);
    AppStorage.setOrCreate('jwCardNightMinutes', minutes);
    const context: common.UIAbilityContext | null = getContext();
    if (context !== null) {
      CardDataStore.saveCardNightSetting(context, enabled, minutes);
      CardDataStore.refreshAllCards(context);
    }
  }

  static loginUrl(): string {
    return JW_LOGIN_URL;
  }

  static async fetchSessionCookie(): Promise<string> {
    const cookie: string = WebCookieOps.fetchCookieSync(JW_APP_ROOT + '/');
    return cookie;
  }

  /**
   * 会话有效性探针（currentUser.do，code=="0" 即有效）。
   * 记录返回码/长度/解析失败片段，用于诊断登录探测不生效的设备差异。
   */
  static async probeSession(): Promise<boolean> {
    return (await JwxtSessionRepository.probeOutcome()) === ProbeOutcome.LOGGED_IN;
  }

  /**
   * 单次探针并返回三态结果：
   * 服务端应答且 code=="0" 为 LOGGED_IN（顺带记录 B1 探针标识，供离线缓存归属校验）；
   * 服务端应答但未登录（code!="0"，或应答非 JSON——多为会话过期的登录重定向页）为 EXPIRED；
   * 请求未达服务端（超时/连接失败）为 NETWORK。
   */
  private static async probeOutcome(): Promise<ProbeOutcome> {
    try {
      const text: string = await getForm(JW_CURRENT_USER);
      try {
        const raw: CurrentUserRaw = JSON.parse(text) as CurrentUserRaw;
        const code: string = raw.code ?? '';
        const ok: boolean = raw.code === '0' && raw.datas !== undefined && raw.datas.userId !== undefined;
        if (ok) {
          // B1：记录当前会话用户标识，供离线缓存归属校验（回放防跨账号泄漏 / 同步成功记归属）
          JwxtSessionRepository.probeUserId = raw.datas?.userId ?? '';
        }
        AppLog.info(DOMAIN, TAG, 'probe: code=%{public}s len=%{public}s ok=%{public}s',
          code, `${text.length}`, `${ok}`);
        return ok ? ProbeOutcome.LOGGED_IN : ProbeOutcome.EXPIRED;
      } catch (parseError) {
        AppLog.error(DOMAIN, TAG,
          'probe: json parse failed, len=%{public}s, head=%{public}s',
          `${text.length}`, text.length > 0 ? text.substring(0, 80) : '(empty)');
        // 应答非 JSON：多为会话过期的登录重定向页，按未登录处理（可尝试静默续票）
        return ProbeOutcome.EXPIRED;
      }
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'probeSession failed: %{public}s', `${error}`);
      return ProbeOutcome.NETWORK;
    }
  }

  /**
   * JW 会话静默续票：借根页面隐藏 Web 重走 CAS 换票链（DOMAIN_JW），
   * 成功后新会话 Cookie 已落系统 Cookie 存储，二次探针确认后恢复在线；
   * CAS 会话也已过期（引导链落到 authserver 登录页）或引导超时则放弃，回退离线。
   * 门槛：此前成功同步过（有缓存归属记录）才尝试——新装未登录用户直接回退，不空跑引导链。
   */
  private static async rebootstrapViaCas(): Promise<boolean> {
    const context: common.UIAbilityContext | null = getContext();
    if (context === null || CardDataStore.loadCacheOwnerSid(context).length === 0) {
      AppLog.error(DOMAIN, TAG, 'probe expired but no cache owner, skip cas re-bootstrap');
      return false;
    }
    CrossDomainSession.invalidate(DOMAIN_JW.key);
    const rebound: boolean = await CrossDomainSession.ensure(DOMAIN_JW);
    if (!rebound) {
      AppLog.error(DOMAIN, TAG, 'cas re-bootstrap failed, jw session stays expired');
      return false;
    }
    if ((await JwxtSessionRepository.probeOutcome()) !== ProbeOutcome.LOGGED_IN) {
      AppLog.error(DOMAIN, TAG, 'probe still expired after cas re-bootstrap');
      return false;
    }
    AppLog.info(DOMAIN, TAG, 'jw session re-bootstrapped via cas');
    return true;
  }

  /**
   * 确保数据已加载：仅首次调用生效，此后由 reload 显式刷新。
   */
  static ensureLoaded(): void {
    if (JwxtSessionRepository.loadedOnce || JwxtSessionRepository.currentLoad !== null) {
      return;
    }
    JwxtSessionRepository.reload();
  }

  /**
   * 重新拉取并返回结果：登录成功、手动刷新、重试时调用。
   * 若已有加载在途则排队（pendingReload），完成后自动补拉，并返回在途 Promise。
   */
  static reload(): Promise<boolean> {
    if (JwxtSessionRepository.currentLoad !== null) {
      JwxtSessionRepository.pendingReload = true;
      return JwxtSessionRepository.currentLoad;
    }
    const load: Promise<boolean> = JwxtSessionRepository.runLoadCycle();
    JwxtSessionRepository.currentLoad = load;
    load.then((ok: boolean) => {
      JwxtSessionRepository.currentLoad = null;
      if (JwxtSessionRepository.pendingReload) {
        JwxtSessionRepository.pendingReload = false;
        JwxtSessionRepository.reload();
      }
    }).catch((error: BusinessError) => {
      // 兜底：runLoadCycle 守卫外的尾部任务（持久化/提醒重建）意外抛出时，
      // 清理单飞句柄并补跑排队请求，避免 currentLoad 永不清空锁死后续加载
      JwxtSessionRepository.currentLoad = null;
      AppLog.error(DOMAIN, TAG, 'load cycle unexpected reject: %{public}s', `${error}`);
      if (JwxtSessionRepository.pendingReload) {
        JwxtSessionRepository.pendingReload = false;
        JwxtSessionRepository.reload();
      }
    });
    return load;
  }

  private static async runLoadCycle(): Promise<boolean> {
    let ok: boolean = false;
    // advanceTermWeek 推进成功时其内部已重建提醒，本轮跳过尾部重建避免重复
    let remindersArmed: boolean = false;
    try {
      // 离线缓存回放/持久化均走 SecureStore 加密路径，先等数据密钥就绪（降级时按无缓存处理）
      const context: common.UIAbilityContext | null = getContext();
      if (context !== null) {
        await SecureStore.awaitReady(context);
      }
      ok = await JwxtSessionRepository.tryLoadOnline();
    } catch (error) {
      AppLog.error(DOMAIN, TAG, 'load cycle error: %{public}s', `${error}`);
      ok = false;
    }
    if (!ok) {
      // 回放离线缓存成功时置位 loadedOnce（原实现写在 applyAppCache 内部，行为等价）；
      // B1：携带当前探针标识做归属校验，识别换账号后不回放他人数据
      if (!JwxtCacheStore.applyAppCache(JwxtSessionRepository.probeUserId)) {
        JwxtSessionRepository.applyEmpty('offline');
      } else {
        JwxtSessionRepository.loadedOnce = true;
        // 离线缓存可能跨周陈旧：按周一锚点本地推进周次，避免课表停留旧周
        remindersArmed = JwxtSessionRepository.advanceTermWeek();
      }
    } else {
      JwxtCacheStore.persistCardData();
      JwxtCacheStore.persistAppCache();
      // B1：与缓存内容同源记录归属（学号 + 探针标识），供下次离线回放校验
      JwxtCacheStore.persistCacheOwner(JwxtSessionRepository.probeUserId);
    }
    if (!remindersArmed) {
      JwxtSessionRepository.rescheduleReminders();
    }
    return ok;
  }

  /**
   * 本地推进学期周次：跨周未重新同步时（离线缓存回放/应用挂起跨周/回前台），
   * 以最近同步时的周一锚点推算经过的整周数并推进当前周次。
   * 推进成功时同步刷新离线缓存、桌面卡片与上课提醒并返回 true；
   * 无锚点/未跨周/时钟回拨返回 false。
   */
  static advanceTermWeek(): boolean {
    const term: TermStatus = AppStorage.get<TermStatus>('jwTerm') ?? new TermStatus();
    if (term.currentWeek <= 0 || term.weekAnchorDate.length === 0) {
      return false;
    }
    const weeks: number | null = TermWeekUtils.weeksBetween(term.weekAnchorDate, new Date());
    if (weeks === null || weeks <= 0) {
      return false;
    }
    const now: Date = new Date();
    const updated: TermStatus = new TermStatus();
    updated.termCode = term.termCode;
    updated.termName = term.termName;
    updated.currentWeek = term.currentWeek + weeks;
    updated.weekAnchorDate = TermWeekUtils.mondayYmdOf(now);
    AppStorage.setOrCreate<TermStatus>('jwTerm', updated);
    AppLog.info(DOMAIN, TAG, 'term week advanced: +%{public}d -> week %{public}d',
      `${weeks}`, `${updated.currentWeek}`);
    JwxtCacheStore.persistAppCache();
    JwxtCacheStore.persistCardData();
    JwxtSessionRepository.rescheduleReminders();
    return true;
  }

  /**
   * 重新调度上课提醒（数据同步或应用启动后调用）。
   * 严格隐私模式下不发布任何含课程信息的提醒，并取消全部已有提醒。
   */
  static rescheduleReminders(): void {
    if (PrivacyController.privacyMode() === 'strict') {
      AppStorage.setOrCreate('jwNextReminder', '');
      ReminderScheduler.cancelAll();
      return;
    }
    ReminderScheduler.schedule(
      AppStorage.get<ScheduleCellInfo[]>('jwSchedule') ?? [],
      AppStorage.get<TermStatus>('jwTerm') ?? new TermStatus(),
      getContext()
    );
  }

  /** 更新上课提醒设置：写入 AppStorage、持久化并立即重新调度 */
  static updateReminderSettings(enabled: boolean, advanceMinutes: number, agentEnabled: boolean): void {
    AppStorage.setOrCreate('jwReminderEnabled', enabled);
    AppStorage.setOrCreate('jwReminderAdvance', advanceMinutes);
    AppStorage.setOrCreate('jwReminderAgentEnabled', agentEnabled);
    const context: common.UIAbilityContext | null = getContext();
    if (context !== null) {
      CardDataStore.saveReminderSettings(context, enabled, advanceMinutes, agentEnabled);
    }
    JwxtSessionRepository.rescheduleReminders();
  }

  /** 更新单节课的上课提醒开关（按会话键：课程名|星期|起始节次），写入 AppStorage、持久化并立即重新调度 */
  static updateSessionReminder(sessionKey: string, enabled: boolean): void {
    const disabled: string[] =
      (AppStorage.get<string[]>('jwReminderDisabledSessions') ?? []).slice();
    const index: number = disabled.indexOf(sessionKey);
    if (enabled) {
      if (index >= 0) {
        disabled.splice(index, 1);
      }
    } else {
      if (index < 0) {
        disabled.push(sessionKey);
      }
    }
    AppStorage.setOrCreate('jwReminderDisabledSessions', disabled);
    const context: common.UIAbilityContext | null = getContext();
    if (context !== null && PrivacyController.privacyMode() === 'standard') {
      CardDataStore.saveDisabledSessions(context, disabled);
    }
    JwxtSessionRepository.rescheduleReminders();
  }

  /**
   * 应用进入后台或退出（PondAbility 生命周期回调）：
   * 严格隐私模式下清理全部含课程信息的数据并退出登录，下次使用需重新登录。
   */
  static handleAppHide(): void {
    if (PrivacyController.privacyMode() !== 'strict') {
      return;
    }
    AppLog.info(DOMAIN, TAG, 'strict privacy: cleanup and logout on app hide');
    JwxtSessionRepository.logout();
  }

   /**
    * 退出登录：清除 WebView 会话 Cookie 与教务登录状态，按隐私模式分级处理数据：
    * 标准模式保留内存离线数据（页面继续显示，横幅切换为离线提示），
    * 但综评/ehall 本地缓存随登出清除——与 jw 离线缓存 B1 断链一致，退出后不再回放（防换账号看到上一账号数据）；
    * 限制模式清除课表以外的离线缓存与内存数据（页面不再显示数据），桌面课表卡片不受影响；
    * 严格模式进一步清除桌面课表卡片等全部含课程信息的数据（期末倒计时为用户自建数据，保留）并刷新卡片。
    */
  static logout(): void {
    WebCookieOps.clearAllCookiesSync();
    // Cookie 已清空，跨域换票就绪集必须同步失效，否则下次进综评会跳过引导直接撞 401
    CrossDomainSession.reset();
    clearLastCookie();
    // 预载标记一并复位：下次登录成功重新预载
    AppPreloader.reset();
    // 图书馆 JWT（内存态）随登录态一并丢弃；ehall 统计按隐私模式分级处理
    LibraryRepository.clearToken();
    // B1：复位探针标识并断开离线缓存归属链——退出登录后缓存不再可回放（防换账号后看到上一账号数据）
    JwxtSessionRepository.probeUserId = '';
    const ownerContext: common.UIAbilityContext | null = getContext();
    if (ownerContext !== null) {
      CardDataStore.clearCacheOwner(ownerContext);
    }
    const mode: string = PrivacyController.privacyMode();
    if (mode === 'standard') {
      // 保留内存离线数据：仅失效 xgfw/ehall 会话标记，页面继续显示已获取的数据；
      // filesDir 综评/ehall 缓存随登出清除（jw 离线缓存已由上方 clearCacheOwner 断链），
      // 退出登录后不再回放，防换账号后看到上一账号数据
      ZcpRepository.invalidateSession();
      ZcpRepository.clearCache();
      EhallRepository.invalidateSession();
      EhallRepository.clearCache();
      AppStorage.setOrCreate<string>('jwDataMode', 'offlineCache');
      AppStorage.setOrCreate<boolean>('jwLoaded', true);
      return;
    }
    if (mode === 'strict') {
      PrivacyController.clearStrictData();
      JwxtSessionRepository.applyEmpty('offline');
      return;
    }
    // 限制模式：清除课表以外的离线缓存与内存数据，桌面课表卡片不受影响
    const context: common.UIAbilityContext | null = getContext();
    if (context !== null) {
      CardDataStore.clearAppCache(context);
    }
    ZcpRepository.clearSession();
    ZcpRepository.clearCache();
    EhallRepository.clearSession();
    EhallRepository.clearCache();
    JwxtSessionRepository.applyEmpty('offline');
  }

  private static async tryLoadOnline(): Promise<boolean> {
    const probe: ProbeOutcome = await JwxtSessionRepository.probeOutcome();
    if (probe === ProbeOutcome.NETWORK) {
      // 网络未达：隐藏 Web 换票同样会失败，直接回退离线，不空等引导链超时
      AppLog.error(DOMAIN, TAG, 'tryLoadOnline stop: probe network failure');
      return false;
    }
    if (probe === ProbeOutcome.EXPIRED) {
      // 工单 #2：4 秒软超时等待 CAS 续票，到点先按失败返回（runLoadCycle 随即回放离线缓存，
      // 避免最长 20 秒换票期间页面空白）；换票不取消、后台继续，晚到成功时 reload() 升级为在线
      const rebootstrap: Promise<boolean> = JwxtSessionRepository.rebootstrapViaCas();
      const rebound: boolean = await withSoftTimeout(rebootstrap, CAS_SOFT_TIMEOUT_MS, false,
        (ok: boolean, timedOut: boolean): void => {
          if (timedOut && ok) {
            AppLog.info(DOMAIN, TAG, 'late cas re-bootstrap ok, reload to upgrade online');
            JwxtSessionRepository.reload();
          }
        });
      if (!rebound) {
        AppLog.error(DOMAIN, TAG, 'tryLoadOnline stop: probe expired, re-bootstrap unavailable (soft timeout or failed)');
        return false;
      }
    }
    try {
      await postForm(JW_SET_APP_ROLE, 'ROLEID=' + JW_ROLE_ID);
      AppLog.info(DOMAIN, TAG, 'step: role set');

      const userText: string = await getForm(JW_CURRENT_USER);
      const userRaw: CurrentUserRaw = JSON.parse(userText) as CurrentUserRaw;
      const currentWeek: number = userRaw.datas?.welcomeInfo?.classWeek ?? 0;
      let termCode: string = userRaw.datas?.welcomeInfo?.xnxqdm ?? '';
      let termName: string = userRaw.datas?.welcomeInfo?.xnxqmc ?? '';
      if (termName.length === 0) {
        termName = termCode;
      }

      try {
        const termText: string =
          await postForm(JW_QUERY_CURRENT_TERM, 'CSDM=SYS&ZCSDM=DQXNXQDM&SFSY=1');
        const termRaw: TermQueryRaw = JSON.parse(termText) as TermQueryRaw;
        const rows: TermRowRaw[] | undefined = termRaw.datas?.cxmrxnxq?.rows;
        if (rows !== undefined && rows.length > 0) {
          const rowCode: string | undefined = rows[0].XNXQDM;
          if (rowCode !== undefined && rowCode.length > 0) {
            termCode = rowCode;
            const rowName: string | undefined = rows[0].XNXQMC;
            termName = rowName !== undefined && rowName.length > 0 ? rowName : rowCode;
          }
        }
      } catch (termError) {
        AppLog.error(DOMAIN, TAG, 'term query failed, keep welcomeInfo term: %{public}s', `${termError}`);
      }

      if (termCode.length === 0) {
        AppLog.error(DOMAIN, TAG, 'tryLoadOnline stop: no term code');
        return false;
      }
      AppLog.info(DOMAIN, TAG, 'step: term %{public}s', termCode);

      const studentText: string = await postForm(JW_QUERY_STUDENT, '');
      const studentEnvelope: StudentEnvelopeRaw = JSON.parse(studentText) as StudentEnvelopeRaw;
      const student: StudentProfile = parseStudent(studentEnvelope.datas?.queryXsjbxx?.jbxx);
      const pyfadm: string = extractPyfadm(studentEnvelope.datas?.queryXsjbxx?.faArr);
      if (userRaw.datas?.userName !== undefined && student.name.length === 0) {
        student.name = userRaw.datas.userName;
      }
      AppLog.info(DOMAIN, TAG, 'step: student %{private}s pyfadm=%{public}s', student.name, pyfadm);

      const scheduleText: string =
        await postForm(JW_SCHEDULE_DETAIL, 'XNXQDM=' + termCode + '&XQDM=1');
      const sectionsText: string =
        await postForm(JW_SCHEDULE_SECTIONS, 'XNXQDM=' + termCode + '&XQDM=1');
      const scheduleEnvelope: ScheduleEnvelopeRaw = JSON.parse(scheduleText) as ScheduleEnvelopeRaw;
      const scheduleCells: ScheduleCellInfo[] =
        parseScheduleCells(scheduleEnvelope.datas?.getMyScheduleDetail?.arrangedList);

      const sectionsEnvelope: ScheduleEnvelopeRaw = JSON.parse(sectionsText) as ScheduleEnvelopeRaw;
      const sections: SectionTimeInfo[] =
        parseSections(scheduleCells, sectionsEnvelope.datas?.getMySectionList);
      // 缓存整学期课表（实测体积增量约 4KB），离线可查看任意周次
      AppLog.info(DOMAIN, TAG,
        'step: schedule %{public}s (full semester, week %{public}d) sections %{public}s',
        `${scheduleCells.length}`, `${currentWeek}`, `${sections.length}`);

      let grades: GradeEntry[] = [];
      let gradeCategories: GradeCategory[] = [];
      let trainingPlan: PlanCategory[] = [];
      // 成绩综合查询（cjzhcxapp「我的成绩」，不依赖培养方案 id）：
      // 教务升级后培养方案报告不再返回方案内课程成绩，学期成绩全量以此接口为准
      try {
        const scoresText: string = await postForm(JW_QUERY_SCORES_ALL, '');
        const scoreEnvelope: ScoreEnvelopeRaw = JSON.parse(scoresText) as ScoreEnvelopeRaw;
        grades = parseScoreRows(scoreEnvelope.datas?.cxwdcj?.rows);
        AppLog.info(DOMAIN, TAG, 'step: scores %{public}s', `${grades.length}`);
      } catch (scoresError) {
        AppLog.error(DOMAIN, TAG, 'cjzhcxapp scores query failed: %{public}s',
          `${(scoresError as BusinessError).message}`);
      }
      if (pyfadm.length > 0) {
        const gradesText: string = await postForm(JW_QUERY_GRADES,
          'fromPage=grxyjcbg&PYFADM=' + pyfadm + '&SCLX=04&XDLX=01');
        const gradeEnvelope: GradeEnvelopeRaw = JSON.parse(gradesText) as GradeEnvelopeRaw;
        const report: GradeReportRaw | null | undefined = gradeEnvelope.datas?.queryXyzhbx;
        gradeCategories = parseGradeCategories(report?.fanbx);
        if (gradeCategories.length > 0) {
          // 分类成绩可用（教务返回方案内成绩）：维持原数据形态，其他成绩取方案外课程
          grades = parseGrades(report?.fawbxMap ?? report?.fawbx);
        } else if (grades.length === 0) {
          // 成绩综合查询不可用：回退培养方案报告的方案外成绩
          grades = parseGrades(report?.fawbxMap ?? report?.fawbx);
        }
        trainingPlan = parseTrainingPlan(report?.fanbx, grades);
      } else {
        AppLog.error(DOMAIN, TAG, 'faArr empty, skip grades query');
      }

      const term: TermStatus = new TermStatus();
      term.termCode = termCode;
      term.termName = termName;
      term.currentWeek = currentWeek;
      // 记录同步时所在周的周一锚点，供跨周未同步时本地推算周次
      term.weekAnchorDate = TermWeekUtils.mondayYmdOf(new Date());

      AppStorage.setOrCreate<StudentProfile>('jwStudent', student);
      AppStorage.setOrCreate<ScheduleCellInfo[]>('jwSchedule', scheduleCells);
      AppStorage.setOrCreate<GradeEntry[]>('jwGrades', grades);
      AppStorage.setOrCreate<GradeCategory[]>('jwGradeCategories', gradeCategories);
      AppStorage.setOrCreate<PlanCategory[]>('jwTrainingPlan', trainingPlan);
      AppStorage.setOrCreate<SectionTimeInfo[]>('jwSections', sections);
      AppStorage.setOrCreate<TermStatus>('jwTerm', term);
      AppStorage.setOrCreate<string>('jwDataMode', 'online');
      AppStorage.setOrCreate<boolean>('jwLoaded', true);
      JwxtSessionRepository.loadedOnce = true;
      AppLog.info(DOMAIN, TAG,
        'sync ok: cells=%{public}s grades=%{public}s cats=%{public}s plan=%{public}s sections=%{public}s',
        `${scheduleCells.length}`, `${grades.length}`, `${gradeCategories.length}`,
        `${trainingPlan.length}`, `${sections.length}`);
      return true;
    } catch (error) {
      const err: BusinessError = error as BusinessError;
      AppLog.error(DOMAIN, TAG, 'tryLoadOnline failed: %{public}s %{public}s', `${err.code}`, `${err.message}`);
      return false;
    }
  }

  /**
   * 未登录/失败时的空数据状态：不包含任何内置数据，由界面引导登录。
   */
  private static applyEmpty(mode: string): void {
    AppStorage.setOrCreate<StudentProfile>('jwStudent', new StudentProfile());
    AppStorage.setOrCreate<ScheduleCellInfo[]>('jwSchedule', []);
    AppStorage.setOrCreate<GradeEntry[]>('jwGrades', []);
    AppStorage.setOrCreate<GradeCategory[]>('jwGradeCategories', []);
    AppStorage.setOrCreate<PlanCategory[]>('jwTrainingPlan', []);
    AppStorage.setOrCreate<SectionTimeInfo[]>('jwSections', []);
    AppStorage.setOrCreate<TermStatus>('jwTerm', new TermStatus());
    AppStorage.setOrCreate<string>('jwDataMode', mode);
    AppStorage.setOrCreate<boolean>('jwLoaded', true);
    JwxtSessionRepository.loadedOnce = true;
  }
}
