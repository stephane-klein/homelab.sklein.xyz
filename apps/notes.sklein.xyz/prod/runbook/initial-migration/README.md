# Initial production migration runbook

## Goal and when to use

Move <https://notes.sklein.xyz> from the triton server to the k3s cluster
without losing data.

The new production release runs in the `notes-prod` namespace behind
`traefik-public`. The old instance on triton stays active for rollback until
the DNS cutover is validated.

## Prerequisites

- The staging migration is finished and validated.
- The images `sklein-pkm-engine-webapp:prod` and `sklein-pkm-engine-nginx:prod`
  are already in the Forgejo registry from the staging migration.
- SSH access from the devbox to triton as
  `root@triton.servers.stephane-klein.info`. Set `TRITON_HOST` to override it.
- `vm.max_map_count` on `nuc-i7-gen11` is at least `262144`.
- `traefik-public`, `external-dns` and the `letsencrypt-public` ClusterIssuer
  are running.
- The Cloudflare API token can edit the `stephane-klein.info` and `sklein.xyz`
  zones. cert-manager uses it for DNS-01 validation of both hosts.
- Do not change the `notes.sklein.xyz` DNS record before step 5.

## Steps

Run these commands from the repository root.

1. **Deploy production on k3s without changing DNS.** The release creates the
   namespace, Elasticsearch, the webapp, nginx, the PVCs and the Ingress.
   external-dns creates the A and AAAA records for
   `notes.ipv6.ingress.homelab.public.stephane-klein.info`. cert-manager
   creates the certificate for `notes.sklein.xyz` and the alias.

   ```sh
   $ mise run //apps/notes.sklein.xyz/prod:deploy
   ```

2. **Copy the static files.** This streams `/var/lib/notes.sklein.xyz/static/`
   from triton into the `nginx-static` PVC of `notes-prod`.

   ```sh
   $ mise run //apps/notes.sklein.xyz/prod/runbook/initial-migration:sync-static
   ```

3. **Dump the production Elasticsearch index from triton.** This opens an SSH
   tunnel to Elasticsearch on triton and writes the dump to
   `~/.local/share/notes-sklein-xyz-migration/prod-es/`. Set
   `NOTES_MIGRATION_DIR` to use another directory. The dump contains private
   notes and stays outside git.

   ```sh
   $ mise run //apps/notes.sklein.xyz/prod/runbook/initial-migration:dump-prod-es
   ```

4. **Restore the dump into production k3s.** This deletes and recreates the
   `notes` index in `notes-prod`. The triton instance is not touched.

   ```sh
   $ mise run //apps/notes.sklein.xyz/prod/runbook/initial-migration:restore-es
   ```

5. **Validate production k3s before the DNS cutover.**

   ```sh
   $ mise run //apps/notes.sklein.xyz/prod:status
   ```

   The status checks the certificate, the DNS records, the Elasticsearch
   document count, the public URL and a direct request to the cluster ingress
   through `176.142.86.141`.

   To test the application without DNS, use:

   ```sh
   $ curl -sS -L --resolve notes.sklein.xyz:443:176.142.86.141 https://notes.sklein.xyz/ | head
   ```

   Check the diaries, notes, tags, search and static images.

6. **Run the final data copy before cutover.** If the content changed since
   step 2, run steps 2, 3 and 4 again. Stop content updates on triton during
   the final copy.

7. **Switch the DNS record.** In Cloudflare, change the CNAME record
   `notes.sklein.xyz` from `sklein.xyz` to
   `notes.ipv6.ingress.homelab.public.stephane-klein.info`.

   external-dns manages only hosts under `stephane-klein.info`, so update this
   record in Cloudflare directly.

8. **Verify the public site.**

   ```sh
   $ dig +short CNAME notes.sklein.xyz
   $ dig +short A notes.sklein.xyz
   $ dig +short AAAA notes.sklein.xyz
   $ curl -4 -sS -L -o /dev/null -w '%{http_code}\n' https://notes.sklein.xyz/
   $ curl -6 -sS -L -o /dev/null -w '%{http_code}\n' https://notes.sklein.xyz/
   ```

   Both commands must return `200`. Check the certificate, the diaries, the
   notes, the tags, the search and the static images.

## Rollback

Keep the triton instance running during the observation period. To roll back,
change the Cloudflare CNAME `notes.sklein.xyz` back to `sklein.xyz`.

If content was updated on k3s after the cutover, copy that content back or
re-import it before using the old triton instance.

## Decommission triton

Remove the triton Notes instance only after the observation period and with
explicit confirmation. This runbook does not decommission it.

## Execution history

| Date | Result | Notes |
|---|---|---|
| 2026-12-28 | Success | 4398 Elasticsearch documents restored; DNS switched to the k3s public ingress |
