# Initial staging migration runbook

## Goal and when to use

Create the staging clone of <https://notes.sklein.xyz> at
<https://staging.notes.sklein.internal> and copy the production data into it.

This runbook documents one-shot operations. The normal lifecycle tasks are in
the parent directory (`deploy`, `diff`, `status`, `destroy`).

## Prerequisites

- The staging release has been deployed once. The `notes-staging` namespace
  and the `nginx-static` PVC exist.
- SSH access from the devbox to triton as
  `root@triton.servers.stephane-klein.info`. Set `TRITON_HOST` to override it.
- `vm.max_map_count` on `nuc-i7-gen11` is at least `262144`.
- Gopass is unlocked. The import-images task reads
  `FORGEJO_CONTAINER_REGISTRY_TOKEN` through fnox.
- The explicit Netbird DNS record for `staging.notes.sklein.internal` exists
  in `netbird-dns.tf`. The wildcard `*.sklein.internal` only matches one label.

## Steps

Run these commands from the repository root, in this order.

1. **Copy the production images into the Forgejo registry.** This uses
   `docker save` on triton and pushes the existing images. It does not rebuild
   them.

   ```sh
   $ mise run //apps/notes.sklein.xyz/staging/runbook/initial-migration:import-images
   ```

2. **Deploy staging.** This creates the namespace, Elasticsearch, the webapp,
   nginx, the PVCs and the Ingress.

   ```sh
   $ mise run //apps/notes.sklein.xyz/staging:deploy
   ```

3. **Copy the static files.** This streams `/var/lib/notes.sklein.xyz/static/`
   from triton into the `nginx-static` PVC.

   ```sh
   $ mise run //apps/notes.sklein.xyz/staging/runbook/initial-migration:sync-static
   ```

4. **Dump the production Elasticsearch index.** This opens an SSH tunnel to
   Elasticsearch on triton and writes the dump to
   `~/.local/share/notes-sklein-xyz-migration/prod-es/`. Set
   `NOTES_MIGRATION_DIR` to use another directory. The dump contains private
   notes and stays outside git.

   ```sh
   $ mise run //apps/notes.sklein.xyz/staging/runbook/initial-migration:dump-prod-es
   ```

5. **Restore the dump into staging Elasticsearch.** This deletes and recreates
   the staging `notes` index from the dump.

   ```sh
   $ mise run //apps/notes.sklein.xyz/staging/runbook/initial-migration:restore-es
   ```

6. **Check the result.**

   ```sh
   $ mise run //apps/notes.sklein.xyz/staging:status
   ```

   The status must show the document count in the `notes` index.

## Verification

- The staging pods are ready and the TLS certificate is valid.
- The document count matches the source index.
- <https://staging.notes.sklein.internal> opens through Authelia.
- The diaries, notes, tags, search and static images work.
- A restart of the Elasticsearch deployment keeps the documents.

## Execution history

| Date | Result | Notes |
|---|---|---|
| 2026-12-28 | Success | 482 static files and 4398 Elasticsearch documents restored into staging |
