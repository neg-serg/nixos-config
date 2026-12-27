{
  lib,
  inputs,
  pkgs,
  config,
  ...
}:
let
  caches = import (config.lib.neg.path "lib/caches.nix");

  # cache.nixos.org is the only substituter that answers from this host (both
  # directly and through the sing-box SOCKS5 proxy). Determinate's installer
  # adds install.determinate.systems from /etc/nix/nix.conf; its auth is broken
  # here and a narinfo lookup stalls for `stalled-download-timeout` instead of
  # failing, which turns every missing path into minutes of waiting.
  binaryCaches = [ "https://cache.nixos.org/" ];

  # Root's nix never talks to the daemon: root opens the local store directly
  # (the daemon log shows no `user root` connections), so the NIX_CONFIG pin on
  # nix-daemon below does not reach `sudo nixos-rebuild`. Root's user config is
  # read after /etc/nix/nix.conf, and a plain `substituters` assignment there
  # replaces the accumulated list — the same replacement NIX_CONFIG performs,
  # but for the client-side local-store builds.
  rootNixConf = pkgs.writeText "root-nix.conf" ''
    # Managed by NixOS — modules/nix/settings.nix. Determinate's installer keeps
    # extra settings after the NixOS include in /etc/nix/nix.conf; these plain
    # assignments are parsed later and replace the lists/scalars, so root's
    # local-store builds never query that dead cache or trust FlakeHub keys.
    substituters = ${lib.concatStringsSep " " binaryCaches}
    trusted-substituters =
    trusted-public-keys = ${lib.concatStringsSep " " caches.trusted-public-keys}
    always-allow-substitutes = false
    netrc-file = ${config.sops.secrets."github-netrc".path}
  '';
in
{
  # The system identity is the SSH host key, not a generated age key: its public
  # half is `age1mvk4tj7kp9sp…` (ssh-to-age), which is already a recipient in
  # every rule of .sops.yaml, so nothing has to be re-encrypted. A generated
  # /var/lib/sops-nix/key.txt would be a fresh identity that no file is
  # encrypted for, and the first activation after switching to it would fail
  # to decrypt.
  #
  # Trade-off, stated: rotating or replacing /etc/ssh/ssh_host_ed25519_key
  # makes the system secrets undecryptable until .sops.yaml is re-keyed; the
  # user identity stays ~/.config/sops/age/keys.txt for manual `sops` runs.
  sops.age = {
    generateKey = false;
    keyFile = null;
    sshKeyPaths = [ "/etc/ssh/ssh_host_ed25519_key" ];
  };

  # ramfs does not support chown, causing sops-install-secrets to fail silently
  # during activation (the error is swallowed by a subshell wrapper). tmpfs works.
  sops.useTmpfs = true;

  sops.secrets."github-netrc" = {
    sopsFile = config.lib.neg.path "secrets/github-netrc.sops.yaml";
    owner = config.users.main.name or "neg";
    mode = "0600";
  };

  nix = {

    # Determinate's NixOS module sets nix.package to nix-src's `packages.<system>.nix`
    # (= packaging/everything.nix — verified: its drvPath equals
    # inputs.nix-src.packages.<system>.nix.drvPath). That derivation gates the build
    # on five `nix-*-tests-run` check inputs, and on the rev this was analysed on
    # (determinate-nix-3.21.7) `nix-util-tests-run` failed 4 URL-parsing tests — all
    # one feature, IPv6 hosts with a zone id (http://[fe80::…%25enp0s25]:8080/):
    # parseURLRelative.resolvesRelativePathIpv6AddressWithZoneId plus the /5 case of
    # ParseURLSuccess.parsesAsExpected / toStringRoundTrips / makeSureFixGitURLDoesNotModify.
    # 706 of 710 pass; zone-id URLs appear in no flake ref on this box, so the tests are
    # skipped the same way the nixpkgs `nix` package skips its own (disable-checks.nix):
    # doCheck = false. Verified on 3.21.7 — the resulting drv lists no `*-tests-run`
    # inputs at all, because nixpkgs' mkDerivation gates checkInputs on doCheck. The pin
    # has since moved to determinate-nix-3.23.3 (`.tack/pins.toml`); the skip is kept
    # unverified there: it only drops tests, while re-enabling it may reintroduce them.
    # Meson >=1.12 counts every file below the build directory as generated;
    # nix-src's `src/libstore/build` holds real sources, so the in-source
    # `meson setup build` makes ninja fail there with "missing and no known
    # rule to make it". `overrideAllMesonComponents` is nix-src's supported
    # override hook: move the meson build dir for that component only.
    # The pname still matches on 3.23.3 (src/libstore/package.nix keeps
    # `determinate-nix-store`); if a future bump renames it, the override silently
    # stops applying and the meson build fails here.
    package = lib.mkForce (
      (inputs.nix-src.packages.${pkgs.stdenv.hostPlatform.system}.nix.overrideAllMesonComponents (
        _final: prev:
        lib.optionalAttrs ((prev.pname or "") == "determinate-nix-store") {
          mesonBuildDir = "build-meson";
        }
      )).overrideAttrs
        (_: {
          doCheck = false;
        })
    );

    # Resolve `<nixpkgs>` through the flake registry below instead of pinning
    # the store path here: `nixpkgs=${inputs.nixpkgs}` exported the nixpkgs
    # source tree via /etc/set-environment and dragged its ~207 MiB NAR into
    # the system closure for no runtime benefit.
    nixPath = [ "nixpkgs=flake:nixpkgs" ];
    settings = {
      # Off on purpose: a flake's nixConfig could otherwise plant extra
      # substituters, trusted keys or a post-build-hook in nix-daemon's
      # privileged settings without a prompt.
      # Flakes that need a setting still ask (interactive) or warn (non-tty);
      # this tree's own `pipe-operators` is already in experimental-features.
      accept-flake-config = false;
      builders-use-substitutes = true;
      show-trace = false;
      netrc-file = config.sops.secrets."github-netrc".path;
      system-features = [
        "big-parallel"
        "nixos-test"
        "benchmark"
        "kvm"
      ];
      # Keep build outputs/derivations between GCs for faster rebuilds
      keep-outputs = true;
      keep-derivations = true;
      fallback = true;
      # cache.nixos.org only. The installer's /etc/nix/nix.conf re-adds its own
      # cache after this file is included; the nix-daemon NIX_CONFIG override
      # below is what removes it from the daemon's effective list.
      substituters = binaryCaches;
      # Empty trusted-substituters: nix-daemon ignores a non-root client's
      # --option substituters for every URL when the list is empty.
      trusted-substituters = [ ];
      # Respect derivation allowSubstitutes = false (installer default is true).
      always-allow-substitutes = false;
      experimental-features = [
        "auto-allocate-uids" # allow nix to automatically pick UIDs, rather than creating nixbld* user accounts
        "flakes" # flakes for reproducibility
        "nix-command" # new nix interface
        "pipe-operators" # |> syntax for cleaner function chains
        "ca-derivations" # content-addressed derivations: store paths identified by output hash
        "blake3-hashes" # BLAKE3: faster parallel hashing for store paths
        "recursive-nix" # allow Nix builds to call nix (nested evaluation)
        "fetch-closure" # fetch store paths from binary caches by closure hash
        # Determinate-only feature (upstream CppNix has no such switch; Lix does
        # not either). Measured on this host 2026-10-31, `nix eval --raw
        # .#nixosConfigurations.trantor.config.system.build.toplevel.drvPath`
        # with eval-cache off: 16.6s ± 0.5 -> 12.0s ± 2.4 (1.38x). `nix flake
        # show --json` showed no change (5.5s both), so the win is the NixOS
        # module tree, not flake-output enumeration.
        "parallel-eval"
      ];
      eval-cache = true;
      eval-system = "x86_64-linux"; # only evaluate for host platform, skip aarch64
      allow-import-from-derivation = true;
      # root only. A trusted user may override nix-daemon's privileged settings
      # (post-build-hook runs as root, substituters, trusted-public-keys,
      # sandbox paths), i.e. the main user could turn a build into root. The
      # cost: the client's `--option substituters` and `--option sandbox false`
      # are now ignored with a warning, so flows that need them go through
      # `sudo nix` (root runs the local store, not the daemon).
      trusted-users = [ "root" ];
      connect-timeout = 15;
      stalled-download-timeout = 120;
      http-connections = 12;
      # Half threads per build: qtwebengine v8 jumbo units need ~1.3GB each,
      # so 2 builds x 32 procs blew the 40G MemoryMax cap (memcg OOM 2026-08-24,
      # failcnt 51k, RAM+swap 40G/42G both exhausted). 16 procs peaks ~20-30GB.
      # 2 jobs x 8 procs keeps the same total of 16 procs (and the same jumbo-unit
      # count) as 1 x 16, but doubles throughput on the many small derivations a
      # system closure is made of: 4 identical sleep derivations measured
      # 2026-12-01 were 20.4 s at 1 job and 10.3 s at 2 jobs (5.3 s at 4 x 4).
      cores = 8;
      max-jobs = 2;
      min-free = 8192; # MB reserved for ZFS ARC (~32GB) + 2 parallel builds (~20-30GB peak) on 64GB system
      build-poll-interval = 3; # seconds between polling for finished builds
      log-lines = 50; # lines of build output to show on failure
      max-silent-time = 3600; # 1h for slow npm/node_modules builds
      use-xdg-base-directories = true;
      warn-dirty = false; # Disable annoying dirty warn
      download-attempts = 5;
      # narinfo-cache-negative-ttl default is 3600 (1 hour)
      # Deduplication via weekly nix.optimise timer instead of per-write
      auto-optimise-store = false;
      preallocate-contents = true; # Reduce ZFS CoW fragmentation by pre-allocating store paths
      # No extra-sandbox-paths: exposing a shared compiler cache to every
      # sandboxed build let one derivation plant a ccache entry for another
      # derivation's key (compiler, flags and sources are public, so the key is
      # computable). Builds now cache nothing in sandbox; user-level builds keep
      # their own /cache/user and /cache/sccache (filesystems.nix).
      # lazy-locks removed — not supported by current Determinate Nix
    }
    // caches;

    gc = {
      automatic = lib.mkDefault true;
      dates = "weekly";
      options = "--delete-older-than 21d";
    };
    optimise = {
      # Run nix-store --optimise via systemd timer
      automatic = lib.mkDefault true;
      dates = "weekly";
    };
    # Keep `nixpkgs` in the flake registry pinned to the revision
    # `.tack/pins.lock.json` locks, but as a fetchable reference: `flake = inputs.nixpkgs`
    # wrote the source store path into /etc/nix/registry.json, which kept the nixpkgs
    # tree (~207 MiB NAR) in the system closure. The github ref resolves
    # through the fetcher/eval cache instead, so offline resolution works only
    # once that revision is cached.
    registry.nixpkgs.to = {
      type = "github";
      owner = "NixOS";
      repo = "nixpkgs";
      rev = inputs.nixpkgs.rev;
    };
    daemonCPUSchedPolicy = "batch";
  };

  # Memory protection: cgroups v2 caps RAM+swap for nix-daemon.
  # Without MemorySwapMax, swap is unlimited — builds thrash instead of dying.
  systemd.services.nix-daemon.serviceConfig = {
    MemoryMax = "40G"; # hard physical RAM cap (~2/3 of 60GB)
    MemorySwapMax = "42G"; # RAM+swap cap: only 2GB swap allowed
  };

  # Proxy for everything nix-daemon itself fetches — substituters
  # (cache.nixos.org), flake inputs, `builtin:fetchurl` fixed-output
  # derivations. Direct access to cache.nixos.org and download.qt.io is blocked
  # from this host, while the same URLs answer 200 through the sing-box SOCKS5
  # proxy (`cache.nixos.org/nix-cache-info` verified), so binary substitution
  # works again.
  #
  # Deliberately scoped and with known edges:
  #   - Sandboxed *builds* still get no network at all: they run in a private
  #     network namespace, and nixpkgs' `impureEnvVars` are filled from this
  #     daemon environment, not the caller's. Blocked sources are seeded
  #     client-side by `tooling/scripts/nix-seed-fods.sh` (`just seed`).
  #   - If `sing-box-proxy` (user service, started at login) is down, daemon
  #     fetches fail instead of falling back to a direct connection that cannot
  #     work anyway. `no_proxy` keeps loopback and the LAN direct.
  #   - `socks5h://`, not `socks5://`: the proxy resolves names, because the
  #     local resolver sinks some blocked domains into sinkhole addresses.
  systemd.services.nix-daemon.environment = lib.mkMerge [
    (lib.mkIf (config.lib.neg.enabled "net.nixDaemonProxy") {
      http_proxy = "socks5h://127.0.0.1:10808";
      https_proxy = "socks5h://127.0.0.1:10808";
      all_proxy = "socks5h://127.0.0.1:10808";
      no_proxy = "localhost,127.0.0.1,::1,.local,10.0.0.0/8,172.16.0.0/12,192.168.0.0/16";
    })

    # The determinate module redirects environment.etc."nix/nix.conf" to
    # nix/nix.custom.conf, so the installer-owned /etc/nix/nix.conf keeps its
    # extra settings after the include and nix.settings cannot remove them
    # (list settings only append across config files). NIX_CONFIG is parsed
    # after every file, and a plain assignment there replaces the accumulated
    # value. Changing this environment changes the unit, so switch-to-configuration
    # restarts nix-daemon on the switch that installs it. With empty
    # trusted-substituters a non-root client's `--option substituters` is
    # ignored for every URL; trusted-public-keys drops FlakeHub platform keys.
    {
      NIX_CONFIG = lib.concatStringsSep "\n" [
        "substituters = ${lib.concatStringsSep " " binaryCaches}"
        "trusted-substituters ="
        "trusted-public-keys = ${lib.concatStringsSep " " caches.trusted-public-keys}"
        "always-allow-substitutes = false"
        "netrc-file = ${config.sops.secrets."github-netrc".path}"
      ];
    }
  ];

  # See rootNixConf: root's builds bypass nix-daemon, so the pin above has to be
  # repeated where root's own nix reads its config. tmpfiles links the store file
  # in place (`L+` replaces a stale copy on every activation).
  systemd.tmpfiles.rules = [
    "d /root/.config/nix 0700 root root -"
    "L+ /root/.config/nix/nix.conf - - - - ${rootNixConf}"
  ];

  # Determinate Nix owns /nix/var/determinate/netrc and rewrites it on its own
  # schedule (observed 2026-12-01: after every activation it replaces the file
  # with a one-byte, root-owned 0644 netrc). Copying the SOPS secret there was
  # both futile (the next Determinate write erased it) and a source of drift.
  # Do not copy: this host pins substituters to cache.nixos.org, which needs no
  # netrc, and aurora is fetched over git+ssh (keys, not netrc). The SOPS secret
  # stays available for tools that read it directly from
  # config.sops.secrets."github-netrc".path.

}
