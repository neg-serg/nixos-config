{ lib, config, ... }:
let
  cfg = config.features.optimization;
in
{
  options.features.optimization = {
    enable = lib.mkEnableOption "Global system optimizations";

    # Declared here rather than in modules/system/kernel/scx.nix (where the service
    # lives): a `features.*` option is declared in this directory, and the
    # module only implements it.
    scx = {
      enable = lib.mkEnableOption "SCX BPF scheduler (replaces CFS)";

      scheduler = lib.mkOption {
        type = lib.types.enum [
          "scx_beerland"
          "scx_bpfland"
          "scx_cake"
          "scx_chaos"
          "scx_cosmos"
          "scx_flash"
          "scx_flow"
          "scx_lavd"
          "scx_layered"
          "scx_mitosis"
          "scx_p2dq"
          "scx_pandemonium"
          "scx_rlfifo"
          "scx_rustland"
          "scx_rusty"
          "scx_tickless"
        ];
        default = "scx_lavd";
        description = ''
          SCX scheduler to run. scx_lavd is recommended for X3D gaming:
          it detects dual-CCD topology and favours the V-Cache CCD for
          latency-sensitive tasks.
        '';
      };
    };
  };

  config = lib.mkIf cfg.enable {
    nixpkgs.hostPlatform.system = "x86_64-linux";

    # SCX BPF scheduler replaces kernel CPU isolation.
    # scx_lavd is dual-CCD X3D-aware — it detects V-Cache CCD at runtime
    # and favours it for latency-sensitive tasks without isolcpus.
    features.optimization.scx.enable = lib.mkDefault true;

    # Ananicy-cpp removed — was causing cgroup v2 errors in current boot.
    # Process prioritization is handled by SCX + cpuset pinning.
  };
}
