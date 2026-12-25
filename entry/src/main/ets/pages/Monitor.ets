import { call, Flow, Group } from '../services/Core'

const accent = '#265DDB'
const ink = '#152744'
const muted = '#677792'
const delayConcurrency = 4

export function bytes(value: number): string {
  if (value < 1024) {
    return value + ' B'
  }
  if (value < 1048576) {
    return (value / 1024).toFixed(1) + ' KB'
  }
  if (value < 1073741824) {
    return (value / 1048576).toFixed(1) + ' MB'
  }
  return (value / 1073741824).toFixed(2) + ' GB'
}

@Component
export struct Monitor {
  dir: string = ''
  proxies: boolean = false
  @Prop visible: boolean
  @State section: number = 0
  @State groups: Group[] = []
  @State flows: Flow[] = []
  @State rows: string[] = []
  @State selected: number = 0
  @State search: string = ''
  @State limit: number = 40
  @State testing: string[] = []
  @State delays: Map<string, number> = new Map()
  @State error: boolean = false
  private version: number = 0
  private measurement: number = 0
  private timer: number = -1
  private debounce: number = -1
  private actions: string[] = ['connections', 'rules', 'logs']
  private labels: Resource[] = [$r('app.string.connections'), $r('app.string.rules'), $r('app.string.logs')]

  aboutToAppear(): void {
    this.reload()
    this.timer = setInterval(() => {
      if (this.visible && !this.proxies && this.section !== 1) {
        this.reload()
      }
    }, 2000)
  }

  aboutToDisappear(): void {
    this.version++
    this.measurement++
    this.testing = []
    clearInterval(this.timer)
    clearTimeout(this.debounce)
  }

  private async reload(): Promise<void> {
    const version = ++this.version
    try {
      const r = await call(this.dir, this.proxies ? 'groups' : this.actions[this.section], '', this.search)
      if (version !== this.version) {
        return
      }
      if (this.proxies) {
        this.groups = r.groups
        if (this.selected >= this.groups.length) {
          this.selected = 0
        }
      } else if (this.section === 0) {
        this.flows = r.connections
      } else {
        this.rows = r.rows
      }
      this.error = false
    } catch {
      if (version === this.version) {
        this.error = true
      }
    }
  }

  private async change(action: string, group: string, value: string): Promise<void> {
    try {
      await call(this.dir, action, group, value)
      await this.reload()
    } catch {
      this.error = true
    }
  }

  private async measure(nodes: string[]): Promise<void> {
    if (this.testing.length > 0) {
      return
    }
    const group = this.groups[this.selected].name
    const measurement = ++this.measurement
    for (let offset = 0; offset < nodes.length; offset += delayConcurrency) {
      const batch = nodes.slice(offset, offset + delayConcurrency)
      this.testing = batch
      const results = await Promise.all(batch.map(async (node: string): Promise<number> => {
        try {
          return (await call(this.dir, 'delay', group, node)).delay
        } catch {
          return 0
        }
      }))
      if (measurement !== this.measurement) {
        return
      }
      const delays = new Map(this.delays)
      batch.forEach((node: string, index: number) => delays.set(node, results[index]))
      this.delays = delays
    }
    this.testing = []
  }

  private delayLabel(node: string): ResourceStr {
    if (this.testing.includes(node)) {
      return $r('app.string.testing')
    }
    if (!this.delays.has(node)) {
      return $r('app.string.test')
    }
    const ms = this.delays.get(node)
    return ms ? ms + ' ms' : $r('app.string.delay_fail')
  }

  private nodes(): string[] {
    return this.groups[this.selected].nodes.filter((n: string) => n.toLowerCase().includes(this.search.toLowerCase()))
  }

  @Builder
  filter() {
    Search({ value: this.search, placeholder: $r('app.string.search') }).height(42)
      .backgroundColor(Color.White).onChange((v: string) => {
        this.search = v
        this.limit = 40
        if (!this.proxies) {
          this.version++
          clearTimeout(this.debounce)
          this.debounce = setTimeout(() => { this.reload() }, 250)
        }
      })
  }

  @Builder
  more(size: number) {
    if (size > this.limit) {
      Button($r('app.string.more')).fontColor(accent).backgroundColor(Color.White)
        .onClick(() => { this.limit += 40 })
    }
  }

  @Builder
  proxyList() {
    if (this.groups.length === 0) {
      Text($r('app.string.empty')).fontColor(muted)
    } else {
      Scroll() {
        Row({ space: 8 }) {
          ForEach(this.groups, (group: Group, i: number) => {
            Button(group.name).constraintSize({ maxWidth: 220 }).height(40).fontSize(14)
              .backgroundColor(this.selected === i ? accent : Color.White)
              .fontColor(this.selected === i ? Color.White : muted)
              .onClick(() => {
                this.selected = i
                this.search = ''
                this.limit = 40
              })
          }, (g: Group) => g.name)
        }
      }.scrollable(ScrollDirection.Horizontal).scrollBar(BarState.Off).width('100%')
      Column({ space: 8 }) {
        Text(this.groups[this.selected].kind).fontColor(muted).fontSize(13)
        Text(this.groups[this.selected].now).fontWeight(FontWeight.Bold).fontColor(ink).fontSize(20)
        Text($r('app.string.test_hint')).fontColor(muted).fontSize(12).lineHeight(18)
        Button($r('app.string.test_group')).fontSize(13).height(36).backgroundColor(accent)
          .enabled(this.testing.length === 0 && this.groups[this.selected].nodes.length > 0)
          .onClick(() => { this.measure(this.groups[this.selected].nodes) })
      }.width('100%').alignItems(HorizontalAlign.Start).padding(16).borderRadius(18).backgroundColor('#E5EDFF')
      this.filter()
      if (this.nodes().length === 0) {
        Text($r('app.string.no_match')).fontColor(muted)
      }
      ForEach(this.nodes().slice(0, this.limit), (node: string) => {
        Row({ space: 10 }) {
          Circle({ width: 9, height: 9 })
            .fill(this.groups[this.selected].now === node ? '#0EAD89' : '#D8E1EE')
          Text(node).fontColor(ink).fontSize(15).layoutWeight(1).constraintSize({ minHeight: 44 })
            .onClick(() => {
              const g = this.groups[this.selected]
              if (g.selectable) {
                this.change('select', g.name, node)
              }
            })
          Button(this.delayLabel(node)).fontSize(13).height(34).fontColor(accent).backgroundColor('#EDF3FF')
            .enabled(this.testing.length === 0).onClick(() => { this.measure([node]) })
        }.padding({ left: 16, right: 12, top: 6, bottom: 6 }).backgroundColor(Color.White).borderRadius(16)
      }, (node: string) => node)
      this.more(this.nodes().length)
    }
  }

  @Builder
  activity() {
    Row({ space: 5 }) {
      ForEach(this.labels, (label: Resource, i: number) => {
        Button(label).fontSize(14).height(40).layoutWeight(1)
          .fontColor(this.section === i ? Color.White : muted)
          .backgroundColor(this.section === i ? accent : Color.White)
          .onClick(() => {
            this.section = i
            this.limit = 40
            this.rows = []
            this.search = ''
            this.reload()
          })
      })
    }
    if (this.section === 0) {
      if (!this.flows.length) {
        Text($r('app.string.no_flow')).fontColor(muted).margin({ top: 24 })
      }
      ForEach(this.flows.slice(0, this.limit), (flow: Flow) => {
        Row({ space: 10 }) {
          Column({ space: 6 }) {
            Text(flow.host).fontSize(15).fontColor(ink).fontWeight(FontWeight.Medium)
            Text(flow.route + ' · ' + bytes(flow.bytes)).fontSize(12).fontColor(muted)
          }.layoutWeight(1).alignItems(HorizontalAlign.Start)
          Button($r('app.string.close')).fontSize(13).fontColor('#B33948').backgroundColor('#FFF1F4')
            .onClick(() => { this.change('close', '', flow.id) })
        }.padding(14).backgroundColor(Color.White).borderRadius(16)
      }, (f: Flow) => f.id + ':' + f.bytes)
      this.more(this.flows.length)
    } else {
      if (this.section === 1) {
        this.filter()
      }
      if (this.rows.length === 0) {
        Text($r('app.string.empty_log')).fontColor(muted).margin({ top: 20 })
      } else {
        Column() {
          ForEach(this.rows.slice(0, this.limit), (line: string) => {
            Text(line).fontSize(13).fontFamily('monospace').lineHeight(20).fontColor(ink).width('100%')
              .padding({ top: 12, bottom: 12 })
            Divider().color('#ECF0F6')
          }, (line: string, index: number) => index + ':' + line)
        }.padding({ left: 14, right: 14 }).backgroundColor(Color.White).borderRadius(16)
        this.more(this.rows.length)
      }
    }
  }

  build() {
    Column({ space: 10 }) {
      if (this.error) {
        Button($r('app.string.refresh')).onClick(() => { this.reload() })
      } else if (this.proxies) {
        this.proxyList()
      } else {
        this.activity()
      }
    }.width('100%')
  }
}
