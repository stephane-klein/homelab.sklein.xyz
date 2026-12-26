# CrowdSec

[CrowdSec](https://www.crowdsec.net/) protects the **public** Traefik ingress
(`traefik-public`, IPv6 `::1000` and IPv4 `176.142.86.141`) from malicious
traffic. It runs as a k3s workload in the `crowdsec` namespace
([LAPI](#terminology) + agent) and blocks requests by IP reputation.

## Terminology

- **LAPI** (Local API) — the CrowdSec local API that stores decisions and
  serves bouncers. See [CrowdSec docs](https://docs.crowdsec.net/docs/local_api/intro/).
- **CAPI** (Central API) — the CrowdSec cloud API providing the community
  blocklist and signal sharing. See [CrowdSec docs](https://docs.crowdsec.net/docs/central_api/intro/).

## How it works

- The **agent** (DaemonSet) reads the access logs of the `traefik-public` pod
  (`agent.acquisition` in `values.yaml`).
- The **[LAPI](https://docs.crowdsec.net/docs/local_api/intro/)** analyses those logs and produces IP **decisions** (ban).
- **traefik-public** runs the CrowdSec bouncer as a Traefik **plugin** in
  **stream mode** (decision cache refreshed every 60 s). The middleware is
  attached **globally** to the `websecure` and `websecure4` entrypoints via the
  file provider, so every public request is checked without touching each
  Ingress.

> **Agent registration is patched to be idempotent.** The upstream chart's
> `wait-for-lapi-and-register` init container does a non-idempotent
> `cscli lapi register --machine "$USERNAME"`, which fails (403 "already exist")
> as soon as the machine name is already known to the LAPI (container restart
> within the same pod), leaving the agent stuck in init BackOff. A Helm 4
> post-renderer plugin (`helm-plugins/crowdsec-agent-register`) rewrites that
> command: it reuses the credentials already written in the `crowdsec-config`
> emptyDir (which survives container restarts and node reboots), registers only
> when they are missing, and falls back on a timestamped machine name if the
> name is taken. `scripts/deploy.sh` installs the plugin automatically if missing.
>
> Two traps this patch avoids: `cscli machines delete` talks to the LAPI
> *database*, so it cannot run from an agent pod (a "delete before register"
> one-liner fails silently), and the registration token does not make
> `cscli lapi register` idempotent. Consequence for operators: deleting a machine
> from the LAPI while its pod is alive invalidates the pod credentials; recover
> with `kubectl -n crowdsec delete pod <agent-pod>`, the recreated pod registers
> again. Clean stale machines by naming them explicitly (`cscli machines
> delete ... --ignore-missing`), never with `cscli machines prune --duration`:
> the `blocklist-import` machine never sends heartbeats and would be pruned.

## Deploy

Order matters: CrowdSec first (so we can generate the key), then Traefik.

The agent analyses the **access logs** of `traefik-public`. These are enabled by
`scripts/deploy-traefik-public.sh` (`--accesslog=true --accesslog.format=json`,
written to stdout). Redeploying `traefik-public` restarts the pod and activates
them.

The deploy consumes credentials that the `create-credentials` task creates in
Gopass. Run the task once before the first deploy:

```sh
$ mise run //apps/crowdsec:create-credentials
```

The task applies the Helmfile, waits for the LAPI, then registers the
blocklist machine and bouncer, the alerts exporter machine, and the Traefik
bouncer. It is idempotent. It also provisions the **blocklist-import** CronJob
inputs (see [Blocklist import](#blocklist-import) below).

Then deploy:

```sh
$ mise run //apps/crowdsec:deploy
```

Then deploy/refresh the public Traefik with the bouncer plugin:

```sh
$ mise run deploy-traefik-public
```

## Test

Automated end-to-end test: probes a set of distinct sensitive/404 paths
(`.env`, `.git/HEAD`, …) in a loop, waits for detection (`http-probing` /
`http-sensitive-files`) and for the stream bouncer to apply the ban, verifies
the block (HTTP 403), then removes the decision. The hostname is a required
argument (no hardcoded host):

```sh
$ mise run //apps/crowdsec:test-ban example.com
```

Ban an IP manually and check it is blocked, then unban:

```sh
$ kubectl -n crowdsec exec deploy/crowdsec-lapi -- cscli decisions add --ip <ip> -d 5m
$ curl -6 --resolve whoami.ipv6.ingress.homelab.public.stephane-klein.info:443:<your-ipv6> https://...
# expected: HTTP 403 while banned
$ curl -4 --resolve whoami.ipv6.ingress.homelab.public.stephane-klein.info:443:176.142.86.141 https://...
# expected: HTTP 403 while banned
$ kubectl -n crowdsec exec deploy/crowdsec-lapi -- cscli decisions remove --ip <ip>
```

See also `cscli decisions list` and `cscli bouncers list`.

## Status

Display the current CrowdSec state (registered bouncers, active decisions,
recent alerts, LAPI/stream metrics and Traefik log ingestion):

```sh
$ mise run //apps/crowdsec:status
```

## Visualize blocked IPs in Grafana

A dedicated dashboard, [CrowdSec blocked IPs](https://grafana.sklein.internal/d/crowdsec-blocked-ips),
shows the source IPs that triggered a CrowdSec detection (per-IP table with
scenario, country and last alert time, plus total counters).

How it works:

- A small **exporter** (`crowdsec-alerts-exporter`, `alerts-exporter.yaml`)
  authenticates to the LAPI (dedicated `crowdsec-exporter` machine, credentials
  in gopass `homelab/crowdsec/alerts-exporter/machine-password`) and reads
  `GET /v1/alerts`. It only keeps alerts with a real `source.ip` — the
  blocklist-import aggregate alerts (`source.value="0.0.0.0"`) are skipped — so
  the dashboard shows actual detections, not the external blocklist.
- Metrics exposed on `:9300/metrics`: `crowdsec_alert_last_seen{ip, scenario,
  action, country}` (gauge, last alert timestamp) and `crowdsec_alerts_total`
  (counter). Scraped by **vmagent** (`config/exporters/values.yaml`) into
  **VictoriaMetrics**. The exporter also exposes `crowdsec_feed_ips{feed,
  ip_version}` — the number of entries (IP or CIDR range) each enabled feed
  contains (raw feed size, not the exact imported count; refreshed every 6 h).
- Dashboard JSON: `grafana/dashboards/crowdsec-blocked-ips.json`, pushed with
  `scripts/push-grafana-dashboards.sh`.

Deploy/update the exporter (also run automatically by `scripts/deploy.sh`):

```sh
$ ./apps/crowdsec/scripts/deploy-crowdsec-alerts-exporter.sh
```

Note: the table is empty until the agent detects an attack — that is the point
(it lists the IPs that actually tried to reach the ingress and were banned).

## Blocklist import

The `blocklist-import` **CronJob** runs
[wolffcatskyy/crowdsec-blocklist-import](https://github.com/wolffcatskyy/crowdsec-blocklist-import)
every 6 h. It imports free external threat-intelligence feeds into the LAPI
(in addition to the community blocklist via [CAPI](https://docs.crowdsec.net/docs/central_api/intro/)), which the public Traefik
bouncer then enforces. This avoids the paid console blocklists.

- **Config** (feeds, decision defaults): `blocklist-import.yaml` (ConfigMap `blocklist-import-config`).
- **Credentials**: a LAPI machine + bouncer, registered by
  `mise run //apps/crowdsec:create-credentials` and stored in Gopass via fnox
  (`homelab/crowdsec/blocklist-import/*`), injected via the
  `blocklist-import-credentials` Secret (`_FILE` env, never inline).
- **Feed subset by default**: all major feeds enabled — Spamhaus DROP, abuse.ch,
  Blocklist.de, Emerging Threats, IPsum and FireHOL. The active set stays
  manageable because `MAX_DECISIONS` caps it and the purge-before-import keeps
  the expired-decisions backlog bounded (the backlog, not the active count, is
  what broke the bouncer sync — see [Maintenance](#maintenance)). Tor, scanners,
  StopForumSpam and the other large/aggressive feeds remain disabled. Toggle via
  `ENABLE_*`. `BLOCKLISTS_OPT_IN=true` keeps any new upstream feed disabled
  until it is enabled explicitly.
- **The owner's own IPs are deliberately NOT allowlisted** — a future block
  (e.g. a feed range covering them) is immediately visible instead of silently
  masked. If it happens, remove the decision and run `mise run
  //apps/crowdsec:purge`.
- **`MAX_DECISIONS=80000`** caps the total number of decisions, keeping the LAPI
  SQLite datastore responsive (high enough for IPsum + FireHOL to be actually
  imported; the current active set is ~55k decisions).
- **Safe before enabling for real**: set `DRY_RUN: "true"` in the ConfigMap,
  create a one-off Job and check the logs, then revert.

Check the import status (number of imported decisions + CronJob state):

```sh
$ mise run //apps/crowdsec:blocklist-import:status
```

Force an immediate run of the CronJob (e.g. after changing the feeds) and
watch its logs:

```sh
$ mise run //apps/crowdsec:blocklist-import:run
```

## Maintenance

The LAPI never purges expired decisions from its SQLite database. They
accumulate with each `blocklist-import` run, bloat the DB, and eventually make
the bouncer startup stream scan the whole backlog (see
[crowdsecurity/crowdsec#4613](https://github.com/crowdsecurity/crowdsec/issues/4613)),
which breaks the bouncer sync. With `streamStartupBlock: true` this blocked all
traffic with HTTP 403. The setting is now `false`: the bouncer keeps its last
cache and fails open during a LAPI outage, then refreshes its decisions when the
stream recovers.

**The purge runs automatically before every `blocklist-import` run**: an
initContainer (`blocklist-import.yaml`, ServiceAccount `crowdsec-purge`) deletes
the expired rows via `kubectl exec` into the LAPI pod (the PVC is RWO, so the
purge must run inside the pod). It does not `VACUUM` — that would lock the DB
and disrupt the bouncer sync.

Compact the database file occasionally (frees disk space; the purge-before-import
already keeps the row count bounded):

```sh
$ mise run //apps/crowdsec:purge
```

Run it e.g. monthly or as soon as the DB grows. It only removes decisions whose
expiration (`until`) is already in the past; active decisions are untouched.

## Destroy

> Destructive: wipes LAPI decisions, the bouncer key, and the blocklist-import
> CronJob/ConfigMap/Secret. Requires explicit confirmation before running
> (project safety rule).

```sh
$ mise run //apps/crowdsec:destroy
```

## Dependencies

- Depends on the `traefik-public` release deployed by
  `scripts/deploy-traefik-public.sh` (this script provisions the
  `crowdsec-bouncer-key` secret and the `crowdsec-dynamic` ConfigMap from
  `config/traefik-public/`).
- For direct connections, real client IPs reach Traefik unchanged. IPv6
  connections reach the host directly and IPv4 connections pass through the
  Bbox NAT, which keeps the source IP. No `forwardedHeaders` are needed for
  these connections. For zones proxied through Cloudflare, the origin only
  sees Cloudflare anycast IPs; `scripts/deploy-traefik-public.sh` therefore
  injects the current Cloudflare ranges as trusted forwarded headers at deploy
  time, on both `websecure` and `websecure4` (`forwardedHeaders.trustedIPs`)
  and in the CrowdSec bouncer middleware (`forwardedHeadersTrustedIPs`, same
  ranges), so logs and the bouncer work with the real client IP again.
