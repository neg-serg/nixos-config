{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  cfg = config.features.gpg;
  homeDir = config.users.users.neg.home;
  gnupgHome = "${homeDir}/.local/share/gnupg";

  # GnuPG puts sockets of a non-default GNUPGHOME under
  # d.<z-base-32(sha1(homedir)[0..15])>; the systemd sockets must match
  # the path gpgconf derives, or clients fall back to an unmanaged agent.
  zbase32Alphabet = "ybndrfg8ejkmcpqxot1uwisza345h769";
  hexVals = {
    "0" = 0;
    "1" = 1;
    "2" = 2;
    "3" = 3;
    "4" = 4;
    "5" = 5;
    "6" = 6;
    "7" = 7;
    "8" = 8;
    "9" = 9;
    "a" = 10;
    "b" = 11;
    "c" = 12;
    "d" = 13;
    "e" = 14;
    "f" = 15;
  };
  pow2 = [
    1
    2
    4
    8
    16
    32
    64
    128
  ];
  sha1Hex = builtins.hashString "sha1" gnupgHome;
  byteAt =
    i:
    hexVals.${builtins.substring (2 * i) 1 sha1Hex} * 16
    + hexVals.${builtins.substring (2 * i + 1) 1 sha1Hex};
  bitAt =
    n:
    let
      byte = byteAt (n / 8);
      q = byte / (builtins.elemAt pow2 (7 - (n - (n / 8) * 8)));
    in
    q - 2 * (q / 2);
  encodeChar =
    i:
    let
      idx = builtins.foldl' (acc: j: acc * 2 + bitAt (i * 5 + j)) 0 [
        0
        1
        2
        3
        4
      ];
    in
    builtins.substring idx 1 zbase32Alphabet;
  socketSubdir = "d." + builtins.concatStringsSep "" (map encodeChar (builtins.genList (x: x) 24));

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

  # gnome-keyring (Vivaldi cookie storage) asks org.gnome.keyring.*Prompter
  # over D-Bus; libgcr owns that protocol and secret exchange, and our prompt
  # backend only drives pinentry-egui through its Assuan stdio interface.
  gcrPrompterEgui = pkgs.stdenv.mkDerivation {
    pname = "gcr-prompter-egui";
    version = "0.1.0";
    src = ./gcr-prompter-egui.c;
    dontUnpack = true;

    buildInputs = [
      pkgs.glib # GIO/GLib for the D-Bus prompter and child-process I/O
      pkgs.gcr_3 # libgcr-base's GcrSystemPrompter protocol and secret exchange
    ];
    nativeBuildInputs = [ pkgs.pkg-config ];

    buildPhase = ''
      runHook preBuild
      $CC -O2 -g -Wall -Wextra \
        -DPINENTRY_EGUI_PATH='"${lib.getExe pinentryEgui}"' \
        $(pkg-config --cflags gio-2.0 gcr-base-3) \
        -o gcr-prompter-egui $src \
        $(pkg-config --libs gio-2.0 gcr-base-3)
      runHook postBuild
    '';

    installPhase = ''
      runHook preInstall
      install -Dm755 gcr-prompter-egui $out/bin/gcr-prompter-egui
      runHook postInstall
    '';

    meta = {
      description = "GcrSystemPrompter backend that renders prompts with pinentry-egui";
      mainProgram = "gcr-prompter-egui";
      platforms = lib.platforms.linux;
    };
  };

  gcrPrompterServices = pkgs.runCommand "gcr-prompter-egui-dbus-services" { } ''
    mkdir -p $out/share/dbus-1/services
    {
      echo '[D-BUS Service]'
      echo 'Name=org.gnome.keyring.SystemPrompter'
      echo 'Exec=${lib.getExe gcrPrompterEgui}'
    } > $out/share/dbus-1/services/org.gnome.keyring.SystemPrompter.service
    {
      echo '[D-BUS Service]'
      echo 'Name=org.gnome.keyring.PrivatePrompter'
      echo 'Exec=${lib.getExe gcrPrompterEgui}'
    } > $out/share/dbus-1/services/org.gnome.keyring.PrivatePrompter.service
  '';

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
            # systemd starts the unit before the session imports GNUPGHOME;
            # pin it here so the agent reads gpg-agent.conf and the keys.
            Environment = [ "GNUPGHOME=${gnupgHome}" ];
            ExecStart = "${lib.getExe' pkgs.gnupg "gpg-agent"} --supervised"; # Modern release of the GNU Privacy Guard, a GPL OpenPGP im...
            ExecReload = "${lib.getExe' pkgs.gnupg "gpgconf"} --reload gpg-agent"; # Modern release of the GNU Privacy Guard, a GPL OpenPGP im...
          };
        };

        systemd.user.sockets.gpg-agent = {
          description = "GnuPG cryptography agent socket";
          documentation = [ "man:gpg-agent(1)" ];
          listenStreams = [ "%t/gnupg/${socketSubdir}/S.gpg-agent" ];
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
          listenStreams = [ "%t/gnupg/${socketSubdir}/S.gpg-agent.ssh" ];
          socketConfig = {
            FileDescriptorName = "ssh";
            SocketMode = "0600";
            DirectoryMode = "0700";
            Service = "gpg-agent.service";
          };
          wantedBy = [ "sockets.target" ];
        };

        # The custom dbus module consolidates services.dbus.packages and does
        # not search XDG service dirs, so mkBefore puts our prompter service
        # files ahead of gcr's (first provider wins in consolidate.sh).
        services.dbus.packages = lib.mkBefore [ gcrPrompterServices ];

        # Include packages
        environment.systemPackages = [
          pkgs.gnupg # GNU Privacy Guard - encryption and signing tool
          pkgs.neg.pinentry-egui # Native Wayland pinentry for GPG (egui)
          pinentryEgui # custom wrapper script for pinentry-egui with env injection
          gcrPrompterEgui # D-Bus keyring prompter backend shown with pinentry-egui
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
