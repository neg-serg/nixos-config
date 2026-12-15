#
# RNNoise virtual microphone (PipeWire)
# (moved out of the docs tree; keep it in sync with the code it describes)
#
#
# - Provides a virtual microphone with RNNoise noise suppression via PipeWire filter-chain.
# - Global default is enabled; per-host you can disable it explicitly.
#
# Example:
#
#     {
#       # Globally (module default is true)
#       hardware.audio.rnnoise.enable = true;
#
#       # Per-host override (e.g., hosts/trantor/services/policy.nix)
#       hardware.audio.rnnoise.enable = false;
#     }
#
# Notes:
#
# - A user service auto-selects the RNNoise source as the default input on login when enabled.
# - You can still manually choose sources in your desktop environment if you prefer.
#
# Docs are English-only (hard rule). SuperCollider live-coding docs live in the private notes repo
# (~/notes/music/supercollider/).

{
  lib,
  pkgs,
  config,
  neg,
  ...
}:
let
  cfg = config.hardware.audio.rnnoise or { };
  # LAN audio access (features.media.audio.lanAccess): RTP multicast sink only.
  # The Pulse-compatible TCP server (:4713) is gone: the protocol carries no
  # authentication, so any host on the home LAN could record the microphone and
  # drive the mixer (PULSE_SERVER=192.168.0.10:4713 parec). Sending audio *to*
  # the LAN still works through the one-way RTP sink.
  # (this machine broadcasts audio to the LAN).
  lan = config.features.media.audio.lanAccess or { enable = false; };
in
{
  options.hardware.audio.rnnoise.enable =
    lib.mkEnableOption "Enable RNNoise-based virtual microphone (PipeWire filter-chain).";

  config = lib.mkMerge [
    {
      # Domain-owned extension of config.lib.neg (same pattern as lib.neg.web):
      # PipeWire/JACK unit shapes built against the host's running PipeWire
      # package and the shared mkUserService policy.
      lib.neg.jackApp = neg.mkJackApp {
        inherit lib pkgs;
        pipewire = config.services.pipewire.package;
        mkUserService = (neg.systemdUser lib).mkUserService;
      };
    }
    {
      # Default to enabled globally; hosts can override to false
      hardware.audio.rnnoise.enable = lib.mkDefault true;

      security.rtkit.enable = true;
      services.pipewire = {
        enable = true;
        alsa.enable = true;
        # 32-bit ALSA->PipeWire bridge: forced OFF. `programs.steam` sets this
        # to true for 32-bit games (nixos/modules/programs/steam.nix), which
        # keeps the whole pkgsi686Linux.pipewire closure alive (~240 MiB NAR,
        # ~150 MiB on ZFS). Nothing here runs 32-bit at runtime: Wine is
        # wow64-only (zero ELF32 objects in its closure) and the Steam client
        # is 64-bit. If a 32-bit game that drives ALSA directly loses audio,
        # drop the mkForce and pay the closure again.
        alsa.support32Bit = lib.mkForce false;
        pulse.enable = true;
        # jack.enable is deliberately NOT set: it is deprecated because it puts
        # pipewire-jack's lib/ on the *global* LD_LIBRARY_PATH. Every JACK client
        # in this repo starts through the pw-jack wrapper (lib/jack-app.nix,
        # sclang-pwj, the Renoise wrapper), which scopes the substitution to the
        # process. The global value would not survive anyway: nix-maid's
        # environment.variables mkForces LD_LIBRARY_PATH to glib only
        # (modules/user/nix-maid/cli/envs.nix), which is what /etc/set-environment
        # carries today.
        # Base low-latency tuning + optional RNNoise virtual mic.
        # The clock/quantum settings deliberately live in ONE place: the user
        # drop-in files/media/pipewire/pipewire.conf.d/clock-rate.conf (via
        # nix-maid, modules/user/nix-maid/sys/pipewire.nix), which is parsed
        # after this file and therefore wins — it locks the graph to the RME
        # HDSPe's 48 kHz / 256-frame periods (see the comments there). Keys
        # duplicated in both files used to contradict each other (128 here vs
        # 256 there) and only the drop-in took effect; audit 2026-09-15.
        extraConfig.pipewire = {
          "92-low-latency" = {
            "context.properties" = {
              "link.max-buffers" = 16;
              "cpu.zero.denormals" = true;
              "clock.power-of-two-quantum" = true;
            };
            "stream.properties" = {
              "resample.quality" = 14;
            };
            "pulse.properties" = {
              "server.address" = [ "unix:native" ];
            };
          };
          # Game audio virtual stereo sink is now in
          # files/media/pipewire/pipewire.conf.d/20-game-stereo.conf — a loopback
          # that creates actual playback ports (playback_FL/playback_FR) routable
          # to hardware via pw-link (see modules/hardware/audio/hdspe.nix; the
          # hdspe/ directory next to it holds the driver helper scripts).
          # The loopback is created unconditionally (no hardcoded ALSA target),
          # so it's always visible to games even before hardware ALSA nodes are up.
        }
        // lib.optionalAttrs (cfg.enable or false) {
          "95-rnnoise-filter-chain" = {
            "context.modules" = [
              {
                name = "libpipewire-module-filter-chain";
                args = {
                  "node.name" = "rnnoise_source";
                  "node.description" = "Noise Canceling (RNNoise)";
                  "media.class" = "Audio/Source";
                  "filter.graph" = {
                    nodes = [
                      {
                        type = "ladspa";
                        name = "rnnoise";
                        plugin = "${pkgs.rnnoise-plugin}/lib/ladspa/rnnoise_ladspa.so"; # Real-time noise suppression plugin for voice based on Xip...
                        label = "noise_suppressor_stereo";
                      }
                    ];
                  };
                  "capture.props" = {
                    "node.passive" = true;
                    "node.description" = "RNNoise Input";
                  };
                  "playback.props" = {
                    "node.description" = "RNNoise Source";
                  };
                };
              }
            ];
          };
        };
        wireplumber = {
          package = pkgs.wireplumber; # Modular session / policy manager for PipeWire
          extraConfig = {
            # Default volume is by default set to 0.4 instead set it to 1.0
            "10-default-volume" = {
              "wireplumber.settings"."device.routes.default-sink-volume" = 1.0;
            };
            # Never restore a stream's old target sink: wireplumber remembers
            # (stream-properties) that e.g. mpv/MPD once linked straight to the
            # RME AES pair and re-links them there on every reconnect, on top
            # of the game-stereo route -> two copies ~18ms apart -> combed,
            # muddy bass. Streams must always follow the default sink only.
            "11-no-stream-restore" = {
              "wireplumber.settings"."node.stream.restore-target" = false;
            };
            # LE Audio (LC3): the BAP roles are what BlueZ's experimental
            # profile needs to expose; bap_source makes this host the unicast
            # source (music to the buds), bap_sink the reverse. Classic roles
            # stay on: GalaxyBudsClient's SPP runs over BR/EDR and the buds
            # fall back to A2DP when LE Audio is not negotiated.
            "12-le-audio" = {
              "monitor.bluez.properties"."bluez5.roles" = [
                "a2dp_sink"
                "a2dp_source"
                "bap_sink"
                "bap_source"
                "hfp_hf"
                "hfp_ag"
              ];
              # NOTE: bluez5.bap.preset is intentionally NOT set here. With
              # "32_1_1" forced globally, WirePlumber 0.5.17 + PipeWire 1.6.8
              # segfaulted in libspa-bluez5.so impl_init while initialising the
              # second (bap-sink) member of the Buds4 set. Re-add per device
              # only if mixed presets actually crackle.
            };
          };
        };
      };
      # run pipewire on default.target, this fixes xdg-portal startup delay
      systemd.user.services.pipewire.wantedBy = [ "default.target" ];

      # Journal: the idle RME capture node re-syncs its ALSA follower DLL every
      # few seconds, and spa.alsa logs each correction ("hw:0,0c: follower
      # delay ... resync") plus the companion spa.audioconvert "out of
      # buffers". Neither node.pause-on-idle nor
      # session.suspend-timeout-seconds takes that node out of the graph
      # (measured 2026-11-05), and systemd's LogFilterPatterns= does not apply
      # to user units, so use PipeWire's own topic filter: WARN by default,
      # ERROR-only for the two noisy topics. The session exports
      # PIPEWIRE_DEBUG=0 (nix-maid env), which switches all daemon logging
      # off — this unit-scoped value overrides it, so real warnings come back.
      systemd.user.services.pipewire.environment.PIPEWIRE_DEBUG = "2,spa.alsa:1,spa.audioconvert:1";

      # WirePlumber queries UPower for battery info; make sure UPower is up first
      systemd.user.services.wireplumber.after = [ "upower.service" ];
      systemd.user.services.wireplumber.wants = [ "upower.service" ];

      # Try to make RNNoise the default source automatically once WirePlumber is up
      systemd.user.services."wp-rnnoise-default" = lib.mkIf (cfg.enable or false) (
        let
          script = pkgs.writeShellScript "wpctl-set-rnnoise-default" ''
            set -euo pipefail
            for i in $(seq 1 60); do
              if wpctl status | grep -q "rnnoise_source"; then
                wpctl set-default rnnoise_source || true
                exit 0
              fi
              sleep 0.25
            done
            exit 0
          '';
        in
        {
          description = "Set RNNoise virtual source as default (wpctl)";
          after = [
            "wireplumber.service"
            "pipewire.service"
          ];
          partOf = [ "wireplumber.service" ];
          wantedBy = [ "default.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${script}";
          };
        }
      );

    }
    # ------------------------------------------------------------------
    # LAN audio access (features.media.audio.lanAccess.enable)
    # ------------------------------------------------------------------
    (lib.mkIf (lan.enable or false) {
      services.pipewire.extraConfig = {
        # RTP multicast sink: a virtual Audio/Sink ("RTP LAN broadcast") that
        # streams anything routed to it to 224.0.0.56:46000 (LAN multicast).
        # Receivers, e.g. VLC: rtp://224.0.0.56:46000
        pipewire."94-rtp-sink" = {
          "context.modules" = [
            {
              name = "libpipewire-module-rtp-sink";
              args = {
                "local.ifname" = lan.rtp.interface;
                "destination.ip" = "224.0.0.56";
                "destination.port" = 46000;
                "net.ttl" = 1; # local subnet only
                "net.loop" = true; # also deliver to this machine (local testing)
                "sess.name" = "Trantor RTP stream";
                "audio.format" = "S16BE";
                "audio.rate" = 48000;
                "audio.channels" = 2;
                "stream.props" = {
                  "node.name" = "rtp-sink";
                  "node.description" = "RTP LAN broadcast";
                  "media.class" = "Audio/Sink";
                };
              };
            }
          ];
        };
      };

    })
  ];
}
