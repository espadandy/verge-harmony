import { vpnExtension } from '@kit.NetworkKit'
import { call, mark, Profile, session, Status, stopVpn, vpnWant } from '../services/Core'
import { updateDue } from '../services/Import'
import { Profiles, profileTitle } from './Profiles'
import { bytes, Monitor } from './Monitor'

const ink = '#142744'
const muted = '#687992'
const accent = '#265DDB'
const surface = '#F1F4FA'
const breakpoint = 600

@Entry
@Component
struct Index {
  @State wide: boolean = false
  @State page: number = 0
  @State state: Status = new Status()
  @State active: string = 'DIRECT'
  @State profiles: Profile[] = []
  @State pending: string = ''
  @State warning: ResourceStr = ''
  @State chartWidth: number = 240
  @State downs: number[] = [0, 0]
  @State ups: number[] = [0, 0]
  @State visible: boolean = false
  @State @Watch('invalidateLibraryRead') changingProfile: boolean = false
  @State changingMode: boolean = false
  private dir: string = ''
  private timer: number = -1
  private nextCheck: number = 0
  private polling: boolean = false
  private deadline: number = 0
  private generation: number = 0
  private libraryRead: number = 0
  private observer?: vpnExtension.VpnObserver
  private scroller: Scroller = new Scroller()
  private labels: Resource[] = [$r('app.string.overview'), $r('app.string.profiles'), $r('app.string.groups'),
    $r('app.string.activity')]
  private icons: Resource[] = [$r('app.media.ic_home'), $r('app.media.ic_folder'), $r('app.media.ic_nodes'),
    $r('app.media.ic_pulse')]
  private modes: string[] = ['rule', 'global', 'direct']
  private names: Resource[] = [$r('app.string.rule'), $r('app.string.global'), $r('app.string.direct')]

  aboutToAppear(): void {
    this.dir = this.getUIContext().getHostContext()!.filesDir
    try {
      this.observeAuthorization()
    } catch {
      this.warning = $r('app.string.failed')
    }
    this.load()
  }

  private observeAuthorization(): void {
    this.observer = vpnExtension.createVpnObserver()
    this.observer.onAuthorizationResult((granted: boolean) => {
      if (!granted && this.pending === 'start') {
        this.pending = ''
        this.warning = $r('app.string.denied')
      }
    })
  }

  private async load(): Promise<void> {
    const read = ++this.libraryRead
    try {
      const result = await call(this.dir, 'library')
      if (read === this.libraryRead && !this.changingProfile) {
        this.profiles = result.profiles
        this.active = result.active
      }
    } catch {
      if (read === this.libraryRead && !this.changingProfile) {
        this.warning = $r('app.string.core_error')
      }
    }
  }

  private invalidateLibraryRead(): void {
    this.libraryRead++
  }

  onPageShow(): void {
    this.visible = true
    this.nextCheck = 0
    clearInterval(this.timer)
    this.poll()
    this.timer = setInterval(() => { this.poll() }, 1000)
  }

  onPageHide(): void {
    this.visible = false
    clearInterval(this.timer)
  }

  aboutToDisappear(): void {
    clearInterval(this.timer)
    try {
      this.observer?.offAuthorizationResult()
    } catch {
      this.observer = undefined
    }
  }

  private async checkUpdates(online: boolean): Promise<void> {
    if (!online) {
      await updateDue(this.dir).catch(() => {})
    }
    if (!this.changingProfile) {
      await this.load()
    }
  }

  private async poll(): Promise<void> {
    if (this.polling) {
      return
    }
    this.polling = true
    const generation = this.generation
    try {
      const status = await call(this.dir, 'status')
      if (generation !== this.generation) {
        return
      }
      if (status.online) {
        this.state = status
        this.downs = this.downs.slice(-29).concat(status.down)
        this.ups = this.ups.slice(-29).concat(status.up)
        if (this.pending !== 'stop') {
          if (this.pending === 'start') {
            this.warning = ''
          }
          this.pending = ''
        }
      } else {
        if (this.state.online) {
          this.state = new Status()
          this.ups = [0, 0]
          this.downs = [0, 0]
        }
        if (this.pending === 'stop') {
          this.pending = ''
        } else if (this.pending === 'start') {
          const reason = session(this.dir)
          if (reason !== 'starting' && reason !== 'online') {
            this.warning = reason.startsWith('profile') ? $r('app.string.invalid') :
              reason.startsWith('tun') ? $r('app.string.tun_error') : $r('app.string.failed')
            this.pending = ''
          }
        }
      }
      if (!this.pending && !this.changingProfile && Date.now() >= this.nextCheck) {
        this.nextCheck = Date.now() + 60000
        this.checkUpdates(status.online)
      }
      if (this.pending && Date.now() > this.deadline) {
        this.pending = ''
        this.warning = $r('app.string.timeout')
        if (!status.online) {
          await stopVpn().catch(() => {})
        }
      }
    } catch {
      if (generation === this.generation) {
        this.warning = $r('app.string.core_error')
      }
    } finally {
      this.polling = false
    }
  }

  private async toggle(): Promise<void> {
    if (this.pending || this.changingProfile || this.changingMode) {
      return
    }
    this.warning = ''
    this.generation++
    this.deadline = Date.now() + 60000
    this.pending = this.state.online ? 'stop' : 'start'
    try {
      if (this.state.online) {
        await stopVpn()
      } else {
        if (!mark(this.dir, 'starting')) {
          throw new Error('Cannot initialize session')
        }
        await vpnExtension.startVpnExtensionAbility(vpnWant())
      }
      await this.poll()
    } catch {
      this.warning = $r('app.string.failed')
      this.pending = ''
    }
  }

  private async setMode(mode: string): Promise<void> {
    if (this.pending || this.changingMode || this.state.mode === mode) {
      return
    }
    this.changingMode = true
    try {
      const result = await call(this.dir, 'mode', '', mode)
      this.generation++
      if (this.state.online) {
        this.state.mode = result.mode
      }
      this.warning = ''
    } catch {
      this.warning = $r('app.string.switch_failed')
    } finally {
      this.changingMode = false
    }
  }

  private go(index: number): void {
    if (this.changingProfile) {
      return
    }
    this.page = index
    this.scroller.scrollTo({ xOffset: 0, yOffset: 0 })
  }

  private line(values: number[]): number[][] {
    const max = Math.max(1024, ...this.downs, ...this.ups)
    const points: number[][] = []
    for (let i = 0; i < values.length; i++) {
      points.push([this.chartWidth * (30 - values.length + i) / 29, 75 - 70 * values[i] / max])
    }
    return points
  }

  @Builder
  brand() {
    Row({ space: 10 }) {
      Image($r('app.media.icon')).height(34).width(34).objectFit(ImageFit.Contain)
      Text('Verge').fontSize(24).fontColor(ink).fontWeight(FontWeight.Bold)
      Blank()
      Text('MIHOMO').fontColor(muted).fontSize(11).letterSpacing(1.2).fontWeight(FontWeight.Medium)
    }.width('100%').height(50)
  }

  @Builder
  hero() {
    Column({ space: 18 }) {
      Row({ space: 8 }) {
        Circle({ width: 9, height: 9 }).fill(this.state.online ? '#48F4C2' : '#B9C9E9')
        Text(this.pending === 'start' ? $r('app.string.starting') : this.pending === 'stop' ?
          $r('app.string.stopping') : this.state.online ? $r('app.string.connected') : $r('app.string.offline'))
          .fontSize(21).fontWeight(FontWeight.Bold).fontColor(Color.White)
        Blank()
        Text('IPv4').fontSize(12).fontColor('#DAE6FF').padding({ left: 9, right: 9, top: 4, bottom: 4 })
          .borderRadius(12).backgroundColor('#22FFFFFF')
      }.width('100%')
      Text(profileTitle(this.active)).fontColor('#DFE9FF').fontSize(15).width('100%')
        .maxLines(1).textOverflow({ overflow: TextOverflow.Ellipsis })
      Button() {
        Row({ space: 8 }) {
          Image($r('app.media.ic_power')).width(19).height(19).fillColor('#184499')
          Text(this.state.online ? $r('app.string.stop') : $r('app.string.start'))
            .fontSize(16).fontWeight(FontWeight.Bold).fontColor('#184499')
        }
      }.width('100%').height(46).backgroundColor(Color.White)
        .enabled(!this.pending && !this.changingProfile && !this.changingMode && this.profiles.length > 0)
        .onClick(() => { this.toggle() })
    }.width('100%').padding(20).borderRadius(24)
      .linearGradient({ angle: 125, colors: [['#122954', 0], [this.state.online ? '#097F87' : '#2A60D5', 1]] })
    if (this.warning) {
      Text(this.warning).fontSize(14).fontColor('#A83D51').width('100%')
    }
  }

  @Builder
  navigation() {
    Flex({ direction: this.wide ? FlexDirection.Column : FlexDirection.Row }) {
      ForEach(this.labels, (title: Resource, i: number) => {
        Flex({ direction: this.wide ? FlexDirection.Row : FlexDirection.Column,
          justifyContent: this.wide ? FlexAlign.Start : FlexAlign.Center, alignItems: ItemAlign.Center }) {
          Image(this.icons[i]).width(22).height(22).fillColor(this.page === i ? accent : muted)
          Text(title).fontSize(this.wide ? 16 : 12).fontWeight(FontWeight.Medium)
            .fontColor(this.page === i ? accent : muted).margin({ left: this.wide ? 14 : 0, top: this.wide ? 0 : 5 })
        }.width(this.wide ? '100%' : '25%').height(this.wide ? 52 : 62)
          .padding({ left: this.wide ? 16 : 0 }).borderRadius(16)
          .backgroundColor(this.page === i && this.wide ? '#E3ECFF' : Color.Transparent)
          .onClick(() => { this.go(i) })
      })
    }.width('100%').height(this.wide ? 208 : 64).backgroundColor(Color.White)
  }

  @Builder
  metric(up: boolean) {
    Column({ space: 6 }) {
      Row({ space: 6 }) {
        Image($r('app.media.ic_arrow')).width(15).height(15).rotate({ angle: up ? 180 : 0 })
          .fillColor(up ? '#0DA886' : accent)
        Text(up ? $r('app.string.upload') : $r('app.string.download')).fontSize(13).fontColor(muted)
      }
      Text(bytes(up ? this.state.up : this.state.down) + '/s').fontSize(21).fontWeight(FontWeight.Bold)
        .fontColor(ink).maxLines(1).minFontSize(13).maxFontSize(21)
      Text(bytes(up ? this.state.sent : this.state.received)).fontSize(13).fontColor(muted)
    }.alignItems(HorizontalAlign.Start).layoutWeight(1)
  }

  @Builder
  dashboard() {
    Column({ space: 18 }) {
      Row() {
        Text($r('app.string.traffic')).fontSize(16).fontColor(ink).fontWeight(FontWeight.Bold)
        Blank()
        Text($r('app.string.recent')).fontSize(12).fontColor(muted)
      }.width('100%')
      Stack({ alignContent: Alignment.TopStart }) {
        Column() {
          Divider().color('#E9EDF5')
          Blank()
          Divider().color('#E9EDF5')
          Blank()
          Divider().color('#E9EDF5')
        }.height(76)
        Polyline().points(this.line(this.downs)).stroke(accent).strokeWidth(2.5).fillOpacity(0)
          .width('100%').height(80)
        Polyline().points(this.line(this.ups)).stroke('#11B391').strokeWidth(2).fillOpacity(0)
          .width('100%').height(80)
      }.width('100%').height(80).onAreaChange((_, area: Area) => { this.chartWidth = Number(area.width) })
      Row({ space: 12 }) {
        this.metric(false)
        Divider().vertical(true).height(52).color('#E1E7F1')
        this.metric(true)
      }.width('100%')
    }.padding(18).backgroundColor(Color.White).borderRadius(22).width('100%')
    if (this.state.online) {
      Column({ space: 14 }) {
        Text($r('app.string.mode')).fontColor(ink).fontWeight(FontWeight.Bold).fontSize(16)
        Row({ space: 6 }) {
          ForEach(this.modes, (mode: string, i: number) => {
            Button(this.names[i]).height(40).layoutWeight(1).fontSize(14)
              .enabled(!this.pending && !this.changingMode)
              .backgroundColor(this.state.mode === mode ? accent : surface)
              .fontColor(this.state.mode === mode ? Color.White : muted)
              .onClick(() => { this.setMode(mode) })
          })
        }
        Row() {
          Text($r('app.string.active_count')).fontColor(muted).fontSize(14)
          Blank()
          Text(String(this.state.count)).fontColor(ink).fontWeight(FontWeight.Bold)
          Image($r('app.media.ic_next')).height(17).width(17).fillColor(muted)
        }.width('100%').height(36).onClick(() => { this.go(3) })
      }.alignItems(HorizontalAlign.Start).width('100%').padding(18).borderRadius(22).backgroundColor(Color.White)
    }
    Column({ space: 12 }) {
      Row({ space: 12 }) {
        Image($r('app.media.ic_folder')).width(24).height(24).fillColor(accent)
        Column({ space: 4 }) {
          Text($r('app.string.active_profile')).fontColor(muted).fontSize(13)
          Text(profileTitle(this.active)).fontColor(ink).fontSize(17).fontWeight(FontWeight.Bold)
        }.alignItems(HorizontalAlign.Start).layoutWeight(1)
        Image($r('app.media.ic_next')).width(20).height(20).fillColor(muted)
      }.width('100%')
      if (this.active === 'DIRECT') {
        Text($r('app.string.direct_hint')).lineHeight(21).fontSize(13).fontColor(muted)
      }
    }.padding(18).width('100%').backgroundColor(Color.White).borderRadius(22).onClick(() => { this.go(1) })
    Text('Mihomo v1.19.35   ·   HarmonyOS 7   ·   IPv4').fontSize(12).fontColor(muted)
  }

  build() {
    Column() {
      Row() {
        if (this.wide) {
          Scroll() {
            Column({ space: 18 }) {
              this.brand()
              this.hero()
              this.navigation()
            }.width('100%').padding(16)
          }.width('36%').constraintSize({ maxWidth: 330, minWidth: 232 }).height('100%')
            .align(Alignment.Top).backgroundColor(Color.White).scrollBar(BarState.Off)
        }
        Scroll(this.scroller) {
          Column({ space: 16 }) {
            if (!this.wide && this.page === 0) {
              this.brand()
              this.hero()
            } else {
              Text(this.labels[this.page]).width('100%').fontColor(ink).fontSize(25)
                .fontWeight(FontWeight.Bold).height(50)
            }
            if (this.page === 0) {
              this.dashboard()
            } else if (this.page === 1) {
              Profiles({ dir: this.dir, active: $active, profiles: $profiles, busy: $changingProfile,
                locked: !!this.pending, online: this.state.online })
            } else if (!this.state.online) {
              Image($r('app.media.ic_pulse')).width(48).height(48).fillColor(accent).margin({ top: 50 })
              Text($r('app.string.connect_hint')).fontColor(muted)
              Button($r('app.string.overview')).onClick(() => { this.go(0) }).backgroundColor(accent)
            } else if (this.page === 2) {
              Monitor({ dir: this.dir, visible: this.visible, proxies: true })
            } else {
              Monitor({ dir: this.dir, visible: this.visible, proxies: false })
            }
          }.width('100%').constraintSize({ maxWidth: 780 }).padding(this.wide ? 24 : 16)
        }.layoutWeight(1).height('100%').align(Alignment.Top).scrollBar(BarState.Off)
      }.layoutWeight(1).width('100%')
      if (!this.wide) {
        this.navigation()
      }
    }.width('100%').height('100%').backgroundColor(surface)
      .onAreaChange((_, area: Area) => { this.wide = Number(area.width) >= breakpoint })
  }
}
