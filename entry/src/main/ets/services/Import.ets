import { util } from '@kit.ArkTS'
import { BusinessError } from '@kit.BasicServicesKit'
import { connection, http } from '@kit.NetworkKit'
import { fileIo as fs, picker } from '@kit.CoreFileKit'
import { call, Result, UpdateOptions } from './Core'

const fileLimit = 4 * 1024 * 1024
const subscriptionLimit = 8 * 1024 * 1024

interface RedirectHeaders {
  location?: string
  Location?: string
}

async function download(url: string, system: boolean): Promise<Result> {
  const result = new Result()
  const client = http.createHttp()
  try {
    if (system && !(await connection.getDefaultHttpProxy()).host) {
      throw new Error('No system proxy')
    }
    client.on('headersReceive', (headers: Object) => {
      const fields = headers as RedirectHeaders
      result.redirect = fields.location ?? fields.Location ?? ''
    })
    const response = await client.request(url, {
      header: { 'User-Agent': 'clash-verge/v2.6.0-rc' },
      method: http.RequestMethod.GET,
      expectDataType: http.HttpDataType.STRING,
      maxLimit: subscriptionLimit,
      maxRedirects: 0,
      usingCache: false,
      usingProxy: system,
      connectTimeout: 8000,
      readTimeout: 15000
    })
    if ([301, 302, 303, 307, 308].includes(response.responseCode) && result.redirect) {
      return result
    }
    if (response.responseCode !== 200) {
      throw new Error('HTTP ' + response.responseCode)
    }
    result.redirect = ''
    result.yaml = (response.result as string).trim()
    return result
  } catch (e) {
    if ((e as BusinessError).code === 2300047 && result.redirect) {
      return result
    }
    const message = (e as Error).message
    if (/^HTTP [0-9]{3}$/.test(message) || message === 'No system proxy') {
      throw new Error(message)
    }
    throw new Error('Network ' + ((e as BusinessError).code ?? 0))
  } finally {
    client.destroy()
  }
}

type ConfirmHost = (host: string) => Promise<boolean>

async function follow(dir: string, source: string, route: string, hosts: string[],
  confirm?: ConfirmHost): Promise<string> {
  let address = source
  const visited: string[] = []
  while (visited.length <= 10) {
    visited.push(address)
    const response = route === 'core' ? await call(dir, 'fetch', '', '', address) :
      await download(address, route === 'system')
    if (!response.redirect) {
      return response.yaml
    }
    const target = await call(dir, 'redirect', '', response.redirect, address)
    if (visited.includes(target.source) || visited.length > 10) {
      throw new Error('Redirect blocked')
    }
    if (!hosts.includes(target.host)) {
      if (!confirm || !(await confirm(target.host))) {
        throw new Error('Redirect blocked')
      }
      hosts.push(target.host)
    }
    address = target.source
  }
  throw new Error('Redirect blocked')
}

export async function refresh(dir: string, name: string, url: string, options: UpdateOptions,
  forceCore: boolean = false, confirm?: ConfirmHost): Promise<Result> {
  if (!/^https:\/\/[^\s\/@?#]+(?:[\/?][^\s#]*)?$/.test(url) || url.length > 8192) {
    throw new Error('Invalid address')
  }
  const hosts: string[] = options.trustedHosts ?? []
  let reason = 'Download failed'
  const failures: string[] = []
  const routes: string[] = forceCore ? ['core'] : ['direct', 'core', 'system']
  for (const route of routes) {
    let data: string
    try {
      data = await follow(dir, url, route, hosts, confirm)
      await call(dir, 'check', '', data)
    } catch (e) {
      const message = (e as Error).message
      if (message === 'Redirect blocked') {
        throw new Error(message)
      }
      if (/^(HTTP [0-9]{3}|Network [0-9]+|Core [a-z ]+)$/.test(message)) {
        failures.push(message)
      }
      if (message === 'Invalid subscription' || message === 'HTTP 401' || message === 'HTTP 403') {
        reason = message
      }
      continue
    }
    options.trustedHosts = hosts
    options.route = route
    return call(dir, 'commit', name, data, url, -1, options)
  }
  if (reason === 'Download failed' && failures.length > 0) {
    throw new Error('Attempts ' + failures.join(' · '))
  }
  throw new Error(reason)
}

export async function updateDue(dir: string): Promise<void> {
  const library = await call(dir, 'library')
  for (const profile of library.profiles) {
    if (!profile.due) {
      continue
    }
    try {
      const options = new UpdateOptions()
      options.revision = profile.revision
      const task = await call(dir, 'claim', profile.name, '', '', -1, options)
      if (task.claimed) {
        await refresh(dir, profile.name, task.source, task.options)
      }
    } catch {
      // The persisted attempt delays the next automatic retry without blocking manual refreshes.
    }
  }
}

export async function openYaml(): Promise<string> {
  const files = await new picker.DocumentViewPicker().select({ maxSelectNumber: 1 })
  if (files.length === 0) {
    return ''
  }
  try {
    const file = await fs.open(files[0], fs.OpenMode.READ_ONLY)
    try {
      const info = await fs.stat(file.fd)
      if (info.size > fileLimit) {
        throw new Error('Profile too large')
      }
      const buffer = new ArrayBuffer(info.size)
      const count = await fs.read(file.fd, buffer)
      if (count !== info.size) {
        throw new Error('Incomplete profile')
      }
      return util.TextDecoder.create('utf-8').decodeToString(new Uint8Array(buffer, 0, count))
    } finally {
      await fs.close(file)
    }
  } catch {
    throw new Error('Cannot read profile')
  }
}
