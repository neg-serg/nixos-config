{
  pkgs,
  lib,
  config,
  ...
}:
let
  # Recipe lives in nixos-pkgs (pkgs.neg.tubetui). It calls mpv, ffmpeg and yt-dlp
  # from the system PATH (mpv is the custom youtubeSupport = false wrapper;
  # yt-dlp is the on-demand launcher). Deliberately no wrapProgram around the
  # default mpv package: that pulls yt-dlp and therefore deno + rusty-v8 into
  # the closure, the exact cost this host avoids.
  tubetui = pkgs.neg.tubetui;
in
{
  config = lib.mkIf (config.lib.neg.enabled "cli") {
    environment.systemPackages = [
      tubetui # YouTube TUI using mpv/yt-dlp from PATH
    ];
  };
}
