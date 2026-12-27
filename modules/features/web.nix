{ lib, mkBool, ... }:
{
  options.features.web = {
    enable = mkBool "enable Web stack (browsers + tools)" true;
    default = lib.mkOption {
      type = lib.types.nullOr lib.types.str;
      default = null;
      description = "Default browser used for XDG handlers, \$BROWSER, and integrations.";
    };
    tools.enable = mkBool "enable web tools (aria2, yt-dlp, misc)" true;

    vivaldi.enable = mkBool "enable Vivaldi browser" false;

    yandexBrowser.enable = mkBool "enable Yandex Browser in an isolated bubblewrap sandbox" false;

    chat = {
      enable = mkBool "enable Telegram chat client (static binary, GTK-free)" true;
    };
  };
}
