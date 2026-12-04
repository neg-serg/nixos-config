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

  # Private podman network for the two containers: CouchDB is reachable by the
  # name below from the web container only, and nothing is published except the
  # board port. The network is created idempotently before either container
  # starts, because oci-containers does not manage podman networks.
  networkName = "flohmarkt";
  dbHost = "flohmarkt-couchdb";
  ensureNetwork = "podman network create --ignore ${networkName}";

  # Same steps as the image's docker/entrypoint.sh for the "web" command: the
  # generator it calls lives next to it under $FLOHDRVPATH (the nix-built image
  # bakes the source tree in and exports that variable), and the entrypoint's
  # hardcoded 0.0.0.0:8000 gives way to bindAddress/port.
  #
  # uvicorn binds inside the container's network namespace now; the host port
  # and address are decided by the publish mapping below. `--proxy-headers` is
  # correct here: Caddy is the only thing that can reach this port (it is
  # unpublished except on ${cfg.bindAddress}), so X-Forwarded-For can only come
  # from the proxy, and it is what gives the board the real client address.
  webCommand = ''
    mkdir -p /etc/flohmarkt
    python3 "''${FLOHDRVPATH:-/}/docker/config_generator.py" > /etc/flohmarkt/flohmarkt.conf
    exec uvicorn \
      --host 0.0.0.0 --port 8000 --proxy-headers --forwarded-allow-ips='*' \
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
            printf '%s\n' '[log]' 'level = warning' \
              > /opt/couchdb/etc/local.d/90-flohmarkt-log.ini
            exec /docker-entrypoint.sh couchdb
          ''
        ];
        # No host networking and no published port: CouchDB answers on the
        # private network only, where the board reaches it as ${dbHost}.
        extraOptions = [
          "--network"
          networkName
          "--cap-drop=ALL" # no capabilities are needed by CouchDB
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
          "--network"
          networkName
          # The only published port: on the configured address (loopback when
          # the board sits behind Caddy).
          "--publish"
          "${cfg.bindAddress}:${toString cfg.port}:8000"
          "--cap-drop=ALL" # no capabilities are needed by the board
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
      preStart = ensureNetwork;
      script = ''
        set -eu
        for _ in $(seq 1 90); do
          podman exec flohmarkt-couchdb curl -fsS http://127.0.0.1:5984/ >/dev/null 2>&1 && break
          sleep 2
        done
        podman run --rm --network ${networkName} --env-file ${envFile} \
          -v ${cfg.dataDir}:/var/lib/flohmarkt ${cfg.image} initdb
      '';
    };

    systemd.services.podman-flohmarkt = {
      after = [ "flohmarkt-initdb.service" ];
      wants = [ "flohmarkt-initdb.service" ];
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
      # oci-containers does not manage podman networks; both container units
      # create it idempotently, so whichever starts first wins and the other is
      # a no-op.
      "podman-flohmarkt-couchdb".preStart = ensureNetwork;
      podman-flohmarkt.preStart = ensureNetwork;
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
      # Directory group-read for the main user is what makes <dataDir>/setup-code
      # reachable (the code is 0640 root:<group>); the two secret files inside
      # stay 0600/0640 owned by root and are never world-readable.
      ${pkgs.coreutils}/bin/install -d -m 0750 -o root -g ${mainGroup} ${cfg.dataDir}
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
          'FLOHMARKT_DATA_PATH=/var/lib/flohmarkt' \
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
