<!-- Copyright (C) 2026 Cerostep -->

# HomeProxy-Plus Project Contract

Binding architecture, safety, implementation, and validation contract for all human and AI contributors. **MUST**, **MUST NOT**, and **ONLY** are binding; if a task conflicts with this document, stop and ask the maintainer to decide.

## 1. Workflow & Delivery Gate

1. **Read before changing.** Read the relevant code, callers, config formats, and tests first. Reuse existing repository patterns; do not infer codebase state from this document alone.
2. **Stay in scope.** Edit only files required by the task. Do not opportunistically rename, reformat, or refactor unrelated code. Fix an adjacent defect only if it makes the change incorrect or unsafe.
3. **Protect existing work.** Check the worktree diff before and after changes. Never overwrite, delete, or revert unrelated edits.
4. **Verify and report honestly.** Define an observable acceptance criterion before editing and prefer the smallest test covering it. Report actual command outputs, failures, unrun checks, and remaining risks. Never fabricate results, swallow errors, return false success, or downgrade failures to warnings.
5. **Deliver clean changes.** Confirm the final diff has no secrets, temp files, unintended generated files, or unrelated edits. Summarize changes, validation results, and uncovered limitations (e.g., device behavior, coexistence, recovery, or performance that static checks cannot prove).
6. **No unauthorized actions.** Unless explicitly asked, do not commit, push, publish, install/upgrade on a device, or touch real router network state.

## 2. Project Invariants

### 2.1 OpenWrt Integration & Isolation

- Follow native OpenWrt / ImmortalWrt conventions (LuCI, UCI, ucode, procd, fw4, opkg/apk). Do not introduce unrelated runtimes, service managers, or persistent databases.
- Keep the `homeproxy_plus` namespace independent: package name `luci-app-homeproxy-plus`, default ports `5330–5333`, TUN device `singtunp0`, marks/tables `103–105`, and dedicated UCI, service, LuCI menu, RPCD/ACL, procd, log, temp, dnsmasq, fw4, nftables, and resource identifiers.
- **No default coexistence with original HomeProxy:** because default ports `5330–5333` match upstream defaults, HomeProxy-Plus and the original HomeProxy MUST NOT be assumed to coexist or run simultaneously. Even so, upgrades, migrations, uninstall, service stop, and error recovery MUST operate ONLY on `homeproxy_plus`-owned resources and MUST NOT read, import, delete, or modify original HomeProxy config or state.
- When changing defaults, update configuration, migration logic, directly relevant docs (excluding `README.md`), and tests together.

### 2.2 sing-box Supply & Compatibility

- At build time, bundle the verified official OpenWrt `sing-box` release binary (pinned version, target architecture, SHA-256 check) for `aarch64_generic`, `i386_pentium4`, and `x86_64`. MUST NOT download, replace, or auto-upgrade `sing-box` on the device; other runtime dependencies come from system feeds.
- Centralize version, build tags, capability detection, and compatibility policy in `root/etc/homeproxy_plus/lib/singbox_compat.uc`. LuCI, RPC, subscriptions, and config generators MUST NOT maintain separate version branches or guess capabilities.
- Enable on-device support ONLY for verified stable versions listed in `root/etc/homeproxy_plus/lib/singbox-versions.json`. Alpha, Beta, RC, unknown versions, unknown tags, or failed detection MUST fail/notify safely and MUST NOT assume all features are available.
- New stable release discovery MAY ONLY test or propose a candidate (pinned version, verified integrity, representative configs + `sing-box check` across minimum, current, and candidate); never expand the support list automatically.
- Adaptations MUST be based on official migration docs (https://sing-box.sagernet.org/migration/) and the target version's config reference, cite the migration entry, and pass `sing-box check` on that exact version.

### 2.3 Configuration, UCI & Subscriptions

- UCI is the single persistent source of user config; do not introduce a duplicate long-term config database.
- Define the shared node boundary in `root/etc/homeproxy_plus/lib/node_model.uc`. Parsers, validators, and outbound converters must not invent incompatible structures.
- Stable node IDs MUST NOT depend on display names, subscription order, or mutable fields. Renaming, reordering, or partial parse failure must not lose user selections or valid nodes.
- Validate protocol-specific fields and separate credentials from metadata. Never expose subscription URLs, credentials, auth info, or private keys in logs, errors, snapshots, or responses. Handling of unknown UCI fields (retain, warn, or reject) must be explicit and tested; never silently discard user data.
- On subscription fetch failure, empty/malformed content, or partially invalid nodes, preserve the existing valid config; persist only parsed and validated results.
- Assemble sing-box JSON ONLY in client/server generators and `singbox_compat.uc`. UI, RPC, and subscription code must not concatenate or maintain outbound JSON.

### 2.4 Lifecycle & Network Safety

- Validate external input before side effects; errors must identify a locatable field, path, or redacted validation summary.
- Write new configs to temp files, fully validate, then atomically replace active configs. Reloads MUST prepare and validate the full new state before switching; on failure, preserve or restore the previous valid config/running instance and explicitly report recovery status (never return fake success).
- Retain `procd` for process management. Start, stop, reload, and recovery must be repeatable without accumulating duplicate rules, processes, or temp state.
- Firewall, routing, TUN, dnsmasq, and file changes MUST have verifiable Plus ownership. Clean up ONLY owned resources; MUST NOT use global flushes, full resets, or broad matching. Log or return failures in fw4, dnsmasq, routing, or recovery explicitly.

## 3. Change Rules

- Fix data correctness, isolation, failure recovery, and compatibility before adding features. Prefer incremental refactoring; do not rewrite upstream logic wholesale or change UCI semantics unless requested.
- Split out a new module only with a clear reuse boundary, interface, and tests. Propagate errors without broad catches or silent defaults; keep types, boundaries, and serialization explicit; align UI/RPC capability notices, validation, and save behavior; back performance optimizations with reproducible measurements.
- **LuCI stability for compatibility work:** implement sing-box compatibility changes (deprecated fields, migrated syntax, version adaptation) ONLY in `singbox_compat.uc` and client/server generators; MUST NOT modify `htdocs/` or translations unless exposing an explicitly chosen new user-facing feature. Migrations, tests, fixtures, and directly relevant docs (excluding `README.md`) may be updated.
- **Docs & README scope:** when changing config formats, defaults, install paths, supported versions, or user-visible behavior, update related migrations, tests, and directly relevant docs (excluding `README.md`). **MUST NOT update or modify `README.md`** unless the user explicitly requests updating `README.md`; if a change makes `README.md` outdated, note it in the final response instead.
- **Copyright (mandatory):** new original files MUST include `Copyright (C) <year> Cerostep`. When editing existing files, add a Cerostep notice while retaining all existing upstream/third-party copyright and license notices (never claim exclusive ownership of upstream content).
- Do not add dependencies without requirement-based justification. Install/restore dependencies only when a manifest changes or validation reports them missing.

## 4. Validation Matrix

| Change area | Minimum validation |
| --- | --- |
| Package identity, paths, UCI, install/uninstall, migration | Run `sh tests/package_identity.sh`; verify Plus namespace and no-touch boundary for original HomeProxy. If `sing-box` changes, verify arch, SHA-256, and packaged `/usr/bin/sing-box`. |
| sing-box capabilities, field mappings, client/server JSON | Run config-generation/unit tests and `sing-box check` for every affected supported version (plus matrix CI when applicable). |
| Subscriptions, node models, UCI mappings | Cover valid, malformed, empty, and partial-failure inputs; stable IDs; renaming; interrupted updates; and credential redaction. |
| init, procd, firewall, routing, TUN, dnsmasq | Cover repeated start/stop/reload, failure recovery, and owned-resource cleanup. Mark untestable device behavior as unverified. |
| LuCI / RPC | Cover success, error, and unsupported-capability paths. Include baseline data for performance changes. |
| Docs only | Verify content against current code, commands, and paths; unrelated builds are not required. |

**AI tool integration:** repository entry points (`AGENTS.md`, `CLAUDE.md`, `.github/copilot-instructions.md`, and any other tool entry point) MUST ONLY reference this file and MUST NOT duplicate its rules.
