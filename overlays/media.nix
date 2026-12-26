inputs: final: prev:
let
  # callPackage with this flake's inputs and the repo-root resolver injected:
  # no call site counts `../` levels.
  call = final.neg.functions.callPkg;
in
{
  pwroute = call (inputs.rust-pkgs + "/pwroute/package.nix") { };
  # MPD without the smbclient plugin: the SMB input pulled the whole samba
  # stack (~87 MiB) into the system closure for a library that lives on local
  # disks. `features` is the supported knob, but its default is "all platform
  # features", so the plugin is dropped by removing its input and flipping the
  # meson flag that the package derives from the same feature list. If nixpkgs
  # renames the feature, the build fails on the missing dependency instead of
  # silently re-enabling it.
  mpd = prev.mpd.overrideAttrs (old: {
    # Filter by pname: the derivation may have been built against a package set
    # other than `prev`, so identity comparison with prev.samba is unreliable.
    buildInputs = builtins.filter (input: (input.pname or input.name or "") != "samba") (
      old.buildInputs or [ ]
    );
    mesonFlags = map (flag: if flag == "-Dsmbclient=enabled" then "-Dsmbclient=disabled" else flag) (
      old.mesonFlags or [ ]
    );
  });

  # Koito 0.3.3 fixes CVE-2026-72591 (SSRF via the album image URL); pinned
  # nixpkgs still ships 0.3.2 marked insecure. The client lockfile is unchanged,
  # so the offline cache hash holds; update both src and vendor hashes and drop
  # this override once nixpkgs carries 0.3.3.
  koito = prev.koito.overrideAttrs (old: rec {
    version = "0.3.3";
    src = prev.fetchFromGitHub {
      owner = "gabehf";
      repo = "koito";
      rev = "v${version}";
      hash = "sha256-EdVeyVu8/5H0SdHKiJ+ZU4GAq8+DOJWmSsXRWjWulhs=";
      # Same version bump as nixpkgs' yarn-fix.patch (0.3.3 still ships
      # lockfile version 9).
      postFetch = ''
        sed -i 's/^  version: 9$/  version: ${prev.yarn-berry_4.lockfileVersion}/' "$out/client/yarn.lock"
      '';
    };
    vendorHash = "sha256-sBFZYvYYcQXl+CQetwzwg7nSpSpPcMM3yx+5J1Wihto=";
    meta = old.meta // {
      knownVulnerabilities = [ ];
    };
    passthru = old.passthru // {
      client = old.passthru.client.overrideAttrs (c: {
        inherit version src;
      });
    };
  });

  # vcv-rack's Makefile declares no dependency between the plugin sub-make
  # and libRack.so, but nixpkgs passes "all plugins" to one parallel make —
  # the plugin link can read libRack.so mid-write and fail with
  # "file format not recognized" (flaky). Build `all` first, then plugins in
  # postBuild (the same split nixpkgs already uses for the Darwin dist target).
  vcv-rack = prev.vcv-rack.overrideAttrs (old: {
    makeFlags = builtins.filter (flag: flag != "plugins") (old.makeFlags or [ ]);
    postBuild =
      (old.postBuild or "")
      + prev.lib.optionalString (!prev.stdenv.hostPlatform.isDarwin) ''
        make plugins
      '';
  });

  # vapoursynth-bestsource builds its own ffmpeg with `withLcms2 = true` inside
  # the upstream expression, so every generation carried a second
  # ffmpeg-9.0.2-lib (34.5 MiB) beside the one the rest of the closure uses
  # (gpu-screen-recorder and friends take the shared build). LittleCMS is
  # ffmpeg's ICC colour-management path; a frame-accurate *source* plugin hands
  # raw frames to VapourSynth and never runs an ffmpeg colour filter, so the
  # plugin is pointed at the shared build here.
  vapoursynth-bestsource = prev.vapoursynth-bestsource.overrideAttrs (old: {
    buildInputs = builtins.map (
      p: if (p.pname or "") == "ffmpeg" then final.ffmpeg else p
    ) old.buildInputs;
  });
}
