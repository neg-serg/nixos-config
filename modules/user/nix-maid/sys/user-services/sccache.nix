{
  pkgs,
  config,
  ...
}:
let
  systemdUser = config.lib.neg.systemdUser;
in
{
  # The shared compiler cache server. `dev.nix` routes every rustc through sccache, and the client
  # uses the default address (127.0.0.1:4226), so the first process that needs it starts a server.
  # If that process lives in a sandbox — the agent farm runs dsh inside one — the server inherits
  # the sandbox: compilers it spawns cannot write the cargo target dirs, every compilation ends as
  # a `Cache write errors` tick, and the cache silently stops growing while still reporting hits
  # from older entries (measured 2026-11-29: 1506 compilations, 1506 write errors, and one more of
  # each for a single `cargo build -p i18n`).
  #
  # This unit owns the address instead. systemd starts it outside any sandbox, at login, before the
  # first build; a client that finds it listening only connects, so existing shells, `nix develop`
  # and the CI runner need no address of their own — CI dropped its private socket and directory
  # and shares this cache.
  #
  # Tradeoff, deliberate: compilations the runner or an agent triggers now execute in this unit's
  # unsandboxed cgroup. An agent that wants a write outside its workspace no longer needs a herdr
  # pane for it; `SCCACHE_DISABLE=1` in the agent profile's environment is the switch that keeps
  # its builds inside the sandbox again.
  systemd.user.services.sccache = systemdUser.mkUserService {
    presets = [
      "defaultWanted"
      "restartAlways"
    ];
    description = "sccache server for the shared compiler cache";
    serviceConfig = {
      # `--start-server` detaches: the unit is running once that call returns, and the daemon stays
      # in the unit's cgroup, so emptying it is what triggers the restart.
      Type = "forking";
      # A client may have grabbed the address first — the runner's first job, or a server started
      # before this unit existed — and then `--start-server` refuses to bind. Stop it so this unit,
      # the one that survives and is not sandboxed, owns the address; `-`: nothing to stop is fine.
      ExecStartPre = "-${pkgs.sccache}/bin/sccache --stop-server";
      ExecStart = "${pkgs.sccache}/bin/sccache --start-server";
      # `-`: a server that is already gone (a crash, or the client's own restart) is not a stop
      # failure, it is the state this unit wants.
      ExecStop = "-${pkgs.sccache}/bin/sccache --stop-server";
      RestartSec = 5;
      # The same directory the clients name; `tank/cache` is the 100G dataset (see
      # modules/system/filesystems.nix) shared with ccache at 40G each.
      Environment = [
        "SCCACHE_DIR=/cache/sccache"
        "SCCACHE_CACHE_SIZE=40G"
        "SCCACHE_IDLE_TIMEOUT=0"
      ];
    };
  };
}
