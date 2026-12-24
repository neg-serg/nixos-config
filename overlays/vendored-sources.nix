# Vendored-source overrides: the upstream fetch is unreachable from this
# host/region (RKN-blocked host, forced 403, re-pushed tag, unresolvable
# mirror), so exact bytes are either tracked under files/patches/ and resolved
# through the root resolver, or fetched from the public neg-serg/nixos-sources
# v1 release under a pinned SHA-256. A tracked path is copied into the store and
# tracked as a closure dependency — the same behavior as a remote fetch.
# Audited 2026-12-04: the busybox CVE patches and the macports gsl fix-linking
# patch no longer need vendoring — nixpkgs now fetches the busybox patches from
# the vda-linux/busybox_mirror commits on github.com, and the macports raw URL
# answers again through the proxy. Both overrides were removed; the bytes the
# fetch produces are identical to the copies that used to live here. Do not
# re-vendor either without testing the fetch first (`nix build` with
# `--option substitute false`). The keyutils patch below stays: its
# lore.kernel.org URL still answers 403.
# Build inputs above a few megabytes and snapshots deliberately removed from
# git are assets of that release, fetched with `fetchurl` under a pinned hash
# (the vcv-rack dependency tarballs and the unbound blocklist snapshots).
# Keeping them out of the tree keeps clones small; the release lives on GitHub,
# which a clone needs anyway.
# Exception: the licensed Renoise installers are never published — they live
# outside git in `$XDG_DATA_HOME/nixos-src/renoise`
# (`/home/neg/.local/share/nixos-src/renoise` on trantor) and are fetched as
# fixed-output `file://` URLs with pinned SHA-256; see the renoise block below.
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
  # Licensed Renoise/Redux installers: kept outside git under $XDG_DATA_HOME
  # and pinned by SHA-256 (a changed file fails the fixed-output fetch).
  # `builtins.fetchurl` (not the sandboxed fetchurl derivation) copies the
  # local file into the store during evaluation, where the evaluator can read
  # $HOME; a derivation built in the Nix sandbox cannot see /home.
  fetchInstaller =
    name: hash:
    builtins.fetchurl {
      url = "file:///home/neg/.local/share/nixos-src/renoise/${name}";
      sha256 = hash;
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

  # renoise: full licensed release tarball (user's own Renoise 3.5.4 build,
  # backstage.renoise.com download — not the public demo). Too large to commit,
  # so it is fetched from $XDG_DATA_HOME as a fixed-output derivation (see the
  # header comment); files.renoise.com throttles from this region anyway.
  # The bin wrapper runs under pw-jack so the JACK audio driver joins the
  # shared 48k PipeWire graph (plain ALSA default grabs 44.1k and distorts).
  # `renoise-src` keeps the old source-tree shape for the Redux recipe.
  renoise-src = finalPrev.runCommand "renoise-src" { } ''
    mkdir -p $out
    ln -s ${fetchInstaller "rns_354_linux_x86_64.tar.gz" "sha256-ZS4rXiM3jzkNtAVSQiP9zjxijfWjI7pjsd024V3MBt4="} $out/rns_354_linux_x86_64.tar.gz
    ln -s ${fetchInstaller "rns_rdx_144_linux_x86_64.tar.gz" "sha256-997/+Q4fgFl5BIF3q4Iz60/S66+O3QwfY8zFxRRCmOQ="} $out/rns_rdx_144_linux_x86_64.tar.gz
  '';

  renoise = finalPrev.renoise.overrideAttrs (old: {
    src = final.renoise-src + "/rns_354_linux_x86_64.tar.gz";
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

  # Fix keyutils patch download failing (upstream lore.kernel.org 403;
  # re-checked 2026-12-04, still 403, so the tracked substitute stays)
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

}
