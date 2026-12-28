# Initial production migration runbook

## Goal and when to use

Move <https://sklein.xyz> and its aliases `<https://stephane-klein.info>`,
`garden.stephane-klein.info` and `cv.stephane-klein.info` from triton to k3s.
Also move the companion sites `stats.sklein.xyz` (GoatCounter),
`archives.sklein.xyz` and `data.sklein.xyz`.

The `gibbon-replay-server` service is excluded. `replay.sklein.xyz` stays on
triton.

The new stack runs in the `sklein-xyz` namespace behind `traefik-public`.
DNS stays on triton during the test phase.

## Prerequisites

- SSH access from the devbox to triton as
  `root@triton.servers.stephane-klein.info`. Set `TRITON_HOST` to override it.
- `traefik-public`, `external-dns`, the CloudNativePG operator and the
  `letsencrypt-public` ClusterIssuer are running.
- The Cloudflare API token can edit the `stephane-klein.info` and `sklein.xyz`
  zones. cert-manager uses it for DNS-01 validation of all hosts.
- The Gopass entries exist:
  - `homelab/sklein-xyz/goatcounter-password` — create it once with
    `gopass insert homelab/sklein-xyz/goatcounter-password`. Use the current
    GoatCounter password.
  - `homelab/scaleway/CNPG_BACKUPS_ACCESS_KEY` and
    `homelab/scaleway/CNPG_BACKUPS_SECRET_KEY` — already used by other
    CloudNativePG clusters.
  - `homelab/forgejo/container-registry-token` — already used by the Forgejo
    registry.
- Run `mise run secrets-check` after creating the GoatCounter entry.
- Do not change the production DNS records before step 7.

## Test aliases

During the test phase, the Ingress resources use the external-dns annotations
`ingress-hostname-source: annotation-only` and `hostname`. external-dns only
creates these temporary aliases under `stephane-klein.info`:

- `sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`
- `stats-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`
- `archives-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`
- `data-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`

The production hostnames are present in the Ingress resources for Traefik and
cert-manager, but external-dns does not publish them yet.

## Steps

Run these commands from the repository root.

1. **Copy the production images into the Forgejo registry.**

   ```sh
   $ mise run //apps/sklein.xyz/prod/runbook/initial-migration:import-images
   ```

2. **Deploy sklein.xyz on k3s without changing DNS.**

   ```sh
   $ mise run //apps/sklein.xyz/prod:deploy
   ```

   Wait for the CNPG cluster, all deployments and all TLS certificates.

3. **Dump the production PostgreSQL database from triton.** The dump goes to
   `~/.local/share/sklein-xyz-migration/postgres/sklein_xyz.sql`. Set
   `SKLEIN_XYZ_MIGRATION_DIR` to use another directory. The dump stays outside
   git.

   ```sh
   $ mise run //apps/sklein.xyz/prod/runbook/initial-migration:dump-prod-db
   ```

4. **Restore the database into the k3s CloudNativePG cluster.**

   ```sh
   $ mise run //apps/sklein.xyz/prod/runbook/initial-migration:restore-db
   ```

   Check the `pages` row count in the output.

5. **Copy the GoatCounter data.** This scales GoatCounter down, copies
   `/var/lib/gc.sklein.xyz/goatcounter/` from triton into the PVC and scales it
   back up.

   ```sh
   $ mise run //apps/sklein.xyz/prod/runbook/initial-migration:sync-goatcounter
   ```

6. **Validate the k3s instance before the DNS cutover.**

   ```sh
   $ mise run //apps/sklein.xyz/prod:status
   ```

   Test the temporary aliases in a browser and with `curl`:

   ```sh
   $ curl -sS -L -o /dev/null -w '%{http_code}\n' https://sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info/
   $ curl -sS -L -o /dev/null -w '%{http_code}\n' https://stats-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info/
   $ curl -sS -L -o /dev/null -w '%{http_code}\n' https://archives-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info/
   $ curl -sS -L -o /dev/null -w '%{http_code}\n' https://data-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info/
   ```

   Test the production hostnames through the k3s ingress without changing DNS:

   ```sh
   $ curl -sS -L --resolve sklein.xyz:443:176.142.86.141 -o /dev/null -w '%{http_code}\n' https://sklein.xyz/
   $ curl -sSI --resolve stephane-klein.info:443:176.142.86.141 https://stephane-klein.info/
   $ curl -sSI --resolve garden.stephane-klein.info:443:176.142.86.141 https://garden.stephane-klein.info/
   $ curl -sSI --resolve cv.stephane-klein.info:443:176.142.86.141 https://cv.stephane-klein.info/
   ```

   Check the FR and EN pages, the CV and PDF, `/reports/report.html`,
   GoatCounter statistics, archives and data pages.

7. **Run the DNS cutover.** Stop content updates on triton first. Replay
   steps 3, 4 and 5 if the content or stats changed.

   - Ensure `replay.sklein.xyz` does not follow the `sklein.xyz` apex. Change
     its Cloudflare record from CNAME `sklein.xyz` to CNAME
     `triton.servers.stephane-klein.info` (or A `51.159.34.231`).
   - The existing records for `stephane-klein.info`,
     `garden.stephane-klein.info` and `cv.stephane-klein.info` are not owned by
     external-dns. Update them manually in Cloudflare:
     - `stephane-klein.info`: A `176.142.86.141` and AAAA
       `2001:861:8b91:6620::1000`.
     - `garden.stephane-klein.info`: CNAME
       `sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`.
     - `cv.stephane-klein.info`: CNAME
       `sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`.
   - In Cloudflare, update the records in the `sklein.xyz` zone:
     - `sklein.xyz`: A `176.142.86.141` and AAAA `2001:861:8b91:6620::1000`.
     - `stats.sklein.xyz`: CNAME `stats-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`.
     - `archives.sklein.xyz`: CNAME `archives-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`.
     - `data.sklein.xyz`: CNAME `data-sklein-xyz.ipv6.ingress.homelab.public.stephane-klein.info`.
     - keep `replay.sklein.xyz` pointing to triton.

8. **Verify the public sites.**

   ```sh
   $ dig +short A sklein.xyz
   $ dig +short AAAA sklein.xyz
   $ curl -4 -sS -L -o /dev/null -w '%{http_code}\n' https://sklein.xyz/
   $ curl -6 -sS -L -o /dev/null -w '%{http_code}\n' https://sklein.xyz/
   ```

   Check all aliases, certificates, redirects, pages, GoatCounter, archives,
   data and `https://replay.sklein.xyz/`.

## Rollback

Keep the triton instance running during the observation period. To roll back,
restore the previous Cloudflare records pointing to triton (`sklein.xyz`,
`stephane-klein.info`, `garden`, `cv`, `stats`, `archives`, `data`).

If content was updated on k3s after the cutover, copy it back to triton
before switching back.

## Decommission triton

Remove the triton services only after the observation period and with explicit
confirmation. The replay service stays on triton even after this migration.

## Execution history

| Date | Result | Notes |
|---|---|---|
| 2026-12-28 | Success | 30 pages rows and GoatCounter data restored; DNS switched to the k3s public ingress; replay stays on triton |
