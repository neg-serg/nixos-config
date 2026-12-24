#!/usr/bin/env bash
# theme-preview — render a terminal palette as a compact ANSI swatch sheet.
# No dependencies or install: reads the active shell theme (or v1 next to this
# script) and falls back to the built-in neg palette; pass a kitty.conf to preview it.

set -euo pipefail

usage() {
  printf '%s\n' \
    'Usage: theme-preview.sh [options] [THEME]' \
    '' \
    'Render a terminal color theme as a swatch sheet using ANSI escapes only.' \
    '' \
    'Arguments:' \
    '  THEME             v1, v2, or a path to a kitty.conf. Default: active' \
    '                    shell theme, then v1 next to this script, then built-in.' \
    '' \
    'Options:' \
    '  -m, --mode MODE   auto, truecolor, 256, ansi, or plain' \
    '      --truecolor   force 24-bit color' \
    '      --256         force xterm 256-color approximation' \
    '      --ansi        use the terminal live 16-color slots' \
    '      --plain       text only (also honored via NO_COLOR)' \
    '  -h, --help        show this help'
}

die() {
  printf 'theme-preview: %s\n' "$*" >&2
  exit 1
}

mode_requested=auto
theme_arg=
while [ "$#" -gt 0 ]; do
  case "$1" in
    -h | --help)
      usage
      exit 0
      ;;
    -m | --mode)
      [ "$#" -ge 2 ] || die "option '$1' needs a value"
      mode_requested=$2
      shift 2
      ;;
    --mode=*)
      mode_requested=${1#*=}
      shift
      ;;
    --truecolor | --24bit)
      mode_requested=truecolor
      shift
      ;;
    --256)
      mode_requested=256
      shift
      ;;
    --ansi)
      mode_requested=ansi
      shift
      ;;
    --plain | --no-color)
      mode_requested=plain
      shift
      ;;
    --)
      shift
      if [ "$#" -gt 0 ]; then
        theme_arg=$1
        shift
      fi
      break
      ;;
    -*)
      die "unknown option '$1' (try --help)"
      ;;
    *)
      [ -z "$theme_arg" ] || die "unexpected argument '$1' (try --help)"
      theme_arg=$1
      shift
      ;;
  esac
done

case "$mode_requested" in
  auto | truecolor | 256 | ansi | plain) mode=$mode_requested ;;
  true | 24bit) mode=truecolor ;;
  *) die "unknown mode '$mode_requested' (auto, truecolor, 256, ansi, plain)" ;;
esac

script_dir=
case "$0" in
  */*) script_dir=$(cd "${0%/*}" 2> /dev/null && pwd) || script_dir=. ;;
  *) script_dir=$(pwd) ;;
esac

theme_file=
if [ -n "$theme_arg" ]; then
  if [ -f "$theme_arg" ]; then
    theme_file=$theme_arg
  elif [ -f "$script_dir/$theme_arg/kitty.conf" ]; then
    theme_file="$script_dir/$theme_arg/kitty.conf"
  elif [ -f "$script_dir/$theme_arg" ]; then
    theme_file="$script_dir/$theme_arg"
  else
    die "theme not found: $theme_arg"
  fi
else
  state_home=${XDG_STATE_HOME:-${HOME:-}/.local/state}
  active="$state_home/shell-theme/current/kitty.conf"
  if [ -r "$active" ]; then
    theme_file=$active
  elif [ -r "$script_dir/v1/kitty.conf" ]; then
    theme_file="$script_dir/v1/kitty.conf"
  fi
fi

variant=built-in
display_source='built-in neg palette'
if [ -n "$theme_file" ]; then
  display_source=$theme_file
  if [ -n "${HOME:-}" ]; then
    case "$display_source" in
      "$HOME"/*) display_source="~${display_source#"$HOME"}" ;;
    esac
  fi
  case "$theme_file" in
    */*) parent=${theme_file%/*} ;;
    *) parent=. ;;
  esac
  theme_dir=$(cd "$parent" 2> /dev/null && pwd -P) || theme_dir=
  if [ -n "$theme_dir" ]; then
    variant=${theme_dir##*/}
    case "$variant" in
      v1 | v2) ;;
      *) variant=custom ;;
    esac
  else
    variant=custom
  fi
fi

fg=6C7E96
bg=000000
sel_fg=367BBF
sel_bg=0D1824
palette=(
  15181F CF4F88 127A57 C8A8EF 367CB0 A47EAD 148787 6C7E96
  506A7D E779A6 4C9878 E2C6FF 689AC8 C1A0C9 55A5A4 D1E5FF
)

normalize_hex() {
  local v=${1#\#}
  case "$v" in
    [0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F][0-9a-fA-F]) ;;
    *) return 1 ;;
  esac
  printf '%s' "$v" | tr '[:lower:]' '[:upper:]'
}

parse_theme() {
  local line key rest value h idx
  while IFS= read -r line || [ -n "$line" ]; do
    line=${line#"${line%%[![:space:]]*}"}
    case "$line" in
      '' | \#*) continue ;;
    esac
    key=${line%%[[:space:]]*}
    rest=${line#"$key"}
    rest=${rest#"${rest%%[![:space:]]*}"}
    value=${rest%%[[:space:]]*}
    case "$key" in
      foreground)
        if h=$(normalize_hex "$value"); then fg=$h; fi
        ;;
      background)
        if h=$(normalize_hex "$value"); then bg=$h; fi
        ;;
      selection_foreground)
        if h=$(normalize_hex "$value"); then sel_fg=$h; fi
        ;;
      selection_background)
        if h=$(normalize_hex "$value"); then sel_bg=$h; fi
        ;;
      color[0-9] | color1[0-5])
        idx=${key#color}
        if h=$(normalize_hex "$value"); then palette[$idx]=$h; fi
        ;;
    esac
  done < "$1"
}

if [ -n "$theme_file" ]; then
  parse_theme "$theme_file"
fi

if [ "$mode" = auto ]; then
  if [ -n "${NO_COLOR:-}" ] || [ "${TERM:-dumb}" = dumb ] || [ ! -t 1 ]; then
    mode=plain
  else
    case "${COLORTERM:-}" in
      truecolor | 24bit) mode=truecolor ;;
      *) mode= ;;
    esac
    if [ -z "$mode" ]; then
      case "${TERM:-}" in
        *kitty* | *direct* | *truecolor* | *alacritty* | *wezterm* | *foot*) mode=truecolor ;;
        *256color*) mode=256 ;;
        *) mode=ansi ;;
      esac
    fi
  fi
fi

detect_width() {
  local cols=${COLUMNS:-} size
  case "$cols" in
    '' | *[!0-9]*) cols= ;;
  esac
  if [ -z "$cols" ] || [ "$cols" -lt 20 ]; then
    if [ -t 1 ]; then
      size=$(stty size 2> /dev/null < /dev/tty || true)
      if [ -n "$size" ]; then
        cols=${size#* }
      fi
    fi
  fi
  case "$cols" in
    '' | *[!0-9]*) cols=80 ;;
  esac
  W=$((cols - 4))
  [ "$W" -le 72 ] || W=72
  [ "$W" -ge 40 ] || W=40
}

detect_width

ROLE_FG=16
ROLE_BG=17
ROLE_SEL_FG=18
ROLE_SEL_BG=19
LEVELS=(0 95 135 175 215 255)
H=()
R=()
G=()
B=()
LUM=()
C256=()
ANSI=()

nearest_256() {
  local r=$1 g=$2 b=$3
  local best=16 bestd=999999999
  local ir=0 ig i vr vg vb idx d
  while [ "$ir" -lt 6 ]; do
    vr=${LEVELS[$ir]}
    ig=0
    while [ "$ig" -lt 6 ]; do
      vg=${LEVELS[$ig]}
      i=0
      while [ "$i" -lt 6 ]; do
        vb=${LEVELS[$i]}
        idx=$((16 + ir * 36 + ig * 6 + i))
        d=$(((r - vr) * (r - vr) + (g - vg) * (g - vg) + (b - vb) * (b - vb)))
        if [ "$d" -lt "$bestd" ]; then
          bestd=$d
          best=$idx
        fi
        i=$((i + 1))
      done
      ig=$((ig + 1))
    done
    ir=$((ir + 1))
  done
  i=0
  while [ "$i" -lt 24 ]; do
    vr=$((8 + i * 10))
    idx=$((232 + i))
    d=$(((r - vr) * (r - vr) + (g - vr) * (g - vr) + (b - vr) * (b - vr)))
    if [ "$d" -lt "$bestd" ]; then
      bestd=$d
      best=$idx
    fi
    i=$((i + 1))
  done
  near256=$best
}

nearest_slot() {
  local r=$1 g=$2 b=$3
  local best=0 bestd=999999999 i d
  for ((i = 0; i < 16; i++)); do
    d=$(((r - R[i]) * (r - R[i]) + (g - G[i]) * (g - G[i]) + (b - B[i]) * (b - B[i])))
    if [ "$d" -lt "$bestd" ]; then
      bestd=$d
      best=$i
    fi
  done
  near_slot=$best
}

for i in {0..15}; do
  H[$i]=${palette[$i]}
done
H[$ROLE_FG]=$fg
H[$ROLE_BG]=$bg
H[$ROLE_SEL_FG]=$sel_fg
H[$ROLE_SEL_BG]=$sel_bg
for i in {0..19}; do
  h=${H[$i]}
  R[$i]=$((16#${h:0:2}))
  G[$i]=$((16#${h:2:2}))
  B[$i]=$((16#${h:4:2}))
  LUM[$i]=$(((R[$i] * 299 + G[$i] * 587 + B[$i] * 114) / 1000))
done
for i in {0..19}; do
  nearest_256 "${R[$i]}" "${G[$i]}" "${B[$i]}"
  C256[$i]=$near256
done
for i in {0..15}; do
  ANSI[$i]=$i
done
for i in 16 17 18 19; do
  nearest_slot "${R[$i]}" "${G[$i]}" "${B[$i]}"
  ANSI[$i]=$near_slot
done

reset() { printf '\033[0m'; }
bold() { printf '\033[1m'; }
dim() { printf '\033[2m'; }
no_bold() { printf '\033[22m'; }

fg_c() {
  local idx=$1 s
  case "$mode" in
    truecolor) printf '\033[38;2;%d;%d;%dm' "${R[$idx]}" "${G[$idx]}" "${B[$idx]}" ;;
    256) printf '\033[38;5;%dm' "${C256[$idx]}" ;;
    ansi)
      s=${ANSI[$idx]}
      if [ "$s" -lt 8 ]; then
        printf '\033[3%dm' "$s"
      else
        printf '\033[9%dm' "$((s - 8))"
      fi
      ;;
  esac
}

bg_c() {
  local idx=$1 s
  case "$mode" in
    truecolor) printf '\033[48;2;%d;%d;%dm' "${R[$idx]}" "${G[$idx]}" "${B[$idx]}" ;;
    256) printf '\033[48;5;%dm' "${C256[$idx]}" ;;
    ansi)
      s=${ANSI[$idx]}
      if [ "$s" -lt 8 ]; then
        printf '\033[4%dm' "$s"
      else
        printf '\033[%dm' "$((100 + s - 8))"
      fi
      ;;
  esac
}

contrast_on() {
  local idx=$1
  if [ "${LUM[$idx]}" -gt 140 ]; then
    case "$mode" in
      truecolor) printf '\033[38;2;0;0;0m' ;;
      256) printf '\033[38;5;16m' ;;
      ansi) printf '\033[1;30m' ;;
    esac
  else
    case "$mode" in
      truecolor) printf '\033[38;2;255;255;255m' ;;
      256) printf '\033[38;5;231m' ;;
      ansi) printf '\033[1;97m' ;;
    esac
  fi
}

paint_fg() {
  local idx=$1 attr=${2:-}
  reset
  bg_c "$ROLE_BG"
  fg_c "$idx"
  case "$attr" in
    bold) bold ;;
    dim) dim ;;
  esac
}

repeat_char() {
  local ch=$1 n=$2 i=0
  while [ "$i" -lt "$n" ]; do
    printf '%s' "$ch"
    i=$((i + 1))
  done
}

fit_text() {
  local text=$1 max=$2 keep
  if [ "${#text}" -le "$max" ]; then
    FIT=$text
  elif [ "$max" -gt 3 ]; then
    keep=$((max - 3))
    FIT="...${text:$((${#text} - keep))}"
  else
    FIT=$text
  fi
}

render_banner() {
  local title='terminal palette'
  local meta="$variant / $mode"
  local gap
  printf '  '
  bg_c 4
  contrast_on 4
  if [ "$((${#title} + ${#meta} + 4))" -le "$W" ]; then
    bold
    printf ' %s' "$title"
    no_bold
    gap=$((W - ${#title} - ${#meta} - 2))
    repeat_char ' ' "$gap"
    printf '%s ' "$meta"
  else
    bold
    printf ' %s' "$title"
    no_bold
    gap=$((W - ${#title} - 2))
    [ "$gap" -ge 0 ] || gap=0
    repeat_char ' ' "$gap"
    printf ' '
  fi
  reset
  printf '\n'
  if [ "$((${#title} + ${#meta} + 4))" -gt "$W" ]; then
    printf '  '
    dim
    printf '%s' "$meta"
    reset
    printf '\n'
  fi
}

render_source() {
  local label='source  ' max
  max=$((W - ${#label}))
  fit_text "$display_source" "$max"
  printf '  '
  dim
  printf '%s' "$label"
  reset
  printf '%s\n' "$FIT"
}

panel_top() {
  local inner=$((W - 2)) label=' preview '
  local fill=$((inner - 1 - ${#label}))
  printf '  '
  fg_c 4
  printf '╭─%s' "$label"
  repeat_char '─' "$fill"
  printf '╮'
  reset
  printf '\n'
}

panel_bottom() {
  printf '  '
  fg_c 4
  printf '╰'
  repeat_char '─' "$((W - 2))"
  printf '╯'
  reset
  printf '\n'
}

panel_begin() {
  printf '  '
  fg_c 4
  printf '│'
  paint_fg "$ROLE_FG"
  printf ' '
}

panel_end() {
  local pad=$1
  [ "$pad" -ge 0 ] || pad=0
  paint_fg "$ROLE_FG"
  repeat_char ' ' "$pad"
  reset
  fg_c 4
  printf '│'
  reset
  printf '\n'
}

render_preview() {
  local inner=$((W - 2))
  panel_top
  panel_begin
  paint_fg 4 bold
  printf 'neg@trantor'
  paint_fg 15
  printf '  ~/.local/src/nix'
  paint_fg 2
  printf '  main'
  paint_fg 3
  printf ' *'
  paint_fg 7
  repeat_char ' ' $((inner - 43))
  printf '12:42'
  panel_end 1
  panel_begin
  paint_fg 2 bold
  printf '❯'
  paint_fg 6 bold
  printf ' git'
  paint_fg 15
  printf ' status --short'
  panel_end $((inner - 21))
  panel_begin
  paint_fg 3 bold
  printf ' M'
  paint_fg 15
  printf ' modules/user/shell.nix'
  panel_end $((inner - 26))
  panel_begin
  paint_fg 2 bold
  printf ' A'
  paint_fg 15
  printf ' notes/todo.md'
  panel_end $((inner - 17))
  panel_begin
  paint_fg 2 bold
  printf ' ✓'
  paint_fg 7
  printf ' 2 files changed'
  panel_end $((inner - 19))
  panel_bottom
}

render_palette() {
  local per_row=$((W / 9))
  local start end i
  [ "$per_row" -le 8 ] || per_row=8
  [ "$per_row" -ge 1 ] || per_row=1
  printf '  '
  fg_c 4
  bold
  printf 'ANSI palette'
  no_bold
  reset
  printf '\n'
  start=0
  while [ "$start" -lt 16 ]; do
    end=$((start + per_row))
    [ "$end" -le 16 ] || end=16
    printf '  '
    i=$start
    while [ "$i" -lt "$end" ]; do
      if [ "$i" -gt "$start" ]; then
        printf ' '
      fi
      bg_c "$i"
      contrast_on "$i"
      bold
      if [ "$i" -lt 10 ]; then
        printf '   %s    ' "$i"
      else
        printf '   %s   ' "$i"
      fi
      no_bold
      reset
      i=$((i + 1))
    done
    printf '\n'
    printf '  '
    fg_c 7
    i=$start
    while [ "$i" -lt "$end" ]; do
      if [ "$i" -gt "$start" ]; then
        printf ' '
      fi
      printf ' #%s' "${H[$i]}"
      i=$((i + 1))
    done
    reset
    printf '\n'
    start=$end
  done
}

print_pill() {
  local label=$1 idx=$2 pad
  pad=$((12 - ${#label}))
  dim
  printf '%s' "$label"
  repeat_char ' ' "$pad"
  reset
  bg_c "$idx"
  contrast_on "$idx"
  printf '  #%s  ' "${H[$idx]}"
  reset
}

render_pills() {
  if [ "$W" -ge 50 ]; then
    printf '  '
    print_pill 'foreground' "$ROLE_FG"
    printf '    '
    print_pill 'background' "$ROLE_BG"
    printf '\n  '
    print_pill 'select fg' "$ROLE_SEL_FG"
    printf '    '
    print_pill 'select bg' "$ROLE_SEL_BG"
    printf '\n'
  else
    printf '  '
    print_pill 'foreground' "$ROLE_FG"
    printf '\n  '
    print_pill 'background' "$ROLE_BG"
    printf '\n  '
    print_pill 'select fg' "$ROLE_SEL_FG"
    printf '\n  '
    print_pill 'select bg' "$ROLE_SEL_BG"
    printf '\n'
  fi
}

render_blend() {
  local stops=(1 3 2 6 4 5 1)
  local n=${#stops[@]}
  local barw=$((W - 7))
  local x total pos seg frac s1 s2 s r1 r2 g1 g2 b1 b2 r g b
  [ "$barw" -ge 10 ] || return 0
  printf '  '
  dim
  printf 'blend  '
  reset
  total=$((barw - 1))
  for ((x = 0; x < barw; x++)); do
    if [ "$x" -eq "$total" ]; then
      seg=$((n - 2))
      frac=1000
    else
      pos=$((x * (n - 1) * 1000 / total))
      seg=$((pos / 1000))
      if [ "$seg" -ge $((n - 1)) ]; then
        seg=$((n - 2))
      fi
      frac=$((pos - seg * 1000))
    fi
    s1=${stops[$seg]}
    s2=${stops[$((seg + 1))]}
    r1=${R[$s1]}
    r2=${R[$s2]}
    g1=${G[$s1]}
    g2=${G[$s2]}
    b1=${B[$s1]}
    b2=${B[$s2]}
    r=$((r1 + (r2 - r1) * frac / 1000))
    g=$((g1 + (g2 - g1) * frac / 1000))
    b=$((b1 + (b2 - b1) * frac / 1000))
    case "$mode" in
      truecolor)
        printf '\033[48;2;%d;%d;%dm ' "$r" "$g" "$b"
        ;;
      256)
        nearest_256 "$r" "$g" "$b"
        printf '\033[48;5;%dm ' "$near256"
        ;;
      ansi)
        nearest_slot "$r" "$g" "$b"
        s=$near_slot
        if [ "$s" -lt 8 ]; then
          printf '\033[4%dm ' "$s"
        else
          printf '\033[%dm ' "$((100 + s - 8))"
        fi
        ;;
    esac
  done
  reset
  printf '\n'
}

render_styled() {
  render_banner
  render_source
  printf '\n'
  render_preview
  printf '\n'
  render_palette
  printf '\n'
  render_pills
  printf '\n'
  render_blend
}

render_plain() {
  local per_row start end i max
  printf 'terminal palette (%s / plain)\n' "$variant"
  max=$((W - 8))
  fit_text "$display_source" "$max"
  printf 'source  %s\n\n' "$FIT"
  printf 'ANSI palette\n'
  per_row=$(((W + 2) / 13))
  [ "$per_row" -le 4 ] || per_row=4
  [ "$per_row" -ge 1 ] || per_row=1
  start=0
  while [ "$start" -lt 16 ]; do
    end=$((start + per_row))
    [ "$end" -le 16 ] || end=16
    printf '  '
    i=$start
    while [ "$i" -lt "$end" ]; do
      if [ "$i" -gt "$start" ]; then
        printf '  '
      fi
      printf '%2d  #%s' "$i" "${H[$i]}"
      i=$((i + 1))
    done
    printf '\n'
    start=$end
  done
  printf '\nforeground  #%s\n' "${H[$ROLE_FG]}"
  printf 'background  #%s\n' "${H[$ROLE_BG]}"
  printf 'select fg   #%s\n' "${H[$ROLE_SEL_FG]}"
  printf 'select bg   #%s\n' "${H[$ROLE_SEL_BG]}"
}

if [ "$mode" = plain ]; then
  render_plain
else
  render_styled
fi
