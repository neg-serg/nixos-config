{ lib, config, ... }:
# Forbid empty-password PAM paths (`nullok`) in auth and password-change stacks.
# Renders service `text` from upstream `s.rules` (whose defaults are mkDefault
# lists — overriding rules.password.* would discard every default rule). The
# `text` option default is mkDefault, so plain `text` wins cleanly without touching
# rule order or sibling rules. Standalone so VM tests import this exact file.
let
  serviceNames = [
    "chfn"
    "chpasswd"
    "chsh"
    "greetd"
    "groupadd"
    "groupdel"
    "groupmems"
    "groupmod"
    "hyprlock"
    "i3lock"
    "i3lock-color"
    "login"
    "other"
    "passwd"
    "pleamar"
    "polkit-1"
    "runuser"
    "runuser-l"
    "sshd"
    "su"
    "sudo"
    "swaylock"
    "systemd-run0"
    "systemd-user"
    "useradd"
    "userdel"
    "usermod"
    "vlock"
    "xlock"
    "xscreensaver"
  ];

  # Mirrors nixpkgs security/pam.nix formatRules, minus the `nullok` argument.
  renderService =
    s:
    let
      fmtArg = t: if lib.hasInfix " " t then "[${lib.replaceStrings [ "]" ] [ "\\]" ] t}]" else t;
      formatPhase =
        phase:
        lib.concatStringsSep "\n" (
          map
            (
              r:
              let
                args = builtins.filter (a: a != "nullok") r.args;
              in
              "${phase} ${r.control} ${r.modulePath}${
                if args == [ ] then "" else " " + lib.concatStringsSep " " (map fmtArg args)
              } # ${r.name} (order ${toString r.order})"
            )
            (
              lib.sort (a: b: a.order < b.order) (
                builtins.filter (r: r.enable) (builtins.attrValues (s.rules.${phase} or { }))
              )
            )
        );
    in
    ''
      # Account management.
      ${formatPhase "account"}

      # Authentication management.
      ${formatPhase "auth"}

      # Password management.
      ${formatPhase "password"}

      # Session management.
      ${formatPhase "session"}
    '';

  offenders = lib.attrNames (
    lib.filterAttrs (_: s: s.enable && lib.hasInfix "nullok" s.text) config.security.pam.services
  );
in
{
  security.pam.services = lib.genAttrs serviceNames (name: {
    allowNullPassword = lib.mkForce false;
    text = renderService config.security.pam.services.${name};
  });

  assertions = [
    {
      assertion = offenders == [ ];
      message = "PAM service configs must not contain nullok (offending: ${lib.concatStringsSep ", " offenders})";
    }
  ];
}
