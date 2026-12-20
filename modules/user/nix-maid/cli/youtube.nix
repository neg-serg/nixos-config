{
  pkgs,
  lib,
  config,
  ...
}:
let
  # Prebuilt release binary from github:polblancoo/tubetui. It calls mpv,
  # ffmpeg and yt-dlp from the system PATH (mpv is the custom youtubeSupport =
  # false wrapper; yt-dlp is the on-demand launcher). Deliberately no
  # wrapProgram around the default mpv package: that pulls yt-dlp and
  # therefore deno + rusty-v8 into the closure, the exact cost this host avoids.
  tubetui = pkgs.stdenv.mkDerivation {
    pname = "tubetui";
    version = "0.13.16";

    src = pkgs.fetchzip {
      # Release tarball (fetchzip verifies the unpacked tree hash).
      url = "https://github.com/polblancoo/tubetui/releases/download/v0.13.16/tubetui-x86_64-linux.tar.gz";
      hash = "sha256-54raeeUM4t5yhcRP6V3lfFHfdJoWsAHqmivLk2zZ3LE=";
    };

    nativeBuildInputs = [
      pkgs.autoPatchelfHook # patch the prebuilt ELF interpreter and RUNPATH
    ];

    buildInputs = [
      pkgs.stdenv.cc.cc.lib # C++ runtime expected by the prebuilt binary
    ];

    dontConfigure = true;
    dontBuild = true;

    installPhase = ''
      runHook preInstall
      install -Dm755 "$src/tubetui" "$out/bin/tubetui"
      runHook postInstall
    '';

    meta = {
      description = "YouTube in the terminal: tabs, embedded kitty video, subscriptions, downloads, SponsorBlock";
      homepage = "https://github.com/polblancoo/tubetui";
      license = lib.licenses.agpl3Only;
      mainProgram = "tubetui";
      platforms = lib.platforms.linux;
    };
  };
in
{
  config = lib.mkIf (config.lib.neg.enabled "cli") {
    environment.systemPackages = [
      tubetui # YouTube TUI using mpv/yt-dlp from PATH
    ];
  };
}
