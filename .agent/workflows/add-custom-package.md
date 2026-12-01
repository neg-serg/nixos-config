______________________________________________________________________

## description: Create custom package / overlay

# Add Custom Package

## Steps

### 1. Create package directory:

```bash
mkdir -p packages/my-package
```

### 2. Write derivation:

```nix
# packages/my-package/default.nix
{ pkgs, lib, ... }:

pkgs.stdenv.mkDerivation {
  pname = "my-package";
  version = "1.0.0";
  
  src = pkgs.fetchFromGitHub {
    owner = "username";
    repo = "repo-name";
    rev = "v1.0.0";
    sha256 = lib.fakeSha256;
  };
  
  buildInputs = [ pkgs.some-dependency ];
  
  meta = with lib; {
    description = "My custom package";
    license = licenses.mit;
  };
}
```

### 3. Add to the owning domain overlay:

Do not patch `packages/overlay.nix` for a normal local package. Add it to the
domain overlay that owns the package, for example `packages/overlays/tools.nix`:

```nix
# packages/overlays/tools.nix
{ inputs, ... }:
final: prev:
let
  callPkg = final.neg.functions.callPkg;
  pkg = final.neg.functions.pkg;
in
{
  neg = {
    my-package = callPkg (pkg "my-package") { };
  };
}
```

`pkg "<name>"` resolves `packages/<name>` without relative repo-root paths, and
`callPkg` injects `inputs` when the package declares it. Use `final.callPackage`
directly only for an external recipe.

### 4. Use in configuration:

```nix
environment.systemPackages = [ pkgs.neg.my-package ];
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
