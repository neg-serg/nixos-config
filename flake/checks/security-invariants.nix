{
  pkgs,
  lib,
  self,
  mkScriptCheck,
  ...
}:
# Pure gate checks (no runtime change): SSH key-only, closed INPUT ports, no
# passwordless arbitrary root via NOPASSWD, root password locked, and no
# `sops.secrets.*.value` interpolation into world-readable /nix/store paths.
let
  trantor = self.nixosConfigurations.trantor.config;
  ssh = trantor.services.openssh.settings;
  fw = trantor.networking.firewall;
  sudo = trantor.security.sudo;

  normCmd =
    c:
    if builtins.isAttrs c then
      c
    else
      {
        command = c;
        options = [ ];
      };
  nopasswdCmds = lib.concatMap (
    rule:
    map (c: (normCmd c).command) (
      builtins.filter (c: lib.elem "NOPASSWD" (normCmd c).options) rule.commands
    )
  ) sudo.extraRules;

  badExecNames = [
    "nixos-rebuild"
    "nixos-rebuild-switch"
    "env"
    "sh"
    "bash"
    "zsh"
    "dash"
    "python"
    "python3"
    "perl"
    "ruby"
    "node"
    "awk"
    "gawk"
    "mawk"
    "find"
    "less"
    "more"
    "man"
    "vi"
    "vim"
    "nvim"
    "nano"
    "tar"
    "dd"
    "tee"
    "chmod"
    "chown"
    "install"
    "ln"
    "mv"
    "cp"
    "amneziawg"
    "awg-quick"
    "wg-quick"
    "pkexec"
    "doas"
    "su"
    "run0"
  ];
  badArgFragments = [
    "systemctl edit"
    "systemctl link"
    "systemctl enable"
    "systemctl load"
    "systemctl set-environment"
  ];

  isBadNopasswd =
    cmd:
    lib.elem (builtins.baseNameOf (builtins.head (lib.splitString " " cmd))) badExecNames
    || lib.hasInfix "*" cmd
    || lib.any (frag: lib.hasInfix frag cmd) badArgFragments;
  badNopasswd = builtins.filter isBadNopasswd nopasswdCmds;
  daemonNixConfig = trantor.systemd.services.nix-daemon.environment.NIX_CONFIG or "";

  checks = [
    {
      ok = ssh.PasswordAuthentication == false && ssh.KbdInteractiveAuthentication == false;
      msg = "sshd password / keyboard-interactive auth must stay disabled";
    }
    {
      ok = ssh.PermitRootLogin == "no";
      msg = "sshd PermitRootLogin must stay no";
    }
    {
      ok = fw.enable == true && fw.trustedInterfaces == [ "lo" ];
      msg = "firewall must be enabled with trustedInterfaces = [ lo ]";
    }
    {
      ok = lib.sort (a: b: a < b) fw.allowedTCPPorts == [ 22 ] && fw.allowedUDPPorts == [ ];
      msg = "global allowedTCPPorts must be [ 22 ] and allowedUDPPorts must be empty (use interface-scoped ports)";
    }
    {
      ok =
        sudo.wheelNeedsPassword && sudo.execWheelOnly && trantor.security.pam.sshAgentAuth.enable == false;
      msg = "sudo wheel password and execWheelOnly must stay on and sshAgentAuth off";
    }
    {
      ok = badNopasswd == [ ];
      msg = "unsafe NOPASSWD sudo commands (wildcards / shells / rebuild / env): ${lib.concatStringsSep ", " badNopasswd}";
    }
    {
      ok = !(lib.hasInfix "NOPASSWD" sudo.extraConfig);
      msg = "NOPASSWD must not be added through raw sudo.extraConfig (gate inspects extraRules)";
    }
    {
      ok = trantor.users.users.root.hashedPassword == "*";
      msg = "root account password hash must stay locked (*)";
    }
    {
      ok =
        trantor.nix.settings.substituters != [ ]
        && lib.all (s: s == "https://cache.nixos.org/") trantor.nix.settings.substituters;
      msg = "nix.settings substituters must be cache.nixos.org only";
    }
    {
      ok =
        trantor.nix.settings.trusted-substituters == [ ]
        && !(lib.any (key: lib.hasInfix "flakehub" key) trantor.nix.settings.trusted-public-keys);
      msg = "trusted-substituters must be empty and trusted-public-keys must not include FlakeHub platform keys";
    }
    {
      ok = trantor.nix.settings.always-allow-substitutes == false;
      msg = "nix always-allow-substitutes must stay false so allowSubstitutes=false is respected";
    }
    {
      ok =
        lib.hasInfix "trusted-substituters =" daemonNixConfig
        && !(lib.hasInfix "flakehub" daemonNixConfig)
        && !(lib.hasInfix "determinate" daemonNixConfig);
      msg = "nix-daemon NIX_CONFIG must reset trusted-substituters and omit FlakeHub/Determinate URLs";
    }
  ];
  failures = builtins.filter (c: !c.ok) checks;
in
if failures != [ ] then
  throw "security-invariants eval failures: ${lib.concatMapStringsSep "; " (c: c.msg) failures}"
else
  mkScriptCheck "security-invariants" [ pkgs.gnugrep ] ''
    fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

    # Secret values must be referenced by path only: .value would inline the
    # decrypted value into a Nix expression and therefore into /nix/store.
    if grep -rE --include='*.nix' 'sops\.secrets\.[^;[:space:]]*\.value\b' \
      ${self}/modules ${self}/hosts ${self}/lib ${self}/overlays; then
      fail "sops.secrets.<name>.value found in Nix source (secret would enter /nix/store); use .path"
    fi

    echo "check: ssh/firewall/sudo/root-password/SOPS source invariants OK"
  ''
