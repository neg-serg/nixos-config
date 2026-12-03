# Shared plugin-load protocol for the session setup helpers. `check` only
# defines `loaded`, so HyprCapture can use it before its unchanged-activation
# shortcut; `retry` is emitted later, after that shortcut and any pin repair.
{ attempts, delay }:
match: {
  check = ''
    loaded() {
      "$hyprctl_bin" plugin list 2> /dev/null | grep -q "${match}"
    }
  '';

  retry = ''
    for _ in $(seq 1 ${toString attempts}); do
      loaded && break
      "$hyprctl_bin" plugin load "$plugin" || true
      sleep ${delay}
    done

    if ! loaded; then
      echo "plugin never reported as loaded"
      exit 1
    fi
  '';
}
