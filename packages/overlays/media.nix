inputs: final: prev:
let
  # callPackage with this flake's inputs and the repo-root resolver injected:
  # no call site counts `../` levels.
  call = final.neg.functions.callPkg;
in
{
  pwroute = call (inputs.rust-pkgs + "/pwroute/package.nix") { };
  # MPD client for large libraries: Node backend + React UI, served on loopback.
  # CamillaDSP's browser equalizer (Svelte client + Fastify server): the upstream
  # reference UI on loopback; the headphone catalogue serves aurora's own /eq page.
  # ggml-based runtime for local audio models (prebuilt Vulkan build); it runs
  # Audio Flamingo Next GGUF on the GPU when the ROCm torch path cannot.
  # Kernel module (RME HDSPe ALSA driver) — takes `kernel`; the default kernel
  # set is a placeholder, the host overrides it with the actual boot kernel.
  # Python libs for the CamillaGUI backend (camilladsp / camilladsp_plot modules)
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
  # VapourSynth NCNN (Vulkan) plugin: AI upscale/interp/denoise in VS (GPL-3)
  # -- metering / delivery --
  # Prebuilt upstream bundles: the Flutter meter canvas (with the VST3 that
  # feeds it from a DAW) and `oaa`, the same engine for one file at a time. Both
  # recipes are neg-pkgs' now (`open-audio-analyzer`, `oaa`); `oaa` still reports
  # its delivery verdict as an exit code (oaa master.wav --target streaming-14).
}
