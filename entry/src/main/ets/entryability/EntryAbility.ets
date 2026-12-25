import { UIAbility } from '@kit.AbilityKit'
import { window } from '@kit.ArkUI'
import { hilog } from '@kit.PerformanceAnalysisKit'

export default class EntryAbility extends UIAbility {
  async onWindowStageCreate(stage: window.WindowStage): Promise<void> {
    try {
      await stage.getMainWindowSync().setWindowLayoutFullScreen(false)
    } catch {
      hilog.warn(0, 'Verge', 'Unable to set window insets')
    }
    try {
      await stage.loadContent('pages/Index')
    } catch {
      hilog.error(0, 'Verge', 'Failed to load the dashboard')
    }
  }
}
