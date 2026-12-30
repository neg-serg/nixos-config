{
  pkgs,
  config,
  lib,
  ...
}:
let
  mainUser = config.lib.neg.mainUser;
  mainGroup =
    let
      g = config.users.main.group or null;
    in
    if g == null then mainUser else g;

  # Positional constructor for the loginLimits table below (nixpkgs expects
  # these four attribute names).  nixfmt expands a four-name `inherit` here,
  # but every call site stays on one line.
  loginLimit = domain: item: type: value: {
    inherit
      domain
      item
      type
      value
      ;
  };
in
{
  imports = [
    ./tpm-sudo.nix
    ./apparmor.nix
    ./agent-switch.nix
    ./pam-hardening.nix
  ];
  # nixpkgs' security.lockKernelModules (enabled below) auto-adds one kernel
  # module per fileSystem entry; our bind mounts use fsType = "none", which
  # would be loaded as a (nonexistent) module at boot ("Failed to find module
  # 'none'"). boot.kernelModules is an attrset-of-bool, so mkForce-ing this
  # attr to false drops it from the final list without touching the mounts.
  boot.kernelModules.none = lib.mkForce false;

  security = {
    # Linux audit, here for one reason: attributing SIGKILL (`ausearch -k
    # sigkill` names the sender; the journal only says "Killed"). The
    # performance profile's disableAudit passes audit=0, so gate the daemon
    # with it instead of letting auditd re-enable the kernel subsystem.
    auditd.enable = !(config.profiles.performance.disableAudit or false);
    audit.rules = [
      "-a always,exit -F arch=b64 -S kill -F a1=9 -k sigkill"
      "-a always,exit -F arch=b64 -S tgkill -F a2=9 -k sigkill"
      # 32-bit compat (Wine, the Steam runtime): kill(2) is syscall 37 there.
      "-a always,exit -F arch=b32 -S kill -F a1=9 -k sigkill"
      "-a always,exit -F arch=b32 -S tgkill -F a2=9 -k sigkill"
    ];

    apparmor = {
      enable = true;
      # Keep the profile cache off: every Nix store file has mtime 0, so the
      # parser's mtime check gets a Cache hit even when an included symlink
      # (e.g. abstractions/nameservice) moves to a new store target, leaving
      # stale store paths in the loaded policy. Parsing all profiles is ~0.1 s.
      enableCache = false;
      killUnconfinedConfinables = false;
      packages = [
        pkgs.apparmor-utils # user-space tools for apparmor
        pkgs.apparmor-profiles # standard profiles for various apps
        # The roddhjav set is deliberately NOT on the include path: its
        # abstractions/crypto.d/complete is picked up by apparmor-profiles'
        # `include if exists <abstractions/crypto.d>` and references @{lib},
        # while its tunables/multiarch.d/{programs,profiles} expect the
        # distro-provided tunables (Debian/Ubuntu ship @{lib} in
        # tunables/multiarch.d/system) that NixOS does not have. Result: every
        # profile including <abstractions/base> fails to load with
        # "Failed to find declaration for: @{lib}". Its profiles are
        # FHS-based anyway (/usr/sbin/*), so they cannot attach on NixOS.
        # Kept in systemPackages for reference; see modules/security/apparmor.nix.
      ];
    };
    pki.useCompatibleBundle = true;
    # Gated by features.security.lockKernelModules (default false since
    # 2026-09-29: runtime module loading is unlocked for hotplug testing —
    # flip the feature back on to re-lock). With the lock off, autoload via
    # modalias works again, so nothing needs pre-loading to stay resident.
    lockKernelModules = config.lib.neg.enabled "security.lockKernelModules";
    polkit = {
      enable = true;
    };
    pam = {
      # Off on purpose: with it on, `auth sufficient` accepted a key from the
      # ssh-agent, and the login key had no passphrase and was autoloaded at
      # login into a socket every process of this uid can use — so sudo (and
      # `sudo -n`, no TTY needed) authenticated without a password, while
      # nixpkgs keeps SSH_AUTH_SOCK in sudo's environment. The password prompt
      # is the point; hosts/trantor still installs its authorized-keys file,
      # which is inert while this flag is false. tpm-sudo owns a separate
      # tpm_sudo_authorized_keys.d path and forces the list when it is enabled.
      sshAgentAuth.enable = lib.mkDefault false;
      loginLimits = [
        (loginLimit "*" "nofile" "soft" "65536")
        (loginLimit "*" "nofile" "hard" "1048576")
        (loginLimit "@gamemode" "nice" "-" "-10")
        (loginLimit "@audio" "rtprio" "-" "95")
        (loginLimit "@audio" "memlock" "-" "4194304")
        (loginLimit mainUser "rtprio" "-" "95")
        (loginLimit mainUser "memlock" "-" "4194304")
        # PipeWire's mod.rt lowers its threads to nice -11 directly and warns
        # when RLIMIT_NICE forbids it; RTKit still grants RT/nice via D-Bus, so
        # this only silences the fallback warning and makes the direct path work.
        (loginLimit mainUser "nice" "-" "-19")
        (loginLimit "@realtime" "rtprio" "-" "95")
        (loginLimit "@pipewire" "rtprio" "-" "95")
        (loginLimit "@pipewire" "nice" "-" "-19")
        (loginLimit "@pipewire" "memlock" "-" "4194304")
      ];
      services = {
        # hyprlock's own PAM service: the lock screen authenticates the user
        # through it. u2fAuth is off because no FIDO2 key is configured, which
        # is exactly what the removed service carried before 2026-08-31.
        hyprlock.u2fAuth = false;
        # AppArmor-aware PAM for common services: disabled. Processes are
        # unconfined, so change_hat fails on every sudo/login ("unconfined can
        # not change_hat") and only spams the journal + audit. Re-enable when
        # profiles confining these stacks exist.
        login.enableAppArmor = false;
        sshd.enableAppArmor = false;
        sudo.enableAppArmor = false;
        su.enableAppArmor = false;
        greetd.enableAppArmor = false;
      };
    };

    sudo = {
      enable = true;
      package = pkgs.sudo;
      extraConfig = ''
        # Five minutes, not fifteen: the timestamp is keyed to the tty, but an
        # unattended session stays usable for the whole window.
        Defaults timestamp_timeout = 5
        Defaults passprompt="🔐 "
        # Run the command in a new pty: without it the command inherits the
        # caller's terminal and can push input back into it (TIOCSTI) to fake
        # keystrokes in the shell that comes back after sudo exits.
        Defaults use_pty
      '';
      extraRules = [
        {
          commands = [
            {
              command = "/run/current-system/sw/bin/systemctl suspend";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/reboot";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/poweroff";
              options = [ "NOPASSWD" ];
            }
            {
              # No arguments: -C/--clear would erase kernel and audit evidence.
              command = "/run/current-system/sw/bin/dmesg \"\"";
              options = [ "NOPASSWD" ];
            }
            # amneziawg is off on this host (the out-of-tree module is
            # incompatible with the boot kernel — hosts/trantor/hardware.nix) and
            # nothing in the repo calls awg-quick. Its NOPASSWD entry was
            # passwordless arbitrary root: the config path is taken verbatim
            # (CONFIG_FILE="$1", any *.conf) and the file's PostUp/PostDown
            # hooks are run through `eval` as root. Removed; a real VPN up/down
            # needs the root-owned config under /etc/amnezia/amneziawg and can
            # ask for a password.
            # nixos-rebuild used to be NOPASSWD for the agent rollout, but that is
            # passwordless arbitrary root: `sudo -n nixos-rebuild switch --flake
            # /etc/nixos#trantor` activates whatever the (user-writable) flake evaluates
            # to, so any process running as mainGroup can install a root unit without
            # a prompt. Removed; rebuilds ask for a password like any other wheel command.
            # The agent rollout has its own narrow shape instead of this blanket rule:
            # modules/security/agent-switch.nix starts one root-owned unit, and that
            # unit activates only the toplevel the agent already verified.
            {
              command = "/run/current-system/sw/bin/ryzenadj";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/gpu-oc";
              options = [ "NOPASSWD" ];
            }
            # USB traffic captures for the GLM/GNet protocol work: usbmon lives in
            # debugfs, so the helper mounts it for one capture and unmounts it on
            # stop. Narrowness: the verbs are start/stop/status, no path or shell
            # argument is honoured, everything is written under /var/log/glm-usbmon.
            {
              command = "/run/current-system/sw/bin/glm-usbmon-priv";
              options = [ "NOPASSWD" ];
            }
            # `nh os switch` runs its activation as `sudo env <vars> ...`
            # (nix build --profile and <toplevel>/bin/switch-to-configuration),
            # and a NOPASSWD rule for `env *` used to keep it prompt-free.
            # That rule is passwordless arbitrary root (`sudo -n env sh -c …`)
            # and cannot be narrowed by argument wildcards — a pattern like
            # `env * /run/current-system/sw/bin/nixos-rebuild *` also matches
            # `env sh -c '… nixos-rebuild'`. Removed: nh now asks for a
            # password like any other wheel command (wheelNeedsPassword).
            # The remaining entries below are narrow systemctl / CPU helpers that
            # cannot be turned into arbitrary root.
            # Each systemctl rule ends with "" — sudo's exact-arguments marker.
            # Without it the caller may append arguments, and `systemctl start
            # xray.service sshd.service` would start that second unit as well (the
            # same trick with `stop` is how one kills a daemon the rule never
            # mentioned).
            {
              command = "/run/current-system/sw/bin/systemctl stop xray.service \"\"";
              options = [ "NOPASSWD" ];
            }
            {
              command = "/run/current-system/sw/bin/systemctl start xray.service \"\"";
              options = [ "NOPASSWD" ];
            }
          ];
          groups = [ mainGroup ];
        }
      ];
      execWheelOnly = true;
      wheelNeedsPassword = true;
    };
  };

  # AppArmor profile sets are useful for reference (aa-logprof, reading rule
  # patterns) even when they are not on the include path — see the comment in
  # security.apparmor.packages above.
  environment.systemPackages = [ pkgs.roddhjav-apparmor-rules ];
}
