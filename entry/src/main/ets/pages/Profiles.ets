import { LengthMetrics } from '@kit.ArkUI'
import { call, Profile, Result, UpdateOptions } from '../services/Core'
import { refresh, openYaml } from '../services/Import'

const ink = '#152744'
const accent = '#265DDB'
const muted = '#66758D'

export function profileTitle(name: string): ResourceStr {
  return name === 'DIRECT' ? $r('app.string.direct_title') : name
}

@Component
export struct Profiles {
  dir: string = ''
  @Link active: string
  @Link profiles: Profile[]
  @Prop locked: boolean
  @Prop online: boolean
  @State auto: boolean = true
  @State linked: boolean = false
  @State saved: boolean = false
  @State ruleEditor: boolean = false
  @State ruleText: string = ''
  @State rulesSaved: boolean = false
  private revision: string = ''
  @State editing: boolean = false
  @Link busy: boolean
  @State remote: boolean = false
  @State title: string = ''
  @State url: string = ''
  @State yaml: string = ''
  @State warning: ResourceStr = ''
  @State original: string = ''

  private apply(result: Result): void {
    this.profiles = result.profiles
    this.active = result.active
    this.editing = false
    this.yaml = ''
    this.url = ''
  }

  private updatedLabel(profile: Profile): string {
    return new Date(profile.updated * 1000).toLocaleString()
  }

  private async action(type: string, name: string): Promise<void> {
    if (this.busy || this.locked) {
      return
    }
    this.busy = true
    this.warning = ''
    this.saved = false
    this.rulesSaved = false
    let problem: Resource = $r('app.string.invalid_yaml')
    try {
      if (type === 'getPersonal') {
        const stored = await call(this.dir, type, name)
        this.revision = stored.options.revision
        this.ruleText = stored.ruleText
        this.original = name
        this.ruleEditor = true
      } else if (type === 'savePersonal') {
        problem = $r('app.string.personal_invalid')
        const options = new UpdateOptions()
        options.revision = this.revision
        this.apply(await call(this.dir, type, name, this.ruleText, '', -1, options))
        this.ruleEditor = false
        this.ruleText = ''
        this.rulesSaved = true
      } else if (type === 'edit' || type === 'link' || type === 'update' || type === 'proxy') {
        const stored = await call(this.dir, 'read', name)
        if (type === 'edit' || type === 'link') {
          this.title = name
          this.original = name
          this.yaml = stored.yaml
          this.url = stored.source
          this.linked = type === 'link' || stored.options.nodesOnly
          this.remote = this.linked || this.url.length > 0
          this.auto = stored.source ? stored.options.auto : true
          this.revision = stored.options.revision
          this.editing = true
        } else {
          problem = $r('app.string.source_fail')
          this.apply(await refresh(this.dir, name, stored.source, stored.options, type === 'proxy',
            (host: string) => this.confirmRedirect(host)))
          this.saved = true
        }
      } else if (type === 'save') {
        if (!name || name === 'DIRECT') {
          this.warning = problem
          return
        }
        if (!this.original && this.profiles.some((p: Profile) => p.name === name)) {
          this.warning = $r('app.string.duplicate')
          return
        }
        if (this.remote) {
          problem = $r('app.string.source_fail')
          const options = new UpdateOptions()
          options.auto = this.auto
          options.nodesOnly = this.linked
          options.revision = this.revision
          options.select = !this.online
          this.apply(await refresh(this.dir, name, this.url.trim(), options, false,
            (host: string) => this.confirmRedirect(host)))
          this.saved = true
        } else if (!this.online) {
          this.apply(await call(this.dir, type, name, this.yaml))
        }
      } else if (type === 'file') {
        problem = $r('app.string.file_fail')
        const text = await openYaml()
        if (text) {
          this.yaml = text
        }
      } else {
        this.apply(await call(this.dir, type, name))
      }
    } catch (e) {
      const reason = (e as Error).message
      if (reason === 'Redirect blocked') {
        this.warning = $r('app.string.redirect_blocked')
      } else if (reason.startsWith('Attempts ')) {
        this.warning = $r('app.string.attempts', reason.substring(9))
      } else if (reason === 'Invalid subscription') {
        this.warning = $r('app.string.bad_subscription')
      } else if (reason === 'HTTP 401' || reason === 'HTTP 403') {
        this.warning = $r('app.string.auth_failed')
      } else if (reason === 'Profile changed') {
        this.warning = $r('app.string.changed')
      } else if (reason === 'Invalid address') {
        this.warning = $r('app.string.invalid_address')
      } else {
        this.warning = problem
      }
    } finally {
      this.busy = false
    }
  }

  private confirmRedirect(host: string): Promise<boolean> {
    return new Promise<boolean>((resolve) => {
      this.getUIContext().showAlertDialog({
        title: $r('app.string.redirect_title'),
        message: $r('app.string.redirect_host', host),
        primaryButton: { value: $r('app.string.cancel'), action: () => { resolve(false) } },
        secondaryButton: { value: $r('app.string.allow_host'), action: () => { resolve(true) } },
        cancel: () => { resolve(false) }
      })
    })
  }

  private confirm(name: string): void {
    this.getUIContext().showAlertDialog({
      title: $r('app.string.confirm_delete'),
      message: name,
      primaryButton: { value: $r('app.string.cancel'), action: () => {} },
      secondaryButton: { value: $r('app.string.delete'), fontColor: '#C03F48',
        action: () => { this.action('remove', name) } }
    })
  }

  @Builder
  small(title: Resource, type: string, name: string) {
    Button(title).fontSize(13).height(36).fontColor(type === 'remove' ? '#B33948' : accent)
      .backgroundColor('#F1F5FF').onClick(() => {
        if (type === 'remove') {
          this.confirm(name)
        } else {
          this.action(type, name)
        }
      })
  }

  @Builder
  personalEditor() {
    Column({ space: 12 }) {
      Text($r('app.string.personal_title')).fontSize(19).fontWeight(FontWeight.Bold).fontColor(ink)
      Text(this.original).fontSize(14).fontColor(accent)
      Text($r('app.string.personal_hint')).fontSize(13).lineHeight(20).fontColor(muted)
      TextArea({ text: this.ruleText, placeholder: 'prepend: []\nappend: []\ndelete: []' })
        .id('personalRulesInput').width('100%').height(250).fontFamily('monospace').fontSize(13)
        .onChange((text: string) => { this.ruleText = text })
      Row({ space: 10 }) {
        Button($r('app.string.cancel')).fontColor(muted).backgroundColor('#EEF2FA').onClick(() => {
          this.ruleEditor = false
          this.ruleText = ''
          this.warning = ''
        })
        Button($r('app.string.personal_save')).layoutWeight(1).backgroundColor(accent)
          .onClick(() => { this.action('savePersonal', this.original) })
      }
    }.width('100%').padding(16).borderRadius(22).backgroundColor(Color.White).alignItems(HorizontalAlign.Start)
  }

  @Builder
  editor() {
    Column({ space: 14 }) {
      TextInput({ placeholder: $r('app.string.name'), text: this.title }).maxLength(60)
        .enabled(!this.original).onChange((text: string) => { this.title = text })
      if (!this.linked && !this.online && !this.original) {
        Row({ space: 6 }) {
          Button($r('app.string.manual')).layoutWeight(1).fontSize(14)
            .backgroundColor(!this.remote ? accent : '#EFF3FA').fontColor(!this.remote ? Color.White : muted)
            .onClick(() => { this.remote = false })
          Button($r('app.string.subscription')).layoutWeight(1).fontSize(14)
            .backgroundColor(this.remote ? accent : '#EFF3FA').fontColor(this.remote ? Color.White : muted)
            .onClick(() => { this.remote = true })
        }
      }
      if (this.remote) {
        if (this.linked) {
          Text($r('app.string.nodes_hint')).fontColor(muted).fontSize(14).lineHeight(21)
        }
        TextInput({ placeholder: $r('app.string.url'), text: this.url })
          .type(InputType.Password).maxLength(8192).enableAutoFill(false).onChange((text: string) => { this.url = text })
        Row() {
          Text($r('app.string.daily')).layoutWeight(1).fontSize(14).fontColor(ink)
          Toggle({ type: ToggleType.Switch, isOn: this.auto }).selectedColor(accent)
            .onChange((checked: boolean) => { this.auto = checked })
        }.width('100%')
        Text($r('app.string.strategy')).fontSize(13).fontColor(muted).lineHeight(20)
      } else {
        this.small($r('app.string.file'), 'file', '')
        TextArea({ placeholder: $r('app.string.yaml'), text: this.yaml }).height(230)
          .fontFamily('monospace').fontSize(13).onChange((text: string) => { this.yaml = text })
      }
      Text($r('app.string.trust')).fontSize(13).fontColor(muted).lineHeight(20)
      Row({ space: 10 }) {
        Button($r('app.string.cancel')).fontColor(muted).backgroundColor('#EEF2FA').onClick(() => {
          this.editing = false
          this.warning = ''
          this.yaml = ''
          this.url = ''
        })
        Button(this.remote ? $r('app.string.fetch_save') : $r('app.string.save')).layoutWeight(1).backgroundColor(accent)
          .onClick(() => { this.action('save', this.title.trim()) })
      }
    }.padding(16).borderRadius(22).backgroundColor(Color.White).alignItems(HorizontalAlign.Start)
  }

  build() {
    Column({ space: 12 }) {
      if (this.online) {
        Text($r('app.string.blocked')).fontColor(muted).fontSize(14)
      }
      if (this.saved) {
        Text(this.online ? $r('app.string.saved_online') : $r('app.string.saved_offline')).fontColor('#10725C').fontSize(14)
      }
      if (this.rulesSaved) {
        Text($r('app.string.personal_saved')).fontColor('#10725C').fontSize(14)
      }
      if (this.warning) {
        Text(this.warning).fontColor('#AD394B').fontSize(14)
      }
      if (this.busy) {
        LoadingProgress().width(28).height(28).color(accent)
      }
      if (this.ruleEditor) {
        this.personalEditor()
      } else if (this.editing) {
        this.editor()
      } else {
        Button(this.online ? $r('app.string.add_remote') : $r('app.string.add')).width('100%').height(46).backgroundColor(accent)
          .onClick(() => {
            this.original = ''
            this.title = ''
            this.remote = this.online
            this.linked = false
            this.revision = ''
            this.auto = true
            this.saved = false
            this.rulesSaved = false
            this.url = ''
            this.yaml = ''
            this.warning = ''
            this.editing = true
          })
        ForEach(this.profiles, (p: Profile) => {
          Column({ space: 12 }) {
            Row({ space: 10 }) {
              Column({ space: 6 }) {
                Text(profileTitle(p.name)).fontColor(ink).fontWeight(FontWeight.Bold).fontSize(17)
                Text(p.remote ? $r('app.string.remote') : $r('app.string.local')).fontSize(13).fontColor(muted)
              }.alignItems(HorizontalAlign.Start).layoutWeight(1)
              if (this.active === p.name) {
                Text($r('app.string.selected')).fontSize(14).fontColor(accent)
              } else if (!this.online) {
                this.small($r('app.string.use'), 'choose', p.name)
              }
            }
            if (p.name !== 'DIRECT') {
              if (p.remote) {
                Row({ space: 8 }) {
                  Text(p.auto ? $r('app.string.daily') : $r('app.string.manual_only')).fontColor(muted).fontSize(13)
                  if (p.updated > 0) {
                    Text(p.route === 'core' ? $r('app.string.via_core') :
                      p.route === 'system' ? $r('app.string.via_system') : $r('app.string.direct')).fontColor(accent).fontSize(13)
                  }
                }.width('100%')
                if (p.updated > 0) {
                  Text(this.updatedLabel(p)).fontColor(muted).fontSize(13).width('100%')
                }
                if (p.attempt > p.updated) {
                  Text($r('app.string.retry_hint')).fontColor(muted).fontSize(13)
                }
              }
              Flex({ wrap: FlexWrap.Wrap, space: { main: LengthMetrics.vp(6), cross: LengthMetrics.vp(6) } }) {
                Button($r('app.string.personal_title')).fontSize(13).height(36).fontColor(accent)
                  .id(this.active === p.name ? 'activePersonalRules' : '')
                  .backgroundColor('#F1F5FF').onClick(() => { this.action('getPersonal', p.name) })
                if (p.remote) {
                  this.small($r('app.string.update'), 'update', p.name)
                  if (this.online) {
                    this.small($r('app.string.proxy_update'), 'proxy', p.name)
                  }
                  this.small(p.auto ? $r('app.string.pause_auto') : $r('app.string.enable_auto'), 'auto', p.name)
                  this.small($r('app.string.edit'), 'edit', p.name)
                  if (!this.online) {
                    if (p.backup) {
                      this.small($r('app.string.restore'), 'restore', p.name)
                    }
                    this.small($r('app.string.unlink'), 'unlink', p.name)
                  }
                } else {
                  this.small($r('app.string.link'), 'link', p.name)
                  if (!this.online) {
                    this.small($r('app.string.edit'), 'edit', p.name)
                  }
                }
                if (!this.online) {
                  this.small($r('app.string.delete'), 'remove', p.name)
                }
              }
            } else {
              Text($r('app.string.dns_hint')).fontSize(13).fontColor(muted).lineHeight(21)
            }
          }.padding(16).backgroundColor(Color.White).borderRadius(20)
        }, (p: Profile) => JSON.stringify(p))
      }
    }.width('100%').enabled(!this.locked && !this.busy)
  }
}
