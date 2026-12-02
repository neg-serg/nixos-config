# Vendored-source overrides: the upstream fetch is unreachable from this
# host/region (RKN-blocked host, forced 403, re-pushed tag, unresolvable
# mirror), so exact bytes are either tracked under files/patches/ and resolved
# through the root resolver, or fetched from the public neg-serg/nixos-sources
# v1 release under a pinned SHA-256. A tracked path is copied into the store and
# tracked as a closure dependency — the same behavior as a remote fetch.
# Build inputs above a few megabytes and snapshots deliberately removed from
# git are assets of that release, fetched with `fetchurl` under a pinned hash
# (dpkg below, packages/{vstplugin,sc-faust,lsfg-vk}, and mprime in
# overlays/tools.nix). Keeping them out of the tree keeps clones small; the
# release lives on GitHub, which a clone needs anyway.
# Exception: the licensed Renoise installers are never published — they live
# outside the repo, under `$XDG_DATA_HOME/nixos-src/renoise`, and arrive as the
# `renoise-src` path input (flake.nix); see the renoise block below.
# Other overlays refer to this as "the vendored-tarball note in
# overlays/vendored-sources.nix".
{ inputs, paths }:
final: finalPrev:
let
  # Exact snapshots that left the git tree use the existing release only as
  # transport. The hash remains here, so a changed asset fails the fixed-output
  # fetch instead of silently changing a build input.
  releaseBase = "https://github.com/neg-serg/nixos-sources/releases/download/v1";
  fetchRelease =
    name: hash:
    finalPrev.fetchurl {
      url = "${releaseBase}/${name}";
      inherit hash;
    };
in
{
  # a2jmidid: nixpkgs fetches from gitea.ladish.org (unresolvable from the
  # build sandbox); vendor the GitHub mirror tarball (same tag 12) + the
  # siginfo submodule (needed by sigsegv.c/a2jmidid.c).
  a2jmidid = finalPrev.a2jmidid.overrideAttrs (old: {
    src = fetchRelease "a2jmidid-12.tar.gz" "sha256-5eJDxjq/9KMOSHx0v/P0NMnnTywKuDKawNfAxkseGOo=";
    postUnpack = (old.postUnpack or "") + ''
      mkdir -p "$sourceRoot/siginfo"
      tar xzf ${fetchRelease "a2jmidid-siginfo.tar.gz" "sha256-bA+QXr+pSLBmj+qw/LPORCwiQt0ROKt499fTiRNdzuY="} -C "$sourceRoot/siginfo" --strip-components=1
    '';
  });

  # busybox: nixpkgs builds two of its CVE patches with fetchpatch from
  # git.busybox.net, whose cgit is gone (404 for the whole host, so the URLs
  # can never be fetched again). Vendor the exact bytes under files/patches/
  # and swap them into the patch list by name — the local file replaces the
  # fetchpatch derivation, so the entries keep their position (patch order
  # matters) but no network fetch happens. The -2 patch (GitHub mirror) still
  # resolves and stays as is.
  busybox = finalPrev.busybox.overrideAttrs (old: {
    patches = map (
      p:
      if (p.name or "") == "CVE-2023-39810.patch" then
        paths.path "files/patches/busybox-CVE-2023-39810.patch"
      else if (p.name or "") == "CVE-2026-26157_CVE-2026-26158.patch" then
        paths.path "files/patches/busybox-CVE-2026-26157_CVE-2026-26158.patch"
      else
        p
    ) old.patches;
  });

  # dpkg: nixpkgs fetches the source from git.launchpad.net (unreachable from
  # this region); use the official Debian release tarball (has .dist-version,
  # which get-version needs), republished in the nixos-sources v1 release.
  # dpkg is needed by ocenaudio and cloudflare-warp to unpack .debs.
  dpkg = finalPrev.dpkg.overrideAttrs (_: {
    src = finalPrev.fetchurl {
      url = "https://github.com/neg-serg/nixos-sources/releases/download/v1/dpkg-1.23.7.tar.xz";
      hash = "sha256-YP4r5y5fCkuwrHuv87Fpfrxc+qwYhfZmSVIVcal0QK0=";
    };
  });

  # renoise: full licensed release tarball (user's own Renoise 3.5.4 build,
  # backstage.renoise.com download — not the public demo). Too large to commit,
  # so it comes from the `renoise-src` path input (see the header comment);
  # files.renoise.com throttles from this region anyway.
  # The bin wrapper runs under pw-jack so the JACK audio driver joins the
  # shared 48k PipeWire graph (plain ALSA default grabs 44.1k and distorts).
  renoise = finalPrev.renoise.overrideAttrs (old: {
    src = inputs.renoise-src + "/rns_354_linux_x86_64.tar.gz";
    # The nixpkgs installPhase has no runHook postInstall, so wrap the binary
    # in postFixup (fixupPhase always runs it): under pw-jack the JACK audio
    # driver joins the shared 48k PipeWire graph (plain ALSA default grabs
    # 44.1k and distorts).
    postFixup = (old.postFixup or "") + ''
      rm -f $out/bin/renoise
      cat > $out/bin/renoise <<WRAP
      #!${final.stdenv.shell}
      # glib: native u-he VSTs (Diva.64.so) ship against libgio/libgobject,
      # absent from the default loader path on NixOS. pw-jack prepends its own
      # lib dir, so an explicit glib prefix is enough for the plugin loader.
      export LD_LIBRARY_PATH=${final.glib.out}/lib
      exec ${final.pipewire.jack}/bin/pw-jack $out/renoise "\$@"
      WRAP
      chmod +x $out/bin/renoise
    '';
  });

  # The recipe lives in nixos-pkgs. The explicit compression inputs preserve
  # the package set the original direct buildRustPackage call used: resolving
  # them from the later fixpoint selects local trim overrides and moves drvPath.
  ouch = finalPrev.callPackage (inputs.neg-pkgs + "/packages/ouch") {
    inherit (finalPrev)
      bzip2
      bzip3
      xz
      zlib
      zstd
      ;
  };

  # pffft: bitbucket.org is RKN-blocked here (DNS-poisoned, sandboxed fetches
  # hang). This override covers direct consumers of pkgs.pffft; vcv-rack's own
  # dep/ fetches are covered by the fetchFromBitbucket override below (same
  # vendored tarball). fuzzysearchdatabase has no top-level nixpkgs attribute
  # (it is a local fetchFromBitbucket call inside vcv-rack's package.nix), so
  # only that interception reaches it — do not add an attribute override for it.
  # (Tarballs are pinned nixos-sources assets; see the vendored-source note above.)
  pffft = finalPrev.pffft.overrideAttrs (_: {
    src = fetchRelease "pffft-74d7261.tar.gz" "sha256-ygd61Da8tf/lee6Ia45hyH4uvYH8divgKpygcjXiGf8=";
  });

  # vcv-rack vendors its dep/ libraries itself: its package.nix calls
  # fetchFromBitbucket for fuzzysearchdatabase and pffft, so attribute
  # overrides never reach it. Intercept fetchFromBitbucket for those two
  # repos and serve the pinned release tarballs instead (unpacked content verified
  # byte-identical to the nixpkgs fetchzip hashes). Everything else falls
  # through to the original.
  fetchFromBitbucket =
    args:
    let
      vendored = {
        "jpommier/pffft" =
          fetchRelease "pffft-74d7261.tar.gz" "sha256-ygd61Da8tf/lee6Ia45hyH4uvYH8divgKpygcjXiGf8=";
        "j_norberg/fuzzysearchdatabase" =
          fetchRelease "fuzzysearchdatabase-23122d1.tar.gz" "sha256-3r6TijwQLe4BX0B2X+QwU6Ss/tMv4+8DyzVTcTbp2zw=";
      };
      key = "${args.owner or ""}/${args.repo or ""}";
    in
    if builtins.hasAttr key vendored then
      finalPrev.stdenv.mkDerivation {
        pname = "${args.repo or "vendored"}-vendored";
        version = args.rev or args.tag or "local";
        src = vendored.${key};
        phases = [
          "unpackPhase"
          "installPhase"
        ];
        installPhase = ''
          mkdir -p $out
          cp -r ./. $out/
        '';
      }
    else
      finalPrev.fetchFromBitbucket args;

  # Fix keyutils patch download failing (upstream lore.kernel.org 403)
  keyutils = finalPrev.keyutils.overrideAttrs (old: {
    patches =
      (old.patches or [ ])
      |> builtins.map (
        p:
        if builtins.isAttrs p && (p.name or "") == "raw" then
          paths.path "files/patches/keyutils-fix-format-specifier.patch"
        else
          p
      );
  });

  # gsl 2.8: nixpkgs applies a macports patch (fix-linking) fetched from
  # github.com/macports/... raw - that host is blocked/unreachable from this
  # region, so the fixed-output fetch fails. The patch only affects the macOS
  # libtool configure path; fetch the exact release snapshot and keep the rest
  # of the derivation intact (see the vendored-source note above).
  gsl = finalPrev.gsl.overrideAttrs (_old: {
    # Replace the upstream macports patch fetch (blocked host) with the
    # release copy - same content, same extraPrefix.
    patches = [
      (finalPrev.runCommand "gsl-fix-linking.diff" { } ''
        cp ${fetchRelease "gsl-fix-linking.diff" "sha256-uC3mNdf8rP42OZ37PJJdkbxn5Umn4kov4zP4o4zru7Y="} $out
      '')
    ];
  });

}
