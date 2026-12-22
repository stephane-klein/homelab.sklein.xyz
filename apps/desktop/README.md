# Desktop

A minimal GNOME desktop with Google Chrome in an LXC instance on
`incus-server1` (`incus1`). The desktop runs headless and serves VNC and RDP
over Netbird. It does not take the GPU, audio, a physical display or input
devices.

## Architecture

The instance uses the GNOME headless single-user session:

- `gnome-headless-session@stephane.service` starts a Wayland GNOME session as
  `stephane`. This unit comes from GDM, but `gdm.service` stays disabled.
- `gnome-remote-desktop-headless.service` is a systemd user unit. It serves VNC
  on port `5900` and RDP on port `3389`.
- Mesa renders the session in software on the CPU. The instance has no GPU
  device.
- Two Google Chrome profiles start automatically and maximized when the session
  starts: the main profile and the Hermes profile.

```text
   laptop / phone (VNC or RDP client)
        │ Netbird (incus group)
        ▼
  ┌──────────────────────────────────────────────────────┐
  │ desktop1 (LXC on incus1, unprivileged)               │
  │  gnome-headless-session@stephane.service             │
  │   └── gnome-shell (Wayland headless, llvmpipe)       │
  │        ├── Google Chrome (main profile, autostart)   │
  │        └── Google Chrome (Hermes, autostart)         │
  │  gnome-remote-desktop-headless.service               │
  │   ├── VNC :5900 (password)                           │
  │   └── RDP :3389 (TLS certificate, homelab CA)        │
  └──────────────────────────────────────────────────────┘
```

The instance joins Netbird through the `incus` group. It has only the Incus
bridge interface and the Netbird interface (`wt0`). It has no LAN macvlan
interface and no public exposure.

The main files are:

```text
apps/desktop/
├── instance.yaml.j2          # instance and cloud-init, rendered with secrets
├── fnox.toml                 # Gopass references
├── mise.toml                 # tasks
├── files/provision-desktop   # GNOME, VNC and RDP configuration inside the instance
├── files/google-chrome.desktop  # Chrome autostart entry
├── files/google-chrome-hermes.desktop  # Chrome autostart entry for the Hermes profile
├── files/chrome-start         # waits for the virtual monitor, then starts Chrome maximized
├── files/chrome-start-hermes  # same for the Hermes profile, with its own user-data-dir
├── files/desktop-environment.conf  # XDG_CURRENT_DESKTOP for the user manager
├── files/browse-extension-policy.json  # Chrome policy that installs the browse extension
├── files/browse-relay-proxy.socket  # local proxy to the browse relay on the devbox
├── files/browse-relay-proxy.service
├── files/gnome-headless-session@.service.d/10-restart.conf
├── scripts/create-credentials.sh
├── scripts/render.sh
├── scripts/issue-rdp-cert.sh
├── scripts/apply.sh
├── scripts/browse-pair.sh
├── scripts/ssh.sh
├── scripts/logs.sh
├── scripts/status.sh
└── scripts/delete.sh
```

## Deployment

Prerequisites:

- the `incus1` remote configured on the workstation;
- the Gopass entries `netbird/setup-keys/incus-auto-group`,
  `homelab/certs/ca/ca.crt` and `homelab/certs/ca/ca.key`.

Create the desktop passwords once:

```sh
mise run //apps/desktop:create-credentials
```

This task generates the VNC password (8 characters) and the RDP password in
Gopass. It is idempotent.

Then deploy the instance:

```sh
mise run //apps/desktop:apply
```

The `apply` task renders `instance.yaml`, issues the RDP certificate from the
homelab CA, creates the instance and waits for cloud-init. The first boot takes
several minutes: cloud-init installs the minimal GNOME packages, PipeWire,
Mesa, fonts, Netbird and Google Chrome. The task then pushes the session files,
the two Chrome autostart entries and the Hermes launcher. It configures GNOME,
VNC and RDP, then checks the browse extension in the Hermes profile.

No OpenTofu change is needed: the Netbird policy already allows traffic
between `user-devices` and `incus`.

## Operations

```sh
mise run //apps/desktop:ssh      # shell as stephane through incus exec
mise run //apps/desktop:logs     # GNOME session and remote desktop journal
mise run //apps/desktop:status   # session state, VNC/RDP settings, ports, Chrome profiles
mise run //apps/desktop:browse-pair  # install and pair the browse Chrome extension
mise run //apps/desktop:delete   # deregister Netbird, then delete the instance (destructive)
```

The delete task deregisters the Netbird peer before it deletes the instance. A
stale peer keeps the DNS name `desktop1.homelab.stephane-klein.info` busy, and
the next instance then receives a suffixed name.

## VNC client

Use AVNC on the phone or TigerVNC on the laptop. Connect by the Netbird
hostname, not by the IP address:

| Field | Value |
|---|---|
| Host | `desktop1.homelab.stephane-klein.info` |
| Port | `5900` |
| Password | `gopass show -o homelab/desktop/vnc/password` |

VNC uses password authentication. The protocol limits the password to 8
characters. The traffic stays inside the Netbird tunnel.

The VNC server starts with a 1920x1080 virtual monitor. A VNC client that
supports remote resize can request 1920x1200.

## RDP client

Use Remmina or FreeRDP on the laptop. RDP is faster than VNC for large screen
changes.

| Field | Value |
|---|---|
| Host | `desktop1.homelab.stephane-klein.info` |
| Port | `3389` |
| User | `stephane` |
| Password | `gopass show -o homelab/desktop/rdp/password` |
| Certificate | signed by the homelab CA |

Connect by the hostname, not by the IP address, so the hostname check against
the certificate succeeds. In Remmina, set the CA certificate field to
`certs/ca/ca.crt`.

The RDP client chooses the desktop size. In Remmina, set the resolution to
`1920x1200` or to `Use client resolution`. Otherwise Remmina can request the
1024x768 default size.

## Browse remote Chrome

The [browse](https://github.com/anomalyco/browse) extension lets agents drive
Chrome through the `browse` MCP server. The desktop has two Chrome profiles,
each with its own cookies, sessions and extension pairing. The Chrome policy
installs the extension in both profiles.

### Main profile

The main profile is `~/.config/google-chrome`. It serves agents on the devbox.
The devbox needs the `browse` CLI and its MCP entry in the agent configuration.

The `apply` task starts a local proxy in `desktop1`. The proxy listens on
`127.0.0.1:19988` and forwards to the browse relay on the devbox
(`sklein-devbox-dev.devbox.sklein.xyz:19988`) over Netbird.

After `apply`, pair the extension once:

```sh
mise run //apps/desktop:browse-pair
```

The task gets a one-time code from `browse pair`, opens the extension pairing
page in the main Chrome profile, and checks that the new browser appears in
`browse status`. It is idempotent. It only pairs the main profile.

Agents target the new browser with its id from `browse status`:

```sh
browse navigate https://example.com --browser <browser-id>
```

The default browse browser is not changed by this task. To make the Chrome of
`desktop1` the default browser, run `browse set browser <browser-id>`.

### Hermes profile

The Hermes profile is `~/.config/google-chrome-hermes`. It starts automatically
at session start, next to the main profile. It connects directly to the browse
relay on `hermes1` at `hermes1.homelab.stephane-klein.info:19988` (or
`100.91.251.25:19988`) over Netbird. It does not use the local proxy of the
main profile.

The `apply` task checks that the policy installed the browse extension in this
profile. The `status` task shows the state of the extension in both profiles.

Pair this profile with a one-time code from `hermes1`. Open the extension
pairing page in the Hermes Chrome window, choose **Connect an agent on another
computer**, and enter the relay address and the pairing code.

To make the profile easier to identify, rename it to `Hermes` in
`chrome://settings/people` of the Hermes Chrome window. The autostart entry is
already named `Google Chrome (Hermes)`.

The extension drives the Chrome profile where it is paired, so it can read any
site where that profile is logged in. The Hermes profile has no login from the
main profile. The relay is reachable over Netbird, and the extension link is
not encrypted by browse itself. Netbird provides the tunnel encryption.

## Desktop behavior

- The keyboard layout is `fr` with the `bepo` variant.
- The screen does not lock and the session does not go idle.
- Animations and the hot corner are disabled to save CPU.
- The background is plain.
- Chrome is the only favorite application. `/usr/local/bin/chrome-start` waits
  for the VNC or RDP virtual monitor before it starts the main Chrome profile
  maximized, with `--disable-gpu`, `--password-store=basic`, `--no-first-run`
  and `--no-default-browser-check`.
- `/usr/local/bin/chrome-start-hermes` waits for the monitor in the same way.
  It starts the Hermes profile with `--user-data-dir=/home/stephane/.config/google-chrome-hermes`
  and the same Chrome options.
- If a Chrome window is closed, open it again from the GNOME overview. The
  Hermes entry is named `Google Chrome (Hermes)`.
- No terminal, file manager or other application is added. Use
  `mise run //apps/desktop:ssh` for administration.

## Disk

The instance root volume is declared in `instance.yaml` with `size: 100GiB`.
The size is a ceiling on the shared LVM thin pool, not a reservation. Grow the
volume while the instance runs:

```sh
incus config device override incus1:desktop1 root size=200GiB
incus exec incus1:desktop1 -- df -h /
```

LVM cannot shrink a volume. See
[`apps/tv-browser/README.md`](../tv-browser/README.md) for the thin pool
details.

## Known limitations

- The session has no audio. VNC and RDP clients only receive the screen and
  input.
- Rendering is done by the CPU with llvmpipe. Video playback at 1080p is slow.
- Chrome stores its secrets with the basic password store, not in a keyring.
  The keyring is locked in a headless session.
- Chrome profiles do not restart automatically after they are closed.
- VNC authentication uses an 8-character password. Keep port `5900` restricted
  to Netbird clients.
- The RDP certificate expires after 825 days. Re-run
  `mise run //apps/desktop:apply` to issue a new certificate.
- Do not enable `gdm.service` in the instance. `tv-browser1` owns the GPU on
  `incus-server1`.
- The browse relay proxy points at
  `sklein-devbox-dev.devbox.sklein.xyz:19988`. It only serves the main profile.
  Update `files/browse-relay-proxy.service` if the devbox relay address changes.
- If the browse extension is revoked on the devbox (`browse pair --revoke`),
  run `mise run //apps/desktop:browse-pair` again to pair the main profile.
- The Hermes profile needs a Netbird route to `hermes1`. Both peers must be in
  groups allowed by the Netbird policies. The `incus` and `homelab-servers`
  groups can reach each other with the existing policies.
