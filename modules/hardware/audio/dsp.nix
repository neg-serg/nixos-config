#
# CamillaDSP: the DSP engine, its websocket control plane, and the insert that
# puts it in the signal path.
#
# The chain is real, not a control plane only:
#
#     apps -> game-stereo (the default PipeWire sink) -> camilladsp -> RME AES
#
# Both ends of the DSP config are the native PipeWire backend — two filter
# nodes, `camilladsp-capture` and `camilladsp-playback`, in one node group — so
# the insert needs no ALSA loopback (this kernel has none): the
# `camilladsp-route` unit moves the links when the nodes appear and restores
# the direct loopback -> RME path when they vanish (daemon down, config reload),
# so a broken DSP cannot cost the machine its sound. The node names in the
# config are therefore a contract — point an end at another device and the DSP
# stops carrying audio while the direct path takes over.
#
# The daemon starts with ~/.config/camilladsp/default.yml rather than `--wait`,
# and it is not a login service: `camilladsp-route` starts it while the speaker
# output is in use (the sink is the default output, or an app plays to it) and
# stops it when neither holds, leaving the direct loopback -> RME path in place.
# An idle machine therefore has no real-time client in the graph, and a stopped
# DSP cannot break playback. Configs are user state (the surfaces save and apply
# them), so default.yml is seeded once from ./dsp/default.yml and never replaced
# afterwards. The command line wins over the statefile's `config_path`
# (measured 2026-11-04: a config applied from a surface is forgotten on the next
# start, and the daemon rewrites that field with default.yml), so `default.yml`
# is the one place to tune; the statefile carries volume, mute and the last
# applied path for the surfaces only. `Stop` from a surface exits the daemon and
# the unit restarts it, i.e. the insert recovers by itself.
#
# The headphone chain is a second instance of the same shape
# (dsp/headphones.yml, dsp/route-headphones.sh): apps -> `headphones` (a loopback
# sink from files/media/pipewire/pipewire.conf.d/30-headphones.conf) -> the
# `camilladsp-hp-*` nodes on port 1235 -> the USB DAC matched by
# hardware.audio.dsp.headphones.dacMatch. `pwout speakers|headphones` chooses the
# default output; each router follows that choice and keeps only its own chain
# alive, so a model applied to the headphone instance cannot reach the monitors.
#
# The graph quantum is 256 frames and the RME runs 256-frame periods; the DSP's
# `chunksize` is its own block and it scales the rings (7x chunksize, prefilled
# with max(target_level, 3x chunksize), drained at the graph rate). 512 measured
# best here — 6 dropped chunks in 47 s of playback against 27 in 60 s at 256 —
# with a 10.7 ms block and a 32 ms prefill; `target_level` is capped at 1536.
# The ALSA `pipewire` PCM plugin the insert used before could not take a chunk
# larger than the quantum — it handed out reads of 256 frames and CamillaDSP
# logged "Capture read 256 frames instead of the requested 512" ~34 times a
# second — and its ring came from chunksize, so buffer and block could not be
# tuned apart: that is why the insert moved to the native backend.
#
# Layout (XDG; the packaged camillagui is patched to the same paths and aurora's
# camilla tab resolves $XDG_CONFIG_HOME/camilladsp first, so one tree serves
# both):
#
#   ~/.config/camilladsp/             configs the surfaces list and save
#   ~/.config/camilladsp/default.yml  the config the daemon starts with
#   ~/.config/camilladsp/coeffs/      FIR coefficients those configs reference
#   ~/.local/state/camilladsp/        statefile (volume, mute, last applied path)
#
# The directories are user-writable on purpose: both surfaces save configs and
# coefficients there, so they cannot be read-only store symlinks.
#
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.hardware.audio.dsp.camilladsp;
  systemdUser = config.lib.neg.systemdUser;
  onDemand = config.lib.neg.onDemand pkgs;
  homeDir = config.lib.neg.homeDir;

  # Kept in one place: the patched camillagui config above bakes in the same
  # layout (github:neg-serg/nixos-pkgs, packages/camillagui).
  dspHome = "${homeDir}/.config/camilladsp";
  dspState = "${homeDir}/.local/state/camilladsp";
  dspConfig = "${dspHome}/default.yml";

  # First start only: the surfaces own the files afterwards, so a rebuilt
  # system must not overwrite a config the user tuned.
  seedConfig = pkgs.writeShellScript "camilladsp-seed" ''
    set -eu
    install -d -m 0755 ${dspHome} ${dspHome}/coeffs ${dspState}
    if [ ! -e ${dspConfig} ]; then
      install -m 0644 ${./dsp/default.yml} ${dspConfig}
    fi
  '';

  # Absolute tool paths: the user unit's PATH carries coreutils and systemd
  # only, not awk (see the ExecStartPre note in the service).
  routeScript = pkgs.writeShellScript "camilladsp-route" (
    builtins.readFile (
      pkgs.replaceVars ./dsp/route.sh {
        pwLink = pkgs.pipewire;
        awk = pkgs.gawk;
        grep = pkgs.gnugrep;
        sleep = pkgs.coreutils;
        date = pkgs.coreutils;
        systemctl = pkgs.systemd;
        wpctl = config.services.pipewire.wireplumber.package;
      }
    )
  );

  # The headphone instance: its own config, statefile and port. It is started
  # and stopped by its router (see dsp/route-headphones.sh), never at login.
  hp = config.hardware.audio.dsp.headphones;
  hpConfig = "${dspHome}/headphones.yml";
  hpStatefile = "${dspState}/headphones-statefile.yml";

  seedHpConfig = pkgs.writeShellScript "camilladsp-headphones-seed" ''
    set -eu
    install -d -m 0755 ${dspHome} ${dspHome}/coeffs ${dspState}
    if [ ! -e ${hpConfig} ]; then
      install -m 0644 ${./dsp/headphones.yml} ${hpConfig}
    fi
  '';

  routeHpScript = pkgs.writeShellScript "camilladsp-headphones-route" (
    builtins.readFile (
      pkgs.replaceVars ./dsp/route-headphones.sh {
        pwLink = pkgs.pipewire;
        jq = pkgs.jq;
        awk = pkgs.gawk;
        grep = pkgs.gnugrep;
        sleep = pkgs.coreutils;
        date = pkgs.coreutils;
        systemctl = pkgs.systemd;
        wpctl = config.services.pipewire.wireplumber.package;
        dacMatch = hp.dacMatch;
      }
    )
  );

  # The switch between the two virtual outputs. It belongs next to the routers
  # that own the chains: those follow the default sink this command sets.
  pwout = pkgs.writeShellScriptBin "pwout" (
    builtins.readFile (
      pkgs.replaceVars ./dsp/pwout.sh {
        pwLink = pkgs.pipewire;
        jq = pkgs.jq;
        awk = pkgs.gawk;
        date = pkgs.coreutils;
        systemctl = pkgs.systemd;
        wpctl = config.services.pipewire.wireplumber.package;
        dacMatch = hp.dacMatch;
      }
    )
  );
in
{
  options.hardware.audio.dsp.camilladsp = {
    enable = lib.mkEnableOption "CamillaDSP daemon and the PipeWire <-> RME insert it feeds";

    address = lib.mkOption {
      type = lib.types.str;
      default = "127.0.0.1";
      description = ''
        Address the CamillaDSP websocket server binds to. Loopback by default:
        the protocol has no authentication, so exposing it is a deliberate act.
      '';
    };

    port = lib.mkOption {
      type = lib.types.port;
      default = 1234;
      description = ''
        Port for the CamillaDSP websocket server (1234 is the upstream default).
        camillagui's backend config is baked into its package
        (github:neg-serg/nixos-pkgs, packages/camillagui, `camilla_port: 1234`) and cannot read
        this option: moving the port here also needs that patch, or the GUI
        silently talks to nothing.
      '';
    };

    logLevel = lib.mkOption {
      type = lib.types.enum [
        "trace"
        "debug"
        "info"
        "warn"
        "error"
        "off"
      ];
      default = "info";
      description = ''
        Log level. The daemon logs to the journal (`journalctl --user -u
        camilladsp`); it is deliberately not given `--logfile`, because the
        file would then be the only copy — journald keeps the history that
        matters when the daemon dies at startup.
      '';
    };

    extraArgs = lib.mkOption {
      type = lib.types.listOf lib.types.str;
      default = [ ];
      example = [ "--multithreaded" ];
      description = "Extra command line arguments appended to the daemon's ExecStart (before the config path).";
    };
  };

  options.hardware.audio.dsp.headphones = {
    enable = lib.mkEnableOption "the second CamillaDSP instance and the headphone insert it feeds";

    port = lib.mkOption {
      type = lib.types.port;
      default = 1235;
      description = ''
        Websocket port of the headphone instance. The speaker instance keeps
        1234 (camillagui is baked to it); a surface that edits headphone models
        points here, so a model applied over this port cannot reach the
        monitors.
      '';
    };

    dacMatch = lib.mkOption {
      type = lib.types.str;
      default = "E1DA";
      description = ''
        Case-insensitive regex over a PipeWire sink's node name or description:
        the USB DAC that ends the headphone chain. The router links the
        headphone insert into the matching sink, and `pwout headphones` refuses
        to select the output while nothing matches.
      '';
    };
  };

  config = lib.mkMerge [
    {
      # Enabled by default like the RNNoise virtual mic: this is the machine's
      # playback chain, and every surface that talks to the DSP assumes it is
      # there. Hosts without the insert set this to false — the packages stay.
      hardware.audio.dsp.camilladsp.enable = lib.mkDefault true;
      # The headphone chain is a second instance plus its own router: enabled by
      # default for the same reason, so `headphones` is never a sink with no
      # DSP behind it.
      hardware.audio.dsp.headphones.enable = lib.mkDefault true;

      environment.systemPackages = [
        pkgs.camilladsp # flexible audio DSP engine for HTTP control
        # CamillaDSP carries the room-correction convolution itself (`filters:`
        # in the config, FIR coefficients in ~/.config/camilladsp/coeffs), so
        # brutefir sat in the closure with nothing starting it.
        pwout # pwout: choose the default output (monitors/headphones), list the DAC sinks
        # The upstream web GUI is kept for now, but no unit and no keybind starts
        # it: it is a manual `camillagui` on the loopback port. As an on-demand
        # launcher the command stays one step away while its 669 MiB python
        # closure (pycamilladsp, pycamilladsp-plot, aiohttp) leaves every switch.
        # Refresh the root with `nix-apps update camillagui`.
        (onDemand {
          name = "camillagui";
          attr = "camillagui";
        })
        # lsp-plugins moved to the Renoise launcher (it prefixes LV2/VST/VST3/
        # CLAP paths with a GC-rooted copy); yabridgectl is an on-demand
        # launcher — its wrapper pins yabridge and the bridge wine, so the
        # first sync builds and roots the whole 1.7 GiB chain.
        (onDemand {
          name = "yabridgectl";
          attr = "yabridgectl";
        }) # manage yabridge VSTs, built on first use
      ];
    }

    (lib.mkIf cfg.enable {
      # The writable control-plane tree. tmpfiles runs at login, so the
      # directories exist even when only camillagui or aurora is started (the
      # GUI aborts on startup when its config_dir is missing).
      systemd.user.tmpfiles.rules = [
        "d ${dspHome} 0755 - - -"
        "d ${dspHome}/coeffs 0755 - - -"
        "d ${dspState} 0755 - - -"
      ];

      systemd.user.services.camilladsp = systemdUser.mkUserService {
        description = "CamillaDSP audio DSP engine (control plane + insert)";
        # Not started at login: route.sh starts it while the speaker output is
        # in use and stops it when nothing plays, so an idle machine has no
        # real-time client in the graph and a stopped DSP leaves the direct
        # path in place instead of an insert that can break playback.
        presets = [
          "audioGraph"
          "restartAlways"
        ];
        # The daemon has to come back on its own: a WirePlumber restart takes the
        # streams away and it exits, and a config that fails to load makes every
        # start a failure. With the default 5 starts / 10 s limit and a 2 s
        # delay, ~8 s of that parks the unit as failed for good — the router
        # keeps the direct path alive meanwhile, so nothing is heard, but the
        # DSP is gone until someone restarts it by hand. Unlimited starts.
        unitConfig.StartLimitIntervalSec = 0;
        serviceConfig = {
          # The insert is a hard real-time client of the graph: every 5.33 ms
          # (quantum 256 at 48 kHz) this process has to move 256 frames through
          # both ALSA `pipewire` PCMs. Under CPU load its default SCHED_OTHER
          # threads miss that deadline: measured with 64 CPU hogs and a tone,
          # 20 xruns in 14 s on the capture stream, and at ~3x oversubscription
          # the PCM returns -EIO from snd_pcm_wait, which CamillaDSP treats as
          # fatal ("Playback error"). The daemon then exits, the router flips
          # to the direct path, and systemd restarts it — an audible gap.
          # At FIFO 19 the same test gave 7 xruns and no crash. 19 stays below
          # PipeWire's own audio threads (the server data loop is FIFO 20 via
          # rtkit) and far below the HDSPe IRQ thread (50), so the graph still
          # wins; the user manager's RLIMIT_RTPRIO is 95. Threads created by
          # the daemon inherit this policy.
          CPUSchedulingPolicy = "fifo";
          CPUSchedulingPriority = 19;
          # Reclaim protection for the same deadline: under memory pressure the
          # kernel picks small cgroups first, and a stalled DSP thread is an
          # audible gap. memory.min keeps the daemon's pages resident; the
          # working set is ~3M, so this is a floor, not a reservation.
          MemoryMin = "32M";
          # Locking the daemon's pages would help the same way, but this systemd
          # (262) has no `MemoryLock=` key — it reports the one that used to be
          # here as unknown and ignores it — so the policy above is the protection.
          ExecStartPre = seedConfig;
          ExecStart = lib.concatStringsSep " " (
            [
              (lib.getExe pkgs.camilladsp)
              "--address"
              cfg.address
              "--port"
              (toString cfg.port)
              "--statefile"
              "${dspState}/statefile.yml"
              "--loglevel"
              cfg.logLevel
            ]
            ++ cfg.extraArgs
            ++ [ dspConfig ]
          );
          RestartSec = "2s";
        };
      };

      systemd.user.services.camilladsp-route = systemdUser.mkUserService {
        description = "CamillaDSP insert router (game-stereo -> DSP -> RME AES)";
        presets = [
          "defaultWanted"
          "audioGraph"
          "restartAlways"
        ];
        after = [ "camilladsp.service" ];
        serviceConfig = {
          ExecStart = routeScript;
          RestartSec = "2s";
        };
      };

      # The headphone instance. Like the speaker one it is not wanted at login:
      # camilladsp-headphones-route starts it when the headphones are in use and
      # stops it when they are not. It keeps the speaker instance's real-time
      # policy for the same reason (the graph deadline does not care which pair
      # the frames end up on).
      systemd.user.services.camilladsp-headphones = lib.mkIf hp.enable (
        systemdUser.mkUserService {
          description = "CamillaDSP for the headphone output (headphones -> E1DA)";
          presets = [
            "audioGraph"
            "restartAlways"
          ];
          unitConfig.StartLimitIntervalSec = 0;
          serviceConfig = {
            CPUSchedulingPolicy = "fifo";
            CPUSchedulingPriority = 19;
            ExecStartPre = seedHpConfig;
            ExecStart = lib.concatStringsSep " " (
              [
                (lib.getExe pkgs.camilladsp)
                "--address"
                cfg.address
                "--port"
                (toString hp.port)
                "--statefile"
                hpStatefile
                "--loglevel"
                cfg.logLevel
              ]
              ++ cfg.extraArgs
              ++ [ hpConfig ]
            );
            RestartSec = "2s";
          };
        }
      );

      systemd.user.services.camilladsp-headphones-route = lib.mkIf hp.enable (
        systemdUser.mkUserService {
          description = "CamillaDSP headphone insert router (headphones -> DSP -> DAC)";
          presets = [
            "defaultWanted"
            "audioGraph"
            "restartAlways"
          ];
          after = [ "camilladsp-headphones.service" ];
          serviceConfig = {
            ExecStart = routeHpScript;
            RestartSec = "2s";
          };
        }
      );
    })
  ];
}
