{
  pkgs,
  self,
  mkScriptCheck,
  ...
}:
# ── dsh-TUI registry pins ──────────────────────────────────────────
# SEC-002: the host patches the external caretaker's three `latest` lookups
# and caret install specs to exact versions. Keep the generated script honest;
# bump these strings together with pinnedPluginVersions in dsh-tui.nix.

let
  caretaker =
    self.nixosConfigurations.trantor.config.systemd.user.services.dsh-tui-refresh.serviceConfig.ExecStart;
in
mkScriptCheck "dsh-tui-registry-pins" [ pkgs.gnugrep ] ''
  set -eu
  script=${caretaker}
  grep -Fq 'TUI_WANT="0.22.1"' "$script"
  grep -Fq 'FS_WANT="1.6.4"' "$script"
  grep -Fq 'FP_WANT="0.4.0"' "$script"
  grep -Fq 'install_profile_plugin "@deepseek-harness-tui/dsh-tui@0.22.1"' "$script"
  grep -Fq 'install_profile_plugin "dsh-free-search@1.6.4"' "$script"
  grep -Fq 'install_profile_plugin "dsh-find-plugin@0.4.0"' "$script"
  if grep -Fq 'registry_version ' "$script"; then
    echo "SEC-002: caretaker still performs a registry-latest lookup" >&2
    exit 1
  fi
  echo "check: dsh-TUI registry versions are pinned"
''
