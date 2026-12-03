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
}
