# Public Traefik (traefik-public)

Operational snapshot of the public ingress `traefik-public`. It runs on
`nuc-i7-gen11` with `hostNetwork` and listens on the public IPv6 address
`2001:861:8b91:6620::1000` and on the LAN IPv4 address `192.168.1.126`
(forwarded by the Bouygues Bbox). The Traefik chart is pinned to `43.4.0`
(application `v3.8.3`) in `scripts/deploy-traefik-public.sh`.

## Configuration files

- `scripts/deploy-traefik-public.sh` — deploys the release and generates the
  dynamic config from the template.
- `config/traefik-public/values.yaml` — Helm values.
- `config/traefik-public/crowdsec-dynamic.yml` — file-provider dynamic config:
  CrowdSec bouncer, rate limit, body limit, security headers and TLS options.
- `config/exporters/values.yaml` — vmagent scrape job `traefik-public` on
  `192.168.1.126:9102`.
- `grafana/dashboards/traefik-public.json` — Grafana dashboard "Traefik public".

The script substitutes the current Cloudflare ranges into the CrowdSec
middleware (`forwardedHeadersTrustedIPs`) and the rate limit (`excludedIPs`).

## Middleware chain

The `websecure` and `websecure4` entrypoints apply the same chain, in order:

1. `crowdsec@file` — CrowdSec bouncer in stream mode.
2. `rate-limit@file` — 20 requests per second per client, burst 50. Cloudflare
   ranges are excluded from `X-Forwarded-For` so proxied clients get their own
   bucket.
3. `body-limit@file` — `buffering` with a 20 MiB request body limit (2 MiB in
   memory). Response buffering is disabled so streaming responses such as
   Server-Sent Events reach the client as they are produced.
4. `security-headers@file` — HSTS (1 year, includeSubdomains, no preload),
   `nosniff`, `Referrer-Policy: strict-origin-when-cross-origin`,
   `Permissions-Policy: camera=(), microphone=(), geolocation=()`.

There is no `frameDeny` yet. `artifact-content.stephane-klein.info` may be
used in an iframe by the application; a separate middleware for the
application hosts can be added after checking.

### Failure behaviour

The CrowdSec bouncer uses `streamStartupBlock: false`. If the LAPI is
unreachable at startup or during a refresh, the bouncer keeps its last cache
and lets traffic through instead of returning 403 for every public request.
The trade-off is that decisions are not refreshed during the LAPI outage. A
LAPI outage still needs fixing, but it no longer takes down every public host.

## TLS

The file provider defines `tls.options.default`:

- minimum version TLS 1.2;
- ECDHE cipher suites with AES-GCM and ChaCha20;
- `sniStrict: false`, for compatibility with old clients such as the Kindle
  browser.

## Metrics and dashboard

`traefik-public` exposes Prometheus metrics on `192.168.1.126:9102`. The pod
uses `hostNetwork`; node-exporter owns 9100 and the internal Traefik owns 9101,
so the public metrics entrypoint uses 9102. The vmagent job `traefik-public`
scrapes it.

The Grafana dashboard `Traefik public` shows:

- total request rate;
- 429 rate-limit hits and their share;
- 5xx rate;
- status codes;
- top services by request rate;
- 429 per service;
- service duration p95 and p99;
- inbound and outbound bandwidth, per entrypoint and top services;
- upload share, outbound bandwidth divided by the last measured fibre upload
  speed.

The bandwidth panels use `traefik_entrypoint_requests_bytes_total` and
`traefik_entrypoint_responses_bytes_total`. They count HTTP bytes only, without
TLS or TCP overhead. The upload share panel uses
`homelab_speedtest_upload_mbps`, so run a speedtest before relying on it.

The rate limit is per client IP. The metrics are aggregated, so the 429 rate
is the signal that at least one client reached the 20 req/s limit. The
dashboard cannot show the per-IP rate; for that, use the access logs
(VictoriaLogs, not deployed yet).

A Grafana alert can use:

```promql
sum(rate(traefik_entrypoint_requests_total{job="traefik-public",code="429"}[5m])) > 1
```

## IPv4 entrypoints

`traefik-public` also listens on the LAN IPv4 address of `nuc-i7-gen11`,
`192.168.1.126`. The Bbox has two manual NAT/PAT rules that forward TCP 80 and
443 to that address.

- `web4` on `192.168.1.126:80` redirects to `websecure4`. It carries no
  application route.
- `websecure4` on `192.168.1.126:443` uses the same middleware chain and TLS
  options as `websecure`.
- `websecure4` trusts the Cloudflare ranges in
  `forwardedHeaders.trustedIPs`, like `websecure`.

The deploy script reads the IPv4 address over SSH and stops if it is not
`192.168.1.126`.

external-dns creates both `A` and `AAAA` records for hosts under
`stephane-klein.info`: `A` points to `176.142.86.141` and `AAAA` points to
`2001:861:8b91:6620::1000`. `memex.sklein.xyz` is a CNAME to a host managed by
external-dns, so it also answers over IPv4 and IPv6. `next.charles-hugo.fr`
and `wip.charles-hugo.fr` are proxied by Cloudflare and already accept IPv4
and IPv6 clients at the Cloudflare edge.

## Kubernetes CRD provider

`providers.kubernetesCRD` is enabled in `config/traefik-public/values.yaml`
with `namespaces: [xmpp]`. It is required for the Prosody `IngressRouteTCP`,
which forwards TLS with SNI `xmpp.stephane-klein.info` to Prosody on port 5223
over the `websecure` and `websecure4` entrypoints.

The namespace filter is important. The internal and public Traefik share the
entrypoint name `websecure`. Without the filter, an internal `IngressRoute`
such as `hindsight-api` (namespace `hindsight`, entrypoint `websecure`) would
attach to the public ingress too. With `namespaces: [xmpp]`, only CRD resources
in the `xmpp` namespace are visible to the public Traefik. Add another
namespace here explicitly if an app needs a public CRD route.

Traefik evaluates TCP routers before HTTP routers on the same entrypoint. The
TCP router for `xmpp.stephane-klein.info` therefore receives that SNI before
the HTTP routers. The HTTP middlewares (CrowdSec, rate limit, body limit,
security headers) do not apply to the TCP passthrough route. Prosody handles
TLS with its own Let's Encrypt certificate from cert-manager.

The internal Traefik also watches all namespaces and serves the same Prosody
TCP route on its `websecure` entrypoint (Netbird IP `100.91.106.71:443`). This
gives local Hermes agents a path through Netbird that does not depend on the
Bbox NAT hairpin.

## Deploy and test

```sh
mise run deploy-traefik-public
mise run deploy-external-dns
mise run deploy-exporters
mise run push-grafana-dashboards
```

The Traefik pod uses `updateStrategy: Recreate`; the public ingress is down for
a few seconds. The exporters and dashboard changes do not restart Traefik.

Check that the metrics endpoint answers:

```sh
curl -s http://192.168.1.126:9102/metrics \
  | grep traefik_entrypoint_requests_total | head
```

The dashboard is at
`https://grafana.sklein.internal/d/traefik-public`.

Tests:

```sh
curl -6 -sSI https://artifact.stephane-klein.info/healthz \
  | grep -Ei 'strict-transport-security|x-content-type-options|referrer-policy|permissions-policy'

curl -6 --tls-max 1.1 -sS -o /dev/null -w '%{http_code}\n' \
  https://artifact.stephane-klein.info/healthz
# expected: negotiation failure

curl -6 --tlsv1.2 -sS -o /dev/null -w '%{http_code}\n' \
  https://artifact.stephane-klein.info/healthz
# expected: 200

# From an external IPv4 network (Bbox NAT may not support hairpin from the LAN).
curl -4 -sS -o /dev/null -w '%{http_code}\n' \
  https://artifact.stephane-klein.info/healthz
# expected: 200

curl -4 -sSI http://artifact.stephane-klein.info/healthz \
  | grep -i '^location:'
# expected: https://artifact.stephane-klein.info/healthz

mise run //apps/crowdsec:test-ban artifact.stephane-klein.info
mise run //apps/crowdsec:status
```

For the body limit, a POST body larger than 20 MiB must return `413`.

For streaming responses, an SSE endpoint must send its first bytes right
away instead of waiting for the stream to end.

## Rollback

```sh
helm rollback traefik-public <revision> -n traefik
```

The release history before 2026-12-15 was lost by an old cleanup bug that
deleted the deployed Helm secret. The script now keeps deployed and superseded
secrets. Helm rollback only covers the revisions created after that date; to
return to the pre-change configuration, revert the files in
`scripts/deploy-traefik-public.sh`, `config/traefik-public/crowdsec-dynamic.yml`
and `config/external-dns/manifest.yaml`, then redeploy.
