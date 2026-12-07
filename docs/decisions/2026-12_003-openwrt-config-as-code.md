---
status: accepted
date: 2026-12-07
decision-makers:
  - Stéphane Klein
ai-assistants:
  - DeepSeek V4.1 Flash (OpenCode Go)
discussion: OpenCode session on 2026-12-07
---

# ADR 003 — OpenWrt configuration as code with UCI files and shell scripts

## Context and Problem Statement

The homelab access point is a Xiaomi Mi Router 4A Gigabit Edition. It runs
OpenWrt 22.03.2, which is end of life. Its configuration lives only in
`/etc/config` on the device. The repository has no copy, no diff, and no tested
upgrade procedure.

The 5 GHz radio uses the MT76x2E chip. It crashes under load with `MCU message
... timed out` and `Hardware restart was requested` (OpenWrt issue 8984). The
upgrade to a supported release is needed for security and for a newer driver.
The upgrade must be reproducible, and a bad configuration must not leave the AP
unreachable.

The repository already uses:
- one self-contained directory per host or application;
- `mise` tasks;
- `fnox` with Gopass for secrets;
- bash scripts and templates for provisioning.

## Decision Drivers

- Keep the AP configuration in git and review every change as a diff.
- Keep the Wi-Fi passphrases in Gopass, never in git.
- Do not add a runtime to the AP. The device has 16 MB of flash, 128 MB of RAM,
  and no Python.
- Follow the existing host provisioning style.
- Make the upgrade repeatable and keep a rollback path.
- Detect a configuration that breaks the network and restore the previous one.

## Considered Options

- Option 1: keep the configuration on the device and document the upgrade.
- Option 2: manage the device with Ansible.
- Option 3: manage the device with an OpenTofu provider.
- Option 4: keep the UCI files in git and apply them with bash scripts.

## Decision Outcome

Chosen option: "Option 4 — UCI files in git and bash scripts".

The `openwrt-ap/` directory contains the managed `/etc/config` files, a
`wireless.j2` template for the two Wi-Fi keys, `fnox.toml`, `mise.toml`, and
seven scripts: `collect`, `apply`, `backup`, `verify`, `upgrade`, `rollback`,
and the shared `lib.sh`.

`apply` copies the current `/etc/config` to `/tmp`, installs the new files,
starts a 5-minute restore guard, reloads the network and Wi-Fi, and runs
`verify`. If `verify` fails, the guard restores the old files and reboots.

The upgrade uses the official `squashfs-sysupgrade.bin` image. It keeps the
current configuration, then the operator runs `apply` to enforce the repository
files. A failed flash and a failed configuration change are two separate
events.

### Consequences

- Good, because every configuration change is a reviewable diff.
- Good, because the passphrases stay in Gopass and never enter git.
- Good, because the scripts use the existing SSH key and need no agent on the
  AP.
- Good, because `backup`, `upgrade` and `rollback` are repeatable.
- Good, because the restore guard protects a remote AP from a bad network file.
- Bad, because there is no state file and no automatic reconciliation. A change
  applies only when someone runs `apply`.
- Bad, because the scripts do not validate the UCI syntax before the reload.
  The diff and `verify` are the safety net.
- Bad, because the 2.4 GHz passphrase needs its own Gopass entry.

## Pros and Cons of the Options

### Option 1 — keep the configuration on the device

- Good, because it changes nothing today.
- Bad, because the configuration is not in git and has no review.
- Bad, because the upgrade stays a manual procedure with no tested rollback.

### Option 2 — Ansible

- Good, because it is a standard configuration management tool.
- Bad, because OpenWrt has no Python by default. The `uci` module needs Python,
  so the playbook would use `raw` commands and lose idempotence.
- Bad, because it adds a new tool to the repository for one device.

### Option 3 — OpenTofu provider

- Good, because the repository already uses OpenTofu for Netbird and Scaleway.
- Bad, because it adds a state file for a single access point.
- Bad, because the OpenWrt providers are small projects with a limited
  resource surface.
- Bad, because the Wi-Fi passphrase would appear in the state.

### Option 4 — UCI files and bash scripts

- Good, because UCI files are already declarative and easy to diff.
- Good, because bash and SSH are already available on the workstation.
- Good, because `fnox` injects the secrets without writing them to disk.
- Bad, because the scripts are custom code that must be maintained.
- Bad, because `apply` is not idempotent by itself; the diff shows whether a
  change is needed.

## More Information

- [OpenWrt upgrade runbook](../runbooks/openwrt-upgrade.md)
- [OpenWrt access point README](../../openwrt-ap/README.md)
- [OpenWrt issue 8984 — MT76x2E restarts](https://github.com/openwrt/openwrt/issues/8984)
- [OpenWrt sysupgrade documentation](https://openwrt.org/docs/guide-user/installation/sysupgrade.backsupport)
