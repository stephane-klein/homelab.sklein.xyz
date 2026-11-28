---
status: accepted
date: 2026-11-29
decision-makers:
  - Stéphane Klein
ai-assistants:
  - DeepSeek V4 Flash (OpenCode Go)
discussion: bd issue stephane-beads-93x
---

# ADR 002 — Fnox with Gopass for secrets

## Context and Problem Statement

The homelab used a plaintext `.secret` file generated from Gopass by `mise run
setup-secret`. `mise` loaded that file into the environment of every command,
and around twenty scripts called `gopass show` or `gopass cat` directly.

This had several problems:

- the `.secret` file contained every infrastructure secret in plaintext;
- every process in the repository received every secret, including editors and
  AI agents;
- a missing Gopass entry could produce an empty value and an empty Kubernetes
  Secret;
- the inventory was split between `.secret.tpl` and hard-coded Gopass paths;
- rotating a value required regenerating `.secret`.

The two reference projects, `corpus.stephane-klein.info` and
`sklein-bibliography-corpus-rag-manager`, already use Fnox with Gopass. Gopass
stores the values, `fnox.toml` declares the references, and `fnox exec` injects
the secrets into the command.

## Decision Drivers

- Keep secret values in Gopass, never in the repository.
- Remove the plaintext `.secret` file and the ambient environment.
- Fail when a secret is missing instead of injecting an empty value.
- Keep each application self-contained, following
  [ADR 001](2026-08_001-per-app-helmfile-directories.md).
- Keep the manual workflow based on scripts and mise tasks.
- Avoid a new cluster-side component; External Secrets Operator stays as it is.
- Make secret access explicit and reviewable in the task that needs it.

## Considered Options

- Option 1: Keep the plaintext `.secret` file and `setup-secret`.
- Option 2: One root `fnox.toml` for the whole repository, with `--only` on
  each task.
- Option 3: One `fnox.toml` per application with `root = true`, plus a root
  `fnox.toml` for infrastructure secrets.
- Option 4: Move the secrets to a cluster-side store such as Vault or
  OpenBao, and use External Secrets Operator.

## Decision Outcome

Chosen option: "Option 3 — one `fnox.toml` per application with `root = true`,
plus a root `fnox.toml`".

The root file declares the infrastructure secrets used by the scripts under
`scripts/`: OpenTofu, k3s, Traefik, Authelia, Grafana, Hindsight, Cloudflare,
CNPG backups, and host provisioning.

Each application declares its own secrets in its directory. The file sets
`root = true`, so Fnox stops the parent search and the application task does not
resolve the infrastructure secrets. An application repeats the common header
and declares the shared references it uses, such as `CNPG_BACKUPS_*` or
`HOMELAB_CA_CERT`. The duplication is about references, not values: all files
point to the same Gopass entries.

Host provisioning directories follow the same pattern. `incus-server1/` has its
own `fnox.toml` with `root = true` for the ISO build, even though it is a host
directory rather than an application.

Every file uses:

```toml
root = true
if_missing = "error"
env = "exec"
redact_exec = true

[daemon]
enabled = true

[providers.gopass]
type = "gopass"
```

Deploy scripts read environment variables. They never call Gopass and never
write to it. One-shot credential-creation tasks write with `fnox set`.

`mise run secrets-check` runs `scripts/check-secrets.sh`. The script checks the
common header in every `fnox.toml`, then runs `fnox check --all --strict` in
each directory.

### Consequences

- Good, because no plaintext `.secret` file remains in the repository.
- Good, because `env = "exec"` keeps secrets out of the interactive shell. This
  matters because the devbox `.zshrc` runs `fnox activate`.
- Good, because `if_missing = "error"` stops a deployment with a missing entry
  instead of creating an empty Kubernetes Secret.
- Good, because an application task only resolves the secrets declared in its
  own directory.
- Good, because each application remains self-contained: `fnox.toml` sits next
  to `helmfile.yaml`, `values.yaml`, `scripts/`, and `.mise.toml`.
- Bad, because the common header is repeated in every application file.
- Bad, because some shared references are declared in several files.
- Bad, because the daemon caches values; a rotation requires `fnox daemon
  clear` or `fnox exec --refresh`.
- Bad, because `fnox` 1.50.0 does not merge a relative import that contains
  `..`, so a shared include file at the repository root is not usable.

## Pros and Cons of the Options

### Option 1 — Keep `.secret`

- Good, because no change is needed.
- Bad, because all secrets stay in plaintext at the repository root.
- Bad, because every process receives every secret.
- Bad, because a missing entry can silently produce an empty value.

### Option 2 — One root `fnox.toml`

- Good, because there is a single inventory to audit.
- Good, because no reference is duplicated.
- Bad, because every task resolves every secret unless each task lists
  `--only`. The list is easy to forget and grows with the inventory.
- Bad, because the application is not self-contained; its secret references
  live at the repository root.

### Option 3 — Per-application `fnox.toml` with `root = true`

- Good, because the configuration boundary is the application boundary.
- Good, because the task line stays simple: `fnox exec -- scripts/deploy.sh`.
- Good, because it follows the per-application layout from ADR 001.
- Bad, because the common header and a few shared references are repeated.
- Bad, because the check must visit every directory.

### Option 4 — Vault or OpenBao with External Secrets Operator

- Good, because the cluster pulls secrets from a central store.
- Good, because it supports dynamic credentials and audit.
- Bad, because it adds a control plane and a new operational dependency.
- Bad, because local scripts, OpenTofu, and the ISO builds still need a local
  path to the secrets.
- Not chosen for now. It remains a candidate for a future evaluation.

## More Information

- [Secrets: Gopass and Fnox](../agents/secrets.md)
- [Fnox documentation](https://fnox.jdx.dev/)
- [Per-application Helmfile directories](2026-08_001-per-app-helmfile-directories.md)
- bd issue `stephane-beads-93x`
