______________________________________________________________________

## description: Configure gaming with Steam and Gamescope

# Gaming Setup

## Enable Gaming

In your host configuration:

```nix
profiles.games.enable = true;
```

## Steam Launch Options

### Basic (CPU pinning):

```
game-run %command%
```

### With Gamescope FSR:

```
game-run gamescope-perf -- %command%
```

### With MangoHud overlay:

```
MANGOHUD=1 game-run %command%
```

### Full setup:

```
MANGOHUD=1 game-run gamescope-perf -- %command%
```

## 32-bit Steam games (RCT Classic)

The system closure deliberately carries no 32-bit graphics stack: a 32-bit game needs a GL driver
from outside it. RollerCoaster Tycoon Classic (Steam app 683900) is a 32-bit PE, so both pieces stay
in the user's state:

1. Pin `pkgsi686Linux.mesa` to a GC root (re-run after the root is gone or to refresh the driver on
   a nixpkgs bump):

```bash
nix build nixpkgs#pkgsi686Linux.mesa --out-link ~/.local/state/rct32-mesa
```

2. Set the app's launch options. Steam must be closed: it rewrites `localconfig.vdf` on exit and
   would drop the edit.

```
LD_LIBRARY_PATH=$HOME/.local/state/rct32-mesa/lib LIBGL_DRIVERS_PATH=$HOME/.local/state/rct32-mesa/lib/dri MESA_LOADER_DRIVER_OVERRIDE=llvmpipe LIBGL_ALWAYS_SOFTWARE=1 PROTON_USE_WINED3D=1 %command%
```

`$HOME` stays literal on purpose: Steam runs launch options through `/bin/sh -c` inside the game
sandbox, where `HOME` is still the real home.

The Steam UI (Properties → Launch Options) is the usual path. To write the same value into every
account that has the game, close Steam and run:

```bash
LAUNCH_OPTIONS='LD_LIBRARY_PATH=$HOME/.local/state/rct32-mesa/lib LIBGL_DRIVERS_PATH=$HOME/.local/state/rct32-mesa/lib/dri MESA_LOADER_DRIVER_OVERRIDE=llvmpipe LIBGL_ALWAYS_SOFTWARE=1 PROTON_USE_WINED3D=1 %command%' python3 - <<'PY'
import glob
import os
import sys

options = os.environ["LAUNCH_OPTIONS"]
files = glob.glob(
    os.path.join(os.environ["HOME"], ".local/share/Steam/userdata/*/config/localconfig.vdf")
)
if not files:
    sys.exit("no Steam userdata found; run Steam once first")

key = '\t\t\t\t\t"683900"\n\t\t\t\t\t{\n'
line = '\t\t\t\t\t\t"LaunchOptions"\t\t"' + options + '"'
changed = 0
for path in files:
    with open(path, encoding="utf-8") as f:
        text = f.read()
    if text.count(key) != 1:  # this account has no RCT Classic entry
        continue
    start = text.index(key) + len(key)
    end = text.find("\n\t\t\t\t\t}\n", start)
    if end < 0:
        sys.exit(f"unterminated 683900 block in {path}")
    block = text[start:end]
    lines = block.split("\n")
    # Idempotent: replace an existing entry, otherwise add it at the top.
    if any(l.strip().startswith('"LaunchOptions"') for l in lines):
        lines = [
            line if l.strip().startswith('"LaunchOptions"') else l for l in lines
        ]
    else:
        lines = [line] + lines
    backup = path + ".rct32.bak"
    if not os.path.exists(backup):
        with open(backup, "w", encoding="utf-8") as f:
            f.write(text)
    with open(path, "w", encoding="utf-8") as f:
        f.write(text[:start] + "\n".join(lines) + text[end:])
    changed += 1

if changed == 0:
    sys.exit("no Steam account has app 683900 installed")
print(f"patched {changed} Steam account(s)")
PY
```

## Available Presets

| Script | Purpose | |--------|---------| | `game-run` | CPU pinning to V-Cache CCD | |
`gamescope-perf` | FSR downscale for performance | | `gamescope-quality` | Native resolution | |
`gamescope-hdr` | HDR pipeline |

## Environment Variables

| Variable | Description | |----------|-------------| | `GAME_PIN_CPUSET` | Override CPU cores | |
`MANGOHUD=1` | Enable MangoHud | | `GAME_RUN_USE_GAMEMODE=0` | Disable gamemode |

## Troubleshooting

Check CPU pinning:

```bash
cat /proc/self/status | grep Cpus_allowed_list
```
