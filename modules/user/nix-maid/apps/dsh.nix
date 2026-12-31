{
  pkgs,
  config,
  ...
}:
let
  onDemand = config.lib.neg.onDemand pkgs;
  # Wrap dsh so it loads DEEPSEEK_API_KEY from the sops secret itself rather than
  # relying on shell init (a shell sources .zshenv only at startup), and arm the
  # free-tier fallbacks from ~/.config/dsh/free-llm.env (KEY=VALUE, 0600, outside
  # the repo; `free-llm-check` creates the template). NODE_USE_ENV_PROXY routes
  # Node's fetch through the local sing-box inbound; NO_PROXY keeps loopback and
  # DeepSeek direct, and the local routes only need dummy keys.
  # Cargo RUSTC_WRAPPER target that execs the compiler directly: cargo passes
  # `<compiler> <args...>` as "$@", so no sccache server is contacted at all.
  rustcDirect = pkgs.writeShellScript "rustc-direct" ''
    exec "$@"
  '';

  dshWrapped = pkgs.writeShellScriptBin "dsh" ''
    export DEEPSEEK_API_KEY="''${DEEPSEEK_API_KEY:-$(cat /run/secrets/deepseek-api 2>/dev/null)}"
    if [ -r "$HOME/.config/dsh/free-llm.env" ]; then
      set -a
      . "$HOME/.config/dsh/free-llm.env"
      set +a
    fi
    export NODE_USE_ENV_PROXY=1
    # dev.nix exports RUSTC_WRAPPER=sccache into the user session; its shared
    # TCP server compiles outside caller sandboxes. Override it for DSH sessions
    # only — user shells and CI runners keep the shared cache.
    export RUSTC_WRAPPER=${rustcDirect}
    # dev.nix points ccache at /cache/user, which session file sandboxes cannot write:
    # ccache then fails compilations with EACCES. Bypass ccache in dsh sessions only.
    export CCACHE_DISABLE=1
    export CMAKE_C_COMPILER_LAUNCHER=
    export CMAKE_CXX_COMPILER_LAUNCHER=
    # HTTPS only: plain-http URLs stay direct, so LAN services reached from a
    # session's bash tool do not suddenly depend on the proxy being up.
    export HTTPS_PROXY="''${HTTPS_PROXY:-http://127.0.0.1:10812}"
    export NO_PROXY="''${NO_PROXY:-127.0.0.1,localhost,::1,api.deepseek.com}"
    # XDG home (see `tui/xdg-migrate.sh` in dsh-app). Until the one-time migration has moved
    # ~/.dsh, DSH_HOME stays unset and dsh keeps its own default; afterwards the
    # wrapper pins the XDG location explicitly.
    dsh_home="''${XDG_DATA_HOME:-$HOME/.local/share}/dsh"
    [ -e "$dsh_home" ] && export DSH_HOME="$dsh_home"
    exec ${pkgs.neg.dsh}/bin/dsh "$@"
  '';

  # End-to-end check of the free routes: it reads the deployed terminal profile,
  # then runs the harness once per armed route and demands a real tool call, so
  # a route that chat-answers but cannot drive an agent loop fails here. The
  # probe needs the *unwrapped* harness: the wrapper above pins DSH_HOME to the
  # live profile, and the check runs each route in a throwaway profile instead.
  # Run it after pasting keys into ~/.config/dsh/free-llm.env.
  freeLlmCheck = pkgs.writeShellScriptBin "free-llm-check" (
    builtins.replaceStrings [ "@dshBin@" ] [ "${pkgs.neg.dsh}/bin/dsh" ] (
      builtins.readFile ./free-llm-check.sh
    )
  );
in
{
  # DeepSeek Harness (dsh) — agent harness, everything is a plugin. Terminal
  # first on this host: the web GUI service (port 3080), the watchdog and the
  # port-3080 firewall opening were removed in 2026-09, so `dsh web` runs on
  # demand only and stays loopback-bound. The TUI lives in dsh-tui.nix;
  # nothing here starts a daemon.

  # Phone access to dsh-pocket does NOT get a firewall port. The plugin binds
  # 0.0.0.0:3081 unconditionally (hardcoded, plugin configuration cannot change
  # it) and its only credential is an 8-character PIN over plain HTTP. The port
  # is therefore left closed on the LAN and the phone reaches it through Caddy
  # instead: https://192.168.0.10:8445 (features.net.caddy vhost "pocket",
  # Basic auth over TLS, proxying to 127.0.0.1:3081).

  # Install the dsh CLI into the environment (PATH).
  environment.systemPackages = [
    dshWrapped # DeepSeek Harness agent CLI (dsh) — wrapped to load the DeepSeek API key
    freeLlmCheck # free-tier LLM route smoke test (tool-call probe per provider)
    (onDemand {
      name = "pnpm";
      attr = "pnpm";
    }) # pnpm for `dsh plugin`, built on first use
    pkgs.gnumake # make — required by node-gyp when pnpm builds native deps (node-pty) in a profile
  ];
}
