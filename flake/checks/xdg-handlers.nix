{
  lib,
  pkgs,
  self,
  mkScriptCheck,
  ...
}:
# ── XDG/MIME handler regression gate ────────────────────────────────
# Guards the invariants behind xdg-open / portal link opening that have broken
# on trantor in practice:
#   1. mimeapps.list must not contain `*` wildcard keys (ignored by spec/GLib,
#      which then falls back to random registered editors).
#   2. Every desktop ID referenced by mimeapps.list must resolve to an existing
#      .desktop file (no xdg-open.desktop / removed-app placeholders).
#   3. Every .desktop file declaring MimeType= must pass the target on to Exec
#      (%u/%U/%f/%F) — without a field code GAppInfo drops the URI/path.

let
  cfg = self.nixosConfigurations.trantor.config;
  sysPkgs = cfg.environment.systemPackages;

  # makeDesktopItem derivations are tiny writeTextFile outputs named <name>.desktop;
  # filtering on `.desktop` avoids realising any heavy package in this check.
  desktopPkgs = builtins.filter (p: lib.hasSuffix ".desktop" (p.name or "")) sysPkgs;
  desktopDirs = map (p: "${p}/share/applications") desktopPkgs;

  maidHome = cfg.users.users.neg.maid.file.home or { };
  maidDesktopNames = builtins.filter (
    n: lib.hasPrefix ".local/share/applications/" n && lib.hasSuffix ".desktop" n
  ) (builtins.attrNames maidHome);

  # Upstream (non-makeDesktopItem) packages whose desktop files are defaults in
  # xdg.nix; matched from systemPackages by pname and required to be present.
  needUpstream =
    pname:
    let
      found = lib.findFirst (p: (p.pname or "") == pname) null sysPkgs;
    in
    if found == null then
      throw "xdg-handlers check: package with pname '${pname}' missing from systemPackages"
    else
      found;
  upstreamFiles = [
    "${needUpstream "neovim"}/share/applications/nvim.desktop"
    "${needUpstream "mpv-with-scripts"}/share/applications/mpv.desktop"
    "${needUpstream "swayimg"}/share/applications/swayimg.desktop"
  ];

  mimeappsText =
    maidHome.".config/mimeapps.list".text
      or (throw "xdg-handlers check: mimeapps.list not managed in maid.file.home");
  mimeappsFile = pkgs.writeText "mimeapps.list" mimeappsText;

  copyCmds =
    map (d: ''
      for f in ${d}/*.desktop; do
        [ -e "$f" ] || continue
        copy_one "$f"
      done
    '') desktopDirs
    ++ map (f: "copy_one ${f}") upstreamFiles;

  maidCopyCmds = map (n: ''
    copy_one ${lib.escapeShellArg maidHome.${n}.source} ${lib.escapeShellArg (builtins.baseNameOf n)}
  '') maidDesktopNames;
in
mkScriptCheck "xdg-handlers" [ pkgs.python3 ] ''
  mkdir -p "$TMPDIR/apps"

  copy_one() {
    src="$1"
    base="$(basename "$1")"
    [ "$#" -ge 2 ] && base="$2"
    if [ -e "$TMPDIR/apps/$base" ] && ! cmp -s "$src" "$TMPDIR/apps/$base"; then
      echo "duplicate desktop ID with different content: $base" >&2
      exit 1
    fi
    cp "$src" "$TMPDIR/apps/$base"
  }

  ${lib.concatStringsSep "\n" copyCmds}
  ${lib.concatStringsSep "\n" maidCopyCmds}

  python3 - "$TMPDIR/apps" ${lib.escapeShellArg mimeappsFile} <<'PYEOF'
  import configparser
  import pathlib
  import sys

  apps_dir = pathlib.Path(sys.argv[1])
  mimeapps_path = pathlib.Path(sys.argv[2])

  def read_ini(path):
      cp = configparser.ConfigParser(interpolation=None, strict=False)
      cp.optionxform = str
      cp.read(path)
      return cp

  errors = []
  m = read_ini(mimeapps_path)
  known_desktops = {p.name for p in apps_dir.glob("*.desktop")}

  for section in ("Default Applications", "Added Associations"):
      if not m.has_section(section):
          errors.append(f"mimeapps.list missing [{section}]")
          continue
      for mime, apps in m.items(section):
          if "*" in mime:
              errors.append(f"wildcard key in [{section}]: {mime} (ignored by mimeapps.list spec)")
          for app in apps.split(";"):
              app = app.strip()
              if not app:
                  continue
              if app == "xdg-open.desktop":
                  errors.append(f"{section}: {mime} points to xdg-open.desktop (recursion/missing file trap)")
              elif app not in known_desktops:
                  errors.append(f"{section}: {mime} -> {app}, but {app} is not an installed .desktop file")

  checked_execs = 0
  for p in sorted(apps_dir.glob("*.desktop")):
      cp = read_ini(p)
      if not cp.has_section("Desktop Entry"):
          continue
      entry = cp["Desktop Entry"]
      mimes = entry.get("MimeType", "").strip()
      if not mimes:
          continue
      exec_line = entry.get("Exec", "")
      checked_execs += 1
      if not any(code in exec_line for code in ("%u", "%U", "%f", "%F")):
          errors.append(f"{p.name} declares MimeType={mimes[:40]}... but Exec lacks %u/%U/%f/%F: {exec_line}")

  if errors:
      print("xdg-handlers check failed:", file=sys.stderr)
      for e in errors:
          print("  - " + e, file=sys.stderr)
      sys.exit(1)

  print(f"xdg-handlers: OK ({len(known_desktops)} desktop files, {checked_execs} MIME Exec entries checked)")
  PYEOF
''
