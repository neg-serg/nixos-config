# NixOS Features Overview

Human-curated notes on how `features.*` flags are composed and overridden in this
repo — profile cascades, unfree policy, exclusions, and notable behaviors.

> **Exhaustive flag reference:** read the declarations — every `features.*` flag carries its type,
> default and description in `modules/features/`, in the file named after the domain that owns it.

## Effective Flags

Raw `features.*.enable` values record user intent (profiles and hosts write them). The effective
check is `config.lib.neg.enabled "<path>"`: it requires the flag itself, every enabling ancestor
(`"gui.qt"` requires `"gui"`), and the cross-namespace `requires` / `blockedBy` edges in
`lib/feature-requires.nix` (`system.rolloutWatch` requires `security.agentSwitch`; `devSpeed`
blocks `web.tools`, `gui.qt`, `gui.pleamar`, `fun`, `dev.ai`, `torrent`). Disabling a parent never
rewrites child flags, so `mkForce` is not used; a child may stay raw `true` while inactive.
Modules must gate through `config.lib.neg.enabled` rather than reading
`config.features.<flag>.enable` directly (the `feature-flags` check rejects raw reads outside
`modules/features/` and `modules/profiles/`).

## Profiles

- `features.profiles`: list of active bundle profiles (default: `["desktop"]`)
  - Available: `desktop`, `gaming`, `dev` (enforced by an enum).
  - Each profile sets feature-flag defaults via `modules/profiles/<name>.nix`
    (`mkDefault`); order matters — later profiles override earlier ones.
  - You can still override any option after the profiles are set.
- `profiles.<name>.enable`: a separate option family, unrelated to
  `features.profiles`. It gates kernel/performance/security/network settings:
  `debug`, `performance`, `security`, `vm`, `work` (declared next to their
  subsystems), `games` (`modules/user/games/`) and `network`
  (`modules/system/net/`). These do not select bundles.
- `servicesProfiles.<name>.enable`: per-service toggles declared in
  `modules/profiles/services.nix` (AdGuard Home, Unbound); hosts set them
  directly.

## Unfree Policy

Unfree packages are allowed globally:

- `flake/lib.nix` (`config.allowUnfree = true`) — applied to all system `pkgs`.
- `flake/lib.nix` (`mkPkgs`) — nixpkgs config for the flake's own package builds.

The per-feature allowlist (`features.allowUnfree.*` + `features-data/`) was
removed — it was never read by any module.

## Package Exclusions

The `features.excludePkgs` filter was removed: nothing in the repo (or in the `neg-pkgs` flake input)
ever read it into a curated list, and the `config.lib.neg.pkgsList` helper its comment referenced was
never implemented. Dev tooling is gated where it is installed instead — `features.dev.cpp` /
`features.dev.java` control their package lists (`modules/user/nix-maid/sys/dev.nix`,
`modules/dev/java/`), `features.dev.rust` gates the host list in
`hosts/trantor/services/policy.nix`, and `flake/devshells/*` stay static by design.

## Notable Behaviors

- **nix-index / nix-locate** (`features.nix.nixIndex.enable`, default on): installs the
  `nix-index`/`nix-locate` wrapper pointed at a pinned prebuilt `/bin`-only database from
  `nix-community/nix-index-database` and enables zsh/bash missing-command suggestions via
  `programs.nix-index` (`modules/nix/nix-index.nix`). No `nixindex` timer/service, no `.tack`
  pin, and no automatic package run/install (`NIX_AUTO_RUN` stays unset).
- **fast-nix-gc** (`features.nix.fastGc.enable`, default off, on for trantor): installs
  Mic92's `fast-nix-gc` and `fast-nix-optimise` (`pkgs.neg.fast-nix-gc`, tack pin
  `fast-nix-gc`) and imports upstream's `services.fast-nix-gc` / `services.fast-nix-optimise`
  units with `automatic = false` (`modules/nix/fast-gc.nix`). No timers: GC and dedup are
  run by hand (`sudo fast-nix-gc ...`, `sudo fast-nix-optimise ...` or `systemctl start`).

- **Joern** (`features.dev.joern.enable`, default on): puts on-demand launchers for `joern` and its
  companion CLIs on PATH (`modules/dev/joern.nix`); the closure is built on first use and pinned
  under `~/.local/state/nix-apps/joern` instead of entering `system-path` (replaces the bare
  `features.dev.pkgs.joern` boolean).
- **AWS Emulator** (`features.dev.awsEmulator.enable`, default off): installs only the
  `aws-emulator` CLI from the separate [`nix-aws-emulator`](https://github.com/olafkfreund/nix-aws-emulator)
  flake; no service is imported or started. The wrapper disables telemetry by default. It
  repackages AWS's prebuilt `.deb` from a mutable `latest` URL, so an upstream release can
  temporarily cause a fixed-output hash mismatch. The module currently pins the AWS-signed
  1.0.828 archives locally until the wrapper updates its stale 1.0.583 source pin.
- **Vivaldi** (`features.web.vivaldi.enable`): installed with Wayland flags
  (`--ozone-platform-hint=wayland`) and loopback CDP on `127.0.0.1:9222` for the rutracker
  workflow (no `--remote-allow-origins=*`); extensions force-installed via Chromium managed policies
  (SurfingKeys); Chromium policies applied: disabled password manager, blocked notifications, no
  metrics, standard safe browsing, disabled search suggestions, no sync, home button shown.
- **Yandex Browser sandbox** (`features.web.yandexBrowser.enable`, default off): on-demand
  package from the pinned `github:miuirussia/yandex-browser.nix` flake (nixpkgs dropped it in
  2025) launched through bubblewrap with private HOME/profile at
  `~/.local/share/yandex-browser-sandbox/home`, private `/tmp` and `/run`, and only
  Wayland/PipeWire sockets, `/dev/dri`, read-only `/nix/store`, `/etc` and `/sys` exposed; no
  DBus, SSH/GPG agents, keyrings, X11 or host home. Requires a Wayland session; it does not
  change the default browser.
- **Default browser** (`features.web.default`): the selected record is exposed at
  `config.lib.neg.web.defaultBrowser` with fields `{ name, pkg, bin, desktop, newTabArg }`;
  the full table is `config.lib.neg.web.browsers` (currently only `vivaldi`).
- **RetroArch full** (`features.emulators.retroarch.full`): use `retroarchFull` with extended
  (unfree) cores.
- **Declarative Wine apps** (`features.wine.enable`): Wine runtime
  (`wineWow64Packages.stable` + `winetricks`) and the `wineapps` CLI; per-app prefixes in
  `~/.local/share/wineprefixes/<app>` (bind → `/gamez/main/wineprefixes`), registry at
  `/etc/wineapps/apps.json`. Apps are declared in `features.wine.apps.<id>`
  (installer/executable/winetricks/...); see the `wine-apps` DSH skill for the add/remove workflow.
- **Scrobbling** (`features.media.audio.listenbrainzMpd`): installs `listenbrainz-mpd`
  (MPD → ListenBrainz) and emits its user unit only when
  `secrets/home/listenbrainz-mpd.sops.yaml` (key `token`) exists — no secret, no unit.
  `apiUrl` can point at the local Koito hub (`servicesProfiles.koito`, loopback 4110, starts
  without any secret); the mpdas/Last.fm path stays unchanged until the new one is verified.
  Both scrobblers follow `aurora-daemon` on `127.0.0.1:6600` (system MPD is removed).
- **aurora** (`features.media.audio.aurora`): playback lives in the user `aurora-daemon`
  service on loopback `127.0.0.1:6600` with the SOPS `mpd-password`; the window and
  `aurora-focus` connect as MPD clients, so closing the window does not stop the music.
  The `aurora-mpris` user unit serves `org.mpris.MediaPlayer2.aurora` from the daemon, so MPRIS
  and the shell media card survive a closed window; the window's sidecar is held off the bus.
- **Soulseek auto-download** (`features.media.audio.slskAutodl`, default on, requires aurora):
  runs the `aurora-autodl` user bridge (from the `aurora` pin's `integrations/slsk-autodl/`) that
  listens for `playlistadd` of `vk:` tracks from `aurora-daemon`, downloads them via Soulseek
  through the `aurora_slsk` plugin in Nicotine+, and replaces playlist entries with local files
  under `/home/neg/music/Soulseek/autodl`. Installs `aurora-vk` (`chats`/`tracks`/`add`/`status`/
  `autodl`/`retry`/`setup-nicotine`). Enablement in Nicotine's own config is done once via
  `aurora-vk setup-nicotine` so ordinary switches never restart the GUI.
- **Video wallpaper** (`features.gui.wallpaperVideo`, default off): `wallpaper-video.service`
  plays `~/pic/wl/video/waterfall_loop.mp4` in an mpv window that hyprwinwrap pins behind the
  desktop (`files/gui/hypr/hyprwinwrap.lua`). Off by default because `wl-daemon` owns the
  background layer and the pinned window would cover its still image — exactly one of the two may
  be active. The clip comes from the HunyuanVideo recipe in the header of
  `modules/user/session/wallpaper-video.nix`.
- **Evangelion GTK theme** (`features.gui.gtkTheme = "Evangelion"`, optional): installs
  `evangelion-gtk-theme` from `github:daedalus/Evangelion-GTK` and uses its GTK 3/4 sheets;
  `features.gui.iconTheme = "Evangelion"` selects the matching icon theme. The optional OFL
  fonts are not packaged, so the stylesheets fall back to the installed system fonts.
- **Retro phosphor terminal** (`features.gui.retroTerm`, default on): adds the
  `kitty-crt` launcher, `Consoleet Terminus` OTF fonts (Cyrillic included) and the
  `--class crt` kitty window bound to `Super+Ctrl+R` (raises an open `crt` window or
  launches one) and to `crt.desktop` (`StartupWMClass=crt`). `files/kitty/crt.conf`
  is a standalone config (no `font_zoom.py` watcher and no `shell-theme` include),
  sized for an exact integer multiple of the native 8x16 px strike at scale 2
  (`font_size 18` = 3x, cell 24x48 device px; 12 and 24 are 2x and 4x). `Ctrl+Alt+1/2/3`
  inside the window switch phosphor preset live (`crt-amber`, `crt-green`, `crt-vga`,
  generated by `palcomp` from consoleet-utils) without touching `shell-theme`.
- **LAN HTTPS entry point** (`features.net.caddy.enable`, default off): one Caddy instance serves
  the web services that were moved off the LAN, with a certificate from its own local CA (no ACME,
  no public name). Sites are declared in `hosts/trantor/services/policy.nix` as
  `features.net.caddy.vhosts.<name> = { listen; upstream; extraConfig; }` — one HTTPS port per
  service, because the household clients resolve `trantor.local` over mDNS and a path-prefix layout
  breaks apps that emit absolute URLs. Every site carries `basic_auth`: the bcrypt hash is
  `files/net/caddy-basic-auth` (world-readable on purpose, derived from a random 24-character
  password), the password itself is `secrets/caddy-basic-auth.sops.yaml` (`sops -d`). The admin
  API (`:2019`) and auto HTTP->HTTPS redirect (`:80`) are disabled; config changes restart the unit.
  The CA certificate is published at `/etc/caddy/root.crt` for a one-time client import.
- **Nix binary cache** (`servicesProfiles.harmonia`, enabled on trantor behind Caddy): harmonia
  serves trantor's `/nix/store` on `127.0.0.1:5010` and Caddy publishes it as
  `https://192.168.0.10:8446` (same basic auth as every vhost). narinfo are signed with
  `sops.secrets."harmonia-sign-key"` (`secrets/harmonia-sign-key.sops.yaml`); clients add
  `substituters = https://neg:<password>@192.168.0.10:8446` (or a netrc entry),
  `trusted-public-keys = trantor-cache-1:pxj5cO4ABguIvcwEebd/aF5g9J+9QM0OEsu8ar0Tm/g=`, and
  point `NIX_SSL_CERT_FILE` at `/etc/caddy/root.crt` or append its CA to the bundle.
- **Glance dashboard** (`servicesProfiles.glance`, enabled on trantor behind Caddy): serves a
  loopback dashboard on `127.0.0.1:5678`, published as `https://192.168.0.10:8447`. The default
  Home page has search, clock/calendar and bookmarks for the Caddy-fronted LAN services.
- **TorrServer** (`servicesProfiles.torrserver`, enabled on trantor behind Caddy): torrent
  streaming web UI/DLNA front-end on `127.0.0.1:8095`, published as
  `https://192.168.0.10:8448`, with its state under `/var/lib/torrserver`. `servicesProfiles.rqbit`
  exposes the alternative Rust daemon (off by default, loopback `127.0.0.1:3030`).
- **Sunshine** (`servicesProfiles.sunshine`, enabled on trantor, optional): Moonlight game
  streaming as a user-service in the graphical session; its TCP/UDP ports are open only on
  `net1`. Disable the profile when not needed; `capSysAdmin` stays off unless DRM/KMS capture is
  required.
- **Patched Proton builds** (`proton-ge-bin`, `proton-cachy-bin`): WOW64/COPYPREFIX/SteamDeck
  defaults plus the prefix-size patch from `files/patches/proton-decrease-prefix-size.patch`.
  Both are on-demand flake attrs materialised into Steam's `compatibilitytools.d` by login
  oneshots, so they do not enter the system closure.
- **Passwordless switch is on** (`features.security.agentSwitch.enable` and
  `features.system.rolloutWatch.enable`, both true on trantor): they move together — the watcher's
  only consumer is the root unit the switch installs. A clean `main` commit deploys through
  `nixos-agent-rollout` within two minutes; risky paths still need `just switch-sudo`, which
  prompts because `security.pam.sshAgentAuth` is off too.
- **Module signature enforcement** (`features.security.moduleSigEnforce.enable`, default off,
  on on trantor): sets `module.sig_enforce=1` and boots the `kernelPackages.rebuildImage` build
  with `modules.cer` embedded in `system_extra_cert` (rewrites `boot.json` after the stock
  `bootspec.writer` and updates `$out/kernel`). Hotplug for nix-built modules keeps working;
  unsigned external `.ko` files are rejected. The recovery UKI stays on the plain kernel
  without `sig_enforce` as a rescue path.
- **Lanzaboote Secure Boot UKIs** (`features.security.lanzaboote.enable`, default off, on on
  trantor): replaces the `systemd-boot` installer with `lzbt` (module still uses
  `systemd-boot` for the menu, inheriting `timeout`, `console-mode` and `editor=false`).
  UKIs are signed at switch time with `/var/lib/sbctl` keys (`sbctl create-keys` must run
  first — keys must exist in `/var/lib/sbctl`; on trantor they are copied from the pre-existing
  `/etc/secureboot/keys` and `environment.etc."sbctl/sbctl.conf"` points `sbctl` CLI at the same
  keydir, bypassing nixpkgs' legacy `DatabasePath=/etc/secureboot`); `boot.json` keeps pointing at the `rebuildImage` kernel so `module.sig_enforce=1`
  composes with it. Recovery UKI is signed on the host and placed at
  `EFI/Linux/zz-recovery.efi` (auto-discovered Type #2 entry outside `lzbt` GC patterns),
  and legacy `nixos-*.conf` BLS entries are removed. Key enrollment is done by `sbctl enroll-keys`
  from Linux in UEFI Setup Mode, not by `systemd-boot` auto-enrollment. `modules/system/boot/` is a rollout
  risky path, so Lanzaboote changes require manual `just switch-sudo`.
- **LAN audio** (`features.media.audio.lanAccess.enable`): the PipeWire RTP multicast sink
  (system MPD is removed; playback is `aurora-daemon` on `127.0.0.1:6600`). AirPlay (`shairport-sync`)
  uses the SOPS `shairport-password` secret. There is no Pulse-compatible TCP server any more:
  the protocol carries no authentication, so any host on the LAN could capture the microphone,
  not just play audio.
- **Pleamar shell** (`features.gui.pleamar.enable`, default off): per-scene systemd user units
  (`pleamar-<scene>.service`) run `pkgs.pleamar` on `~/.config/pleamar/shells/<scene>/<scene>.plm`
  with memory/CPU caps, a `pleamar-health` hang watchdog, and nix-maid links of
  the scene tree of `github:neg-serg/pleamar-config` (`shells/`, `lib/`) plus a generated
  `~/.config/pleamar/autostart`. The flag is what
  makes pleamar the session's shell; the theme pipeline that feeds its palette is
  `pkgs.pleamar-theme` (the pleamar-config flake's own package).

## Ready-Made Configurations

- Full: `nix build .#nixosConfigurations.trantor.config.system.build.toplevel`

Switch examples:

- `just switch-sudo` (builds as the user; `sudo nixos-rebuild` cannot fetch the private aurora input)

## Developer Notes

- Commit subjects are enforced to start with `[scope]` via a local hook in `.githooks/commit-msg`.
  - Enable it with: `git config core.hooksPath .githooks` or `just hooks-enable`
