import { describe, it, expect } from '@ohos/hypium';
import { withSoftTimeout } from '../main/ets/utils/SoftTimeout';

export default function softTimeoutTest() {
  describe('SoftTimeout', () => {
    it('completes_before_timeout_returns_task_result', 0, async (): Promise<void> => {
      // 任务 50ms 后成功，软超时 500ms：按时完成，返回任务真实结果
      const task: Promise<boolean> = new Promise<boolean>((resolve: (v: boolean) => void) => {
        setTimeout((): void => {
          resolve(true);
        }, 50);
      });
      let settledOk: boolean = false;
      let settledTimedOut: boolean = true;
      const r: boolean = await withSoftTimeout(task, 500, false,
        (ok: boolean, timedOut: boolean): void => {
          settledOk = ok;
          settledTimedOut = timedOut;
        });
      expect(r).assertTrue();
      expect(settledOk).assertTrue();
      expect(settledTimedOut).assertFalse();
    });

    it('never_settling_returns_timeout_value_after_soft_timeout', 0, async (): Promise<void> => {
      // 任务永不结束：到点返回 timeoutValue，任务不被取消（无异常即视为未取消）
      const task: Promise<boolean> = new Promise<boolean>((resolve: (v: boolean) => void) => {
        // 故意不 resolve：模拟在途换票
      });
      const start: number = Date.now();
      const r: boolean = await withSoftTimeout(task, 120, false, null);
      const elapsed: number = Date.now() - start;
      expect(r).assertFalse();
      // 确实等待了软超时时长（留 20ms 余量防计时器精度抖动）
      expect(elapsed >= 100).assertTrue();
    });

    it('rejected_task_resolves_false_without_waiting_timeout', 0, async (): Promise<void> => {
      // 任务立即失败：不等软超时，按 false 返回
      const task: Promise<boolean> = new Promise<boolean>(
        (resolve: (v: boolean) => void, reject: (reason?: Object) => void) => {
          reject(new Error('boom'));
        });
      let settledOk: boolean = true;
      let settledTimedOut: boolean = true;
      const r: boolean = await withSoftTimeout(task, 500, true,
        (ok: boolean, timedOut: boolean): void => {
          settledOk = ok;
          settledTimedOut = timedOut;
        });
      expect(r).assertFalse();
      expect(settledOk).assertFalse();
      expect(settledTimedOut).assertFalse();
    });
  });
}
