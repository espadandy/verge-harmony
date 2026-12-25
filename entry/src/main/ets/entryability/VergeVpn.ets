import { VpnExtensionAbility, vpnExtension } from '@kit.NetworkKit'
import { updateDue } from '../services/Import'
import { BusinessError } from '@kit.BasicServicesKit'
import { call, mark, stopVpn, vpnWant } from '../services/Core'

const tunnel: vpnExtension.VpnConfig = {
  addresses: [{ address: { address: '198.18.0.1', family: 1 }, prefixLength: 30 }],
  routes: [{
    interface: 'vpn-tun',
    destination: { address: { address: '0.0.0.0', family: 1 }, prefixLength: 0 },
    gateway: { address: '0.0.0.0', family: 1 },
    hasGateway: false,
    isDefaultRoute: true
  }],
  mtu: 1500,
  isBlocking: false,
  isIPv4Accepted: true,
  isIPv6Accepted: false,
  dnsAddresses: ['198.18.0.2']
}

export default class VergeVpn extends VpnExtensionAbility {
  private connection?: vpnExtension.VpnConnection
  private timer: number = -1
  private closed: boolean = false
  private dir: string = ''

  onCreate(): void {
    this.dir = this.context.filesDir
    this.connect()
  }

  private async connect(): Promise<void> {
    let stage = 'profile'
    try {
      await call(this.dir, 'prepare')
      if (this.closed) {
        return
      }
      stage = 'vpn'
      const conn = vpnExtension.createVpnConnection(this.context)
      this.connection = conn
      await conn.protectProcessNet()
      if (this.closed) {
        return
      }
      tunnel.blockedApplications = [vpnWant().bundleName!]
      const fd = await conn.create(tunnel)
      if (this.closed) {
        await conn.destroy()
        return
      }
      stage = 'tun'
      await call(this.dir, 'attach', '', '', '', fd)
      if (!this.closed) {
        mark(this.dir, 'online')
        updateDue(this.dir).catch(() => {})
        this.timer = setInterval(() => { updateDue(this.dir).catch(() => {}) }, 60000)
      }
    } catch (e) {
      if (!this.closed) {
        const reason = stage === 'tun' ? (e as Error).message.slice(0, 160) : ((e as BusinessError).code ?? '')
        mark(this.dir, stage + ' ' + reason)
        await this.release()
        await stopVpn().catch(() => {})
      }
    }
  }

  private async release(): Promise<void> {
    this.closed = true
    clearInterval(this.timer)
    const conn = this.connection
    this.connection = undefined
    await call(this.dir, 'stop').catch(() => {})
    if (conn) {
      await conn.destroy().catch(() => {})
    }
  }

  onDestroy(): void {
    if (!this.closed) {
      this.release()
    }
  }
}
