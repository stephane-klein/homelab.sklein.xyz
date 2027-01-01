# Kubernetes resource sizing

Operational snapshot of how CPU and memory requests and limits are chosen for
the k3s cluster. Last full audit: 2026-12-21.

## Data source

VictoriaMetrics keeps 14 days of container metrics from cAdvisor and
kube-state-metrics. The audit uses a 5-minute step.

- CPU: `rate(container_cpu_usage_seconds_total[5m])`, aggregated by pod and
  container. Compute P50, P95 and max over the window.
- Memory: `container_memory_working_set_bytes`, aggregated by pod and
  container. Compute P50, P95 and max.
- Throttling: `rate(container_cpu_cfs_throttled_periods_total[5m])` divided by
  `rate(container_cpu_cfs_periods_total[5m])`.
- Restarts and OOM: `kube_pod_container_status_restarts_total` and
  `kube_pod_container_status_last_terminated_reason{reason="OOMKilled"}`.

Pods recreated less than one day before the audit have a short window. Treat
their numbers as provisional. Measure again after one week before lowering
them further.

## Sizing policy

1. Set the CPU request from P95 CPU plus 20 to 30 percent.
2. Use small floors: 10m for agents, exporters and sidecars, 25m for small
   services.
3. Do not set low CPU limits on bursty services. A small limit causes CFS
   throttling even when average CPU use is tiny. Keep existing generous CPU
   limits when they do not throttle.
4. Set the memory request from working set P95 plus 20 percent.
5. Set the memory limit to at least `max(P95 * 1.8, max * 1.3, request *
   1.5)`. Keep generous limits for databases. Raise the limit when max
   memory approaches it or when the pod reports OOMKilled.
6. Give every container a request. Add a memory limit to every workload.
7. Do not size long-running pods from a single `kubectl top` sample.
8. Exclude short-lived CronJob pods from persistent requests. Review their
   peaks separately.

## Changes applied in this repository

All rows use measurements from the 14-day audit unless marked "short
window".

| Workload | Requests before → after | Limits before → after | Evidence |
|---|---|---|---|
| Actual Budget MCP | 50m / 128Mi → 50m / 512Mi | 512Mi → 2Gi | OOMKilled (exit 137) at 512Mi with two budget workers; 572Mi working set with both budgets open (short window) |
| CrowdSec LAPI | 500m / 500Mi → 100m / 256Mi | 500m / 500Mi → no CPU limit, 512Mi | P95 52m / 201Mi, max 71m / 263Mi |
| CrowdSec agent | 500m / 250Mi → 25m / 96Mi | 500m / 250Mi → no CPU limit, 256Mi | P95 1.5m / 67Mi, max 6m / 68Mi |
| CrowdSec alerts exporter | 50m / 64Mi → 10m / 96Mi | 200m / 128Mi → no CPU limit, 128Mi | P95 5m / 58Mi, max 7m / 78Mi |
| Forgejo | 200m / 512Mi → 25m / 160Mi | 2 / 2Gi unchanged | P95 2m / 102Mi |
| Forgejo CNPG | no requests → 25m / 112Mi | no limits → 256Mi | P95 9m / 82Mi, max 52m / 102Mi |
| Invidious | 25m / 256Mi → 50m / 192Mi | 1Gi memory unchanged | P95 26m / 120Mi (short window) |
| Invidious Companion | 50m / 128Mi → 100m / 384Mi | 1Gi → 2Gi | P95 61m / 310Mi, max 409m / 687Mi, 16 OOMKills |
| Invidious CNPG | no requests → 25m / 96Mi | no limits → 256Mi | P95 15m / 75Mi |
| Navidrome | 100m / 256Mi → 25m / 128Mi | 1Gi memory unchanged | P95 13m / 39Mi (short window) |
| Nextcloud | 250m / 512Mi → 50m / 256Mi | 2 / 2Gi unchanged | P95 31m / 183Mi (short window) |
| Nextcloud CNPG | no requests → 25m / 128Mi | no limits → 512Mi | P95 17m / 75Mi (short window) |
| Nextcloud MCP | chart defaults → 50m / 256Mi | chart defaults → 1000m / 1Gi | Provisional; measure after one week |
| Prosody | 50m / 64Mi → 10m / 32Mi | 500m / 256Mi → 500m / 128Mi | P95 below 1m / 8Mi |
| Prosody cert-reloader | 10m / 16Mi unchanged | 50m / 32Mi → no CPU limit, 32Mi | CFS throttling reached 33 percent |
| SearXNG | 100m / 256Mi → 25m / 384Mi | 512Mi → 768Mi | P95 7m / 315Mi, max 17m / 352Mi |
| The Artifact | 200m / 512Mi → 25m / 256Mi | 1536Mi memory unchanged | P95 4m / 204Mi (short window) |
| RustFS | 100m / 128Mi → 25m / 384Mi | 512Mi → 768Mi | P95 3m / 308Mi, max 318Mi |
| The Artifact CNPG | no requests → 25m / 112Mi | no limits → 256Mi | P95 14m / 82Mi, max 66m / 110Mi |
| toggl-pg-mirror | 200m / 256Mi → 10m / 128Mi | 800m / 512Mi unchanged | P95 1m / 81Mi |
| Authelia | no requests → 10m / 96Mi | no limits → 192Mi | P95 below 1m / 68Mi |
| cert-manager controller | no requests → 10m / 64Mi | no limits → 128Mi | P95 1m / 33Mi |
| cert-manager webhook | no requests → 10m / 32Mi | no limits → 64Mi | P95 1m / 18Mi |
| cert-manager cainjector | no requests → 10m / 48Mi | no limits → 96Mi | P95 1m / 32Mi |
| Traefik internal | no requests → 25m / 96Mi | no limits → 192Mi | P95 3m / 52Mi, max 88m / 62Mi |
| Traefik public | no requests → 25m / 128Mi | no limits → 256Mi | P95 4m / 95Mi, max 97m / 112Mi |
| external-dns | no requests → 10m / 96Mi | no limits → 192Mi | P95 below 1m / 73Mi |
| external-secrets | 10m / 32Mi → 10m / 80Mi | 50m / 120Mi → no CPU limit, 160Mi | P95 56Mi |
| external-secrets webhook | 10m / 32Mi → 10m / 48Mi | 50m / 120Mi → no CPU limit, 96Mi | P95 30Mi |
| external-secrets cert-controller | 10m / 32Mi → 10m / 144Mi | 50m / 120Mi → no CPU limit, 256Mi | P95 117Mi, max 118Mi |
| Homepage | no requests → 10m / 176Mi | no limits → 320Mi | P95 below 1m / 139Mi (short window) |
| VictoriaMetrics | 200m / 256Mi → 50m / 512Mi | 500m / 512Mi → no CPU limit, 1Gi | P95 12m / 424Mi, max 485Mi |
| process-exporter | 50m / 64Mi → 20m / 64Mi | 200m / 128Mi → no CPU limit, 128Mi | P95 11m / 33Mi; 86 percent throttled |
| domain-exporter | 50m / 64Mi → 10m / 32Mi | 200m / 128Mi → 200m / 64Mi | P95 below 1m / 15Mi |
| Trivy Operator | no requests → 25m / 128Mi | no limits → no CPU limit, 512Mi | Provisional; measure after one week |
| Trivy Operator scan Job | default 100m / 100Mi → 100m / 256Mi | default 500m / 500Mi → no CPU limit, 1Gi | Provisional; temporary scan Jobs |
| Trivy server | default 200m / 512Mi → 50m / 256Mi | default 1 CPU / 1Gi → no CPU limit, 1Gi | Provisional; measure after one week |
| image-update-exporter | no requests → 10m / 64Mi | no limits → 128Mi | Provisional; measure after one week |
| vmagent | no requests → 50m / 128Mi | no limits → 256Mi | P95 33m / 101Mi (short window) |
| blackbox-exporter | no requests → 10m / 32Mi | no limits → 64Mi | P95 1m / 21Mi |
| kube-state-metrics | no requests → 10m / 48Mi | no limits → 96Mi | P95 1m / 31Mi |
| node-exporter | no requests → 10m / 48Mi | no limits → 96Mi | P95 2m / 28Mi on nuc-i7-gen11 |
| Hindsight API | 500m / 1Gi → 50m / 512Mi | 2 / 4Gi → 2 / 1Gi | P95 16m / 434Mi, max 106m / 435Mi |
| Hindsight control-plane | 250m / 512Mi → 25m / 160Mi | 1 / 2Gi → 1 / 512Mi | P95 5m / 112Mi |
| Hindsight CNPG | no requests → 25m / 304Mi | no limits → 768Mi | P95 11m / 250Mi, max 65m / 343Mi |
| Grafana | no requests → 25m / 160Mi | no limits → 512Mi | P95 4m / 101Mi, max 32m / 289Mi |
| Grafana dashboard sidecar | no requests → 10m / 96Mi | no limits → 160Mi | P95 1m / 74Mi |
| Zigbee2MQTT | 200m / 600Mi → 10m / 128Mi | 200m / 600Mi → no CPU limit, 256Mi | P95 below 1m / 81Mi, max 130Mi |
| Mosquitto | no requests → 10m / 32Mi | no limits → 64Mi | P95 below 1m / 23Mi |
| mqtt-bridge | 50m / 64Mi → 10m / 32Mi | 100m / 128Mi → no CPU limit, 64Mi | P95 below 1m / 23Mi |
| SvelteKit playground | 50m / 64Mi → 10m / 64Mi | 200m / 128Mi → no CPU limit, 128Mi | P95 4m / 45Mi (short window) |
| whoami-public playground | no requests → 10m / 16Mi | no limits → 32Mi | Best-effort test pod |

The CrowdSec, Zigbee2MQTT and SvelteKit chart defaults keep their CPU limit
when a values file omits the key. The values files set `limits.cpu: null` to
remove the default limit.

## Remaining CPU and memory issues

- `actual-budget-mcp` is provisionally sized from a short window after fixing
  its `OOMKilled` restarts. Its memory depends on how many budgets are open,
  because each open budget runs in its own Node worker. Review it after one
  week.
- `invidious-companion` had 16 restarts with `OOMKilled`. The new 2Gi limit
  gives room above the 687Mi observed peak.
- `toggl-pg-mirror` had 4 restarts with reason `Error`. This is not an OOM.
  Check its logs separately.
- `external-secrets-cert-controller` reached 118Mi with a 120Mi limit. The new
  256Mi limit removes the risk.
- `victoria-metrics` reached 485Mi with a 512Mi limit. The new 1Gi limit gives
  room above the working set.
- CPU throttling was high for `process-exporter` (86 percent average on
  nuc-i7-gen11), `crowdsec-lapi` (53 percent average) and
  `crowdsec-alerts-exporter` (39 percent average). Their low CPU limits are
  removed.
- CronJob pods can spike briefly. Recent peaks included 0.91 CPU for the
  Forgejo backup tar job and 0.63 CPU for the CrowdSec blocklist import job.
  They are short-lived and do not set the persistent requests.

## Review

Run this audit again after a week for the pods with short windows. Check the
same CPU, memory, throttling, restart and OOM queries. Update the tables and
the values files when the measurements change.
