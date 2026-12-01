import { describe, it, expect, beforeEach, afterAll } from '@ohos/hypium';
import { CrossDomainSession, HiddenWebHost } from '../main/ets/net/CrossDomainSession';
import { DomainSpec } from '../main/ets/net/DomainSpec';

/** 假隐藏 Web 宿主：记录 loadQuietly 调用序列，供断言引导/串行/去重行为 */
class FakeHost implements HiddenWebHost {
  urls: string[] = [];

  loadQuietly(url: string): boolean {
    this.urls.push(url);
    return true;
  }
}

/** 统计指定 URL 的加载次数 */
function countLoads(urls: string[], target: string): number {
  let n: number = 0;
  for (const u of urls) {
    if (u === target) {
      n++;
    }
  }
  return n;
}

/** 测试专用域（不使用真实 DOMAIN_* 常量，避免与真实域状态互相污染） */
const SPEC_A: DomainSpec =
  new DomainSpec('test-a', 'a.test.dmu.edu.cn', 'https://a.test.dmu.edu.cn/entry.do', 2000);
const SPEC_B: DomainSpec =
  new DomainSpec('test-b', 'b.test.dmu.edu.cn', 'https://b.test.dmu.edu.cn/entry.do', 2000);
/** 带门户预热的测试域（rewarm 用：预热停留缩短到 50ms 便于测试） */
const SPEC_W: DomainSpec =
  new DomainSpec('test-w', 'w.test.dmu.edu.cn', 'https://w.test.dmu.edu.cn/entry.do', 2000,
    'https://w.test.dmu.edu.cn/warm.html', 50);

export default function crossDomainSessionTest() {
  describe('CrossDomainSession', () => {
    let host: FakeHost = new FakeHost();

    beforeEach(() => {
      // 每例前重置静态状态并注入全新假宿主（reset 不清 host，靠 onHostAttached 覆盖）
      CrossDomainSession.reset();
      host = new FakeHost();
      CrossDomainSession.onHostAttached(host);
      CrossDomainSession.onHostReady();
    });

    afterAll(() => {
      CrossDomainSession.reset();
    });

    it('ensure_same_domain_dedup', 0, async (): Promise<void> => {
      const p1: Promise<boolean> = CrossDomainSession.ensure(SPEC_A);
      const p2: Promise<boolean> = CrossDomainSession.ensure(SPEC_A);
      // 首个请求立即开始引导，第二个排队
      expect(countLoads(host.urls, SPEC_A.entryUrl)).assertEqual(1);
      // 模拟换票链落到目标域，引导成功
      CrossDomainSession.onPageEnd(SPEC_A.entryUrl);
      const r1: boolean = await p1;
      const r2: boolean = await p2;
      expect(r1).assertTrue();
      expect(r2).assertTrue();
      // 同域并发只引导一次：entryUrl 全程只加载 1 次
      expect(countLoads(host.urls, SPEC_A.entryUrl)).assertEqual(1);
      expect(CrossDomainSession.isReady(SPEC_A.key)).assertTrue();
    });

    it('ensure_cross_domain_serial', 0, async (): Promise<void> => {
      const pa: Promise<boolean> = CrossDomainSession.ensure(SPEC_A);
      const pb: Promise<boolean> = CrossDomainSession.ensure(SPEC_B);
      // A 在途：A 已加载、B 仍在队列未开始
      expect(countLoads(host.urls, SPEC_A.entryUrl)).assertEqual(1);
      expect(countLoads(host.urls, SPEC_B.entryUrl)).assertEqual(0);
      // A 引导完成：settle 后 pump 自动拉起 B
      CrossDomainSession.onPageEnd(SPEC_A.entryUrl);
      const ra: boolean = await pa;
      expect(ra).assertTrue();
      expect(countLoads(host.urls, SPEC_B.entryUrl)).assertEqual(1);
      // 收尾 B，避免在途定时器泄漏到后续用例
      CrossDomainSession.onPageEnd(SPEC_B.entryUrl);
      const rb: boolean = await pb;
      expect(rb).assertTrue();
      expect(CrossDomainSession.isReady(SPEC_A.key)).assertTrue();
      expect(CrossDomainSession.isReady(SPEC_B.key)).assertTrue();
    });

    it('reset_cancels_inflight_and_stale_callbacks_noop', 0, async (): Promise<void> => {
      const pa: Promise<boolean> = CrossDomainSession.ensure(SPEC_A);
      expect(countLoads(host.urls, SPEC_A.entryUrl)).assertEqual(1);
      // 在途时 reset：取消定时器、按失败兑现
      CrossDomainSession.reset();
      const ra: boolean = await pa;
      expect(ra).assertFalse();
      expect(CrossDomainSession.isReady(SPEC_A.key)).assertFalse();
      // 迟到的页面回调不得把已清空的 ready 复活
      CrossDomainSession.onPageEnd(SPEC_A.entryUrl);
      CrossDomainSession.onError();
      expect(CrossDomainSession.isReady(SPEC_A.key)).assertFalse();
    });

    it('ensure_ready_domain_resolves_without_reload', 0, async (): Promise<void> => {
      // 先引导完成
      const p1: Promise<boolean> = CrossDomainSession.ensure(SPEC_A);
      CrossDomainSession.onPageEnd(SPEC_A.entryUrl);
      const r1: boolean = await p1;
      expect(r1).assertTrue();
      const loadsAfterBootstrap: number = countLoads(host.urls, SPEC_A.entryUrl);
      // 已就绪域再次 ensure：立即兑现 true，不再进队列、不再加载
      const r2: boolean = await CrossDomainSession.ensure(SPEC_A);
      expect(r2).assertTrue();
      expect(countLoads(host.urls, SPEC_A.entryUrl)).assertEqual(loadsAfterBootstrap);
    });

    it('rewarm_ready_domain_reloads_warmup_only', 0, async (): Promise<void> => {
      // 先带预热引导完成（entryUrl 换票 → 预热页停留 → ready）
      const p1: Promise<boolean> = CrossDomainSession.ensure(SPEC_W);
      CrossDomainSession.onPageEnd(SPEC_W.entryUrl);
      CrossDomainSession.onPageEnd(SPEC_W.warmupUrl);
      const r1: boolean = await p1;
      expect(r1).assertTrue();
      expect(CrossDomainSession.isReady(SPEC_W.key)).assertTrue();
      const entryLoads: number = countLoads(host.urls, SPEC_W.entryUrl);
      const warmLoads: number = countLoads(host.urls, SPEC_W.warmupUrl);
      // 已就绪域 rewarm：只重新加载预热页（不重走换票链），停留期到点成功兑现
      const p2: Promise<boolean> = CrossDomainSession.rewarm(SPEC_W);
      // rewarm 立即开始（不排队等待）
      expect(countLoads(host.urls, SPEC_W.warmupUrl)).assertEqual(warmLoads + 1);
      const r2: boolean = await p2;
      expect(r2).assertTrue();
      // entryUrl 不再加载；ready 标记保持
      expect(countLoads(host.urls, SPEC_W.entryUrl)).assertEqual(entryLoads);
      expect(CrossDomainSession.isReady(SPEC_W.key)).assertTrue();
    });

    it('rewarm_not_ready_falls_back_to_ensure', 0, async (): Promise<void> => {
      // 未就绪域 rewarm：退化为完整 ensure（走 entryUrl 换票 + 预热）
      const p: Promise<boolean> = CrossDomainSession.rewarm(SPEC_W);
      expect(countLoads(host.urls, SPEC_W.entryUrl)).assertEqual(1);
      CrossDomainSession.onPageEnd(SPEC_W.entryUrl);
      CrossDomainSession.onPageEnd(SPEC_W.warmupUrl);
      const r: boolean = await p;
      expect(r).assertTrue();
      expect(CrossDomainSession.isReady(SPEC_W.key)).assertTrue();
    });

    it('rewarm_cas_page_settles_fail', 0, async (): Promise<void> => {
      // 先引导完成
      const p1: Promise<boolean> = CrossDomainSession.ensure(SPEC_W);
      CrossDomainSession.onPageEnd(SPEC_W.entryUrl);
      CrossDomainSession.onPageEnd(SPEC_W.warmupUrl);
      await p1;
      // rewarm 中预热页落到 CAS 登录页（门户会话过期）：按失败结算，ready 标记仍保持（由调用方决定失效）
      const p2: Promise<boolean> = CrossDomainSession.rewarm(SPEC_W);
      CrossDomainSession.onPageEnd('https://authserver.test.dmu.edu.cn/cas/login');
      const r2: boolean = await p2;
      expect(r2).assertFalse();
      expect(CrossDomainSession.isReady(SPEC_W.key)).assertTrue();
    });
  });
}
