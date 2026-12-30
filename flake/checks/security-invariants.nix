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
  trustedUsers = trantor.nix.settings.trusted-users or [ ];
  dshPkg = lib.findFirst (p: (p.name or "") == "dsh") null trantor.environment.systemPackages;
  sshLines = builtins.filter builtins.isString (
    builtins.split "\n" trantor.services.openssh.extraConfig
  );
  authKeyLines = builtins.filter (l: lib.hasInfix "AuthorizedKeysFile" l) sshLines;
  permitOpenLines = builtins.filter (l: lib.hasInfix "PermitOpen" l) sshLines;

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
    {
      ok = trustedUsers != [ ] && lib.all (u: u == "root") trustedUsers;
      msg = "nix trusted-users must contain only root (trusted clients can override daemon substituters/sandbox)";
    }
    {
      ok =
        trantor.nix.settings.sandbox == true
        && trantor.nix.settings."sandbox-fallback" == false
        && trantor.nix.settings."require-sigs" == true
        && trantor.nix.settings."accept-flake-config" == false;
      msg = "nix sandbox, require-sigs, sandbox-fallback=false and accept-flake-config=false must hold";
    }
    {
      ok = (ssh.PermitEmptyPasswords or null) != "yes";
      msg = "sshd PermitEmptyPasswords must not be yes";
    }
    {
      ok = dshPkg != null;
      msg = "dsh wrapper package must be present in environment.systemPackages";
    }
    {
      ok =
        trantor.systemd.settings.Manager.DefaultLimitMEMLOCK == "4G"
        && trantor.systemd.user.settings.Manager.DefaultLimitMEMLOCK == "4G";
      msg = "systemd DefaultLimitMEMLOCK must stay 4G (4 GiB) in both system and user manager configs";
    }
    {
      ok =
        builtins.filter (
          l: builtins.isAttrs l && (l.item or "") == "memlock" && toString (l.value or "") == "infinity"
        ) trantor.security.pam.loginLimits == [ ];
      msg = "PAM loginLimits must not grant memlock=infinity";
    }
    {
      ok =
        trantor.services.openssh.authorizedKeysInHomedir == false
        && authKeyLines != [ ]
        && lib.all (
          l: lib.hasInfix "/etc/ssh/authorized_keys.d/" l && !(lib.hasInfix ".ssh/" l)
        ) authKeyLines;
      msg = "sshd must keep keys in /etc/ssh/authorized_keys.d only (AppArmor sshd blocks ~/.ssh)";
    }
    {
      ok =
        (ssh.AllowAgentForwarding or null) == false && (ssh.AllowStreamLocalForwarding or null) == false;
      msg = "sshd agent and streamlocal forwarding must stay disabled";
    }
    {
      ok = permitOpenLines == [ "PermitOpen 127.0.0.1:* [::1]:*" ];
      msg = "ssh TCP forwarding destinations must stay pinned to loopback (PermitOpen 127.0.0.1:* [::1]:*)";
    }
    {
      ok = lib.all (s: !(s.allowNullPassword or false) && !(lib.hasInfix "nullok" s.text)) (
        builtins.attrValues trantor.security.pam.services
      );
      msg = "all PAM services must disable allowNullPassword and render configs without nullok";
    }
    {
      ok =
        trantor.swapDevices != [ ]
        && lib.all (
          s:
          (s.randomEncryption.enable or false) == true
          && (s.randomEncryption.keySize or null) == 512
          && lib.hasPrefix "/dev/disk/by-partuuid/" s.device
          && lib.hasPrefix "/dev/mapper/" s.realDevice
        ) trantor.swapDevices;
      msg = "every swapDevices entry must use randomEncryption keySize 512 on /dev/disk/by-partuuid with dm-crypt target";
    }
    {
      ok =
        lib.elem "noresume" trantor.boot.kernelParams
        && !(lib.any (
          p: lib.hasPrefix "resume=" p || lib.hasPrefix "resume_offset=" p
        ) trantor.boot.kernelParams);
      msg = "hibernation resume must stay disabled (noresume, no resume= param) with randomEncryption swap";
    }
    {
      ok =
        trantor.security.apparmor.enableCache == false
        && lib.hasInfix "skip-cache" trantor.environment.etc."apparmor/parser.conf".text;
      msg = "AppArmor profile cache must stay disabled (mtime-0 store paths defeat parser cache invalidation)";
    }
  ];
  failures = builtins.filter (c: !c.ok) checks;
in
if failures != [ ] then
  throw "security-invariants eval failures: ${lib.concatMapStringsSep "; " (c: c.msg) failures}"
else
  mkScriptCheck "security-invariants"
    [
      pkgs.gnugrep # find wrapper export and check source patterns
      pkgs.gnused # extract the store RUSTC_WRAPPER path from the dsh wrapper
    ]
    ''
        fail() { printf 'FAIL: %s\n' "$*" >&2; exit 1; }

        # Secret values must be referenced by path only: .value would inline the
        # decrypted value into a Nix expression and therefore into /nix/store.
        if grep -rE --include='*.nix' 'sops\.secrets\.[^;[:space:]]*\.value\b' \
          ${self}/modules ${self}/hosts ${self}/lib ${self}/overlays; then
          fail "sops.secrets.<name>.value found in Nix source (secret would enter /nix/store); use .path"
        fi

        # Model shells under dsh must get a direct RUSTC_WRAPPER so cargo never asks
        # the unsandboxed shared sccache TCP server to compile outside the sandbox.
        dsh_wrapper=${dshPkg}/bin/dsh
        grep -q '^export RUSTC_WRAPPER=/nix/store/' "$dsh_wrapper" \
          || fail "dsh wrapper does not export a store-path RUSTC_WRAPPER"
        if grep -E '^export RUSTC_WRAPPER=.*sccache' "$dsh_wrapper" >/dev/null; then
          fail "dsh RUSTC_WRAPPER still points to sccache"
        fi
        direct_wrapper=$(sed -n 's/^export RUSTC_WRAPPER=\(\/nix\/store\/[^ ]*\)$/\1/p' "$dsh_wrapper" | head -n 1)
        [ -n "$direct_wrapper" ] && [ -x "$direct_wrapper" ] \
          || fail "dsh RUSTC_WRAPPER script missing or not executable"
        "$direct_wrapper" bash -c 'printf "%s" "$1" > "$2"' _ "arg with space" "$TMPDIR/wrapper-out" \
          || fail "direct RUSTC_WRAPPER failed to exec the given compiler command"
        [ "$(cat "$TMPDIR/wrapper-out")" = "arg with space" ] \
          || fail "direct RUSTC_WRAPPER mangled arguments"

        # Coupling with the check above: if sshd keys live in /etc/ssh/authorized_keys.d,
      # the confined sshd profile must not widen back to ~/.ssh.
      if grep -E '/(root|\*)/\.ssh/' ${self}/modules/security/apparmor-profiles.nix; then
        fail "AppArmor sshd profile must not read ~/.ssh (keys belong in /etc/ssh/authorized_keys.d)"
      fi

      # Rendered PAM store files must not contain a `nullok` word token.
      for f in ${
        lib.concatStringsSep " " (
          lib.mapAttrsToList (_: e: "${e.source}") (
            lib.filterAttrs (k: _: lib.hasPrefix "pam.d/" k) trantor.environment.etc
          )
        )
      }; do
        [ -f "$f" ] || fail "rendered PAM store file missing"
        if grep -w -q 'nullok' "$f"; then
          fail "nullok token found in rendered PAM store file"
        fi
      done

      # Generated fstab must mount swap through dm-crypt (/dev/mapper), never by fs UUID.
      fstab=${trantor.environment.etc."fstab".source}
      grep -E ' none swap ' "$fstab" | grep -q '/dev/mapper/' \
        || fail "fstab has no dm-crypt /dev/mapper swap entry"
      if grep -E ' none swap ' "$fstab" | grep -q 'by-uuid/'; then
        fail "fstab still mounts swap via raw by-uuid path (bypasses randomEncryption)"
      fi

      echo "check: ssh/nix/sudo/root-password/SOPS/dsh-wrapper/memlock/pam/swap invariants OK"
    ''
