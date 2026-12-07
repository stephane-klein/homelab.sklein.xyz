# Operations log

Chronological log of one-off operational actions on the homelab that are not
visible in git history (they happen on servers/cluster). Append-only: add a row,
never edit past rows.

| Date | Action | Context / Why | Result | Ref |
|------|--------|---------------------|----------|-----|
| 2026-08-19 | Enabled k3s secrets encryption at rest | Secrets were stored plaintext in the SQLite datastore | Success — status `Enabled`, `reencrypt_finished` | runbooks/enable-secrets-encryption.md |
| 2026-12-07 | Upgraded the Xiaomi access point from OpenWrt 22.03.2 to 25.12.6 | 22.03.2 was end of life and the 5 GHz MT76x2E radio crashed under load | Success — 25.12.6, repository config applied, `verify` passed, both SSIDs up; 5 GHz load test pending | runbooks/openwrt-upgrade.md |
