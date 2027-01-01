{
  lib,
  pkgs,
  ...
}:
let
  packages = [
    pkgs.handlr # xdg-open alternative with per-handler rules
    pkgs.xdg-utils # classic xdg helpers (xdg-mime/xdg-settings); xdg-open is wrapped below
    pkgs.xdg-ninja # detect mislocated files in $HOME
  ];

  # xdg-open through GLib GAppInfo (`gio open`): honors [Default Applications] from
  # mimeapps.list, Desktop Entry %u/%U/%f/%F and Terminal=true (via xdg-terminal-exec),
  # and returns the real launch error instead of portal's unconditional exit 0.
  # Strip FHS/nix wrapper library vars so wrapped callers do not inject their glibc.
  xdgOpenGio = pkgs.writeShellApplication {
    name = "xdg-open";
    text = ''
      if [ "$#" -eq 0 ]; then
        echo "usage: xdg-open <uri-or-path> [...]" >&2
        exit 1
      fi
      unset LD_LIBRARY_PATH LD_PRELOAD NIX_LD NIX_LD_LIBRARY_PATH
      exec ${lib.getExe' pkgs.glib.bin "gio"} open "$@"
    '';
  };

  # Honest handler for office documents while no office suite is installed:
  # .docx/.odt are subclasses of application/zip in shared-mime-info, so an
  # unassigned office type falls back to nvim (opening raw zip bytes). Notify
  # instead of opening the archive in the editor.
  officeDocNotice = pkgs.writeShellApplication {
    name = "office-doc-notice";
    text = ''
      msg="Office document is not associated with an editor (LibreOffice/WordCraft are not installed): ''${*:-<file>}"
      echo "$msg" >&2
      ${lib.getExe' pkgs.libnotify "notify-send"} -u normal -a "Documents" "Office document not opened" "$msg" || true
    '';
  };

  pythonWithGio = pkgs.python3.withPackages (ps: [
    ps.pygobject3 # Gio/GLib bindings for the FileManager1 D-Bus bridge
  ]);

  # org.freedesktop.FileManager1 serves "Show in folder" from browsers, Telegram and
  # Electron apps. Opens the containing folder in yazi inside kitty.
  fileManager1Py = pkgs.writeText "filemanager1-yazi.py" ''
    """org.freedesktop.FileManager1 provider backed by yazi in kitty."""

    import os
    import subprocess
    import urllib.parse
    import urllib.request

    import gi

    gi.require_version("Gio", "2.0")
    gi.require_version("GLib", "2.0")
    from gi.repository import Gio, GLib

    KITTY = "${lib.getExe pkgs.kitty}"
    YAZI = "/run/current-system/sw/bin/yazi"
    BUS_NAME = "org.freedesktop.FileManager1"
    OBJECT_PATH = "/org/freedesktop/FileManager1"

    INTROSPECTION_XML = """
    <node>
      <interface name="org.freedesktop.FileManager1">
        <method name="ShowItems">
          <arg name="uris" type="as" direction="in"/>
          <arg name="startup_id" type="s" direction="in"/>
        </method>
        <method name="ShowFolders">
          <arg name="uris" type="as" direction="in"/>
          <arg name="startup_id" type="s" direction="in"/>
        </method>
        <method name="ShowItemProperties">
          <arg name="uris" type="as" direction="in"/>
          <arg name="startup_id" type="s" direction="in"/>
        </method>
      </interface>
    </node>
    """


    def open_in_yazi(uris):
        folders = []
        for uri in uris:
            if uri.startswith("file:"):
                path = urllib.request.url2pathname(urllib.parse.urlparse(uri).path)
            else:
                path = uri
            if not os.path.isabs(path):
                continue
            folder = path if os.path.isdir(path) else os.path.dirname(path)
            if folder and folder not in folders:
                folders.append(folder)

        env = dict(os.environ)
        for var in ("LD_LIBRARY_PATH", "LD_PRELOAD", "NIX_LD", "NIX_LD_LIBRARY_PATH"):
            env.pop(var, None)
        for folder in folders[:3]:
            subprocess.Popen(
                [KITTY, "--class", "yazi-fm", "--directory", folder, "-e", YAZI, folder],
                env=env,
                start_new_session=True,
            )


    def handle_method(_conn, _sender, _path, _iface, _method, parameters, invocation):
        try:
            uris, _startup_id = parameters.unpack()
            open_in_yazi(list(uris))
            invocation.return_value(None)
        except Exception as exc:  # noqa: BLE001 - always answer D-Bus callers on failure
            invocation.return_dbus_error("org.freedesktop.FileManager1.Error.Failed", str(exc))


    node_info = Gio.DBusNodeInfo.new_for_xml(INTROSPECTION_XML)
    iface_info = node_info.interfaces[0]
    loop = GLib.MainLoop()


    def on_bus_acquired(connection, _name):
        connection.register_object(OBJECT_PATH, iface_info, handle_method, None, None)


    def on_idle_timeout():
        loop.quit()
        return False


    Gio.bus_own_name(
        Gio.BusType.SESSION,
        BUS_NAME,
        Gio.BusNameOwnerFlags.NONE,
        on_bus_acquired,
        None,
        None,
    )
    GLib.timeout_add_seconds(30, on_idle_timeout)
    loop.run()
  '';

  fileManager1Launcher = pkgs.writeShellApplication {
    name = "filemanager1-yazi";
    text = ''
      export GI_TYPELIB_PATH="${lib.getLib pkgs.glib}/lib/girepository-1.0''${GI_TYPELIB_PATH:+:$GI_TYPELIB_PATH}"
      exec ${pythonWithGio}/bin/python3 ${fileManager1Py} "$@"
    '';
  };

  # D-Bus activation file in share/dbus-1/services (picked up via system.path, which
  # services.dbus.packages already includes); runs on demand, exits after 30s idle.
  fileManager1Service = pkgs.runCommand "filemanager1-yazi" { } ''
    mkdir -p $out/bin $out/share/dbus-1/services
    ln -s ${fileManager1Launcher}/bin/filemanager1-yazi $out/bin/filemanager1-yazi
    printf '%s\n' \
      '[D-BUS Service]' \
      'Name=org.freedesktop.FileManager1' \
      'Exec=${fileManager1Launcher}/bin/filemanager1-yazi' \
      > $out/share/dbus-1/services/org.freedesktop.FileManager1.service
  '';
in
{
  # hiPrio (-10) beats xdg-utils' default priority (100) in system-path's buildEnv.
  environment.systemPackages = lib.mkAfter (
    packages
    ++ [
      (lib.hiPrio xdgOpenGio)
      fileManager1Service
      officeDocNotice
      (pkgs.makeDesktopItem {
        name = "office-doc-notice";
        desktopName = "Office document (no editor installed)";
        exec = "${lib.getExe officeDocNotice} %F";
        icon = "x-office-document";
        noDisplay = false;
        mimeTypes = [
          "application/msword"
          "application/msword-template"
          "application/rtf"
          "text/rtf"
          "application/vnd.ms-word.document.macroEnabled.12"
          "application/vnd.ms-word.template.macroEnabled.12"
          "application/vnd.oasis.opendocument.text"
          "application/vnd.oasis.opendocument.text-template"
          "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
          "application/vnd.openxmlformats-officedocument.wordprocessingml.template"
        ];
      })
    ]
  );

  # xdgOpenUsePortal=false keeps NIXOS_XDG_OPEN_USE_PORTAL unset for anything that
  # inspects it; sandboxed/Flatpak apps still call portal OpenURI over D-Bus directly.
  xdg.portal = {
    enable = true;
    xdgOpenUsePortal = false;
    extraPortals = [
      # Hyprland portal is provided via programs.hyprland.portalPackage
      pkgs.xdg-desktop-portal-gtk # GTK file picker portal backend (generic, works on any DE/WM)
    ];
    config = {
      common.default = [
        "hyprland"
      ];
      common."org.freedesktop.impl.portal.FileChooser" = [ "gtk" ];
      hyprland.default = [
        "hyprland"
      ];
      hyprland."org.freedesktop.impl.portal.FileChooser" = [ "gtk" ];
    };
  };

  # GLib 2.90 launches Terminal=true desktop files (nvim, btop, elio, ...) through
  # xdg-terminal-exec; xterm is not installed on this host. kitty.desktop already
  # sets X-TerminalArgExec=-- so `kitty -- <cmd>` runs the command directly.
  xdg.terminal-exec = {
    enable = true;
    settings = {
      default = [ "kitty.desktop" ];
      Hyprland = [ "kitty.desktop" ];
    };
  };

  # Ensure Hyprland portal starts reliably by dropping the ConditionEnvironment
  # check from the user unit. Hyprland already imports the necessary env vars
  # into the systemd user manager at session start.
  systemd.user.services.xdg-desktop-portal-hyprland.unitConfig.ConditionEnvironment = lib.mkForce "";

  # xdg-ninja ignore list. Only paths that are deliberately outside XDG or
  # hardcoded upstream without a working relocation belong here; fixable paths
  # (.gnupg, .bash_history, ...) must stay unignored so regressions stay visible.
  # xdg-ninja matches each line with grep -qxF against the flagged basename,
  # so comments and blank lines are inert.
  users.users.neg.maid.file.home = {
    ".config/xdg-ninja/ignore".text = ''
      # OpenSSH: ~/.ssh is hardcoded by ssh/sshd
      .ssh
      # netrc credentials: aria2 (AppArmor rule allows ~/.netrc), curl, git, nix
      .netrc
      # NSS database: Chromium/Vivaldi hardcode ~/.pki/nssdb
      .pki
      # Legacy dbus session bus dir, upstream has no fix (dbus issue #46)
      .dbus
      # Legacy profile symlink intentionally maintained by envs/profile-links.sh
      .nix-profile
      # Valve hardcoded runtime paths (steam-for-linux issue #1890)
      .steam
      .steampid
      .steampath
    '';
  };
}
