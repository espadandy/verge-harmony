# Verge for HarmonyOS

This standalone ArkTS / ArkUI project targets HarmonyOS 7.0.0 (API 26.0.0) on
ARM64 phones. It embeds Mihomo v1.19.35 through a Go shared library and a
Node-API bridge. It does not need a desktop controller.

## Build and run

The command-line build below is for macOS. Install DevEco Studio with the
HarmonyOS 26.0.0 SDK and its native toolchain, and install Go 1.26 on your
PATH. The first build needs network access for the Go dependencies.

```sh
git clone https://github.com/espadandy/verge-harmony.git
cd verge-harmony
./scripts/build.sh
```

The script copies the unsigned sample profile on first run, compiles the
ARM64 core, and builds the HAP. Set `DEVECO_HOME` if DevEco Studio is outside
`/Applications/DevEco-Studio.app/Contents`. Use `./scripts/core.sh` to rebuild
the native library before another IDE build after changing Go or C sources.

For device installation, open the project in DevEco Studio. Enable developer
mode and USB debugging on an ARM64 phone running HarmonyOS 7.0.0, connect it
via USB, and authorize the connection. Under **File → Project Structure →
Project → Signing Configs**, enable automatic signing with your own Huawei
developer account. Select the connected phone and run **entry**. If your
account requires a unique bundle ID, set it in `AppScope/app.json5` before
signing. The VPN uses the installed app's bundle ID at runtime.

The unsigned HAP is generated under `entry/build/default/outputs/default/`.
Build profiles with signing credentials, certificates, and generated binaries
stay local.

## First connection

Start with the built-in **直连测试** profile. Tap **连接** and grant VPN
permission. This routes IPv4 through the local core with a single
`MATCH,DIRECT` rule. DNS uses 223.5.5.5 and 119.29.29.29. Generate traffic
in another app, then open **活动** to inspect connections, rules and recent
logs. Tap **断开** to release the VPN.

Fresh installs include only the direct profile. To proxy traffic, import your
own Mihomo configuration. Use **配置 → 添加配置** to paste YAML, pick a UTF-8 file, or add an HTTPS
subscription returning up to 4 MiB of Mihomo YAML. Online subscriptions can
also be added while connected. Base64 node lists are unsupported.
The app ships without GeoIP or GeoSite data. Some providers and geographic
rules may require network access at startup.

The Mihomo core ships with the app. Subscription data comes from your
provider. If the phone cannot reach its subscription URL, use **从文件读取**
to import an existing YAML file containing working nodes, then connect and
add the online subscription. The file can be transferred offline from another
device. A fresh install requires a reachable subscription or a configuration
with working nodes to establish a proxy connection.

Use **关联订阅** on an existing local profile to refresh only its inline nodes
and group membership. Group names must match. Local DNS, routing rules and the
order of surviving manual choices are preserved. For a full remote profile,
use **添加在线订阅** instead. Refreshing a saved profile leaves the selection
unchanged. Reconnect to apply changes to a running VPN.

Open **配置 → 个人规则** on a profile to edit its local rule list. Use
`prepend`, `append` and `delete` as YAML lists of complete rules. Supported
matches are `DOMAIN`, `DOMAIN-SUFFIX` and `DOMAIN-KEYWORD` with a `DIRECT`
or `REJECT` target. Put priority matches in `prepend` so they run before any
catch-all rule. Save and reconnect in rule mode. The list survives subscription
updates and stays separate from the downloaded YAML. Clear the editor and
save to return to the original rules.

**立即更新** tries a direct connection, then the running Mihomo core, then
the system HTTP proxy if one is configured. **通过代理更新** uses only the
running core. It uses the first selector group when available and otherwise
follows the profile rules. TLS verification stays enabled.

Each download route accepts up to ten HTTPS redirects. A manual refresh asks
before contacting a new redirect host. Check the hostname and port against
your provider before approving. The app remembers approvals for that
subscription after saving a successful refresh. Automatic updates stop on
unapproved hosts. Edit and save the subscription again to reset approvals.

With daily refresh enabled, the foreground app or running VPN checks for
overdue updates. A failed scheduled attempt leaves the saved profile intact
and allows a retry after one hour. If both processes stop, the next launch
checks for overdue work. While disconnected, **恢复上一版** restores the
previous YAML and pauses automatic updates. **解除关联** removes the saved
URL and keeps the current YAML.

**代理** lists groups and supports node selection where the group permits it.
Use **测速** for a single member or **全组测速** for all members of the
selected group, including those outside the current search or page. Each
test makes an HTTPS request through the member to
`connectivitycheck.platform.hicloud.com/generate_204`. Mode changes apply
to the running session. The next connection uses the profile's mode.

## Folding and window size

The root view measures available width in vp on resize. Below 600 vp it uses
bottom navigation and one scrolling page. At 600 vp or wider it shows a
persistent connection panel and navigation on the left. The content pane
retains the current page. Rotation and split screen use the same rule.
The layout uses the available viewport width in both orientations.

## Network and storage boundaries

- The VPN extension prepares Mihomo before requesting a nonblocking virtual
  interface. It excludes the Verge bundle from VPN routing and passes the
  interface descriptor to gVisor. Only IPv4 is routed. Do not rely on this
  build to capture IPv6 traffic or to block traffic after disconnect.
- A Unix socket under the app files directory connects the UI to the
  extension. The core disables imported desktop listeners and automatic
  route manipulation. No TCP control port is exposed.
- The sandbox stores profile YAML and subscription URLs in plaintext in
  `profiles.json`. Only import trusted profiles. They can define DNS
  services, outbound endpoints, provider downloads and certificate settings.
  Runtime logs may include hostnames and connection metadata. The UI shows
  up to 120 recent events.
- Desktop-specific integrations, Merge/Script enhancements, WebDAV backup,
  visual rule editing and automatic core upgrades are outside this port.

## Credits

The application icon and project reference come from
[Clash Verge Rev](https://github.com/clash-verge-rev/clash-verge-rev).
[Mihomo](https://github.com/MetaCubeX/mihomo) is pinned in `core/go.mod`.
See [LICENSE](LICENSE) for GPL-3.0 terms.
