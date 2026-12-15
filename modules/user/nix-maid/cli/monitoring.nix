{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  # Btop config generator — produces key = "value" format
  mkBtopConf =
    attrs:
    lib.generators.toKeyValue {
      listsAsDuplicateKeys = true;
      mkKeyValue =
        key: v:
        if builtins.isBool v then
          "${key} = ${lib.boolToString v}"
        else if builtins.isInt v then
          "${key} = ${toString v}"
        else
          ''${key} = "${toString v}"'';
    } attrs;

  btopSettings = {
    color_theme = "midnight-ocean";
    theme_background = true;
    truecolor = true;
    force_tty = false;
    presets = "cpu:1:default,proc:0:default cpu:0:default,mem:0:default,net:0:default cpu:0:block,net:0:tty";
    vim_keys = true;
    rounded_corners = false;
    graph_symbol = "braille";
    graph_symbol_cpu = "default";
    graph_symbol_gpu = "default";
    graph_symbol_mem = "default";
    graph_symbol_net = "default";
    graph_symbol_proc = "default";
    shown_boxes = "cpu proc";
    update_ms = 200;
    proc_sorting = "cpu direct";
    proc_reversed = false;
    proc_tree = false;
    proc_colors = true;
    proc_gradient = true;
    proc_per_core = true;
    proc_mem_bytes = true;
    proc_cpu_graphs = true;
    proc_info_smaps = false;
    proc_left = true;
    proc_filter_kernel = true;
    proc_aggregate = true;
    cpu_graph_upper = "total";
    cpu_graph_lower = "total";
    show_gpu_info = "Auto";
    cpu_invert_lower = true;
    cpu_single_graph = false;
    cpu_bottom = false;
    show_uptime = true;
    check_temp = true;
    cpu_sensor = "Auto";
    show_coretemp = true;
    cpu_core_map = "";
    temp_scale = "celsius";
    base_10_sizes = false;
    show_cpu_freq = true;
    clock_format = "%X";
    background_update = true;
    custom_cpu_name = "";
    disks_filter = "";
    mem_graphs = false;
    mem_below_net = false;
    zfs_arc_cached = true;
    show_swap = true;
    swap_disk = true;
    show_disks = false;
    only_physical = true;
    use_fstab = true;
    zfs_hide_datasets = false;
    disk_free_priv = false;
    show_io_stat = true;
    io_mode = true;
    io_graph_combined = false;
    io_graph_speeds = "";
    net_download = 100;
    net_upload = 100;
    net_auto = true;
    net_sync = false;
    net_iface = "";
    show_battery = false;
    selected_battery = "Auto";
    log_level = "WARNING";
    nvml_measure_pcie_speeds = true;
    gpu_mirror_graph = true;
  };

  onDemand = config.lib.neg.onDemand pkgs;
in
{
  config = lib.mkMerge [
    {
      environment.systemPackages = [
        pkgs.btop # A monitor of resources (CPU, Memory, Network)
        # Keep hwatch's closure out of every system generation; the first call
        # builds the flake package and registers a user-owned GC root.
        (onDemand {
          name = "hwatch";
          attr = "hwatch";
        }) # Modern alternative to watch command with history
        # System-wide visibility tool: needs a probe module built for the
        # running kernel, which this host does not build; the launcher keeps
        # the userspace part out of every switch.
        (onDemand {
          name = "sysdig";
          attr = "sysdig";
        })
      ]
      ++ (lib.optionals (config.lib.neg.wifiEnabled or false) [
        pkgs.wavemon # Wireless device monitoring
      ]);
    }
    (neg.mkHomeFiles {
      # Btop Config
      ".config/btop/btop.conf".text = mkBtopConf btopSettings;
      ".config/btop/themes/midnight-ocean.theme".source =
        config.lib.neg.path "files/shell/btop/themes/midnight-ocean.theme";

    })
  ];
}
