# TV browser

A web browser on the living-room television: the Samsung The Frame 43"
connected by HDMI to `incus-server1`, driven by an LXC instance.

Status: deployed and validated on 2026-12-01. Video at 1920x1080@60,
LibreWolf full screen, HDMI audio, IP Control input selection and state,
wayvnc over Netbird, and Wake-on-LAN from the host all work.

## Hardware

- TV: Samsung The Frame 43" (TQ43LS03BGUXXC, 2022), 4K panel, wired network,
  `192.168.1.174`. HDMI 3 carries the laptop; HDMI 2 carries a Google
  Chromecast.
- Host: `incus-server1` (Tuxedo InfinityFlex 14 Gen1, Core i5-1335U, Iris Xe,
  Fedora CoreOS 45, Incus 6.23). Its text console is `kmscon`.
- Display mode: 1920x1080@60. The TV advertises 3840x2160@30 as its preferred
  mode; 4K30 displays but produces no sound on this link.

## Architecture

```text
   phone (AVNC)                     TV (192.168.1.174)
        │                                 ▲  HDMI 3, 1080p60
        │ Netbird (incus group)           │  + HDMI audio
        ▼                                 │
  ┌─────────────────────────────────────┴────────────┐
  │ tv-browser1 (LXC on incus1)                      │
  │  sway ────────── DRM master ── /dev/dri/card1    │
  │   └── LibreWolf                                  │
  │  wayvnc :5900                                    │
  │  PipeWire ────── /dev/snd ── HDA HDMI PCM        │
  │  tvctl ── wss://192.168.1.174:8002 ── TV keys    │
  └──────────────────────────────────────────────────┘
```

The host text console (`kmsconvt@tty1.service`) holds DRM master. It must be
stopped before a compositor inside the container can take the display.

`tv-browser.service` supervises the browser: it waits for sway's Wayland
socket, starts LibreWolf with the TV profile, and restarts it when it exits.
The profile sets `browser.tabs.closeWindowWithLastTab=false`, so closing the
last tab leaves an empty tab instead of closing the window.

## Disk

The instance root volume is declared in `instance.yaml` with `size: 100GiB`,
on the `default` storage pool of `incus-server1`.

That pool is one LVM thin pool shared by every instance on the host. The size
is a ceiling, not a reservation: blocks are allocated when a container writes,
and deleted files release them because the volume mounts with `discard`. The
pool capacity is the real limit for all containers together.

Grow the volume while the instance runs:

```sh
incus config device override incus1:tv-browser1 root size=200GiB
incus exec incus1:tv-browser1 -- df -h /
```

Incus extends the logical volume, then runs `resize2fs` on the mounted
filesystem. The instance keeps running.

LVM cannot shrink a volume. Choose the size without planning to reduce it.

`node_exporter` on `incus-server1` publishes the pool usage as
`homelab_lvm_thinpool_data_percent`, and the `incus-server1 Storage` Grafana
dashboard shows it.

## What the proof of concept established

| Topic | Finding |
|---|---|
| Container | `security.privileged` + `security.nesting`; a `gpu` device for `/dev/dri` and one `unix-char` per `/dev/snd` node |
| Disk binds | a `disk` bind of `/dev/dri` or `/dev/snd` fails with `EPERM` at open: the device cgroup only allows what `gpu` and `unix-char` declare |
| DRM master | `kmsconvt@tty1.service` holds it; `drmSetMaster` answers `EBUSY` until it stops |
| Mode | 1920x1080@60 works for video and audio; 3840x2160@30 showed video but no sound |
| Audio PCM | the HDMI PCM index moves between device 3 and 7 depending on the active pipe; pick the PCM whose ELD is the TV (`aplay -l` prints `[SAMSUNG]`) |
| Audio server | udev cannot run in the container (`/sys` is read-only, `systemd-udevd` stays inactive), so WirePlumber enumerates no card; a static PipeWire sink on `hw:0,3` is declared in `/etc/pipewire/pipewire.conf.d/50-hdmi.conf`, and `tv-audio.service` runs PipeWire, WirePlumber and `pipewire-pulse` as root in `/run/tv-session` |
| TV input | `KEY_HDMI` and `KEY_HDMI3` are ignored by this set; IP Control's `inputSourceControl` switches to `HDMI3` directly and `getTVStates` reads the active input |
| Session | Fedora's `libseat` has no `builtin` backend; sway runs with `seatd`, which needs `/dev/tty0` and `/dev/tty1` passed to the container |
| Browser | the LibreWolf COPR no longer publishes a Fedora repository (404), so the AppImage is extracted into `/opt/librewolf` |
| Chromecast | Anynet+ (HDMI-CEC) lets the Chromecast retake HDMI 2 when it wakes, so the browser must select HDMI 3 again |
| Input Signal Plus | off on HDMI 3; harmless at 1080p, required for 4K60 and HDR |
| Widevine | LibreWolf disables DRM by default; streaming services need it enabled |

## TV control

`samsungtvws` is the single control library. `tvctl` wraps it for the actions
this app needs, with two local channels: IP Control (HTTPS JSON-RPC, port 1516)
for input selection and state, and the WebSocket (port 8002) for keys and Art
Mode.

```text
tvctl input hdmi3       # IP Control inputSourceControl, keys as fallback
tvctl state             # input, volume and mute over IP Control
tvctl art on|off        # Art Mode
tvctl art upload FILE   # upload an image, select it and show it
tvctl art status
```

Two tokens are stored in Gopass: `homelab/samsung-frame/remote-token` for the
WebSocket (cloud-init writes it to `/etc/tvctl/token`) and
`homelab/samsung-frame/ip-control-token` for IP Control (written to
`/etc/tvctl/ip-token`). The IP Control token comes from one
`createAccessToken` pairing, accepted on screen; it survives power cycles.

IP Control works on this 2022 Frame: `inputSourceControl` switches to `HDMI3`
and `getTVStates` reports the active input, volume and mute. The 2024 Frames do
not implement `inputSourceControl`, which is why the key sequence remains as a
fallback. It opens the source list and walks tiles; that list mixes the tuner,
channels and apps, so the offsets are a last resort, not the normal path.

IP Control (Samsung's local JSON-RPC on port 1516) is the next experiment. If
this set implements `inputSourceControl`, `tvctl` can select an input directly
and read the current one. The 2024 Frames do not implement it; the 2022 is
unknown.

A USB-CEC adapter (Pulse-Eight, or an `impulse-cec` dongle) is the fallback if
the Chromecast keeps stealing the input: the laptop would then behave like a
native CEC source.

Home Assistant is deliberately not used: one television does not justify a
service to host, back up and keep updated.

## Screensaver

When the session is idle for three minutes, the TV shows a Chromecast-like
slideshow of landscape pictures on HDMI 3. A new picture fades in every minute,
with its place and the photographer's credit in the bottom-right corner, and a
small clock in the top-right corner.

The pictures are featured landscapes from Wikimedia Commons, downloaded by
`scripts/screensaver-fetch.py`. The pictures live in `/var/lib/tv-screensaver`
in the instance, not in this repository. Each one is CC licensed, and the
credit line names the photographer and the licence.

The screensaver is a second LibreWolf profile, started in kiosk mode by
`tv-screensaver.service`. A local Python web server serves the page and the
pictures on `127.0.0.1:8099`.

`swayidle` starts it after 180 seconds without input. The guard checks three
things before it starts:

- the TV is on HDMI 3, not on the Chromecast input;
- the TV is not in Art Mode;
- no sound is playing on the HDMI card.

The first key press or VNC gesture stops the kiosk and brings HDMI 3 back.

```sh
mise run //apps/tv-browser:screensaver-publish   # fetch and copy the pictures
mise run //apps/tv-browser:screensaver-on        # show it now
mise run //apps/tv-browser:screensaver-off       # stop it
mise run //apps/tv-browser:screensaver-status    # service state
```

The fetch is manual. Run `screensaver-publish` again to refresh the set.

## Dock

A small dock sits at the bottom of the screen. It stays hidden and appears
when the pointer touches the bottom edge. Press `Super+D` to show or hide it
from the keyboard.

The dock uses the overlay layer, so it stays above the fullscreen browser.
An invisible strip along the bottom edge uses the same layer, so the pointer
can show the dock even when the browser, LocalSend or Thunar is fullscreen.
It has three pinned icons:

| Icon | Action |
|---|---|
| LibreWolf | Bring the browser back to the screen |
| LocalSend | Open LocalSend on workspace 2 |
| Thunar | Open the file manager on workspace 3 |

LocalSend runs on workspace 2 and fills the screen. Thunar opens on
workspace 3, in `/var/lib/tv-browser/Downloads`, the folder where LocalSend
saves received files. Both wrappers return to the previous workspace when
you close the application.

### File manager

Thunar is lighter than Nautilus and uses GTK3, like the rest of the session.
It shows image thumbnails through Tumbler. The sway session runs under
`dbus-run-session`, so Tumbler and LocalSend have the session bus they
expect.

The dock is `nwg-dock` from Fedora. Its style and pinned icons live in
`/var/lib/tv-browser/.config/nwg-dock/style.css` and
`/var/lib/tv-browser/.cache/nwg-dock-pinned`.

### LocalSend

LocalSend shares files between the phone and the TV. It runs on the TV and
listens on port `53317`.

Automatic discovery uses multicast, and Netbird does not carry multicast
between the phone and the container. Add the TV as a favorite on the phone
instead:

| Field | Value |
|---|---|
| Address | `100.91.58.21` (the TV's Netbird address) |
| Port | `53317` |

The phone must be connected to Netbird. The Netbird policy already allows all
traffic between `user-devices` and `incus`.

Set the receive folder to `/var/lib/tv-browser/Downloads` and the device name
to `TV salon` in LocalSend's settings on the TV. To open a received file,
open the Thunar dock icon, browse to
`file:///var/lib/tv-browser/Downloads/` in LibreWolf, or use LocalSend's open
button.

The dock and LocalSend are installed by `mise run //apps/tv-browser:apply`.
To update only the dock files and restart the session:

```sh
mise run //apps/tv-browser:dock-install
```

To show or hide the dock without restarting:

```sh
mise run //apps/tv-browser:dock-toggle
```

## Files

```text
apps/tv-browser/
├── instance.yaml.j2          # instance and cloud-init, rendered with secrets
├── files/tvctl               # control CLI, installed in the instance venv
├── files/tv-browser-ui       # waits for the Wayland socket, starts LibreWolf
├── files/tv-browser.service  # restarts the browser when it exits
├── files/tv-browser-focus    # focus or start the browser from the dock
├── files/tv-dock-hotspot     # overlay strip that shows the dock at the bottom
├── files/tv-files            # open Thunar on workspace 3
├── files/tv-localsend        # launch LocalSend on workspace 2
├── files/librewolf-user.js   # keeps the window open when the last tab closes
├── files/librewolf.desktop   # dock entry for LibreWolf
├── files/org.localsend.localsend_app.desktop  # dock entry for LocalSend
├── files/thunar.desktop      # dock entry for Thunar
├── files/nwg-dock.css        # dock style
├── files/nwg-dock-pinned     # dock pinned icons
├── files/tv-audio            # starts PipeWire, WirePlumber and pipewire-pulse
├── files/tv-audio.service
├── files/pipewire-hdmi.conf  # static ALSA sink on the TV's HDMI PCM
├── files/sway.conf
├── files/tv-session.service
├── files/wayvnc.conf.j2
├── files/tv-screensaver      # guard, resume, start and stop
├── files/tv-screensaver-ui   # starts the kiosk browser
├── files/tv-screensaver.service
├── files/tv-screensaver-web.service
├── screensaver/index.html    # Chromecast-like slideshow page
├── screensaver/style.css
├── screensaver/app.js
├── screensaver/user.js       # kiosk profile preferences
├── scripts/render.sh
├── scripts/issue-wayvnc-cert.sh
├── scripts/apply.sh
├── scripts/dock-install.sh   # install the dock and LocalSend
├── scripts/ssh.sh
├── scripts/logs.sh
├── scripts/delete.sh
├── scripts/screensaver-fetch.py
├── scripts/screensaver-install.sh
├── scripts/screensaver-publish.sh
├── mise.toml
└── fnox.toml
```

## Deployment

Prerequisites: the `incus1` remote configured on the workstation, and the
Gopass entries `homelab/samsung-frame/remote-token`,
`homelab/samsung-frame/ip-control-token`,
`homelab/tv-browser/wayvnc/password`,
`homelab/certs/ca/ca.crt` and `homelab/certs/ca/ca.key` (the homelab CA that
signs the wayvnc certificate) and
`netbird/setup-keys/incus-auto-group`.

The IP Control token requires `IP Remote` enabled on the TV (Settings → All
Settings → Connection → Network → Expert Settings) and one accepted
`createAccessToken` prompt; see the pairing script described in the source of
`tvctl`.

One host change is required before the first start: the text console must
release the GPU.

```sh
ssh stephane@incus-server1.homelab.stephane-klein.info \
  'sudo systemctl mask --now kmsconvt@tty1.service'
```

The mask is also in `incus-server1/coreos-custom-iso-config.bu.tmpl`, so a
reinstall keeps it.

Then:

```sh
mise run //apps/tv-browser:apply
```

The first boot takes a few minutes: cloud-init installs sway, wayvnc and
PipeWire, enables seatd, downloads the LibreWolf AppImage into `/opt/librewolf`
and creates the `samsungtvws` virtualenv.

## Operations

```sh
mise run //apps/tv-browser:ssh       # shell in the instance
mise run //apps/tv-browser:logs      # sway and wayvnc journal
mise run //apps/tv-browser:wake      # magic packet from incus-server1
mise run //apps/tv-browser:input     # switch the TV to HDMI 3 (IP Control)
mise run //apps/tv-browser:state     # input, volume and mute
mise run //apps/tv-browser:art-on
mise run //apps/tv-browser:art-off
mise run //apps/tv-browser:dock-install          # update the dock, restart the session
mise run //apps/tv-browser:dock-toggle           # show or hide the dock
mise run //apps/tv-browser:screensaver-publish   # fetch and copy the pictures
mise run //apps/tv-browser:screensaver-on        # show the screensaver now
mise run //apps/tv-browser:screensaver-off       # stop it
mise run //apps/tv-browser:screensaver-status    # service state
```

## Phone remote

The recommended client is **AVNC**
([F-Droid](https://f-droid.org/packages/com.gaurav.avnc/), GPL-3.0), an
open-source VNC viewer with a virtual trackpad, an on-screen keyboard and an
SSH tunnel built in. `MultiVNC` (F-Droid) is an equivalent fallback; `bVNC` is
distributed through IzzyOnDroid and its own APKs.

| Field | Value |
|---|---|
| Host | `tv-browser1.homelab.stephane-klein.info` (Netbird) or `100.91.58.21` |
| Port | `5900` |
| User | `stephane` |
| Password | `gopass show -o homelab/tv-browser/wayvnc/password` |
| Security | VeNCrypt (TLS), certificate signed by the homelab CA |

The phone mirrors the TV. In AVNC, switch to the virtual trackpad so the
pointer moves on the TV and not on the phone, and use the on-screen keyboard
for URLs. Picture quality can stay low: the TV is the display, the phone is
the remote.

TLS is required here. wayvnc 0.9, through neatvnc, no longer offers plain VNC
authentication: with TLS off it advertises only RSA-AES and Apple DH
(security types 5, 129 and 30), which AVNC does not negotiate. Enabling TLS
makes it offer VeNCrypt (type 19), which AVNC supports.

The server certificate is issued from the homelab CA at deploy time
(`scripts/issue-wayvnc-cert.sh`) with the SAN
`tv-browser1.homelab.stephane-klein.info`. Clients verify it against
`certs/ca/ca.crt`, which the workstation already trusts. Connect by that name,
not by the Netbird IP, or the hostname check fails:

```sh
vncviewer -X509CA certs/ca/ca.crt \
  tv-browser1.homelab.stephane-klein.info::5900
```

In Remmina, set the CA certificate field to `certs/ca/ca.crt`.

## Known limitations

- The TV drops the HDMI signal when it switches to another input; the output
  comes back when the input returns, but `kmscon` must not have taken the GPU
  back in the meantime.
- The key fallback for input selection walks a list that mixes the tuner,
  channels and apps; it is model- and content-dependent. IP Control is the
  reliable path on this set.
- The static PipeWire sink targets `hw:0,3`. That is the PCM that carries the
  TV's ELD at 1080p60; if the mode or the pipe changes and the ELD moves to
  another PCM, the sink must be updated.
- Without the IP Control token, `input` falls back to the key sequence and
  there is no state read at all.
- 4K is out of scope; 1080p is the validated mode.
- LibreWolf is a pinned AppImage (161.0-1) extracted in `/opt/librewolf`;
  updating it means changing the URL in `instance.yaml.j2` and re-running the
  extraction.
- The TV drops off the network when it goes to standby, so the input switch at
  session start fails; wake it first with `wake` (the magic packet works from
  the host, not from a container), or rely on the next `input` call.
- The screensaver pictures come from Wikimedia Commons. The fetch needs
  internet and runs by hand; the instance keeps the last published set.
- The screensaver runs a second LibreWolf profile. It uses memory while it is
  on screen, and it stops on the first input.
- The place and credit lines come from the file metadata. A few descriptions
  are long or odd; edit `.screensaver/manifest.json` before publishing to fix
  one.
- The audio guard reads `pcm3p`. If the HDMI sink moves to another PCM, update
  the path in `files/tv-screensaver`.
- LocalSend is a desktop application. Its text is small from the sofa. The
  dock works with the laptop touchpad or the phone's VNC trackpad, not with
  the Samsung remote, which only controls the TV.
- LocalSend discovery uses multicast, and Netbird does not forward it. Add the
  TV as a favorite by IP.
- The screensaver does not start while LocalSend has focus. Close LocalSend
  to let the slideshow return.
- The bottom 10 pixels are an invisible hotspot. A click there shows the dock
  instead of reaching the page.
- Thunar is a desktop application, so its text is small from the sofa. It
  shows image thumbnails, but video thumbnails need `tumbler-extras` and the
  GStreamer codecs.
- Thunar displays a warning because the session runs as root. The session
  needs root for the DRM and audio devices, so the bar stays. It does not
  block navigation.

