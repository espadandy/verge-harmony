import { vpnExtension } from '@kit.NetworkKit'
import { bundleManager, Want } from '@kit.AbilityKit'
import { fileIo as fs } from '@kit.CoreFileKit'
import verge from 'libverge.so'

export interface Profile {
  name: string
  remote: boolean
  updated: number
  attempt: number
  route: string
  auto: boolean
  nodesOnly: boolean
  backup: boolean
  revision: string
  due: boolean
}

export interface Group {
  name: string
  kind: string
  now: string
  selectable: boolean
  nodes: string[]
}

export interface Flow {
  id: string
  host: string
  route: string
  bytes: number
}

export class Status {
  online: boolean = false
  mode: string = ''
  up: number = 0
  down: number = 0
  sent: number = 0
  received: number = 0
  count: number = 0
}

export class UpdateOptions {
  trustedHosts: string[] = []
  auto: boolean = false
  nodesOnly: boolean = false
  revision: string = ''
  route: string = ''
  select: boolean = false
}

export class Result extends Status {
  redirect: string = ''
  host: string = ''
  claimed: boolean = false
  options: UpdateOptions = new UpdateOptions()
  error?: string
  profiles: Profile[] = []
  active: string = ''
  yaml: string = ''
  ruleText: string = ''
  source: string = ''
  groups: Group[] = []
  rows: string[] = []
  connections: Flow[] = []
  delay: number = 0
}

interface Request {
  action: string
  group: string
  value: string
  source: string
  options?: UpdateOptions
}

export async function call(dir: string, action: string, group: string = '', value: string = '',
  source: string = '', fd: number = -1, options?: UpdateOptions): Promise<Result> {
  const request: Request = { action, group, value, source, options }
  const result = JSON.parse(await verge.invoke(dir, JSON.stringify(request), fd)) as Result
  if (result.error) {
    throw new Error(result.error)
  }
  return result
}

export function vpnWant(): Want {
  const bundle = bundleManager.getBundleInfoForSelfSync(bundleManager.BundleFlag.GET_BUNDLE_INFO_DEFAULT)
  return { bundleName: bundle.name, abilityName: 'VergeVpn' }
}

export function mark(dir: string, value: string): boolean {
  try {
    const file = fs.openSync(dir + '/session.tmp', fs.OpenMode.CREATE | fs.OpenMode.TRUNC | fs.OpenMode.WRITE_ONLY)
    try {
      fs.writeSync(file.fd, value)
    } finally {
      fs.closeSync(file)
    }
    fs.renameSync(dir + '/session.tmp', dir + '/session')
    return true
  } catch {
    return false
  }
}

export function session(dir: string): string {
  try {
    return fs.readTextSync(dir + '/session')
  } catch {
    return 'unavailable'
  }
}

export async function stopVpn(): Promise<void> {
  try {
    await vpnExtension.stopVpnExtensionAbility(vpnWant())
  } catch {
    throw new Error('VPN shutdown failed')
  }
}
