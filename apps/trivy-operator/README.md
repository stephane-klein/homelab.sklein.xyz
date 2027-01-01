# Trivy Operator

[Trivy Operator](https://aquasecurity.github.io/trivy-operator/) scans
container images in Kubernetes and creates vulnerability reports. The Grafana
dashboard shows the images, their fixable CVE and the proposed image from
`image-update-exporter`.

- Namespace: `trivy-system`
- Chart: `aqua/trivy-operator` 0.39.0 (repository `https://aquasecurity.github.io/helm-charts/`)
- Operator image: `mirror.gcr.io/aquasec/trivy-operator` 0.37.0
- Trivy image: `mirror.gcr.io/aquasec/trivy` 0.77.0
- Grafana dashboard: `grafana/dashboards/trivy-operator.json`

## Layout

- `helmfile.yaml`, `values.yaml` — Helm release in namespace `trivy-system`.
- `scripts/deploy.sh` — create the namespace and apply the Helmfile.
- `scripts/destroy.sh` — run `helmfile destroy`.
- `scripts/diff.sh` — show the Helm diff against the cluster.
- `mise.toml` — deploy, destroy and diff tasks.

## Configuration

- **Scope**: all namespaces.
- **Scanner**: only the image vulnerability scanner is enabled. The SBOM,
  configuration audit, RBAC, infrastructure, exposed secret and cluster
  compliance scanners are disabled.
- **Severity and fixes**: only `HIGH` and `CRITICAL` vulnerabilities are
  reported. `trivy.ignoreUnfixed` is `true`, so the dashboard shows only
  vulnerabilities that have a fix.
- **Scans**: two scan jobs run at most in parallel. Reports expire after 24
  hours. The operator deletes each scan Job when it finishes. Do not set
  `scanJobTTL`: completed Jobs would stay in the namespace and count against
  the concurrency limit.
- **Trivy server**: the built-in Trivy server is enabled. Trivy 0.77 fails
  with a cache lock error when several containers in one scan Job share the
  same cache directory. The server keeps the database on a `2Gi` PVC.
- **Resources**: the operator requests `25m` CPU and `128Mi` memory, with a
  `512Mi` memory limit and no CPU limit. Scan jobs request `100m` CPU and
  `256Mi` memory, with a `1Gi` memory limit and no CPU limit. The Trivy server
  requests `50m` CPU and `256Mi` memory, with a `1Gi` memory limit and no CPU
  limit. These values are provisional. Measure them after one week and update
  [`docs/agents/resource-sizing.md`](../../docs/agents/resource-sizing.md).
- **Scheduling**: the operator, the Trivy server and scan jobs run on
  `nuc-i7-gen11`.
- **Metrics**: the chart Service `trivy-operator` exposes metrics on port 80.
  vmagent scrapes it with the `trivy-operator` job in
  `config/exporters/values.yaml`. The chart ServiceMonitor is disabled because
  the cluster has no Prometheus Operator.
- **Metrics cardinality**: `metricsVulnIdEnabled` stays `false`. The dashboard
  uses `trivy_image_vulnerabilities` counts, not one series per CVE.

## Deploy

Deploy Trivy Operator, then update vmagent and Grafana:

```sh
$ mise run //apps/trivy-operator:deploy
$ mise run deploy-exporters
$ mise run push-grafana-dashboards
```

Check the reports:

```sh
$ kubectl get vulnerabilityreports.aquasecurity.github.io -A
```

Check the metrics from the operator:

```sh
$ kubectl port-forward -n trivy-system svc/trivy-operator 8080:80
$ curl -s http://127.0.0.1:8080/metrics | grep trivy_image_vulnerabilities
```

Open the `Trivy image vulnerabilities` dashboard at
<https://grafana.sklein.internal>.

## Diff and destroy

```sh
$ mise run //apps/trivy-operator:diff
$ mise run //apps/trivy-operator:destroy
```

The Helm release does not delete its CRDs. The `VulnerabilityReport` objects
and the Trivy Operator CRDs stay in the cluster after a destroy.

## Limits

- The scan jobs download the Trivy database and image layers. The cluster
  needs network access to `mirror.gcr.io` and to the container registries.
- Images from the private Forgejo registry stay absent. The scan Jobs cannot
  resolve `forgejo.sklein.internal` from the cluster DNS and they have no
  registry credentials. The dashboard does not show these images until both
  points are configured.
- The `Images with HIGH/CRITICAL vulnerabilities` table shows vulnerability
  counts and the proposed image. The `Image updates` table lists all images
  and their update status.
- Reports refresh when Trivy Operator scans again. A new report can take up
  to the report TTL plus the scan time.
- `image-update-exporter` refreshes every hour and caches registry tags for
  six hours. It stops a slow registry listing after 25 seconds.
- Tags such as `latest`, branch tags, major-only tags and private Forgejo
  tags stay `unknown` in the update table.
