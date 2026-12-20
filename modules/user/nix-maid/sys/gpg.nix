{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  cfg = config.features.gpg;

  # Custom Pinentry Wrapper
  # Injects Wayland/DBus env vars for reliable GUI prompting
  pinentryEgui = pkgs.writeShellApplication {
    name = "pinentry-egui-with-env";
    checkPhase = "true";
    text =
      builtins.replaceStrings
        [ "@COREUTILS@" "@PINENTRY@" ]
        [ "${pkgs.coreutils}" (lib.getExe pkgs.neg.pinentry-egui) ]
        (builtins.readFile ./pinentry-egui-with-env.sh);
  };

  # GPG Agent Config
  # Note: pinentry-program path must be absolute
  agentConf = ''
    pinentry-program ${lib.getExe pinentryEgui}
    allow-loopback-pinentry
    default-cache-ttl 60480000
    max-cache-ttl 60480000
    enable-ssh-support
  '';

in
{
  config = lib.mkIf cfg.enable (
    lib.mkMerge [
      {
        # 2. Systemd Service
        # Replacing HM's services.gpg-agent
        systemd.user.services.gpg-agent = {
          description = "GnuPG cryptography agent";
          documentation = [ "man:gpg-agent(1)" ];
          requires = [ "gpg-agent.socket" ];
          after = [
            "gpg-agent.socket"
            "gui-session.target"
          ];
          # We want it to be socket activated primarily, but can be started by target
          wantedBy = [ "default.target" ];

          serviceConfig = {
            ExecStart = "${lib.getExe' pkgs.gnupg "gpg-agent"} --supervised"; # Modern release of the GNU Privacy Guard, a GPL OpenPGP im...
            ExecReload = "${lib.getExe' pkgs.gnupg "gpgconf"} --reload gpg-agent"; # Modern release of the GNU Privacy Guard, a GPL OpenPGP im...
          };
        };

        systemd.user.sockets.gpg-agent = {
          description = "GnuPG cryptography agent socket";
          documentation = [ "man:gpg-agent(1)" ];
          listenStreams = [ "%t/gnupg/S.gpg-agent" ];
          socketConfig = {
            FileDescriptorName = "std";
            SocketMode = "0600";
            DirectoryMode = "0700";
          };
          wantedBy = [ "sockets.target" ];
        };

        systemd.user.sockets.gpg-agent-ssh = {
          description = "GnuPG cryptography agent SSH socket";
          documentation = [ "man:gpg-agent(1)" ];
          listenStreams = [ "%t/gnupg/S.gpg-agent.ssh" ];
          socketConfig = {
            FileDescriptorName = "ssh";
            SocketMode = "0600";
            DirectoryMode = "0700";
            Service = "gpg-agent.service";
          };
          wantedBy = [ "sockets.target" ];
        };

        # Include packages
        environment.systemPackages = [
          pkgs.gnupg # GNU Privacy Guard - encryption and signing tool
          pkgs.neg.pinentry-egui # Native Wayland pinentry for GPG (egui)
          pinentryEgui # custom wrapper script for pinentry-egui with env injection
        ];
      }

      # 1. Config Files via Maid
      # GNUPGHOME is $XDG_DATA_HOME/gnupg (envs.nix), so the agent config has
      # to live there — a file in ~/.gnupg is never read while that var is set.
      (neg.mkHomeFiles {
        ".local/share/gnupg/gpg-agent.conf".text = agentConf;
        # Ensure permissions for GPG dir? Maid handles file creation, but usually gnupg handles dir perms on run.
      })
    ]
  );
}
