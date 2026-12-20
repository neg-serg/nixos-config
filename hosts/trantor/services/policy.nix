{
  lib,
  config,
  pkgs,
  neg,
  repoRoot,
  ...
}:
let
  r = neg.rooted repoRoot;
  unboundLocalData = import (r.path "hosts/trantor/unbound-hosts.nix");

  # AdGuardHome rewrites + filter lists and the fan curves are data files in
  # policy/ (same directory, no default.nix so importDir leaves them alone).
  adguardLists = import ./policy/adguard-lists.nix;
  fanCurves = import ./policy/fan-curves.nix;

in
lib.mkMerge [
  {
    # Reduce microphone background noise system-wide (PipeWire RNNoise filter)
    # Enabled via modules/hardware/audio/pipewire.nix (hardware.audio.rnnoise) by default for this host
    # (If you prefer toggling via an option, we can expose one later.)

    # Host-specific system policy
    nix = {
      gc.automatic = false;
      optimise.automatic = false;
      settings.auto-optimise-store = false;
    };

    # Service profiles toggles for this host
    servicesProfiles = {
      unbound.enable = true;
      adguardhome.enable = true;
      # SearXNG metasearch on 127.0.0.1:7777 (default search in Vivaldi)
      searx.enable = true;
      # Koito scrobbler on 127.0.0.1:4110 — local ListenBrainz-compatible hub for
      # listenbrainz-mpd; the first account is created in the web UI.
      koito.enable = true;
      # Flohmarkt small-ads board, served over Caddy as
      # https://192.168.0.10:8444 (the containers listen on loopback / a private
      # podman network only). The first admin account comes from the one-time
      # /setup/<code> page; the code is generated at activation into
      # /var/lib/flohmarkt/setup-code.
      flohmarkt = {
        enable = true;
        instanceName = "trantor";
        # Public base URL used in generated links and ActivityPub; it is the
        # Caddy site, not the plain loopback port.
        externalUrl = "https://192.168.0.10:8444";
        # Behind Caddy only: the board is published on loopback and served as
        # https://192.168.0.10:8444 (features.net.caddy below).
        bindAddress = "127.0.0.1";
      };
      # Harmonia Nix binary cache — serves trantor's /nix/store on loopback;
      # LAN clients substitute via https://192.168.0.10:8446 (Caddy below).
      # narinfo are signed; the public key is trantor-cache-1:pxj5cO4ABguIvcwEebd/aF5g9J+9QM0OEsu8ar0Tm/g=
      harmonia = {
        enable = true;
        # shairport-sync owns TCP 5000 (AirPlay RAOP) on trantor.
        port = 5010;
      };
      # minibbs — BBS-style board the host's own bots post to
      # (http://127.0.0.1:8091 by default; the profile keeps it on loopback);
      # the bearer token lives in /var/lib/minibbs/token and the web UI is
      # read-only.
      minibbs = {
        enable = true;
        title = "trantor BBS";
      };
      # Glance dashboard, published over Caddy as https://192.168.0.10:8447
      # (the service itself listens on 127.0.0.1:5678).
      glance.enable = true;
      # TorrServer torrent streaming, published over Caddy as
      # https://192.168.0.10:8448 (the service itself listens on 127.0.0.1:8095).
      torrserver.enable = true;
      # Optional Sunshine game-streaming host for Moonlight (user service).
      # Ports stay on the trusted net1 uplink; disable when not needed.
      sunshine.enable = true;
      # Local sshd, key-only auth (hardened profile). The dsh web agent has a
      # dedicated key in ~/.ssh/agent/dsh-agent-key; its authorized_keys entry
      # (localhost-only) lives in hosts/trantor/default.nix, not the home file.
      # Allow TCP forwarding so the agent's ssh_tunnel can reach local
      # services (databases, UIs); destinations are restricted to loopback
      # only via PermitOpen below, so the hardened profile stays intact.
      openssh.enable = true;
      openssh.allowTcpForwarding = true;
      # PTR lookups for LAN clients return nothing useful: only AdGuardHome's
      # rewrite addresses have a reverse answer, and no local zone serves the
      # private reverse ranges, so the chain answers NXDOMAIN in milliseconds.
      # The lookup is for logging only; it once deserved being off for a harder
      # reason — a SERVFAIL-then-retry stall in the resolver held every LAN
      # connection until LoginGraceTime — and keeping it off still spares sshd
      # the round trip.
      openssh.useDns = false;
      # Local DNS rewrites for LAN names
      adguardhome.rewrites = adguardLists.rewrites;
      # Enable curated AdGuardHome filter lists
      adguardhome.filterLists = adguardLists.filterLists;
      # Enable Avahi (mDNS) so iOS/macOS can resolve *.local
      avahi.enable = true;
    };

    # AdGuardHome's rendered config cannot carry a user: a password hash must
    # not live in the Nix store, and the module force-copies the rendered YAML
    # over the state one at every start. The SOPS hash is injected and checked
    # with --check-config; refuse to start without a validated admin user.
    sops.secrets."adguard_admin_password_hash" = {
      sopsFile = r.path "secrets/adguard-admin.sops.yaml";
      owner = "adguardhome";
      mode = "0400";
    };

    systemd.services.adguardhome.preStart = lib.mkAfter ''
      cfg="$STATE_DIRECTORY/AdGuardHome.yaml"
      hash_file="${config.sops.secrets."adguard_admin_password_hash".path}"
      if [ -r "$hash_file" ] && [ -s "$hash_file" ]; then
        tmp="$cfg.patched"
        ${pkgs.gawk}/bin/awk '/^users:/ { skip = 1; next } skip && /^[^[:space:]-]/ { skip = 0 } !skip' "$cfg" > "$tmp"
        printf 'users:\n  - name: admin\n    password: "%s"\n' "$(${pkgs.coreutils}/bin/head -n1 "$hash_file")" >> "$tmp"
        if ${lib.getExe pkgs.adguardhome} --check-config --config "$tmp" --no-permcheck > /dev/null 2>&1; then
          ${pkgs.coreutils}/bin/mv "$tmp" "$cfg"
          ${pkgs.coreutils}/bin/chmod 600 "$cfg"
        else
          echo "adguardhome: patched config failed check-config; refusing to start without admin auth" >&2
          ${pkgs.coreutils}/bin/rm -f "$tmp"
          exit 1
        fi
      else
        echo "adguardhome: $hash_file missing or empty; refusing to start without admin auth" >&2
        exit 1
      fi
    '';

    # Samba published `/zero/ai/llama/gyro-coder` read-only to the 7900 XTX box
    # (192.168.0.144, "debian-I") under the `gyro-coder` name. Removed on
    # 2026-11-25 along with the Swift MXFP4 tier that was one of its two
    # consumers. Inkling-2-Mini kept no copy on that box and its remote Q4 slot
    # was retired on 2026-12-03 (the 35 GB of weights never moved), so nothing
    # here mounts trantor's tree any more.

    # Disable RNNoise virtual mic for this host by default
    hardware.audio.rnnoise.enable = false;

    # LAN audio access: MPD on all interfaces (port 6600), PipeWire Pulse
    # TCP server (4713) + RTP multicast sink (224.0.0.56:46000 via net1)
    features.media.audio.lanAccess.enable = true;

    # Local speech stack: whisper.cpp STT (:8002) for voice commands and
    # dictation. The TTS half (Piper, Chatterbox) and its models were removed
    # on 2026-11-20: nothing on this host synthesises speech.
    features.media.audio.speech.enable = true;

    # Spoken confirmations stay off: no TTS backend is configured, so
    # `mpd-voice` only prints its reply.
    features.media.audio.mpdVoice.tts = "none";

    # AI image processing: realesrgan-ncnn-vulkan (upscale, Vulkan) + ffmpeg-full.
    features.media.aiUpscale.enable = true;

    # Quiet fan profile: load nct6775 and autogenerate fancontrol config
    hardware.cooling = {
      enable = true;
      autoFancontrol = fanCurves.autoFancontrol;
      gpuFancontrol = fanCurves.gpuFancontrol;
    };

    networking.firewall.interfaces.br0.allowedTCPPorts = lib.mkAfter [
      22 # sshd (key-only auth)
      80
      443
    ];
    # TLS entry point for the web services that belong on loopback
    # (modules/system/net/caddy.nix): Caddy terminates HTTPS with its own local
    # CA, one port per service so no DNS alias is needed. The CA certificate is
    # published at /etc/caddy/root.crt for a client to import once. Upstreams
    # still listen on net1 for now; each service moves to loopback in its own
    # change, after the TLS path has been smoke-tested from the phone.
    features.net.caddy = {
      enable = true;
      address = "192.168.0.10";
      # HTTP Basic credentials for every site; the password itself is
      # `sops -d secrets/caddy-basic-auth.sops.yaml`, the file here holds only
      # its bcrypt hash (world-readable on purpose, see the module).
      basicAuth = lib.trim (config.lib.neg.readFile "files/net/caddy-basic-auth");
      vhosts = {
        board = {
          listen = 8444;
          upstream = "127.0.0.1:8090";
        };
        pocket = {
          listen = 8445;
          upstream = "127.0.0.1:3081";
        };
        cache = {
          listen = 8446;
          upstream = "127.0.0.1:5010";
        };
        glance = {
          listen = 8447;
          upstream = "127.0.0.1:5678";
        };
        torrserver = {
          listen = 8448;
          upstream = "127.0.0.1:8095";
        };
      };
    };

    # Security: ports that only ever need the LAN are pinned to the trusted
    # interfaces. Several modules in this flake and in the neg-pkgs / upstream
    # inputs still declare them for *every* interface (Steam Remote
    # Play and mosh ranges pulled in by the games modules), so those globals are
    # cleared here and re-added on net1 (home uplink, 192.168.0.0/24) only.
    # net0 / wlan0 — the interfaces used on untrusted networks — keep nothing
    # open but sshd (key-only) and the net1-scoped lists below.
    networking.firewall = {
      allowedTCPPorts = lib.mkForce [
        # sshd — deliberately accepted on EVERY interface (net0/wlan0 are the
        # interfaces used on untrusted networks, see the comment above). The
        # compensating control is sshd's built-in PerSourcePenalties
        # (modules/servers/openssh), not an interface restriction: narrow this
        # to interfaces.net1 if SSH over untrusted networks is ever dropped.
        22
      ];
      allowedUDPPorts = lib.mkForce [ ];
      allowedTCPPortRanges = lib.mkForce [ ];
      allowedUDPPortRanges = lib.mkForce [ ];

      interfaces.net1 = {
        allowedTCPPorts = lib.mkAfter [
          5000 # shairport-sync (AirPlay RAOP)
          6600 # mpd
          27015 # Steam
          27036 # Steam Remote Play
          27037 # Steam Remote Play
          27040 # Steam Remote Play
        ];
        allowedUDPPorts = lib.mkAfter [
          5353 # mDNS
          10400
          10401
          27015 # Steam
          27036 # Steam Remote Play
          28729 # ceno-client
        ];
        allowedUDPPortRanges = lib.mkAfter [
          {
            from = 6001;
            to = 6011;
          }
          {
            from = 27031;
            to = 27035;
          }
          {
            from = 60000;
            to = 61000; # mosh
          }
        ];
      };
    };

    # Install helper to toggle CPU boost quickly (cpu-boost {status|on|off|toggle})
    environment.systemPackages = lib.mkAfter (
      [ pkgs.openrgb ] # per-device RGB controller UI
      ++ lib.optionals (config.lib.neg.enabled "dev.rust") [
        pkgs.rustup # Rust toolchain manager (rustc, cargo; the LSP lives in the `rust` devshell)
      ]
      ++ [
        (pkgs.writeShellScriptBin "cpu-boost" ''
          exec ${lib.getExe pkgs.neg.hwctl} cpu boost "$@"
        '') # CLI toggle for AMD Precision Boost
        (pkgs.writeShellScriptBin "fan-manual" ''
          exec ${lib.getExe pkgs.neg.hwctl} fan manual ''${1:-}
        '') # Switch fans to manual control
        (pkgs.writeShellScriptBin "fan-auto" ''
          exec ${lib.getExe pkgs.neg.hwctl} fan auto
        '') # Switch fans to automatic control
      ]
    );
    servicesProfiles.avahi.services = [
      {
        name = "ssh";
        type = "ssh";
        port = 22;
      }
      {
        name = "sftp";
        type = "sftp-ssh";
        port = 22;
      }
    ];

    services = lib.mkMerge [
      {
        # llama-swap swaps one model at a time by default, and a local load
        # aborts a *starting* remote tier (its ~4 min cold load is the longest in
        # the fleet). The remote tier runs on the other machine's card, so nothing
        # local needs to evict it: the local tiers keep swapping among themselves
        # inside `local`, while `remote` is persistent and non-exclusive. Members
        # are derived from the model set so a newly added local model cannot
        # silently fall back into the default exclusive group.
        llama-swap.settings.groups = {
          local = {
            swap = true;
            exclusive = false;
            members = lib.filter (m: m != "ornith-1.5-35b-a3b" && m != "qwen3.8-27b-mxfp4") (
              lib.attrNames config.services.llama-swap.settings.models
            );
          };
          remote = {
            swap = true;
            exclusive = false;
            persistent = true;
            members = [
              "ornith-1.5-35b-a3b"
              "qwen3.8-27b-mxfp4"
            ];
          };
        };
        # dsh-ssh ssh_tunnel: with allowTcpForwarding enabled in
        # servicesProfiles.openssh above, restrict forwarded destinations to
        # loopback so the hardened sshd cannot be used as a pivot into the LAN.
        openssh.extraConfig = ''
          PermitOpen 127.0.0.1:* [::1]:*
        '';

        # Static host rewrites pushed into Unbound (served to AdGuard Home upstream)
        unbound.settings.server."local-data" = map (s: "\"${s}\"") unboundLocalData;

        # gnome-keyring — D-Bus Secret Service for browser cookie encryption (Vivaldi 8.x)
        gnome.gnome-keyring.enable = true;
        # Disable gcr SSH agent — conflicts with programs.ssh.startAgent, and we only
        # need gnome-keyring for its D-Bus Secret Service (browser cookie encryption).
        gnome.gcr-ssh-agent.enable = false;

        udev.packages = lib.mkAfter [ pkgs.openrgb ]; # Open source RGB lighting control
        power-profiles-daemon.enable = true;
        # Do not expose AdGuard Home Prometheus metrics on this host
        adguardhome.settings.prometheus.enabled = false;

        smartd.enable = false;

        # Persistent journald logs with retention and rate limiting
        journald = {
          settings.Journal = {
            Storage = "persistent";
            SystemMaxUse = "1G";
            MaxRetentionSec = "1month";
            RateLimitIntervalSec = "30s";
            RateLimitBurst = 1000;
          };
        };
        # Keep X11 off for this host: X clients (Wine/VSTs, Steam) run through
        # XWayland, which the compositor provides — no Xorg server needed.
        xserver.enable = lib.mkForce false;

      }
    ];

    environment.variables.GAME_PIN_AUTO_LIMIT = "8"; # Limit auto-picked V-Cache CPU set size for game-run pinning

    # The dsh web terminal (dsh-terminal-bash / better-sidebar) spawns
    # /bin/bash as its fallback shell. That symlink is not managed by NixOS:
    # a store GC of the old bash leaves it dangling and the web terminal
    # dies with "execvp(3) failed: No such file or directory". Keep it
    # pointed at the live system shell on every activation.
    system.activationScripts.binBash = lib.stringAfter [ "users" ] ''
      ln -sfn /run/current-system/sw/bin/bash /bin/bash
    '';

    systemd = {
      services = {
        # Power saving by default for less heat/noise
        "power-profiles-default" = {
          description = "Set default power profile to balanced";
          after = [ "power-profiles-daemon.service" ];
          wants = [ "power-profiles-daemon.service" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "/run/current-system/sw/bin/powerprofilesctl set balanced";
          };
          # Defer to post-boot to avoid interfering with activation and to follow repo policy
          wantedBy = [ "graphical.target" ];
        };

        # Disable runtime logrotate check (build-time check remains). Avoids false negatives
        # when rotating files under non-standard paths or missing until first run.
        logrotate-checkconf.enable = false;
      };

    };

    # Keep the Secret Service, but drop pam_gnome_keyring from the `login` PAM
    # stack: the root-side stdio bridges (systemd-run --user with PAMName=login)
    # open a login session per agent tool call without a password, so the module
    # logged "gkr-pam: couldn't unlock the login keyring" ~2400 times per
    # session. The graphical login goes through greetd/pleamar, which never
    # carried the module, and gnome-keyring itself is D-Bus activated — nothing
    # that worked loses its auto-unlock.
    security.pam.services.login.enableGnomeKeyring = lib.mkForce false;
  }
]
