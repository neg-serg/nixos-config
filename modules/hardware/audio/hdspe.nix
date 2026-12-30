# RME HDSPe AIO Pro: hardware mixer init, default PipeWire sink, AES routing.
# snd_hdspe initializes the hardware mixer to zeros, so without hdspe-init-mixer
# everything is silent even though the graph runs. The card uses 16
# non-interleaved S32 channels with a fixed 256-frame period (hence quantum 256).

{
  lib,
  pkgs,
  config,
  neg,
  ...
}:
let
  cfg = config.hardware.audio.hdspe or { };
  systemdUser = neg.systemdUser lib;

  # Unity gain on the hardware mixer is 64 ("Chn N" controls); the driver zeroes
  # them on load.
  hdspeMixerScript = pkgs.writeShellScript "hdspe-init-mixer" (
    builtins.readFile (pkgs.replaceVars ./hdspe/init-mixer.sh { alsaUtils = pkgs.alsa-utils; })
  );

  # Bare command names: PATH comes from the user service config below.
  hdspeDefaultScript = pkgs.writeShellScript "wpctl-set-hdspe-default" (
    builtins.readFile ./hdspe/set-default.sh
  );

  # pwroute-aes with a startup race workaround: wireplumber creates the RME
  # sink a moment after the session starts, and pwroute then fails with
  # "RME AIO Pro sink not found" (a oneshot never retries). Wait up to 30s
  # for the sink before routing to AES.
  pwrouteAesScript = pkgs.writeShellScript "pwroute-aes-wait" (
    builtins.readFile (pkgs.replaceVars ./hdspe/aes-wait.sh { pwroute = pkgs.pwroute; })
  );

  # Output choice (an/aes/spdif/phones) per files/media/hdspe-routing.yaml.
  routingYaml = config.lib.neg.path "files/media/hdspe-routing.yaml";

  # Read-only /proc check: distinguishes frozen FPGA DMA vs stopped IRQs vs stuck
  # ALSA hw_ptr (state RUNNING is not enough). Run before `just hdspe-reset`.
  hdspeDiag = pkgs.writeShellScriptBin "hdspe-diag" ''
    exec ${pkgs.python3}/bin/python3 ${./hdspe/diag.py} "$@"
  '';

  hdspeWatchdog = pkgs.writeShellScriptBin "hdspe-watchdog" ''
    exec ${pkgs.python3}/bin/python3 ${./hdspe/watchdog.py} \
      --diag ${./hdspe/diag.py} \
      --root-unit hdspe-reset-card.service \
      "$@"
  '';

  irqTuneScript = pkgs.writeShellScript "hdspe-irq-tune" (
    builtins.readFile (
      pkgs.replaceVars ./hdspe/irq-tune.sh {
        gamingCpus = config.profiles.performance.gamingCpuSet or "1-3,16-19";
        pinCpu = "12";
      }
    )
  );

  resetCardRootScript = pkgs.writeShellScript "hdspe-reset-card" (
    builtins.readFile (
      pkgs.replaceVars ./hdspe/reset-card-root.sh {
        resetDma = "${./hdspe/reset-dma.sh}";
        irqTune = "${irqTuneScript}";
      }
    )
  );

  # Watchdog is now a backup: snd-hdspe-irq-handshake.patch (in the nixos-pkgs
  # snd-hdspe recipe, used by boot.extraModulePackages in kernel.nix) moves IRQs
  # to hardirq and re-arms IE_AUDIO in prepare. If a stall still escapes both, a
  # sustained RUNNING-PCM stall in hdspe-watchdog starts hdspe-reset-card.service.
in
{
  options.hardware.audio.hdspe = {
    enable = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Enable RME HDSPe support (mixer init, default PipeWire sink, pwroute).";
    };
  };

  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        # Install pwroute binary
        environment.systemPackages = [
          pkgs.pwroute # PipeWire audio routing tool
          hdspeDiag # hdspe-diag: read-only DMA/IRQ/ALSA hw_ptr stall check
          hdspeWatchdog # hdspe-watchdog: auto-heal timer command (--force, --self-test)
        ];

        # Symlink routing.yaml for pwroute
        environment.etc."audio/routing.yaml".source = routingYaml;

        # System-level: initialize HDSPe hardware mixer on boot
        systemd.services."hdspe-init-mixer" = {
          description = "Initialize RME HDSPe hardware mixer levels";
          after = [
            "alsa-store.service"
            "sound.target"
          ];
          wantedBy = [ "sound.target" ];
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${hdspeMixerScript}";
          };
        };

        # User-level: set HDSPe pro-audio sink as default
        systemd.user.services."wp-hdspe-default" = {
          description = "Set RME HDSPe as default PipeWire sink";
          after = [
            "wireplumber.service"
            "pipewire.service"
          ];
          partOf = [ "wireplumber.service" ];
          # Re-run on every wireplumber start (session start AND mid-session
          # restarts): wireplumber recreates the RME ALSA sink on restart, which
          # destroys the pw-link AES routing and leaves the loopback on analog.
          wantedBy = [ "wireplumber.service" ]; # don't block default.target/maid activation
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${hdspeDefaultScript}";
            # wpctl ships with wireplumber, NOT pipewire — without it the wait
            # loop and sink parsing see empty output and routing never happens.
            Environment = "PATH=${
              lib.makeBinPath [
                config.services.pipewire.package # pw-link, pw-cli
                config.services.pipewire.wireplumber.package # wpctl
                pkgs.alsa-utils # ALSA utilities (amixer, aplay, etc.)
                pkgs.gnused # GNU sed
                pkgs.coreutils # GNU core utilities
              ]
            }";
          };
        };

        # User-level: route audio to AES output by default
        systemd.user.services."pwroute-aes" = {

          description = "Route PipeWire audio to RME AES output";
          after = [
            "wp-hdspe-default.service"
            "wireplumber.service"
            "pipewire.service"
          ];
          requires = [ "wp-hdspe-default.service" ];
          partOf = [ "wireplumber.service" ];
          wantedBy = [ "wireplumber.service" ]; # re-run whenever wireplumber restarts
          serviceConfig = {
            Type = "oneshot";
            ExecStart = "${pwrouteAesScript}";
            # pwroute shells out to pw-link (pipewire); wpctl comes from
            # wireplumber; seq/sleep (coreutils) drive the wait loop. Missing
            # coreutils/wireplumber made the loop a silent no-op and pwroute
            # never ran (`seq: command not found`, `wpctl: command not found`).
            Environment = "PATH=${
              lib.makeBinPath [
                config.services.pipewire.package # pw-link, pw-cli
                config.services.pipewire.wireplumber.package # wpctl
                pkgs.coreutils # seq/sleep for the RME sink wait loop
              ]
            }";
          };
        };

        # Root half of auto-recovery: fixed ExecStart, no arguments. Started via polkit
        # by the user watchdog (or `systemctl start hdspe-reset-card.service`).
        systemd.services.hdspe-reset-card = systemdUser.mkSystemService {
          description = "Reset RME HDSPe PCIe function and re-init mixer (root half)";
          presets = [ "oneshot" ];
          unitConfig.StartLimitIntervalSec = 0;
          serviceConfig = {
            ExecStart = "${resetCardRootScript}";
            TimeoutStartSec = "90s";
            Environment = "PATH=${
              lib.makeBinPath [
                pkgs.coreutils # cat, sleep, seq
                pkgs.bash # runs reset-dma.sh and irq-tune scripts
                pkgs.systemd # systemctl restart hdspe-init-mixer
                pkgs.kmod # modprobe fallback inside reset-dma.sh root_step
                pkgs.util-linux # chrt inside irq-tune.sh
              ]
            }";
          };
        };

        # Pins IRQ to CPU 12 when writable; with IRQF_NOBALANCING verifies the
        # boot irqaffinity= mask keeps IRQ off gaming CPUs. Ordered after the
        # global irq-affinity-fix pass so it cannot overwrite the pin.
        systemd.services.hdspe-irq-tune = systemdUser.mkSystemService {
          description = "Pin or verify RME HDSPe IRQ off gaming CPUs";
          presets = [ "oneshot" ];
          after = [ "irq-affinity-fix.service" ];
          serviceConfig = {
            ExecStart = "${irqTuneScript}";
            Environment = "PATH=${
              lib.makeBinPath [
                pkgs.coreutils # cat, sleep
                pkgs.util-linux # chrt when IRQ runs threaded
              ]
            }";
          };
        };

        services.udev.extraRules = ''
          ACTION=="add|bind", SUBSYSTEM=="pci", ENV{PCI_ID}=="1D18:3FC6", TAG+="systemd", ENV{SYSTEMD_WANTS}+="hdspe-irq-tune.service"
        '';

        # Same narrow polkit boundary as agent-switch.nix: two fixed units, verb
        # start only. One resets the PCI function, the other reloads its module.
        security.polkit.extraConfig = ''
          polkit.addRule(function(action, subject) {
            if (
              action.id == "org.freedesktop.systemd1.manage-units" &&
              (
                action.lookup("unit") == "hdspe-reset-card.service" ||
                action.lookup("unit") == "hdspe-module-reload.service"
              ) &&
              action.lookup("verb") == "start" &&
              subject.user == "${config.lib.neg.mainUser}"
            ) {
              return polkit.Result.YES;
            }
          });
        '';
      }

      (
        let
          modDir = config.boot.kernelPackages.kernel.modDirVersion;
          koRel = "lib/modules/${modDir}/kernel/sound/pci/hdsp/snd-hdspe.ko";
          curPkg = lib.findFirst (p: (p.pname or "") == "snd-hdspe") null config.boot.extraModulePackages;
          # Fallback is the booted kernel's module, not a rebuild of pkgs.snd-hdspe
          # in the new toplevel (that rebuild is the same store path as curPkg).
          reloadModuleScript = pkgs.writeShellScript "hdspe-module-reload" (
            builtins.readFile (
              pkgs.replaceVars ./hdspe/reload-module-root.sh {
                newKo = if curPkg != null then "${curPkg}/${koRel}" else "/nonexistent-snd-hdspe.ko";
                prevKo = "/run/booted-system/kernel-modules/${koRel}";
              }
            )
          );
        in
        {
          systemd.services.hdspe-module-reload = systemdUser.mkSystemService {
            description = "Reload patched snd-hdspe module in place (caller stops user graph)";
            presets = [ "oneshot" ];
            unitConfig.StartLimitIntervalSec = 0;
            serviceConfig = {
              ExecStart = "${reloadModuleScript}";
              TimeoutStartSec = "60s";
              Environment = "PATH=${
                lib.makeBinPath [
                  pkgs.kmod # insmod, rmmod multicall binaries
                  pkgs.coreutils # cat, basic utilities
                  pkgs.systemd # systemctl restart/start mixer and IRQ tune units
                  pkgs.bash # unit script interpreter support
                ]
              }";
            };
          };
        }
      )

      (systemdUser.mkUserTimer {
        name = "hdspe-watchdog";
        description = "Recover RME HDSPe IRQ/DMA stalls during playback";
        timerDescription = "RME HDSPe audio stall watchdog";
        script = lib.getExe hdspeWatchdog;
        onBootSec = "60s";
        onUnitInactiveSec = "8s";
        accuracySec = "1s";
        serviceConfig = {
          TimeoutStartSec = "120s";
          Environment = "PATH=${
            lib.makeBinPath [
              pkgs.systemd # systemctl --user / system
              pkgs.coreutils # basic userland helpers
              pkgs.libnotify # notify-send on auto-recovery
            ]
          }";
        };
      })
    ]
  );
}
