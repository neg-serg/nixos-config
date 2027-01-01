
_exists rg && {
    local rg_options=(
        --max-columns=0
        --max-columns-preview
        --glob="'!*.git*'"
        --glob="'!*.obsidian'"
        --colors=match:fg:25
        --colors=match:style:underline
        --colors=line:fg:cyan
        --colors=line:style:bold
        --colors=path:fg:249
        --colors=path:style:bold
        --smart-case
        --hidden
    )
    alias -g RG="rg $rg_options"
    alias -g zrg="rg $rg_options -z"
}

_exists sudo && {
    local sudo_list=(chmod chown modprobe umount)
    local logind_sudo_list=(reboot halt poweroff)
    for c in ${sudo_list[@]}; {_exists "$c" && alias "$c=sudo $c"}
}
_exists journalctl && journalctl() {command journalctl "${@:--b}";}

# Run any command through the local SOCKS5 proxy (nh os switch, nix build,
# git over https, curl/yt-dlp...). Thin wrapper over `proxy run <cmd...>`.
_exists proxy && xp() { proxy run "$@"; }
_exists proxy && nxp() { xp nix "$@"; } # nix through the proxy: nxp build .#x / nxp eval .#x
# Completion for the two proxy wrappers. `xp`'s first argument is the command to
# run, which is exactly what the shell's precommand completer does; `nxp` has
# `nix` baked in, so its completer restores the full word list and lets the
# normal dispatch complete nix's own arguments. Without this both only complete
# file names.
if (( $+functions[compdef] )); then
    (( $+functions[xp] )) && compdef _precommand xp
    _nxp_complete() { words=(nix "${words[2,-1]}"); (( CURRENT++ )); _normal }
    (( $+functions[nxp] )) && compdef _nxp_complete nxp
fi
# yazi with a returning cwd: `q` drops the shell in the last visited directory,
# `Q` leaves it where it was. The binary itself is still `yazi`/`ya`.
_exists yazi && y() {
    local cwd_file
    cwd_file=$(mktemp "${TMPDIR:-/tmp}/yazi-cwd.XXXXXX") || return 1
    command yazi --cwd-file "$cwd_file" "$@"
    if [[ -s $cwd_file ]]; then
        builtin cd -- "$(<$cwd_file)" || true
    fi
    command rm -f -- "$cwd_file"
}

_exists mpc && {
    cdm(){
        dirname="$XDG_MUSIC_DIR/$(dirname "$(mpc -f '%file%'|head -1)")"
        cd "$dirname"
    }
}

if [[ -e /etc/NIXOS ]]; then
    # nvd/dix: diff closures: https://discourse.nixos.org/t/nvd-simple-nix-nixos-version-diff-tool/12397/3
    hash -d nix-now="/run/current-system"
    hash -d nix-boot="/nix/var/nix/profiles/system"
    _exists nixos-rebuild && {
        unalias nixos-rebuild 2>/dev/null
    }
    q(){ nix shell 'nixpkgs#'$1 }
fi

_exists lazytail && {
    alias lt=lazytail # TUI log viewer (sources from ~/.config/lazytail/config.yaml)
    ltc(){ lazytail -n "$@" } # cmd | ltc NAME  ->  ~/.config/lazytail/data/NAME.log (tee-like)
}
# Colour wrappers for the tools that print plain text and never need a terminal
# (df, du, free, lsblk, ip, ss, ping, traceroute, dig, mount, dmesg, ps, lsof,
# sensors, lspci, smartctl, uptime, env, find, tar, diff, nmap, iptables,
# systemd-analyze). The command list lives in the tint package (builtin table)
# plus ~/.config/tint/config.toml, so the wrappers are generated here instead of
# being a second copy in this file. Pager/progress/tty tools (nix, cargo,
# python, docker, kubectl, journalctl, ...) are deliberately not wrapped; use
# `cmd | tint -r NAME`. tint execs the
# command when stdout is not a tty, so a pipe pays one exec and keeps its exit
# code; lines that a tool already coloured are passed through untouched.
_exists tint && eval "$(tint --shell zsh)"
_exists zsnap && eval "$(zsnap init zsh)" # ZFS snapshot snap/snap-find wrappers from Rust zsnap

# `git` under tint: its transport and pack commands are the ones that print a
# plain progress ladder, and git draws that ladder only on a terminal (`git push
# | cat` loses it entirely). Under `tint --pty` git really sees a terminal, tint
# relays the ladder and colours it, and the exit code stays git's.
#
# Everything else stays on git: status, diff and log already colour themselves,
# and they own a pager or an editor that a relay would only get in the way of.
# Pipes and redirects go straight to git as well, or `git log | grep` would
# suddenly receive pager output.
#
# A function, not an alias: the command word stays `git`, so zsh and carapace
# keep completing subcommands, refs and paths. Aliases that expand to git
# (`gp = git push`) keep their completion for the same reason.
if _exists tint; then
  git() {
    emulate -L zsh
    local sub=
    local -i i=1
    # Skip the global options that take a value, so `git -C repo push` and
    # `git -c k=v fetch` are recognised as the commands they are.
    while (( i <= $# )); do
      case $argv[i] in
        -c|-C|--git-dir|--work-tree|--namespace|--config-env|--super-prefix) (( i += 2 )) ;;
        --*) (( i += 1 )) ;;
        *) sub=$argv[i]; break ;;
      esac
    done
    case $sub in
      (push|fetch|pull|clone|ls-remote|remote|submodule|gc|repack|fsck|prune|checkout|switch|restore|reset)
        if [[ -t 1 && -t 2 ]]; then
          command tint --pty -r generic -- git "$@"
          return
        fi
        ;;
    esac
    command git "$@"
  }
fi

# vim: ft=zsh:nowrap
