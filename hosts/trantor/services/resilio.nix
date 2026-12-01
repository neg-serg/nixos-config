{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
# Resilio Sync — the optional file-sync integration, kept apart from
# policy.nix because it is a self-contained service: the SOPS file decides
# whether the service block exists at all, and every secret, tmpfiles rule and
# the ExecStartPre that re-reads the credentials hang off the same pair of
# conditions (secret present, service enabled). Naming them once here is what
# keeps "enabled only the secret" or "enabled only the unit" from staying
# unnoticed while the switch is off.
let
  hasSecret = builtins.pathExists (inputs.self + "/secrets/resilio.sops.yaml");
  active = hasSecret && config.services.resilio.enable;

  # The generated config.json is written with placeholder credentials, so the
  # service start re-reads the SOPS values and rewrites the two fields.
  authScript = pkgs.writeShellScript "resilio-auth" ''
    CONFIG_FILE="/run/rslsync/config.json"

    if [ ! -f "$CONFIG_FILE" ]; then
      echo "Config file not found at $CONFIG_FILE"
      exit 1
    fi

    chmod 600 "$CONFIG_FILE"

    LOGIN=$(cat ${config.sops.secrets."resilio/http-login".path})
    PASS=$(cat ${config.sops.secrets."resilio/http-pass".path})

    ${lib.getExe' pkgs.gnused "sed"} -i "s|placeholder_login|$LOGIN|" "$CONFIG_FILE" # GNU sed, a batch stream editor
    ${lib.getExe' pkgs.gnused "sed"} -i "s|placeholder_pass|$PASS|" "$CONFIG_FILE" # GNU sed, a batch stream editor
  '';
in
{
  # State / database and the data root. `enable` stays false: switching the
  # service on is a deliberate edit on top of having the secret.
  services.resilio = lib.mkIf hasSecret {
    enable = false;
    storagePath = "/zero/sync/.state";
    directoryRoot = "/zero/sync";
    enableWebUI = true;
    httpListenAddr = "127.0.0.1";
    httpListenPort = 9000;
    httpLogin = "placeholder_login";
    httpPass = "placeholder_pass";
    listeningPort = 41111;
    useUpnp = false;
  };

  sops.secrets."resilio/http-login" = lib.mkIf active {
    sopsFile = config.lib.neg.path "secrets/resilio.sops.yaml";
    owner = "rslsync";
    mode = "0400";
  };
  sops.secrets."resilio/http-pass" = lib.mkIf active {
    sopsFile = config.lib.neg.path "secrets/resilio.sops.yaml";
    owner = "rslsync";
    mode = "0400";
  };

  # Incoming staging directory, plus the state/licence directory the service
  # (running as rslsync) needs once it is switched on.
  systemd.tmpfiles.rules = lib.mkAfter (
    [ "d /zero/sync/upload-next 0755 neg neg - -" ]
    ++ lib.optionals active [
      "d /zero/sync/.state 0700 rslsync rslsync - -"
    ]
  );

  systemd.services.resilio = lib.mkIf active {
    serviceConfig.ExecStartPre = lib.mkAfter [ authScript ];
  };
}
