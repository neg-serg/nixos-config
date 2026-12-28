##
# Module: servers/flohmarkt
# Purpose: Flohmarkt — self-hosted small-ads board — for the LAN. The upstream
#          release image and its CouchDB sidecar run as podman containers and
#          the web UI listens on cfg.bindAddress:cfg.port.
# Key options: cfg = config.servicesProfiles.flohmarkt
# Secret: none in the repo or the store. The CouchDB password and the one-time
#         setup code are generated at activation into <dataDir>/{db-password,setup-code}
#         and only ever rendered into <dataDir>/env, which the root-owned
#         containers read at start. The /setup/<code> page at the board's URL
#         creates the first admin account, so bootstrapping does not depend on
#         a working MTA; ordinary registrations still need SMTP (follow-up).
#
# Networking notes: this kernel has no CONFIG_VETH, so podman's netavark bridge
# cannot create veth pairs ("netlink: Operation not supported") and both
# containers run with --network=host instead (the ceno container here does the
# same). Consequences wired up below:
#   * host networking is firewalled like any other host socket, so the board
#     port is opened explicitly unless it stays on loopback;
#   * CouchDB would listen on all interfaces, so the wrapper entrypoint drops a
#     local.d file pinning it to 127.0.0.1 — the web container shares the
#     namespace and reaches it there;
#   * the image's entrypoint hardcodes uvicorn on 0.0.0.0:8000, so the module
#     repeats its config-generation step and listens on bindAddress/port.
{
  lib,
  config,
  pkgs,
  ...
}:
let
  cfg =
    config.servicesProfiles.flohmarkt or {
      enable = false;
      port = 8090;
      bindAddress = "0.0.0.0";
      instanceName = "trantor";
      externalUrl = "http://trantor.local:8090";
      image = "codeberg.org/flohmarkt/flohmarkt:0.20.1@sha256:8d26184f3be0da494456d014abfe60ac60f42f35809ce2aa0f4c373586d54ac7";
      dataDir = "/var/lib/flohmarkt";
    };

  envFile = "${cfg.dataDir}/env";

  # Host networking is forced, not chosen: this kernel is built without
  # CONFIG_VETH, so netavark cannot create a veth pair for a podman bridge
  # network ("Operation not supported") and bridged containers never start.
  # What the layout does instead: CouchDB binds loopback only, the board binds
  # the address from cfg.bindAddress (loopback behind Caddy). Both run with
  # --no-new-privileges; the board drops caps for uvicorn via setuid (below),
  # while CouchDB needs its entrypoint's CAP_CHOWN/CAP_SETUID only to start.
  # The private-network layout is ready
  # to return as soon as veth exists: see the commented H24 section in
  # modules/system/kernel/overlay.config (CONFIG_VETH=m), which needs a kernel
  # rebuild and a reboot.
  dbHost = "127.0.0.1";

  # Same steps as the image's docker/entrypoint.sh for the "web" command, which
  # binds bindAddress/port instead of 0.0.0.0:8000. The image has no app user and
  # upstream runs uvicorn as root; here root is used only for config generation
  # and chown, then Python drops groups/gid/uid to 65534 before exec uvicorn
  # (setuid clears capabilities; no-new-privileges keeps them off afterwards).
  # DataPath points at dataDir/runtime (owned 65534:65534 in the activation below):
  # uploads and tilecache stay writable there while db-password/env/setup-code in
  # dataDir stay root-owned and unreadable to 65534. X-Forwarded-For is used because
  # Caddy proxies on loopback; 127.0.0.1 also accepts local direct callers.
  webCommand = ''
    mkdir -p /etc/flohmarkt
    python3 "''${FLOHDRVPATH:-/}/docker/config_generator.py" > /etc/flohmarkt/flohmarkt.conf
    chown 0:65534 /etc/flohmarkt/flohmarkt.conf
    chmod 0640 /etc/flohmarkt/flohmarkt.conf
    exec python3 -c 'import os, sys; os.setgroups([]); os.setgid(65534); os.setuid(65534); os.execvp(sys.argv[1], sys.argv[1:])' uvicorn \
      --host ${cfg.bindAddress} --port ${toString cfg.port} \
      --proxy-headers --forwarded-allow-ips='*' \
      flohmarkt.web:start --factory
  '';

  # The one-time setup code has to be readable by the human who creates the
  # first account, so the file is owned root:<mainUser's group>.
  mainGroup = config.users.users.${config.lib.neg.mainUser}.group;
in
{
  config = lib.mkIf cfg.enable {
    # Host networking means no implicit podman firewall bypass: the board port
    # has to be allowed explicitly unless it stays on loopback.
    networking.firewall.allowedTCPPorts = lib.optionals (cfg.bindAddress != "127.0.0.1") [ cfg.port ];

    virtualisation.oci-containers.containers = {
      flohmarkt-couchdb = {
        # Named volume, not a bind mount: podman seeds an empty volume from the
        # image, so /opt/couchdb/data ends up with the ownership the couchdb
        # user in the image expects instead of root-owned host directories.
        # Tag *and* digest: `couchdb:3.3` is a moving tag (3.3.x releases land
        # under it), so only the digest pins the code that actually runs. Bump
        # both together with `podman manifest inspect
        # docker.io/library/couchdb:3.3 | jq -r .digest`; with `pull = "missing"`
        # the new image is fetched once the old one is gone (`podman rmi`).
        image = "docker.io/library/couchdb:3.3@sha256:307a3f5276f64c0db28f226b7b5c180b8f2c851afa681cfb4fbb1b1fe7fd5587";
        environmentFiles = [ envFile ];
        volumes = [
          "flohmarkt-couchdb-data:/opt/couchdb/data"
        ];
        # The drop-in carries the loopback bind and `log.level = warning`:
        # CouchDB logs every request at notice level and writes to stderr, so
        # journald files those access lines as priority=err — without the level
        # `journalctl -p err` drowns in `POST /flohmarkt/_find 200 ok`.
        # The drop-in must be written inside the container: the image's
        # entrypoint runs `find /opt/couchdb ... -exec chown ...` over that
        # tree, and with a read-only bind mount that chown fails, aborting the
        # entrypoint (set -e) with no log output and an instant exit 1.
        entrypoint = "/bin/bash";
        cmd = [
          "-c"
          ''
            printf '%s\n' '[chttpd]' 'bind_address = 127.0.0.1' \
              '[log]' 'level = warning' \
              > /opt/couchdb/etc/local.d/90-flohmarkt-bind.ini
            exec /docker-entrypoint.sh couchdb
          ''
        ];
        # Host network plus the loopback bind in the drop-in above: CouchDB is
        # reachable from the board (and nothing else on the LAN).
        # No --cap-drop=ALL here, deliberately. The entrypoint we exec below
        # runs `find /opt/couchdb ... -exec chown -f couchdb:couchdb` (the
        # loopback drop-in and docker.ini are created as root, so they are not
        # couchdb-owned) and then hands off with `setpriv --reuid=couchdb`.
        # Without CAP_CHOWN the chown fails, its `-f` hides the error and
        # `set -e` aborts the entrypoint: the container exits 1 within ~100 ms
        # and writes nothing to the journal. The process it execs is
        # unprivileged (couchdb user) either way, so the capability set only
        # matters for that one chown.
        extraOptions = [
          "--network=host"
          "--security-opt=no-new-privileges:true" # no setuid escalation from inside
        ];
        pull = "missing";
      };

      flohmarkt = {
        image = cfg.image;
        entrypoint = "/bin/bash";
        cmd = [
          "-c"
          webCommand
        ];
        environmentFiles = [ envFile ];
        volumes = [ "${cfg.dataDir}:/var/lib/flohmarkt" ];
        extraOptions = [
          "--network=host" # uvicorn binds ${cfg.bindAddress}:${toString cfg.port} itself
          # Bounds podman stop and the libpod scope TimeoutStopUSec (default 10s
          # otherwise overrides the outer service timeout and eats 10s on reboot).
          "--stop-timeout=4"
          # Not a bare --cap-drop=ALL: measured 2026-12-05, with every
          # capability dropped the config generator leaves no usable
          # /etc/flohmarkt/flohmarkt.conf and the app dies with
          # "FileNotFoundError: Could not load config!" (exit 1). These five
          # caps cover setup (mkdir/config generator/chown) only: webCommand
          # then drops uid/gid to 65534 before exec, which clears caps for
          # uvicorn (NoNewPrivileges also blocks regaining them).
          "--cap-drop=ALL"
          "--cap-add=CHOWN"
          "--cap-add=DAC_OVERRIDE"
          "--cap-add=FOWNER"
          "--cap-add=SETUID"
          "--cap-add=SETGID"
          "--security-opt=no-new-privileges:true" # no setuid escalation from inside
        ];
        pull = "missing";
        dependsOn = [ "flohmarkt-couchdb" ];
      };
    };

    # The bootstrap is idempotent (create-or-update of databases, users and
    # design docs), which is why the web container only waits for it instead of
    # owning it. The readiness probe runs inside the CouchDB container because
    # the database is pinned to loopback.
    systemd.services.flohmarkt-initdb = {
      description = "Flohmarkt CouchDB bootstrap (databases, user, design docs)";
      after = [ "podman-flohmarkt-couchdb.service" ];
      requires = [ "podman-flohmarkt-couchdb.service" ];
      # Behind post-boot: the bootstrap waited on CouchDB on the critical path
      # to graphical.target (see the deferral note further down).
      wantedBy = [ "post-boot.target" ];
      path = [
        pkgs.coreutils # seq and sleep in the readiness loop
        pkgs.curl # the readiness probe's curl, run inside the CouchDB container
        config.virtualisation.podman.package # podman exec/run: readiness probe and initdb
      ];
      serviceConfig = {
        Type = "oneshot";
        RemainAfterExit = true;
      };
      script = ''
        set -eu
        for _ in $(seq 1 90); do
          podman exec flohmarkt-couchdb curl -fsS http://127.0.0.1:5984/ >/dev/null 2>&1 && break
          sleep 2
        done
        podman run --rm --network host --env-file ${envFile} \
          -v ${cfg.dataDir}:/var/lib/flohmarkt ${cfg.image} initdb
      '';
    };

    systemd.services.podman-flohmarkt = {
      after = [ "flohmarkt-initdb.service" ];
      wants = [ "flohmarkt-initdb.service" ];
      # New --stop-timeout applies when the container starts (next reboot/kexec);
      # do not restart the live board on switch only for this timeout.
      restartIfChanged = false;
      # The image's web process flushes its background queues with plain
      # `print()` (ActivityPub jobs every 30 s, mail every 60 s, LDAP cleanup
      # every 60 s) and exposes no log-level knob, so the journal is the only
      # lever: ~5.5k INFO lines/day. Drop INFO for this unit; warnings and
      # errors stay. uvicorn's access lines are INFO too, so they go as well —
      # acceptable for a LAN board. (CouchDB already caps itself at warning.)
      serviceConfig.LogLevelMax = "notice";
    };

    # The board is not needed for a login: CouchDB plus the initdb bootstrap sat
    # on the critical path to graphical.target (~3 s: initdb alone waits up to
    # 2.5 s for CouchDB), so the three units move behind post-boot.target
    # (modules/system/systemd/post-boot.nix). That target starts from a timer
    # after boot now, so nothing in the boot transaction waits for them. They
    # still pull each other in.
    systemd.services = {
      "podman-flohmarkt-couchdb".wantedBy = lib.mkForce [ "post-boot.target" ];
      podman-flohmarkt.wantedBy = lib.mkForce [ "post-boot.target" ];
    };

    # Secrets stay host-local by design: only the two generated values ever
    # reach the env file, and neither passes through the nix store. The file is
    # re-rendered on every activation while the generated values persist, so the
    # containers keep the same credentials across switches.
    #
    # The body runs in a subshell: NixOS concatenates every activation snippet
    # into one shell, so a bare `umask 077` here would still be in effect for
    # every later snippet — setupSecrets (sops) comes after this one and its
    # per-generation /run/secrets.d/N is created with mkdir, which yields 0700
    # under umask 077 instead of 0751. That made every non-root secret reader
    # fail with EACCES (mpdas, listenbrainz-mpd, ...).
    system.activationScripts.flohmarkt = lib.stringAfter [ "var" ] ''
      (
      # Secret files inside stay 0600/0640 root-owned (never world-readable);
      # parent 0755 lets app uid 65534 traverse into its own runtime/ subdir only.
      # Images/tilecache live in runtime/, not next to env and db-password.
      ${pkgs.coreutils}/bin/install -d -m 0755 -o root -g ${mainGroup} ${cfg.dataDir}
      ${pkgs.coreutils}/bin/install -d -m 0750 -o 65534 -g 65534 ${cfg.dataDir}/runtime
      if [ ! -s ${cfg.dataDir}/db-password ]; then
        umask 077
        ${lib.getExe pkgs.openssl} rand -hex 24 > ${cfg.dataDir}/db-password
      fi
      if [ ! -s ${cfg.dataDir}/setup-code ]; then
        umask 077
        ${lib.getExe pkgs.openssl} rand -hex 8 > ${cfg.dataDir}/setup-code
      fi
      ${pkgs.coreutils}/bin/chown root:${mainGroup} ${cfg.dataDir}/setup-code
      ${pkgs.coreutils}/bin/chmod 0640 ${cfg.dataDir}/setup-code

      umask 077
      {
        printf '%s\n' \
          'LANG=en_US.UTF-8' \
          'FLOHMARKT_INSTANCE_NAME=${cfg.instanceName}' \
          'FLOHMARKT_EXTERNAL_URL=${cfg.externalUrl}' \
          'FLOHMARKT_DATA_PATH=/var/lib/flohmarkt/runtime' \
          'FLOHMARKT_DB_HTTPS=0' \
          'FLOHMARKT_DB_HOST=${dbHost}' \
          'FLOHMARKT_DB_PORT=5984' \
          'FLOHMARKT_DB_NAME=flohmarkt' \
          'FLOHMARKT_DB_USER=admin' \
          "FLOHMARKT_DB_PASSWORD=$(${pkgs.coreutils}/bin/cat ${cfg.dataDir}/db-password)" \
          "FLOHMARKT_SETUPCODE=$(${pkgs.coreutils}/bin/cat ${cfg.dataDir}/setup-code)" \
          'FLOHMARKT_MAIL_METHOD=sendmail' \
          'FLOHMARKT_MAIL_FROM=flohmarkt@trantor.local' \
          'FLOHMARKT_SMTP_SERVER=' \
          'FLOHMARKT_SMTP_PORT=25' \
          'FLOHMARKT_SMTP_USER=' \
          'FLOHMARKT_SMTP_PASSWORD=' \
          'FLOHMARKT_SMTP_CAFILE=' \
          'FLOHMARKT_SMTP_NOVERIFYCERT=0' \
          'FLOHMARKT_TILECACHE_SERVER_URL=https://tile.openstreetmap.org' \
          'FLOHMARKT_TILECACHE_SIZE=10_000' \
          'COUCHDB_USER=admin' \
          "COUCHDB_PASSWORD=$(${pkgs.coreutils}/bin/cat ${cfg.dataDir}/db-password)"
      } > ${envFile}.new
      ${pkgs.coreutils}/bin/mv ${envFile}.new ${envFile}
      )
    '';
  };
}
