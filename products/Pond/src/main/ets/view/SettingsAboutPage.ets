import { AppLog } from '../data/AppLog';
import { JwxtRepository } from '../data/JwxtRepository';
import { frostTopInsetVp } from './FrostBand';
import { GITHUB_URL, SettingsAcknowledgementCard, SettingsOpenSourceCard,
  SettingsVersionCard } from './SettingsAboutCards';
import { subPageEnterEffect } from './SettingsCommon';
import { bundleManager, common } from '@kit.AbilityKit';
import { pasteboard, BusinessError } from '@kit.BasicServicesKit';

const SETTING_DOMAIN: number = 0x0000;
const SETTING_TAG: string = 'SettingsAboutPage';
/** 解锁开发者选项需连续点击版本号的次数 */
const DEVELOPER_UNLOCK_TAPS: number = 5;

/**
 * 「关于应用」二级页（自 SettingsView 拆出，工单 #5）：
 * 版本号（连续点击 5 次解锁开发者选项）、开源地址（访问/复制）与致谢。
 * UI 与交互自 SettingsView 原样搬移，行为不变。
 */
@Component
export struct SettingsAboutPage {
  /** 状态栏避让区高度（px）：沉浸式全屏下内容顶部让位计算用 */
  @StorageProp('jwSafeTopPx') safeTopPx: number = 0;
  /** 开发者选项是否已开启（关于应用内连续点击版本号 5 次后开启） */
  @StorageLink('jwDeveloperMode') developerMode: boolean = false;
  /** 应用版本号 */
  @State versionText: string = '…';
  /** 版本号连续点击计数（开发者选项解锁用） */
  @State versionTapCount: number = 0;
  /** 上次点击版本号的时间戳（毫秒），超过 3 秒视为不连续 */
  private lastVersionTapMs: number = 0;

  aboutToAppear(): void {
    this.loadVersionName();
  }

  /** 读取本应用版本号 */
  private loadVersionName(): void {
    bundleManager.getBundleInfoForSelf(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
      .then((info: bundleManager.BundleInfo) => {
        this.versionText = info.versionName;
      })
      .catch((error: BusinessError) => {
        AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'getBundleInfo failed: %{public}s', JSON.stringify(error));
        this.versionText = '未知';
      });
  }

  /** 版本号点击：未开启时连续点击 5 次开启开发者选项；已开启时连续点击提示已开启（均防误触） */
  private onVersionTap(): void {
    const now: number = Date.now();
    if (now - this.lastVersionTapMs > 3000) {
      this.versionTapCount = 0;
    }
    this.lastVersionTapMs = now;
    this.versionTapCount += 1;
    if (this.developerMode) {
      // 已开启：首次点击不提示，防止误触；第二次起提示已开启
      if (this.versionTapCount >= 2) {
        this.getUIContext().getPromptAction().showToast({ message: '开发者选项已开启' });
        AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'developer mode already enabled');
      }
      return;
    }
    if (this.versionTapCount >= DEVELOPER_UNLOCK_TAPS) {
      this.versionTapCount = 0;
      JwxtRepository.updateDeveloperMode(true);
      this.getUIContext().getPromptAction().showToast({ message: '开发者选项已开启' });
      AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'developer mode unlocked');
      return;
    }
    if (this.versionTapCount >= 2) {
      // 首次点击不提示，防止误触；第二次起提示剩余次数
      const remain: number = DEVELOPER_UNLOCK_TAPS - this.versionTapCount;
      this.getUIContext().getPromptAction().showToast({ message: `再按 ${remain} 次开启开发者选项` });
    }
  }

  /** 复制 GitHub 开源地址 */
  private copyGithubUrl(): void {
    const data: pasteboard.PasteData = pasteboard.createData(pasteboard.MIMETYPE_TEXT_PLAIN, GITHUB_URL);
    pasteboard.getSystemPasteboard().setData(data)
      .then(() => {
        this.getUIContext().getPromptAction().showToast({ message: '链接已复制' });
      })
      .catch((error: BusinessError) => {
        AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'copy url failed: %{public}s', JSON.stringify(error));
      });
  }

  /** 点击开源地址：先弹窗确认，确认后使用默认浏览器打开 */
  private openGithubUrl(): void {
    this.getUIContext().showAlertDialog({
      title: '访问开源地址',
      message: '即将打开浏览器访问\n' + GITHUB_URL + '\n是否继续？',
      primaryButton: {
        value: '取消',
        action: () => {
        }
      },
      secondaryButton: {
        value: '访问',
        action: () => {
          this.jumpToGithub();
        }
      }
    });
  }

  /** 使用默认浏览器打开 GitHub 开源地址 */
  private jumpToGithub(): void {
    const context: common.UIAbilityContext | null = JwxtRepository.getUiAbilityContext();
    if (context === null) {
      return;
    }
    context.openLink(GITHUB_URL, { appLinkingOnly: false })
      .catch((error: BusinessError) => {
        AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'open url failed: %{public}s', JSON.stringify(error));
        this.getUIContext().getPromptAction().showToast({ message: '打开链接失败' });
      });
  }

  build() {
    // 「关于应用」标题悬浮于顶带返回键旁（由 SettingsIndex 渲染），此处不重复
    Scroll() {
      Column() {
        SettingsVersionCard({
          versionText: this.versionText,
          onVersionTap: (): void => {
            this.onVersionTap();
          }
        })
        SettingsOpenSourceCard(() => {
          this.openGithubUrl();
        }, () => {
          this.copyGithubUrl();
        })
        SettingsAcknowledgementCard()
      }
      .padding({ left: 16, right: 16, top: frostTopInsetVp(this.safeTopPx, this.getUIContext()), bottom: 88 })
      .constraintSize({ minWidth: '100%', minHeight: '100%' })
    }
    .layoutWeight(1)
    .scrollBar(BarState.Off)
    .edgeEffect(EdgeEffect.Spring)
    .expandSafeArea([SafeAreaType.SYSTEM], [SafeAreaEdge.TOP, SafeAreaEdge.BOTTOM])
    .transition(subPageEnterEffect())
  }
}
