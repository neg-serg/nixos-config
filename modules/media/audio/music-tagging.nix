##
# Module: media/audio/music-tagging
# Purpose: keep the music tagging/embedding toolchain working: the wrappers run
#          on a nix python (GC-rooted) with the music-AI venv on PYTHONPATH, so
#          a nix-collect-garbage run cannot break them the way dangling venv
#          symlinks did. With autoIndex.enable, a weekly user timer also keeps
#          the MERT similarity
#          index fresh without a manual hours-long pass.
# Key options: features.media.audio.musicTagging.*
# Dependencies: the music-AI venv tree on /zero (python3.12 site-packages) for
#               music-embed/tags/describe; music-index/music-similar are Rust.
{
  lib,
  config,
  pkgs,
  inputs,
  ...
}:
let
  cfg = config.features.media.audio.musicTagging;
  enabled = config.lib.neg.enabled "media.audio.musicTagging";
  user = config.lib.neg.mainUser;
  autoIndex = cfg.autoIndex;
  onDemand = config.lib.neg.onDemand pkgs;
  # Per-user unit constructor (lib/systemd-user.nix, see modules/AGENTS.md).
  systemdUser = config.lib.neg.systemdUser;

  # music-index comes from rust-pkgs/music-index-tools as
  # `pkgs.neg.music-index-tools`. It shells out to the `music-embed` wrapper for
  # embeddings, so the unit can address the store path directly; the deployed
  # ~/.local/bin copy is gone.
  #
  # --quiet keeps one progress line per 25 tracks out of the journal; the run
  # summary and failures still land there. --threads 4 trades ~1.8x per-clip
  # speed for keeping most cores free for interactive work (2.05 vs 1.14 s per
  # clip against the 16-thread default); Nice and
  # idle IO below deprioritize what is left.
  # The refresh chain lives in github:neg-serg/music-stack with the rest of
  # the music-AI operations. The input is pinned, so this is already a store
  # path; the host keeps no copy of the script.
  refreshScript = "${inputs.music-stack.outPath}/scripts/music-refresh.sh";
  indexArgs =
    "--quiet --threads 4"
    + lib.optionalString (autoIndex.limit > 0) " --limit ${toString autoIndex.limit}"
    + lib.optionalString (autoIndex.extraArgs != [ ]) " ${lib.escapeShellArgs autoIndex.extraArgs}";
  # A bounded music-describe pass belongs to the refresh chain; without it the
  # timer only embeds and never spends minutes per track on descriptions. A file
  # the stack cannot describe is recorded in ~/.cache/music-describe/tags.failed.jsonl
  # and skipped on later passes, so one bad track no longer fails the step and
  # makes Restart=on-failure rerun the whole chain every RestartSec (2026-11-22).
  # An answer the parser cannot turn into tags lands there too, so a prose answer
  # cannot hide its track behind a cache row that will never be healed.
  # samples/ is excluded by the script — they are not tracks.
  describeArgs = lib.optionalString (
    autoIndex.describeLimit > 0
  ) " --describe-limit ${toString autoIndex.describeLimit}";
  useRefreshChain = autoIndex.tagsAndPlaylists || autoIndex.describeLimit > 0;
in
{
  config = lib.mkMerge [
    (lib.mkIf enabled {
      # The wrappers exec this interpreter and add the venv's site-packages via
      # PYTHONPATH (modules/user/nix-maid/cli/local-bin/bin/music-*, audio-analysis). Being part
      # of the system closure is the point: the path is rooted, so GC leaves it
      # alone — unlike the store paths the venvs themselves symlink to.
      environment.systemPackages = [
        # Hold the venv interpreter in the closure *without* exporting its
        # bin/: a plain `pkgs.python312` profile entry also links bin/python3
        # and bin/pydoc, which collided with every python3.14 env in
        # environment.systemPackages on each build. writeTextDir keeps the
        # store path referenced, so GC still keeps it.
        (pkgs.writeTextDir "share/music-ai/python-interpreter" "${pkgs.python312}")
        # Writes MOOD/GENRE into the files for `just music-apply-tags`
        # (FLAC/Ogg/Opus/MP3/WAV/M4A through one code path, no Python).
        pkgs.neg.music-apply-tags # write ML mood/style tags into audio files (dry run by default)
        # Builds/queries the MERT similarity index. Embeddings still come from
        # the Python `music-embed` (torch); the index, cache and ranking are Rust.
        pkgs.neg.music-index-tools # music-index / music-similar (index math, npy, ranking)
        (onDemand {
          name = "audiocpp_cli";
          attr = "audio-cpp";
        }) # ggml audio runtime: Audio Flamingo Next on Vulkan (only 8B path fitting the GPU)
      ];

      # Model cache for CLAP/MERT and the MTG tagger's EffNet/head models:
      # created at activation so the first run does not have to (and so they
      # are not owned by root when it happens).
      systemd.tmpfiles.rules = [
        "d ${cfg.hfHome} 0775 ${user} ${user} -"
        "d ${cfg.mtgModels} 0775 ${user} ${user} -"
      ];
    })

    # Opt-in weekly refresh (autoIndex): re-runs the indexer, which skips files
    # whose cache key still matches, so only new/changed albums are embedded
    # after the first pass.
    (lib.mkIf (enabled && autoIndex.enable) {
      systemd.user.services.music-index = systemdUser.mkUserService {
        presets = [
          "oneshot"
          "restartOnFailure"
        ];
        description = "Refresh the MERT similarity index incrementally";
        # Safety net against a deterministic failure looping the whole chain:
        # a run lasts ~1 h, so three starts inside six hours pass and the fourth
        # is refused until the window closes (the weekly timer fires far outside
        # it). Without this, one bad file restarted the chain every RestartSec
        # for the rest of the session (2026-11-22: 13 runs in a day).
        unitConfig = {
          StartLimitIntervalSec = "6h";
          StartLimitBurst = 3;
        };
        # The refresh chain resolves `music-index` through PATH when it is not
        # in ~/.local/bin any more (the Rust binary lives in the store); the
        # binary shells out to ffprobe for each new track, and the timer's PATH
        # carries no media tools.
        path = [
          pkgs.neg.music-index-tools # music-index / music-similar (index math, npy, ranking)
          pkgs.ffmpeg # ffprobe: stream metadata for the index
        ];
        serviceConfig = {
          # The binary defaults to the packaged model; keep the configured one in
          # reach (the deleted wrapper exported MUSIC_EMBED_MODEL too).
          Environment = "MUSIC_EMBED_MODEL=${cfg.embedModel}";
          ExecStart =
            if useRefreshChain then
              # The chain refreshes index -> tags -> describe -> playlists;
              # each step is incremental, so an unchanged library costs
              # seconds.
              "${pkgs.bash}/bin/bash ${refreshScript} --index-args '${indexArgs}'${describeArgs}"
            else
              "${pkgs.neg.music-index-tools}/bin/music-index ${indexArgs}";
          # A cold pass over the whole library is hours (12h covers the measured
          # ~6h at the default thread count, ~1.8x that with --threads 4); warm
          # runs finish in minutes. The cap is not fatal: the per-file cache
          # lets the restart resume instead of re-embedding everything.
          #
          # Type=simple, not the preset's oneshot: switch-to-configuration
          # starts changed units with `systemctl start`, and for a oneshot that
          # waits for the whole run — a switch touching this unit then hangs for
          # hours (2026-11-10: the activation blocked for 34 minutes on the
          # refresh). simple returns at exec; RuntimeMaxSec keeps the cap the
          # oneshot's TimeoutStartSec used to give the run itself.
          Type = "simple";
          RuntimeMaxSec = "12h";
          # The restartOnFailure preset supplies Restart=on-failure; retry while
          # the machine is up so a flaky 04:00 run (network down, interrupted
          # model fetch) does not postpone the refresh a whole week.
          RestartSec = "15min";
          # Background refresh: yield CPU and disk to interactive work.
          Nice = 10;
          IOSchedulingClass = "idle";
          # A crashing inference leaves a ~1.6 GiB gpucore.* file behind (the
          # ROCm fault on 2026-10-12 did); a timer must never do that.
          LimitCORE = 0;
        };
      };

      systemd.user.timers.music-index = {
        description = "Timer: refresh the music similarity index weekly";
        wantedBy = [ "timers.target" ];
        timerConfig = {
          OnCalendar = autoIndex.onCalendar;
          # Catch up a Sunday missed while the machine was off; the run is
          # incremental.
          Persistent = true;
          Unit = "music-index.service";
        };
      };
    })
  ];
}
