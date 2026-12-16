<!-- Copyright (C) 2026 Cerostep -->

# HomeProxy-Plus

HomeProxy-Plus is an independent LuCI package based on the
[ImmortalWrt HomeProxy](https://github.com/immortalwrt/homeproxy) source. It
targets OpenWrt and ImmortalWrt and bundles the verified OpenWrt `sing-box`
binary from the upstream GitHub release.

The package has its own UCI configuration (`homeproxy_plus`), init service,
LuCI/RPC identifiers, runtime directory, DNSMasq include, and firewall
identifiers. It does not replace or import an existing HomeProxy installation.
Package installation and upgrades migrate only the HomeProxy-Plus UCI
configuration.

## Quick start

### Requirements

- OpenWrt or ImmortalWrt 24.10 or later.
- One of the supported package architectures: `aarch64_generic`,
  `i386_pentium4`, or `x86_64`.
- LuCI access with administrator privileges.

HomeProxy-Plus bundles its verified `sing-box` binary. Do not install a
separate sing-box package for this application. Other runtime dependencies
are declared by the package and must be available from the device's configured
package feeds.

### Install a release

The latest stable release is **v0.1.6**. Open the
[HomeProxy-Plus Releases](https://github.com/Cerostep/homeproxy-plus/releases/latest)
page and download the asset for the package manager and architecture used by
your device:

| Device | Package |
| --- | --- |
| OpenWrt 25.12 or newer | `luci-app-homeproxy-plus_0.1.6_<architecture>.apk` |
| OpenWrt/ImmortalWrt 24.10 and later using `opkg` | `luci-app-homeproxy-plus_0.1.6_<architecture>.ipk` |

The supported architecture values are `aarch64_generic`, `i386_pentium4`, and
`x86_64`.

1. On the router, run `apk --print-arch` for APK systems or check the
   architecture shown by **System > Software** on opkg systems.
2. In LuCI, open **System > Software** and use its local package upload/install
   function to install the matching downloaded package. For verified
   installation, use the signed APK procedure or signed opkg feed below rather
   than installing an IPK file directly.
3. If installation reports missing dependencies, update the device's package
   lists and retry the installation from the configured OpenWrt/ImmortalWrt
   feeds. Do not install a separate sing-box package or replace the bundled
   binary.
4. Open **Services > HomeProxy-Plus**. The package can coexist with the
   original HomeProxy; keep the two applications' settings separate.

#### Install a signed APK on OpenWrt 25.12+

OpenWrt 25.12 and newer reject APK packages that are not signed by a trusted
key. Download both the architecture-specific APK and the release's
`homeproxy-plus-apk.pem` public key, then install the key:

```sh
APK_VERSION='0.1.6'
APK_ARCH="$(apk --print-arch)"
APK_URL='https://github.com/Cerostep/homeproxy-plus/releases/latest/download'
APK_FILE="luci-app-homeproxy-plus_${APK_VERSION}_${APK_ARCH}.apk"

curl -fsSLo /etc/apk/keys/homeproxy-plus-apk.pem \
  "$APK_URL/homeproxy-plus-apk.pem"
test "$(sha256sum /etc/apk/keys/homeproxy-plus-apk.pem | cut -d' ' -f1)" = \
  '7c4dc851dce7bf5c44796e8b87067c48c4563b4f06800760b25ccb6a8fdcf2be'
curl -fsSLo "/tmp/$APK_FILE" "$APK_URL/$APK_FILE"

apk --repositories-file /dev/null --no-network verify "/tmp/$APK_FILE"
apk update
apk add "/tmp/$APK_FILE"
```

`apk verify` must report the package as `OK`. The final `apk add` command keeps
network access enabled so apk can install dependencies from the device's
configured OpenWrt repositories. Do not use `--allow-untrusted` for release
packages.

Normal `apk add --upgrade` or `apk add --force-reinstall` operations preserve
the modified HomeProxy-Plus UCI file and user-managed `certs/`, `ruleset/`,
`direct_list.txt`, and `proxy_list.txt` data. `apk del luci-app-homeproxy-plus`
also preserves those files, while removing package-owned files and orphaned
dependencies that are no longer required. Do not add `--purge` unless
discarding the modified configuration is intended.

When a new stable release is published, update `APK_VERSION` to the version in
that release's asset filename. Only use this fixed key checksum while installing
v0.1.6; check the latest release instructions if the signing key changes.

#### Install from the signed opkg feed

On `opkg`-based systems, you can install and update HomeProxy-Plus directly
from its signed package feed. First add the trusted public key, then configure
the feed and install the package:

```sh
curl -fsSLo /tmp/homeproxy-plus-feed.pub \
  https://github.com/Cerostep/homeproxy-plus/releases/latest/download/homeproxy-plus-feed.pub
test "$(usign -F -p /tmp/homeproxy-plus-feed.pub)" = 'a776627ae8fe95d2'
opkg-key add /tmp/homeproxy-plus-feed.pub
grep -q '^src/gz homeproxy_plus ' /etc/opkg/customfeeds.conf ||
  echo 'src/gz homeproxy_plus https://github.com/Cerostep/homeproxy-plus/releases/latest/download' >> /etc/opkg/customfeeds.conf
opkg update
opkg install luci-app-homeproxy-plus
```

The feed is signed with `usign`; do not disable package signature verification.
It is available after a release publishes the signed feed index. See
[IPK software feed](./doc/package-feed.md) for details.

If direct access to GitHub is restricted, use the GH-Proxy URLs instead:

```sh
curl -fsSLo /tmp/homeproxy-plus-feed.pub \
  https://gh-proxy.org/https://github.com/Cerostep/homeproxy-plus/releases/latest/download/homeproxy-plus-feed.pub
test "$(usign -F -p /tmp/homeproxy-plus-feed.pub)" = 'a776627ae8fe95d2'
opkg-key add /tmp/homeproxy-plus-feed.pub
grep -q '^src/gz homeproxy_plus ' /etc/opkg/customfeeds.conf ||
  echo 'src/gz homeproxy_plus https://gh-proxy.org/https://github.com/Cerostep/homeproxy-plus/releases/latest/download' >> /etc/opkg/customfeeds.conf
opkg update
opkg install luci-app-homeproxy-plus
```

The proxy changes only the download route. The feed signature is still checked
against the pinned public-key fingerprint.

### Configure the client

1. In **Node Settings**, either add a node manually, import supported share
   links, or open **Subscriptions** and add one or more subscription URLs.
2. If you added subscriptions, save the subscription settings, then click
   **Update nodes from subscriptions**.
3. Open **Client Settings > Routing Settings** and select a node in **Main
   node**. The default routing mode is **Bypass mainland China**; choose a
   different mode if it better matches your network policy.
   If you select **Custom routing**, configure **Default outbound** in the
   custom routing settings instead.
4. Click **Save & Apply**. The client starts when a main node is selected.
   The initial configuration uses ports `5430`-`5433` and the TUN device name
   `singtunp0`; do not assign conflicting resources to another service.
5. On **Client Settings**, check **Service Status**. Then verify connectivity
   from a LAN device. The separate **Service Status** page's connection checks
   test the router's own connectivity and are not a substitute for testing
   client traffic through the proxy.

To run a server instead, add and enable a server entry in **Server Settings**,
configure its listen port and credentials, then save and apply. Ensure the
port is permitted by your firewall and reachable from the intended clients.

### Troubleshooting

- If the client does not start, confirm that a **Main node** is selected and
  check **Client Settings > Service Status** and the HomeProxy-Plus service
  log at `/var/run/homeproxy_plus/homeproxy_plus.log`.
- Check the sing-box client log at `/var/run/homeproxy_plus/sing-box-c.log`
  for configuration or connection errors. Do not post logs containing
  subscription URLs, credentials, private keys, or other secrets.
- For support, include the OpenWrt/ImmortalWrt version, package version,
  device architecture, and relevant redacted error messages.

## Interface overview

### Routing Settings

Configure routing, proxy mode, DNS, and access control using the client tabs.
Available options depend on the selected routing mode.

![Routing Settings in custom routing mode](./doc/images/main.png)

### Node Settings

Add nodes, import share links, or manage subscriptions. The **Latency** column
periodically shows TCP connection time to each node, or `Timeout`, `Failed`,
or `N/A`. It does not measure proxy traffic or verify the proxy protocol.

![Node Settings with latency results](./doc/images/node.png)

### Server Settings

Manage servers and view their status. **Active** means a matching local
listener was found; **Stopped** means it was not found or the server is
disabled. **Probe unavailable** indicates that the status could not be checked.
This does not confirm external reachability or authentication.

![Server Settings with listener status](./doc/images/server.png)

## Build

Build standalone packages with the tools used by the GitHub workflow (`curl`,
`jq`, `po2lmo`, and `ipkg-build` for IPK or `apk` for APK). Resource updates
use the public GitHub API and do not require authentication:

```sh
bash .github/build.sh ipk snapshot x86_64
bash .github/build.sh apk snapshot x86_64
```

Replace `x86_64` with the target package architecture. Output files are placed
in `.github/`.

The GitHub workflow builds architecture-specific IPK and APK artifacts for
`aarch64_generic` (arm64 generic), `i386_pentium4` (32-bit x86), and `x86_64`.
It downloads the pinned
sing-box 1.14.9 OpenWrt package during the build, verifies its SHA-256 against
the upstream GitHub release digest, and bundles its binary. No sing-box
download is performed on the device. Other runtime dependencies are resolved
by the target OpenWrt/ImmortalWrt feed, including `curl` for the LuCI
connection checks.

For an Alpha pre-release, create and publish a tag matching
`v<PKG_VERSION>-alpha.<N>` (for example, `v0.1.0-alpha.1`) as a GitHub
pre-release. The release workflow uses the tag to version both package
formats, with package-manager-specific pre-release ordering. The tag's base
version must match the value in the repository root [`version`](./version) file.

See [arch.md](./arch.md) for the binding implementation constraints, AI coding
tool instructions, and validation requirements.

## License and upstream

The code is licensed under GPL-2.0-only. Copyright notices from the upstream
project are retained in the files derived from it.
