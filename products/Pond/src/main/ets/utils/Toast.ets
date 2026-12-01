import { AppLog } from '../data/AppLog';

const TAG: string = 'Toast';
const DOMAIN: number = 0x0000;

/**
 * 安全 Toast（工单 #6）：showToast 抛错（UI 上下文失效等）时写日志，不再静默吞错。
 * 原 6 处 `try { showToast } catch {}` 收口到本方法。
 * @param uiContext 调用方 UI 上下文（组件内传 this.getUIContext()）
 * @param message 提示文案
 * @param duration 显示时长（毫秒），默认 1500
 */
export function safeShowToast(uiContext: UIContext, message: string, duration: number = 1500): void {
  try {
    uiContext.getPromptAction().showToast({ message: message, duration: duration });
  } catch (error) {
    AppLog.warn(DOMAIN, TAG, 'showToast failed: %{public}s, err: %{public}s', message, `${error}`);
  }
}
