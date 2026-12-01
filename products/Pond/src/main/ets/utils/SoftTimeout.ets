import { BusinessError } from '@kit.BasicServicesKit';

/**
 * 软超时包装（工单 #2）：
 * - 任务在 softTimeoutMs 内完成：返回任务真实结果（不等超时）；
 * - 到点未完成：立即返回 timeoutValue（调用方先行降级，如回放离线缓存），
 *   **任务本身不取消、继续在后台执行**；
 * - 任务最终完成（无论早晚）通过 onSettled 通知：timedOut=false 表示按时完成（结果已随返回值交付），
 *   timedOut=true 表示软超时后才完成（晚到结果仅经回调交付，调用方可据此触发升级刷新）；
 * - 任务失败（reject）：按时路径立即返回 false；晚到路径仅回调 onSettled(false, true)。
 */
export function withSoftTimeout(task: Promise<boolean>, softTimeoutMs: number,
  timeoutValue: boolean, onSettled: ((ok: boolean, timedOut: boolean) => void) | null): Promise<boolean> {
  return new Promise<boolean>((resolve: (v: boolean) => void) => {
    let settled: boolean = false;
    task.then((ok: boolean): void => {
      if (settled) {
        // 软超时已过：晚到结果只经回调交付
        if (onSettled !== null) {
          onSettled(ok, true);
        }
        return;
      }
      settled = true;
      if (onSettled !== null) {
        onSettled(ok, false);
      }
      resolve(ok);
    }).catch((error: BusinessError): void => {
      if (settled) {
        if (onSettled !== null) {
          onSettled(false, true);
        }
        return;
      }
      settled = true;
      if (onSettled !== null) {
        onSettled(false, false);
      }
      resolve(false);
    });
    setTimeout(() => {
      if (!settled) {
        settled = true;
        resolve(timeoutValue);
      }
    }, softTimeoutMs);
  });
}
