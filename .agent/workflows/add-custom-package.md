______________________________________________________________________

## description: Create a custom package or overlay

# Add Custom Package

The tree keeps host-bound recipes only. A third-party fetch-and-wrap recipe belongs in
`github:neg-serg/nixos-pkgs`; own code belongs in its own repository. A recipe stays here only when
it needs this host's files or a machine-local input — the licensed Renoise installers are the
current example. `packages/AGENTS.md` records every move and the reason for it.

## Steps

### 1. Create package directory (only when it stays):

```bash
mkdir -p packages/my-package
```

### 2. Write derivation:

```nix
# packages/my-package/default.nix
{
  lib,
  stdenv,
  fetchFromGitHub,
  some-dependency,
}:

stdenv.mkDerivation {
  pname = "my-package";
  version = "1.0.0";

  src = fetchFromGitHub {
    owner = "username";
    repo = "repo-name";
    rev = "v${version}";
    hash = lib.fakeHash;
  };

  buildInputs = [ some-dependency ];

  # `lib.mkMeta` is not in this tree any more (nixos-pkgs carries it for the moved
  # recipes), so spell the fields out; `maintainers = [ ]` is the convention here.
  meta = {
    description = "My custom package";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    maintainers = [ ];
  };
}
```

### 3. Wire it through the owning domain overlay:

Do not patch `packages/overlay.nix` for a normal local package. Add it to the domain overlay that
owns the package, `packages/overlays/tools.nix` in this example:

```nix
# packages/overlays/tools.nix
{ inputs, ... }:
final: prev:
let
  callPkg = final.neg.functions.callPkg;
in
{
  neg = {
    my-package = callPkg (final.neg.functions.paths.path "packages/my-package") { };
  };
}
```

`callPkg` injects `inputs` and `paths` when the recipe declares those formals, and
`neg.functions.paths` is the repo-root resolver, so the call site never counts `../..` levels. Use
`final.callPackage` directly only for a recipe that lives in another flake —
`final.callPackage (inputs.<repo> + "/package.nix") { }`.

### 4. Use in configuration:

```nix
environment.systemPackages = [ pkgs.neg.my-package ];
```

### 5. Prove it:

```bash
just fmt && just lint && just check
```

## Script Packages

For simple scripts:

```nix
pkgs.writeShellApplication {
  name = "my-script";
  runtimeInputs = [ pkgs.jq pkgs.curl ];
  text = ''
    #!/usr/bin/env bash
    echo "Hello, world!"
  '';
}
```

## In-tree projects

A project that lives in the repo and carries its own manifest (`Cargo.toml`) takes its version from
that file instead of repeating a literal:

```nix
# packages/my-package/default.nix
{ lib, rustPlatform }:

rustPlatform.buildRustPackage {
  pname = "my-package";
  version = (lib.importTOML ./Cargo.toml).package.version;
  # ...
}
```

`just bump <package> [<version>]` used to bump such a project's manifest and lockfile(s); it is gone
with the Rust crates: they were extracted to `github:neg-serg/rust-pkgs` (live checkout
`~/src/nix/rust-pkgs`), which owns their manifests, lockfiles and packaging. The host consumes them
as `final.callPackage (inputs.rust-pkgs + "/<crate>/package.nix") { }` while keeping the
`pkgs.neg.<crate>` attribute names, so a bump happens there —
`~/src/nix/rust-pkgs/scripts/bump-version.sh <crate> [<version>]` — and the derivation and the
binary (`CARGO_PKG_VERSION`) follow without an edit here. The `manifest-version` lint guard still
rejects a literal `version` next to a `Cargo.toml` in this tree.

## Get Hash

```bash
nix-prefetch-url --unpack https://github.com/user/repo/archive/v1.0.0.tar.gz
```
