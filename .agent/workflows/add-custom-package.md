______________________________________________________________________

## description: Create a custom package or overlay

# Add Custom Package

No recipe lives in this tree. A third-party fetch-and-wrap recipe belongs in
`github:neg-serg/nixos-pkgs`; own code belongs in its own repository, and the licensed Renoise
installers live in `~/src/nixos-src/renoise` and enter as the `git+file` pin `renoise-src`. This
workflow wires such a recipe through the host package set; `overlays/AGENTS.md` maps each moved
package set to its owner.

## Steps

### 1. Write the recipe in its owning repository

A third-party tool goes to `github:neg-serg/nixos-pkgs` (`packages/<name>/default.nix`), own code to
its own repository as `package.nix`. Nothing is created in this tree: `overlays/` holds no recipe.

### 2. Write the derivation

```nix
# nixos-pkgs/packages/my-package/default.nix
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

  # nixos-pkgs carries `lib.mkMeta` for its recipes; a repository without it
  # spells the fields out (`maintainers = [ ]` is the convention here).
  meta = {
    description = "My custom package";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
    maintainers = [ ];
  };
}
```

### 3. Wire it through the owning domain overlay:

Do not patch `overlays/default.nix` for a normal package. Add it to the domain overlay that owns it,
`overlays/tools.nix` in this example:

```nix
# overlays/tools.nix
{ inputs, ... }:
final: prev:
{
  neg = {
    my-package = final.callPackage (inputs.neg-pkgs + "/packages/my-package") { };
  };
}
```

`final.callPackage` resolves the recipe's arguments from this package set, which is what keeps the
host's patched dependencies (Hyprland, Wine, the local trims) in the closure; the input's
`packages.<system>` would build against another nixpkgs. `final.neg.functions.callPkg` is the same
call with `inputs` and `paths` injected for a recipe that declares those formals.

### 4. Use in configuration:

```nix
environment.systemPackages = [ pkgs.neg.my-package ];
```

### 5. Prove it:

```bash
just fmt && just lint && just check
```

## Script Packages

A `$PATH` helper goes to `modules/user/nix-maid/cli/local-bin/bin/` (rendered into `~/.local/bin` by
`modules/user/nix-maid/cli/local-bin.nix`). A script the package set itself needs as an attribute is
a `writeShellApplication` in a domain overlay:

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

## Recipes that carry a manifest

No project source lives in this tree any more. A recipe with its own `Cargo.toml` takes the version
from that file instead of repeating a literal:

```nix
# rust-pkgs/my-crate/package.nix
{ lib, rustPlatform }:

rustPlatform.buildRustPackage {
  pname = "my-crate";
  version = (lib.importTOML ./Cargo.toml).package.version;
  # ...
}
```

`just bump <package> [<version>]` used to bump such a project's manifest and lockfile(s); it is gone
with the Rust crates: they were extracted to `github:neg-serg/rust-pkgs` (live checkout
`~/src/nix/rust-pkgs`), which owns their manifests, lockfiles and packaging. The host consumes them
through that repository's overlay (`pkgs.rustPkgs.<crate>`, mirrored under `pkgs.neg`), so a bump
happens there — `~/src/nix/rust-pkgs/scripts/bump-version.sh <crate> [<version>]` — and the
derivation and the binary (`CARGO_PKG_VERSION`) follow without an edit here. The `manifest-version`
lint guard still rejects a literal `version` next to a `Cargo.toml` in this tree.

## Get Hash

```bash
nix-prefetch-url --unpack https://github.com/user/repo/archive/v1.0.0.tar.gz
```
