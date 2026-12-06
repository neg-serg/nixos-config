# AppArmor confinement for the eight network-facing daemons, with every profile
# generated from the daemon's own package closure
# (`pkgs.apparmorRulesFromClosure`, so the file rules point at real store paths
# instead of the FHS paths upstream profiles assume).

# System units: sshd, unbound, AdGuard Home, ntfy-sh, avahi. Session services
# (user@1000): sing-box, transmission, aria2 — for those the profile is the only
# boundary, since unit hardening does not apply to a user unit.

# Each daemon has features.security.apparmor.<name> = "disable" | "complain" |
# "enforce"; the default is "complain" (denials logged, nothing blocked), and
# enforcing is a per-daemon decision taken after reviewing its denials.

# A profile attaches to the executable path and AppArmor mediates the *resolved*
# path. That matters twice on NixOS: `sbin/` is a symlink to `bin/` (avahi
# attaches as …/bin/avahi-daemon), and `/etc` plus the home directory are store
# symlink farms.

# The module resolves those paths itself: `etcFiles` for /etc (a trailing "/"
# expands to the whole subdirectory, e.g. avahi's per-service files) and
# `homeFiles` for the nix-maid files under the main user's home; neither
# wildcards /nix/store and both follow the generation on a switch. Without it
# transmission reads no `settings.json` (default dirs and ports) and sshd's
# `/etc/ssh/sshd_config` rule misses the store target behind the symlink.

# Keep the roddhjav profile set off the include path: its
# `abstractions/crypto.d/complete` is pulled in by apparmor-profiles' `crypto.d`
# include and uses `@{lib}`, which NixOS does not provide — with it on the path
# every profile including `<abstractions/base>` dies with "Failed to find
# declaration for: @{lib}" and apparmor.service loads nothing. apparmor-profiles
# stays installed for its abstractions only (see modules/security/default.nix).

# Inspect: `just apparmor-status` (loaded profiles and modes) and
# `just apparmor-denials [daemon]` (every denial this boot). A `complain` denial
# is informational: the daemon worked, a rule is missing.

# To enforce a daemon: rebuild in `complain`, use the machine normally for a day
# (including what it rarely touches), read `just apparmor-denials <daemon>`,
# add the narrowest missing rule — via security.apparmor.includes."local/<daemon>"
# for a quick test or the daemon's `rules` in apparmor-profiles.nix — then set
# the state to "enforce" and rebuild. Profiles only apply to processes started
# after the switch (`killUnconfinedConfinables = false` on purpose).

# A faster loop: `sudo aa-complain <profile>` / `sudo aa-enforce <profile>`
# switch a loaded profile at runtime (`aa-status` shows the current mode).

# An enforced run reads files a complain run never asks for: /etc/machine-id,
# avahi's dlopen'ed `libnss_systemd.so.2` and transmission's `/tmp/tr_session_id_*`
# are the known examples, and the profiles carry rules for them for that reason.

# sshd sessions run unconfined on purpose (`/bin/sh Ux`): after the fork sshd
# execs the user's login shell, which legitimately runs arbitrary code, so
# confining it would break every login. The daemon and its privilege-separated
# child stay confined, which is where the pre-auth attack surface is.

# Not covered: mpd, openrgb, the desktop apps and the Python services on 0.0.0.0
# — upstream desktop profiles assume FHS paths and would need the same closure
# treatment. A profile says which paths the daemon may touch, not that it needs
# all of them: a confined transmission still runs as the main user.
{
  config,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.features.security.apparmor;

  # The primary user: owns the session services below and the nix-maid file
  # tree their config files come from. The fallback keeps the module evaluable
  # where the lib option set is absent.
  mainUser = config.lib.neg.mainUser or "neg";

  # /etc is a store symlink farm and AppArmor mediates the resolved path, so a
  # rule for /etc/<name> alone does not match. nixpkgs' abstractions patch this
  # the same way (nixos/modules/security/apparmor/includes.nix); here it covers
  # the daemon-specific files no shipped abstraction knows about.
  etcSource =
    name:
    let
      entry = config.environment.etc.${name} or null;
    in
    lib.optional (entry != null) entry.source;

  # A name ending in "/" expands to every environment.etc entry below it: avahi
  # publishes one file per service in /etc/avahi/services/, each its own store
  # path needing its own resolved rule (the directory rule covers no file).
  etcKeys =
    names:
    lib.concatMap (
      name:
      if lib.hasSuffix "/" name then
        lib.filter (k: lib.hasPrefix name k) (lib.attrNames config.environment.etc)
      else
        [ name ]
    ) names;

  # Home files also reach a daemon through a store symlink (nix-maid publishes
  # them that way) and AppArmor mediates the resolved path — the /etc trap
  # again. Resolve out of nix-maid's file tree rather than wildcarding
  # /nix/store; the path is regenerated on every switch, so the rule follows it.
  maidStoreFile =
    relative:
    let
      files = config.users.users.${mainUser}.maid.file.home or { };
      entry = files.${relative} or null;
    in
    lib.optional (entry != null && entry.source != null) entry.source;

  # Some modules pass a rendered store path on the command line instead of
  # publishing it in environment.etc (ntfy's server.yml). Read it back from the
  # unit rather than wildcarding the whole store.
  execStartPath =
    unit: flag:
    let
      match = builtins.match ".* ${flag} (/nix/store/[^ ]+).*" (
        toString config.systemd.services.${unit}.serviceConfig.ExecStart
      );
    in
    lib.optional (match != null) (builtins.head match);

  # Per-daemon data (executable, closure, /etc and home paths, includes, literal
  # rules) lives in the sibling data file; this module keeps the options, the
  # complain/enforce gating and the mkProfile renderer.
  daemons = import ./apparmor-profiles.nix { inherit config pkgs execStartPath; };

  # Indent by two spaces and keep a trailing newline so the rendered
  # /etc/apparmor.d/<name> stays readable and diffable against aa-logprof.
  indent = text: lib.concatMapStrings (line: "  ${line}\n") (lib.splitString "\n" text);

  mkProfile =
    name: daemon:
    let
      helperPackages = daemon.extraPackages or [ ];
      header = [
        "abi <abi/4.0>,"
        "include <tunables/global>"
        ""
        "# Generated by modules/security/apparmor.nix — do not edit in place:"
        "# local rules belong in security.apparmor.includes.\"local/${name}\"."
        "profile ${daemon.package}/bin/${daemon.exe} flags=(attach_disconnected) {"
        "  include <abstractions/base>"
        "  include <abstractions/nameservice>"
        "  include <abstractions/ssl_certs>"
      ];
      includes = map (i: "  include ${i}") (daemon.extraIncludes or [ ]);
      # /etc entries and generated store files the daemon reads.
      storePaths = map (p: "  ${p} r,") (
        (lib.concatMap etcSource (etcKeys (daemon.etcFiles or [ ])))
        ++ (daemon.extraPaths or [ ])
        ++ (lib.concatMap maidStoreFile (daemon.homeFiles or [ ]))
      );
      # Helper binaries the daemon shells out to: their closure must be
      # readable and the binaries executable inside this profile.
      helperClosure =
        lib.optional (helperPackages != [ ])
          ''include "${pkgs.apparmorRulesFromClosure { name = "neg-${name}-extra"; } helperPackages}"'';
      helperExec = map (p: "  ${p}/bin/* ixr,") helperPackages;
      body = [
        "  # The attached binary itself (the attachment only grants the profile"
        "  # transition, not the read)."
        "  ${daemon.package}/bin/${daemon.exe} mr,"
        "  include \"${pkgs.apparmorRulesFromClosure { name = "neg-${name}"; } [ daemon.package ]}\""
      ];
      # Every profile ends with the same network grants (ntfy listens on IPv4
      # only, so it opts out of the IPv6 pair).
      netRules = [
        "  network inet stream,"
        "  network inet dgram,"
      ]
      ++ lib.optionals (daemon.inet6 or true) [
        "  network inet6 stream,"
        "  network inet6 dgram,"
      ];
      ruleLines =
        lib.splitString "\n" (lib.removeSuffix "\n" (indent (lib.trim daemon.rules))) ++ netRules;
    in
    lib.concatStringsSep "\n" (
      header
      ++ includes
      ++ storePaths
      ++ helperClosure
      ++ helperExec
      ++ body
      ++ ruleLines
      ++ [
        "  include if exists <local/${name}>"
        "}"
      ]
    )
    + "\n";

  # ntfy's profile pins its package path, so it would keep the package in the
  # closure even with the service off. Drop the profile when the optional ntfy
  # feature (features.net.ntfy) did not start the daemon.
  availableDaemons =
    if config.services.ntfy-sh.enable or false then daemons else removeAttrs daemons [ "ntfy" ];

  enabledDaemons = lib.filterAttrs (name: _: cfg.${name} != "disable") availableDaemons;
in
{
  config = lib.mkIf cfg.enable {
    security.apparmor.policies = lib.mapAttrs (name: daemon: {
      state = cfg.${name};
      profile = mkProfile name daemon;
    }) enabledDaemons;
  };
}
