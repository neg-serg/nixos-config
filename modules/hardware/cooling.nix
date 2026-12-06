# Quiet cooling profile: sensors, the nct6775 driver and a /etc/fancontrol
# generated from the hardware.cooling.* options below by `hwctl fan setup`; an
# existing /etc/fancontrol is backed up once and replaced by a symlink to
# /etc/fancontrol.auto.

{
  lib,
  pkgs,
  config,
  ...
}:
let
  cfg = config.hardware.cooling or { };
  systemdUser = config.lib.neg.systemdUser;
in
{
  options.hardware.cooling = {
    enable = lib.mkEnableOption "Enable cooling stack (sensors + optional fancontrol).";

    loadNct6775 = lib.mkOption {
      type = lib.types.bool;
      default = true;
      description = "Load the Nuvoton/ASUS Super I/O PWM driver (nct6775) for motherboard fan control.";
    };

    autoFancontrol = {
      enable = lib.mkEnableOption "Autogenerate /etc/fancontrol at boot with a conservative quiet profile.";

      minTemp = lib.mkOption {
        type = lib.types.int;
        default = 35;
        description = "Temperature (°C) where fans start ramping (quiet).";
      };
      maxTemp = lib.mkOption {
        type = lib.types.int;
        default = 75;
        description = "Temperature (°C) for max fan speed.";
      };
      minPwm = lib.mkOption {
        type = lib.types.int;
        default = 70;
        description = "Minimum PWM value (0–255) to avoid fan stall (quiet).";
      };
      maxPwm = lib.mkOption {
        type = lib.types.int;
        default = 255;
        description = "Maximum PWM value (0–255).";
      };
      hysteresis = lib.mkOption {
        type = lib.types.int;
        default = 3;
        description = "Hysteresis (°C) for fancontrol transitions.";
      };
      interval = lib.mkOption {
        type = lib.types.int;
        default = 2;
        description = "Polling interval (seconds).";
      };

      allowStop = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Allow PWM-controlled fans to fully stop below the minimum temperature.
          Uses a higher spin-up threshold to avoid stall when ramping from 0.
        '';
      };

      minStartOverride = lib.mkOption {
        type = lib.types.nullOr lib.types.int;
        default = null;
        description = ''
          Optional absolute MINSTART value (0–255) used when allowStop = true
          to guarantee spin-up from a stopped fan. If null, defaults to 100.
        '';
      };

      gpuPwmChannels = lib.mkOption {
        type = lib.types.listOf lib.types.int;
        default = [ ];
        description = ''
          Motherboard PWM channel numbers (e.g., [ 2 3 ]) that should follow GPU
          temperature instead of CPU temperature for case airflow near the GPU.
          Other channels will follow CPU temperature as before.
        '';
      };
    };

    gpuFancontrol = {
      enable = lib.mkEnableOption "Include AMDGPU fan (pwm1) in the generated fancontrol profile (manual control).";
      # Safer, quiet defaults for GPU
      minTemp = lib.mkOption {
        type = lib.types.int;
        default = 50;
        description = "GPU temperature (°C) to start ramping.";
      };
      maxTemp = lib.mkOption {
        type = lib.types.int;
        default = 85;
        description = "GPU temperature (°C) for max fan speed.";
      };
      minPwm = lib.mkOption {
        type = lib.types.int;
        default = 70;
        description = "GPU minimum PWM (0–255) to avoid stall while staying quiet.";
      };
      maxPwm = lib.mkOption {
        type = lib.types.int;
        default = 255;
        description = "GPU maximum PWM (0–255).";
      };
      hysteresis = lib.mkOption {
        type = lib.types.int;
        default = 3;
        description = "GPU fancontrol hysteresis (°C).";
      };
    };
  };

  config = lib.mkIf (cfg.enable or false) {
    # Load the typical motherboard PWM driver (Nuvoton/ASUS)
    boot.kernelModules = lib.mkIf cfg.loadNct6775 [ "nct6775" ];

    # Autogenerate a quiet fan profile if requested
    systemd.services.fancontrol-setup = lib.mkIf (cfg.autoFancontrol.enable or false) {
      description = "Generate quiet /etc/fancontrol from detected hwmon devices";
      # Avoid boot ordering cycle: do not depend on multi-user.target.
      before = [ "fancontrol.service" ];
      wantedBy = [ "fancontrol.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart =
          let
            gpuChannelArgs = map (c: "--gpu-pwm-channels ${builtins.toString c}") (
              cfg.autoFancontrol.gpuPwmChannels or [ ]
            );
            args = [
              "${pkgs.neg.hwctl}/bin/hwctl"
              "fan"
              "setup"
              "--min-temp ${builtins.toString cfg.autoFancontrol.minTemp}"
              "--max-temp ${builtins.toString cfg.autoFancontrol.maxTemp}"
              "--min-pwm ${builtins.toString cfg.autoFancontrol.minPwm}"
              "--max-pwm ${builtins.toString cfg.autoFancontrol.maxPwm}"
            ]
            ++ lib.optional cfg.autoFancontrol.allowStop "--allow-stop"
            ++ lib.optional cfg.gpuFancontrol.enable "--gpu-enable"
            ++ gpuChannelArgs;
          in
          lib.concatStringsSep " " args;
        RemainAfterExit = true;
      };
    };

    # Fancontrol service (runs the binary from lm_sensors)
    systemd.services.fancontrol = lib.mkIf (cfg.autoFancontrol.enable or false) (
      systemdUser.mkSystemService {
        description = "Software fan speed control (fancontrol)";
        presets = [ "restartOnFailure" ];
        requires = [ "fancontrol-setup.service" ];
        after = [ "fancontrol-setup.service" ];
        unitConfig = {
          # Only start if config exists
          ConditionPathExists = "/etc/fancontrol";
        };
        serviceConfig = {
          Type = "simple";
          ExecStart = "${pkgs.lm_sensors}/bin/fancontrol"; # Tools for reading hardware sensors - maintained fork
          RestartSec = 5;
        };
        wantedBy = [ "multi-user.target" ];
      }
    );

    # Re-apply manual PWM ownership after suspend/hibernate resume
    # (amdgpu and some motherboard controllers reset pwm*_enable to automatic)
    environment.etc."systemd/system-sleep/99-fancontrol-reapply" =
      lib.mkIf (cfg.autoFancontrol.enable or false)
        {
          source = pkgs.writeShellScript "fancontrol-reapply" ''
            exec ${pkgs.neg.hwctl}/bin/hwctl fan reapply \
              ${lib.optionalString cfg.gpuFancontrol.enable "--gpu"}
          '';
          mode = "0755";
        };

    # `hwctl fan test-stop [--list]` probes which motherboard PWM channels can
    # fully stop; it skips CPU/PUMP/AIO headers and restores the settings. Stop
    # `fancontrol` first (`sudo systemctl stop fancontrol`) for accurate results.
    # Ensure tools are present for manual inspection/tweaks
    environment.systemPackages = [ pkgs.lm_sensors ]; # tools to read temperature/voltage/fan sensors
  };
}
