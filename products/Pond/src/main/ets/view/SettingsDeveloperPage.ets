import { AppLog } from '../data/AppLog';
import { JwxtRepository } from '../data/JwxtRepository';
import { ReminderScheduler } from '../data/ReminderScheduler';
import { getContext } from '../net/JwTransport';
import { AppLogCard } from './AppLogCard';
import { frostTopInsetVp } from './FrostBand';
import { LIGHT_EFFECT_DEFAULT } from '../theme/AppColors';
import { SettingsLightEffectCard } from './SettingsLightEffectCards';
import { SettingsDeveloperCard, SettingsDeveloperModeCard } from './SettingsAboutCards';
import { SettingsSubPage, PAGE_PUSH_DURATION, subPageEnterEffect } from './SettingsCommon';

const SETTING_DOMAIN: number = 0x0000;
const SETTING_TAG: string = 'SettingsDeveloperPage';

/**
 * 「开发者选项」二级页（自 SettingsView 拆出，工单 #5）：
 * 开发者模式开关（关闭时弹回设置主页）、测试提醒、底栏光效/材质设置与应用日志。
 * UI 与交互自 SettingsView 原样搬移，行为不变。
 */
@Component
export struct SettingsDeveloperPage {
  /** 当前设置二级页（关闭开发者模式时弹回主页） */
  @StorageLink('jwSettingsSubPage') subPage: SettingsSubPage = SettingsSubPage.Main;
  /** 状态栏避让区高度（px）：沉浸式全屏下内容顶部让位计算用 */
  @StorageProp('jwSafeTopPx') safeTopPx: number = 0;
  /** 开发者选项是否已开启 */
  @StorageLink('jwDeveloperMode') developerMode: boolean = false;
  /** 底栏光效颜色（开发者选项自定义，#RRGGBB） */
  @StorageLink('jwLightEffectColor') lightEffectColor: string = LIGHT_EFFECT_DEFAULT;
  /** 底栏材质档位（开发者选项自定义，ADAPTIVE/EXQUISITE/GENTLE/SMOOTH） */
  @StorageLink('jwMaterialLevel') materialLevel: string = 'ADAPTIVE';

  build() {
    // 「开发者选项」标题悬浮于顶带返回键旁（由 SettingsIndex 渲染），此处不重复
    Scroll() {
      Column({ space: 16 }) {
        SettingsDeveloperModeCard({
          developerMode: this.developerMode,
          onModeToggle: (isOn: boolean): void => {
            if (isOn === this.developerMode) {
              return;
            }
            AppLog.info(SETTING_DOMAIN, SETTING_TAG, 'developer mode toggled: %{public}s', `${isOn}`);
            JwxtRepository.updateDeveloperMode(isOn);
            if (!isOn) {
              this.getUIContext().animateTo({ duration: PAGE_PUSH_DURATION, curve: Curve.Friction }, () => {
                this.subPage = SettingsSubPage.Main;
              });
            }
          }
        })
        SettingsDeveloperCard(() => {
          ReminderScheduler.publishTest(getContext());
        })
        SettingsLightEffectCard({
          color: this.lightEffectColor,
          level: this.materialLevel,
          onColorPick: (color: string): void => {
            JwxtRepository.updateLightEffectSettings(color, this.materialLevel);
          },
          onLevelPick: (level: string): void => {
            JwxtRepository.updateLightEffectSettings(this.lightEffectColor, level);
          }
        })
        AppLogCard()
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
