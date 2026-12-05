{
  neg,
  pkgs,
  config,
  lib,
  inputs,
  ...
}:
{
  # unbound-hosts.nix is generated data (a list), imported by services/policy.nix —
  # not a module, so it stays out of the auto-import.
  imports = [
    # bootvine — live tree of the boot's systemd jobs on the console (tty12),
    # from the systemd initrd through stage 2 and shutdown. Enabled below.
    inputs.bootvine.nixosModules.default
  ]
  ++ neg.importDir {
    dir = ./.; # unbound-hosts.nix is generated data (a list), not a module
    includeDirs = true;
    exclude = [ "unbound-hosts.nix" ];
  };
  system.preserveFlake = false;

  # Composable profiles: order matters, last wins on conflicts
  features.profiles = [
    "desktop"
    "dev"
    "gaming"
  ];
  # Password hash from SOPS (kept out of Nix store).
  # sops-nix with key="password_hash" extracts just the hash value from the YAML file.
  sops.secrets."user-password-hash" = {
    sopsFile = config.lib.neg.path "secrets/home/user-password-hash.sops.yaml";
    format = "yaml";
    key = "password_hash";
    mode = "0400";
  };
  users.main.hashedPasswordFile = config.sops.secrets."user-password-hash".path;

  # Console font (tty1-6 and the log TTYs; the boot screen is bootvine's tty12)
  console = {
    earlySetup = true;
    font = "${pkgs.terminus_font}/share/consolefonts/ter-124n.psf.gz";
  };

  # No boot splash: bootvine (below) draws the boot itself, from the initrd on.

  # Boot screen: a live tree of the boot's systemd jobs on tty12, instead of
  # the scrolling kernel/systemd lines. It starts in the systemd initrd (the
  # only initrd left on 26.11) and follows the switch to the real root, the
  # boot up to the default target and the shutdown. The console comes back once
  # graphical.target is reached or greetd switches to its own VT.
  # tty12 is bootvine's: the kernel journal viewer moved to tty17 accordingly
  # (modules/system/console/log-ttys.nix) — two writers on that VT would interleave.
  services.bootvine.enable = true;

  # Do not let switch-to-configuration start bootvine again on every switch.
  # It is a boot-time job: Type=simple means it goes inactive as soon as
  # kmscon exits, and switch-to-configuration's "start units that were not
  # active previously" then starts it on *every* activation (journal
  # 2026-12-01 15:48/15:49: kmscon on /dev/tty12 from bootvine.service). Each
  # such start switches the display to tty12 and back — the visible screen
  # flicker. RemainAfterExit keeps the service active(exited) after the boot
  # job is done, so an unchanged activation has no reason to start it again;
  # Type stays simple, so boot ordering with greetd is unchanged (a oneshot
  # type would make greetd wait for the boot job to finish).
  systemd.services.bootvine.serviceConfig.RemainAfterExit = true;

  # The greetd pre-start is the host-side variant of pleamar's login block
  # (modules/login.nix, commit f38bc7e): the same bootvine gate, but polling
  # SubState. pleamar polls ActiveState, and the RemainAfterExit above keeps
  # bootvine at active(exited) after the handover, so the upstream loop would
  # always spin its full 3 s cap on this host — a visibly late login prompt.
  # Keep the override while RemainAfterExit is set: it leaves as soon as the
  # console is actually handed over (~0.4 s). The wait itself is still needed:
  # bootvine re-activates tty12 every frame until it sees greetd's start job,
  # and a greetd VT switch before that brings tty12 back and the logind session
  # never goes active (2026-11-12, CBackend::create() failed!). The 3 s cap
  # keeps a wedged bootvine from holding greetd.
  systemd.services.greetd.preStart = lib.mkForce ''
    while ! ls /dev/input/event* >/dev/null 2>&1; do
      sleep 0.2
    done
    i=0
    while [ "$i" -lt 60 ]; do
      # RemainAfterExit keeps ActiveState at `active` for the rest of the boot,
      # so the poll has to read the phase: `running` while kmscon still owns
      # tty12, `exited` once it handed the console over (~0.4 s in).
      case "$(systemctl show -p SubState --value bootvine.service 2>/dev/null)" in
        running | start-pre | start | start-post | reload | auto-restart)
          sleep 0.05
          i=$((i + 1))
          ;;
        *) break ;;
      esac
    done
  '';

  # Host-specific overrides (above profile defaults)
  # PGO build of Determinate Nix (github:neg-serg/nix-optimized): -18 % on the toplevel eval,
  # lazy-trees intact, same drvPath. The rebuild restarts nix-daemon; if it ever breaks,
  # the way back is `nixos-rebuild switch --rollback` from a TTY.
  features.nix.pgoNix.enable = true;

  # PATH-level Rust coreutils (experiment; tradeoffs and rollback note live in
  # modules/cli/tools.nix). Set false to get the GNU binaries back.
  features.cli.uutils.enable = true;

  features.web.vivaldi.enable = true;
  features.web.default = "vivaldi";
  features.mail.vdirsyncer.enable = false; # Disabled: no Google OAuth credentials (missing secrets/home/vdirsyncer/google.sops.yaml)
  features.mail.mbsync.enable = false;
  features.net.zapret2.enable = true; # Zapret2 DPI bypass (nfqws2)
  features.net.rknDomains.enable = true; # RKN blocklist -> zapret2 hostlist
  features.net.netHealth.enable = true; # Periodic net/DNS/zapret2 health check with self-heal
  features.net.ntfy.enable = false; # local ntfy push server (:2586) off; net-health still checks, transitions go to journald
  features.net.ceno.enable = true; # Ceno/Ouinet P2P client (censorship-circumvention node)
  features.net.proxy.enable = true; # sing-box SOCKS5 proxy (+ xray.service), no full-TUN mode
  features.virt.docker.enable = true; # Podman + docker-compat stack (for the Ceno/Ouinet container)
  features.dev.ai.rocm.enable = true; # ROCm training tooling: nightjob + rocm-smi (torch comes from `nightjob env init` wheels)
  features.dev.ai.crawl4ai.enable = false; # Crawl4AI server off: unused; its podman image + python env are the only cost (~130 MiB unique closure)
  features.dev.unity.enable = true; # unityhub-proxy / unity-proxy: Unity Hub + `unity` CLI through the SOCKS5 proxy
  features.dev.java.enable = false; # no Java work here — keeps the ~630M Maven/JDK stack out of the closure
  features.dev.craftAnything.enable = true; # reverse-engineering workbench (GUI + CLI + MCP), built on first use
  services.speechd.enable = false; # no screen reader — drops speech-dispatcher + MBROLA voices (~650M)
  # libvirtd stays off: no libvirt domain is defined declaratively, and the flag
  # pulls qemu_kvm plus the libvirtd stack (~500 MiB of system closure) for VMs
  # that are shut off. The VM images under /var/lib/libvirt are untouched.
  features.virt.libvirtd.enable = false;
  # Auto-rollout: the watcher in modules/user/nix-maid/sys/user-services/
  # rollout-watch.nix deploys new commits every two minutes through
  # nixos-agent-rollout and reports to desktop + Telegram (and to ntfy when
  # features.net.ntfy is on). Changes under rolloutWatch.riskyPaths only produce
  # a "switch by hand" report instead of being applied.
  features.system.rolloutWatch = {
    # Off together with features.security.agentSwitch: the watcher's only consumer
    # is that root unit, so without it every tick would start nothing and report a
    # failure. Re-enable the pair together.
    enable = false;
    # Host glue and policy control rollout, firewall and SSH; VPN/networking can
    # cut the host off. A bad edit there must require a manual switch instead of
    # deploying in 2 min.
    riskyPaths = lib.mkAfter [
      "hosts/trantor/default.nix"
      "hosts/trantor/services/policy.nix"
      "hosts/trantor/services/vpn.nix"
      "hosts/trantor/networking.nix"
    ];
    # Only reported while the local ntfy server (features.net.ntfy) exists.
    ntfyUrl = lib.mkIf config.features.net.ntfy.enable "http://127.0.0.1:2586/system";
    telegramSender = lib.mkIf config.trantor.telegram.enable config.trantor.telegram.sender;
  };
  # Weekly bump of the inputs that point at neg's own repositories: the user
  # timer commits flake.lock locally (aurora included, and its package must
  # build) and rollout-watch reports it, then waits for `just switch-sudo`.
  # `just bump-own --all` adds nix-optimized, whose next switch recompiles Nix.
  features.system.flakeBump.enable = true;
  # Declarative Wine apps — features.wine.apps.<id>; managed via the `wineapps`
  # CLI (list/install/uninstall/run). Workflow: see the wine-apps DSH skill.
  features.wine.enable = true;
  features.wine.apps = { }; # Windows apps for the wineapps CLI; add only what you need
  features.gui.vicinae.manageConfig = true; # Nix-managed vicinae theme/settings (neg.nvim-style)
  # Hyprwhspr (features.gui.hyprwhspr): hold ALT+` to dictate into the focused
  # window — the speech-stack whisper.cpp server (:8002) transcribes on the GPU
  # with large-v3-turbo, the text is pasted and copied to the clipboard.
  features.gui.hyprwhspr.enable = true;
  # Pleamar shell (features.gui.pleamar): this is the session's shell — bar,
  # panels, notifications, toast and launcher run as their own units, all
  # 18 scene files compile, and the panels' frame cost is inside the screen's
  # own period. It is the only shell in the tree: the
  # Quickshell reference panel and its `quickshell.service` are gone, so
  # nothing else competes for the bottom edge.
  features.gui.pleamar.enable = true;
  # Sonda (features.gui.sonda): a file manager whose search knows the contents
  # of the files, with its window as one more pleamar scene. Installed, not
  # autostarted: the window starts the reader itself, and the models come with
  # the first `sonda setup` (865 MB into ~/.local/share/sonda).
  features.gui.sonda.enable = true;
  # Wallpaper picker (features.gui.wallpaperPicker): the swatch deck — the pleamar
  # scene `picker` since the port, on M4+C+w — browses ~/pic/wl and hands the chosen
  # card to wl-daemon (`wl img {}`), so the login screen, the bar accent and
  # `wl restore` keep following one owner. Its unit is on demand, not autostarted.
  features.gui.wallpaperPicker.enable = true;
  # Weekly incremental refresh of the MERT similarity index (music-index): warm
  # runs embed only new/changed albums. --layer -1 pins the settings of the
  # index built on 2026-10-12; without it the timer would rebuild everything,
  # because the default layer for MERT-v1 is -2.
  features.media.audio.musicTagging.autoIndex = {
    enable = true;
    # One weekly pass refreshes the index, the MTG tags and the mood/genre
    # playlists; every step skips work whose inputs did not change.
    tagsAndPlaylists = true;
    # Describe new arrivals with the GPU engine (3-6 s each with
    # describeEngine = "auto", so 50 tracks are ~5 min); if the GPU is busy the
    # CPU fallback makes the same pass a couple of hours, which the 04:00 slot
    # and the idle IO class can absorb. Feeds the mf playlists.
    describeLimit = 50;
    extraArgs = [
      "--layer"
      "-1"
      # MERT inference on the ROCm wheel aborted with "Memory access fault by
      # GPU node-1 ... Page not present" (kernel 7.2.7, torch 2.13.0+rocm7.1,
      # 2026-10-12) and left a 1.6 GiB core dump; the weekly run stays on CPU
      # until that is understood. `music-embed --device cuda TRACK.flac` is the
      # one-file way to retest.
      "--device"
      "cpu"
    ];
  };
  # Music Flamingo (music-describe) is a 15.4 GiB checkpoint that lives outside
  # the HuggingFace cache, so point the wrapper at the directory instead of the
  # hub id — otherwise the first run downloads it again into hfHome.
  features.media.audio.musicTagging.describeModel = "/zero/ai/music-ai/music-flamingo";
  # GPU first (3-6 s per track), CPU fallback when ollama or a game holds
  # the VRAM — the nightly describe step and the voice command then never
  # fail, they only get slower.
  features.media.audio.musicTagging.describeEngine = "auto";
  hardware.gpu.corectrl.enable = true;
  # Override default networkUnits: trantor uses systemd-networkd, not NetworkManager
  features.system.logTtys.networkUnits = [
    "systemd-networkd.service" # Primary network configuration
    "sshd.service" # SSH daemon
    "nftables.service" # Firewall
  ];

  # Primary user (single source of truth for name/ids)
  users.main = {
    name = "neg"; # login stays ASCII: home, groups and every path depend on it
    uid = 1000;
    gid = 1000;
    description = "Sergey Miroshnichenko"; # GECOS/real name: who/finger/lock screens
  };

  # Authorize the existing local key for sudo only, without also granting it
  # SSH login access. The /etc file points into the root-owned Nix store.
  security.pam.sshAgentAuth.authorizedKeysFiles = [ "/etc/ssh/sudo_authorized_keys.d/%u" ];
  environment.etc."ssh/sudo_authorized_keys.d/neg" = {
    source = ./sudo-authorized-keys.pub;
    mode = "0444";
  };

  # Host-specific feature toggles
  features.dev.ai.herdr.enable = true; # Herdr — agent runtime: workspaces/panes for dsh sessions, state sidebar
  features.dev.pkgs.joern = false; # Joern (2.9 GB JVM stack) off: not used on this host
  features.llm.enable = true; # Local LLM stack: Ollama (ROCm, models on /zero/ai/ollama), voxinput
  features.text.wordcraft.enable = true; # WordCraft — Word-style word processor, replaces LibreOffice
  features.apps.craftApps.enable = true; # ArtCraft suite (vector/design/DAW/slides/sheets/CAD) as on-demand launchers
  features.hardware.usbAutomount.enable = true;
  features.hardware.bluetooth.enable = true; # BlueZ — BT audio + HID (gamepads/keyboards/mice), needs kernel BT_HIDP/UHID
  # MediaTek MT7927/MT6639 WiFi: in-tree since 7.3 — the mt76 mt7925e driver is
  # built from modules/system/kernel/overlay.config (H22, CONFIG_MT7925E=m), so
  # the out-of-tree cmspam/mt7927-nixos package is gone. Bluetooth was always
  # in-tree (BT_MTK + BT_HCIBTUSB_MTK); the MT6639 RAM-code blob comes from
  # hosts/trantor/hardware/system.nix.
  features.input.kanata.enable = true; # Caps→Ctrl + q+w→esc chord (F+J toggles it)
  features.input.ruHotkeys.enable = true; # us layout in kitty/mpv on focus (RU hotkey fix)
  features.input.neru.enable = true; # Ctrl+Alt+… hints/grids/vim-keys navigation (neru daemon)
  # features.security.tpmSudo.enable = true; # TPM-backed passwordless sudo — flip AFTER enabling fTPM in UEFI/BIOS
  # Agent-triggered root switch: whoever can write /etc/nixos can get root without
  # a password through nixos-agent-rollout. Off for now; switches go through
  # `just switch-sudo` (which prompts on purpose).
  features.security.agentSwitch.enable = false;
  # AppArmor confinement for the network-facing daemons: the system ones
  # (sshd, unbound, AdGuard Home, ntfy, avahi) and the session ones that parse
  # network data as user neg (sing-box, transmission, aria2). sshd and unbound
  # are "enforce"; the rest ship in "complain" (denials logged, nothing
  # blocked) and get flipped one at a time after reviewing
  # `just apparmor-denials <daemon>`: modules/security/apparmor.nix.
  #
  # sshd's enforce mode requires the unit to run without NoNewPrivileges: its
  # sessions must leave the profile (ux), and the kernel refuses a
  # confined->unconfined transition under no_new_privs
  # (`operation="exec" ... info="no new privs"`), which denies every login.
  # modules/servers/openssh carries the matching comment.
  features.security.apparmor.enable = true;
  features.security.apparmor.sshd = "enforce";
  features.security.apparmor.unbound = "enforce";

  # nixpkgs 26.05: service users need explicit isSystemUser + group.
  # Defined at host level because server modules gate behind mkIf cfg.enable,
  # which may be false while the NixOS service module still defines the user.
  # The three services share one user shape: a system user in a group of the
  # same name.
  users.users = lib.genAttrs [ "sshd" "adguardhome" "unbound" ] (name: {
    isSystemUser = true;
    group = name;
  });
  users.groups = lib.genAttrs [ "sshd" "adguardhome" "unbound" ] (_: { });

  environment.systemPackages = [
    pkgs.nodejs # Node.js — required by npx, MCP servers, git hooks
    pkgs.wtype # Wayland keyboard input simulator (Ctrl+Space→Tab)
    pkgs.kanata # keyboard remapper (Caps→Ctrl, etc.)
  ];
}
