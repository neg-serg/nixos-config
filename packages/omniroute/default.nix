{
  lib,
  buildNpmPackage,
  cacert,
  fetchurl,
  libsecret,
  makeWrapper,
  nodejs_24,
}:
let
  version = "3.8.54";
  src = fetchurl {
    url = "https://github.com/cheaper-inference/OmniRoute/releases/download/v${version}/OmniRoute-v${version}.source.tar.gz";
    hash = "sha256-Jj/FFYI7LpnnaU5K5SlM5MKE2ndM6EcQYXRM/3//vKA=";
  };
  # keytar needs only the runtime library. Introspection pulls GJS, GTK and a
  # complete LLVM/Clang toolchain into an otherwise Node-only build.
  libsecretRuntime = libsecret.override { withIntrospection = false; };
in
buildNpmPackage {
  pname = "omniroute";
  inherit src version;

  nodejs = nodejs_24;
  sourceRoot = "OmniRoute-v${version}";
  # SWC 1.16.13 rejects the overflow UID that owns / and /tmp in Nix's build
  # namespace. 1.16.20 handles that mapping while retaining its path checks.
  patches = [ ./swc-1.16.20.patch ];
  npmDepsHash = "sha256-/sBanE2CMORTPZAiy+n3rArgUjysRobnBKQ1Ayedjxo=";
  npmFlags = [ "--legacy-peer-deps" ];
  npmInstallFlags = [
    "--include=optional"
    "--no-audit"
    "--no-fund"
  ];
  # npmConfigHook runs `npm rebuild` after its script-free `npm ci`. Keep that
  # rebuild script-free too; only better-sqlite3 is built explicitly below.
  npmRebuildFlags = [ "--ignore-scripts" ];
  npmPackFlags = [ "--ignore-scripts" ];
  npmPruneFlags = [ "--ignore-scripts" ];

  nativeBuildInputs = [ makeWrapper ];
  buildInputs = [ libsecretRuntime ];

  env = {
    CIRCLE_NODE_TOTAL = "2";
    NEXT_TELEMETRY_DISABLED = "1";
    NODE_OPTIONS = "--max-old-space-size=6144";
    OMNIROUTE_USE_TURBOPACK = "0";
    ONNXRUNTIME_NODE_INSTALL = "skip";
    PLAYWRIGHT_SKIP_BROWSER_DOWNLOAD = "1";
    # Explicit `npm run build` / `build:cli` still execute, but their implicit
    # pre/post hooks and every dependency lifecycle script stay disabled.
    npm_config_ignore_scripts = "true";
  };

  preBuild = ''
    (
      cd node_modules/better-sqlite3
      node "$npm_config_node_gyp" rebuild --force_build=1 --nodedir="$npm_config_nodedir"
    )
    test -f node_modules/better-sqlite3/build/Release/better_sqlite3.node
    node -e "require('better-sqlite3')(':memory:').close()"

    # @swc/core's platform package is pinned by the patch above, but its
    # install-time copy hook is disabled. Supply the exact local file that
    # binding.js tries first and keep the native materialization cache private.
    export SWC_NATIVE_BINDING_CACHE="$TMPDIR/swc-native"
    install -d -m 0700 "$SWC_NATIVE_BINDING_CACHE"
    install -m 0644 \
      node_modules/@swc/core-linux-x64-gnu/swc.linux-x64-gnu.node \
      node_modules/@swc/core/swc.linux-x64-gnu.node
    node -e "require('@swc/core')"

    # The optional OpenCode plugin is not an npm workspace. Upstream's
    # build:cli step otherwise runs a nested, network-dependent npm install.
    # Build its runtime JavaScript with the already locked root esbuild; zod is
    # bundled just as upstream's tsup config requires, while the peer API stays
    # external. The declaration file is only editor metadata, not runtime code.
    node_modules/.bin/esbuild @omniroute/opencode-plugin/src/index.ts \
      --bundle --platform=node --format=esm --target=node22 \
      --tree-shaking=false --external:@opencode-ai/plugin \
      --outfile=@omniroute/opencode-plugin/dist/index.js
  '';

  postBuild = ''
    npm run build:cli
  '';

  postInstall = ''
    package="$out/lib/node_modules/omniroute"
    # npm pack omits these workspace source directories even though the copied
    # production node_modules symlinks point to them. Preserve the source layout.
    mkdir -p "$package/packages"
    cp -r packages/ui-kit packages/browser-pool "$package/packages/"

    # npm pack excludes nested node_modules. Mirror upstream's Docker runner:
    # copy the complete, locally rebuilt SQLite package into the standalone
    # server tree so bootstrap never falls back to a runtime npm install.
    mkdir -p "$package/dist/node_modules"
    cp -r "$package/node_modules/better-sqlite3" "$package/dist/node_modules/"

    test -f "$package/dist/server.js"
    test -f "$package/dist/server-ws.mjs"
    test -f "$package/dist/node_modules/better-sqlite3/build/Release/better_sqlite3.node"
    test -f "$package/@omniroute/opencode-plugin/dist/index.js"
    test -x "$out/bin/omniroute"
    test -x "$out/bin/omniroute-reset-password"

    for program in omniroute omniroute-reset-password; do
      wrapProgram "$out/bin/$program" \
        --set-default NO_UPDATE_NOTIFIER 1 \
        --set-default OMNIROUTE_NO_UPDATE_NOTIFIER 1 \
        --set-default NODE_EXTRA_CA_CERTS ${cacert}/etc/ssl/certs/ca-bundle.crt \
        --prefix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libsecretRuntime ]}
    done
    "$out/bin/omniroute" --version
  '';

  meta = lib.mkMeta {
    description = "OpenAI-compatible AI gateway and model router";
    homepage = "https://omniroute.online/";
    license = lib.licenses.mit;
    platforms = [ "x86_64-linux" ];
    mainProgram = "omniroute";
  };
}
