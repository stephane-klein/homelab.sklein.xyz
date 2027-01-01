# Trivy Operator

Trivy Operator scans container images in the k3s cluster and creates
`VulnerabilityReport` objects. The first iteration shows image vulnerability
counts in Grafana. It does not list newer image tags.

## Components

- [`apps/trivy-operator/`](../../apps/trivy-operator/) — Helm release in
  namespace `trivy-system`.
- `config/exporters/values.yaml` — vmagent job `trivy-operator`, which scrapes
  `trivy-operator.trivy-system.svc:80`, and job `image-update-exporter`.
- [`config/image-update-exporter/`](../../config/image-update-exporter/) —
  exporter in namespace `monitoring` that compares deployed image tags with
  registry tags. It exposes `homelab_image_update_info` and
  `homelab_image_update_available`.
- `grafana/dashboards/trivy-operator.json` — Grafana tables of images and CVE
  counts, and all image updates.

## Configuration choices

- Only `operator.vulnerabilityScannerEnabled` is `true`. The other scanners
  and the cluster compliance reports are disabled.
- `trivy.severity` is `HIGH,CRITICAL` and `trivy.ignoreUnfixed` is `true`.
  This matches the scope of `scripts/list-outdated.py --security` and shows
  only vulnerabilities with a fix.
- `operator.scanJobsConcurrentLimit` is `2`. The cluster has two nodes and the
  scans run on `nuc-i7-gen11`.
- `operator.scannerReportTTL` is `24h`. `operator.scanJobTTL` stays empty:
  with a TTL, completed scan Jobs stay in the namespace and count against
  `scanJobsConcurrentLimit`. The operator deletes them when they finish.
- `operator.builtInTrivyServer` is `true`. Trivy 0.77 fails with a cache lock
  error when several containers in one scan Job share one cache directory.
  The built-in Trivy server shares one database and the Jobs use ClientServer
  mode. The server PVC is `2Gi`.
- `operator.metricsFindingsEnabled` is `true`. `operator.metricsVulnIdEnabled`
  is `false` to avoid one metric series per CVE.
- `compliance.specs` is empty, so the chart does not create unused
  `ClusterComplianceReport` objects.

## Dashboard

The `Images with HIGH/CRITICAL vulnerabilities` table uses the
`trivy_image_vulnerabilities` metric from Trivy Operator. Each row shows one
namespace, image repository and tag with its critical and high vulnerability
counts. Counts use `max by (namespace, image_registry, image_repository,
image_tag)`. This avoids multiplying the counts when the same image is used by
several workloads in one namespace. The same image can appear once per
namespace where it runs.

The table also joins `homelab_image_update_info` on namespace, registry,
repository and current tag. This adds the `Proposed image` and `Status`
columns. The `Image updates` table below lists all images from
`homelab_image_update_info`, including images without vulnerabilities.

The exporter refreshes every hour. Registry tags are cached for six hours.
It stops a slow registry listing after 25 seconds so one registry cannot block
the whole refresh. Tags with at least two numeric parts are compared, such as
`3.13-alpine` or `18.4`. Tags such as `latest`, branch tags, major-only tags
such as `16`, and private Forgejo tags stay `unknown`.

## Private registry

The Forgejo registry at `forgejo.sklein.internal` requires authentication.
The k3s nodes have credentials in `/etc/rancher/k3s/registries.yaml`, but the
Trivy scan Jobs do not read that file. The scan Jobs also cannot resolve
`forgejo.sklein.internal` with the cluster DNS. They fail with `lookup
forgejo.sklein.internal on 10.43.0.10:53: no such host`. Their images stay
absent from the dashboard. To scan them, add cluster DNS resolution for the
registry, a `kubernetes.io/dockerconfigjson` Secret in `trivy-system` and the
`operator.privateRegistryScanSecretsNames` value. The scan Jobs also need the
homelab CA certificate for the registry TLS.

## Commands

```sh
$ mise run //apps/trivy-operator:deploy
$ mise run //apps/trivy-operator:diff
$ mise run //apps/trivy-operator:destroy
$ mise run deploy-exporters
$ mise run push-grafana-dashboards
```

Check reports and metrics:

```sh
$ kubectl get vulnerabilityreports.aquasecurity.github.io -A
$ kubectl logs -n trivy-system deployment/trivy-operator --tail=50
```

## Limits

- Trivy Operator reports CVEs in the deployed image. It does not compare image
  tags with the registry.
- `ignoreUnfixed: true` hides vulnerabilities without a fixed version.
- Scan Jobs need access to the public registries and `mirror.gcr.io`.
- The Helm release does not delete CRDs on destroy. Remove them by hand only
  when no report is needed.
