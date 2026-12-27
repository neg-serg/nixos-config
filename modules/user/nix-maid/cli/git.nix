{
  pkgs,
  lib,
  config,
  neg,
  ...
}:
let
  gitSettings = {
    user = {
      name = "Sergey Miroshnichenko";
      email = "serg.zorg@gmail.com";
    };
    commit.verbose = true;
    log.decorate = "short";
    fetch = {
      shallow = true;
      prune = true;
      pruneTags = true;
    };
    clone.filter = "blob:none";
    init.defaultBranch = "main";
    include.path = "config.local";
    core = {
      pager = "delta";
      whitespace = "trailing-space,cr-at-eol";
      excludesfile = "~/.config/git/ignore"; # Hardcoded path
      editor = "nvim";
      untrackedCache = true;
      sshCommand = "ssh -i ~/.ssh/id_ecdsa";
    };
    color = {
      grep = "auto";
      showbranch = "auto";
      ui = "auto";
      status = {
        added = 29;
        branch = 62;
        changed = "31 bold";
        header = 23;
        localBranch = 24;
        remoteBranch = 25;
        nobranch = 197;
        untracked = 235;
      };
      branch = {
        current = 67;
        local = "18 bold";
        remote = 25;
      };
      diff = {
        old = 126;
        new = 24;
        plain = 7;
        meta = 25;
        frag = 67;
        func = 68;
        commit = 4;
        whitespace = 54;
        colorMoved = "default";
      };
    };
    delta = {
      inspect-raw-lines = true;
      light = false;
      line-numbers-left-format = "";
      line-numbers-right-format = "│ ";
      navigate = false;
      side-by-side = false;
      syntax-theme = "base16-256";
      true-color = "auto";
      minus-emph-style = "\"#781f34 bold #000000\"";
      minus-style = "\"#781f34 #000000\"";
      whitespace-error-style = "22 reverse";
      plus-emph-style = "\"#357B63 bold #000000\"";
      plus-style = "\"#017978 #000000\"";
      zero-style = "\"#c6c6c6\"";
      decorations = {
        commit-decoration-style = "bold yellow box ul";
        file-decoration-style = "none";
        file-style = "bold yellow ul";
      };
    };
    man.viewer = "nvimpager -p";
    receive.denyCurrentBranch = "ignore";
    github.user = "neg-serg";
    diff = {
      tool = "nwim";
      algorithm = "patience";
      colorMoved = "default";
    };
    blame = {
      coloring = "repeatedLines";
      markIgnoredLines = true;
      markUnblamables = true;
    };
    alias = {
      ap = "add --patch";
      assume = "update-index --assume-unchanged";
      unassume = "update-index --no-assume-unchanged";
      assumed = "!git ls-files -v | grep ^h | cut -c 3-";
      dts = "!delta --side-by-side --color-only";
      hub = "!gh";
      patch = "!git --no-pager diff --no-color";
      pick = "log -p -G";
      push-new = "!git push -u origin \"$(git branch | grep '^* ' | cut -f2- -d' ')\"";
      root = "rev-parse --show-toplevel";
      subpull = "submodule foreach git pull";
      grbi = "!GIT_SEQUENCE_EDITOR=true git rebase -i";
      undo = "reset --soft @~";
    };
    interactive.diffFilter = "delta --color-only";
    filter.lfs = {
      required = true;
      clean = "git-lfs clean -- %f";
      smudge = "git-lfs smudge -- %f";
      process = "git-lfs filter-process";
    };
    push.autoSetupRemote = true; # auto-set upstream for branches without tracking (e.g. fresh main)
    push.default = "simple";
    pull.rebase = true;
    rebase = {
      autoStash = true;
      autosquash = true;
    };
    url = {
      "git@github.com:".insteadOf = "https://github.com/";
      "https://aur.archlinux.org/".insteadOf = "aur:";
      "ssh://aur@aur.archlinux.org/".pushInsteadOf = "aur:";
      "https://codeberg.org/".insteadOf = "codeberg:";
      "ssh://git@codeberg.org/".pushInsteadOf = "codeberg:";
    };
    rerere = {
      enabled = true;
      autoupdate = true;
    };
    merge = {
      tool = "nvimdiff";
      conflictStyle = "zdiff3";
    };
    mergetool = {
      prompt = true;
      nwim.cmd = "nvim -d $LOCAL $BASE $REMOTE $MERGED -c 'wincmd J | wincmd ='";
      delta = {
        cmd = ''delta --merge-base "$BASE" "$LOCAL" "$REMOTE" > "$MERGED"'';
        trustExitCode = false;
      };
      nvimdiff = {
        keepBackup = true;
        cmd = ''nvim -d "$LOCAL" "$MERGED" "$REMOTE"'';
        trustExitCode = true;
      };
    };
    credential.helper = "!${pkgs.pass-git-helper}/bin/pass-git-helper --file ~/.config/git/pass.yml"; # Git credential helper interfacing with pass, the standard...
    difftool.nwim.cmd = "nvim -d $LOCAL $REMOTE";
  };
in
{
  config = neg.mkHomeFiles {
    ".config/git/config" = {
      text = lib.generators.toGitINI gitSettings;
    };
    ".config/git/ignore" = {
      source = config.lib.neg.live "files/git/ignore";
    };
  };
}
