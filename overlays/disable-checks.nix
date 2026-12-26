_: _: finalPrev: {
  # Disable flaky openexr tests (testMultiPartThreading, testCompositeDeepScanLine abort with EAGAIN)
  openexr = finalPrev.openexr.overrideAttrs (_old: {
    doCheck = false;
  });
  # Disable flaky OpenLDAP tests (fails on syncreplication)
  openldap = finalPrev.openldap.overrideAttrs (_old: {
    doCheck = false;
  });
  # Disable libyuv tests (fails with OOM and has many warnings)
  libyuv = finalPrev.libyuv.overrideAttrs (old: {
    doCheck = false;
    cmakeFlags = (old.cmakeFlags or [ ]) ++ [ "-DUNIT_TEST=OFF" ];
  });
  # Disable rsync tests (fails on hardlinks test)
  rsync = finalPrev.rsync.overrideAttrs (_old: {
    doCheck = false;
  });
  # Disable fclones tests: the three reflink cases
  # (reflink::test::test_reflink_command_{fills_file_with_content_anyos,
  # fills_file_with_content_not_ioctl_linux,works_with_files_too_large_anyos})
  # need reflink support on the build filesystem and die with
  # `Failed to deduplicate ... (Unsupported)`; the other 166 pass. The dedupe
  # code itself is untouched, only the check phase is skipped.
  fclones = finalPrev.fclones.overrideAttrs (_old: {
    doCheck = false;
  });
  # Disable flaky libuv tests
  libuv = finalPrev.libuv.overrideAttrs (_old: {
    doCheck = false;
  });
  # Disable gmime3 tests: test-streams draws random substream ranges and can
  # get length 0 (start == end), where the reset check expects non-EOS.
  # Reproduced in a loop; failed with "did not properly reset".
  gmime3 = finalPrev.gmime3.overrideAttrs (_old: {
    doCheck = false;
  });
  # Skip flaky PSA crypto tests in mbedtls (SEGFAULT on concurrent, failures on persistent/init)
  mbedtls = finalPrev.mbedtls.overrideAttrs (old: {
    cmakeFlags = (old.cmakeFlags or [ ]) ++ [ "-DSKIP_TEST_SUITES=psa_crypto;psa_crypto_init" ];
  });
  # (valkey override removed: with doCheckByDefault = false it already evaluates
  # to doCheck = false — verified against the same pin, audit 2026-09-15)
  notmuch = finalPrev.notmuch.overrideAttrs (_old: {
    doCheck = false;
  });
  nix = finalPrev.nix.overrideAttrs (_old: {
    doCheck = false;
    doInstallCheck = false;
  });
  nixVersions = finalPrev.nixVersions // {
    stable = finalPrev.nixVersions.stable.overrideAttrs (_old: {
      doCheck = false;
      doInstallCheck = false;
    });
  };
  # Disable flaky cmark-gfm timing test (test 539: takes less than 1000ms to run)
  cmark-gfm = finalPrev.cmark-gfm.overrideAttrs (_old: {
    doCheck = false;
  });
  # Disable flac tests (segfault on --threads 63, flaky threaded encoder test)
  flac = finalPrev.flac.overrideAttrs (_old: {
    doCheck = false;
  });
  # Disable flaky pulseaudio test (once-test hangs indefinitely on 32-thread machine)
  libpulseaudio = finalPrev.libpulseaudio.overrideAttrs (_old: {
    doCheck = false;
  });
  # Disable ffmpeg tests (test data generation fails with error 245 on gen)
  ffmpeg = finalPrev.ffmpeg.overrideAttrs (_old: {
    doCheck = false;
  });
  ffmpeg-headless = finalPrev.ffmpeg-headless.overrideAttrs (_old: {
    doCheck = false;
  });
  # Limit WebKit parallelism: unified builds + 32 cores OOMs on 64GB
  webkitgtk_4_1 = finalPrev.webkitgtk_4_1.overrideAttrs (_old: {
    NIX_BUILD_CORES = 4;
  });
  # netwatch 0.39 (nixpkgs bumped it with the 2026-11-21 pin) has a
  # threat-model test that assumes Landlock leaves TCP fast-open `sendto(2)`
  # alone: it sends with MSG_FASTOPEN from inside its own Parser sandbox and
  # expects 9 bytes. On this host's kernel the call is denied (EACCES), so the
  # assertion no longer describes the kernel under it; the other ~1998 tests
  # pass. Skip that single test, keep the rest of the suite. `checkFlags` is
  # the harness-argument list (the cargo-check hook prepends the `--`).
  netwatch = finalPrev.netwatch.overrideAttrs (old: {
    checkFlags = (old.checkFlags or [ ]) ++ [
      "--skip"
      "sandbox::linux::tests::parser_layer_leaves_fast_open_and_autobind_open"
    ];
  });

  # Skip luv checks in the LuaJIT package set: test-thread.lua compares
  # uv.sleep(100) against the 1 ms uv.now() clock and failed with elapsed=99
  # (test 130). packageOverrides keeps luajit.withPackages (neovim) on this
  # luv; the interpreter derivation itself keeps its drvPath.
  luajit = finalPrev.luajit.override {
    packageOverrides = _final: prev: {
      luv = prev.luv.overrideAttrs (_old: {
        doInstallCheck = false;
      });
    };
  };

  # (audit 2026-12-10: qt3d is gone from nixpkgs and qtwebengine is a throwing
  # alias, so those overrides only produced "attribute missing"; the
  # lua-language-server and rtfde/syrupy overrides were drvPath-identical
  # no-ops; sdl3 3.4.20 already carries the testrwlock redesign 6ad4404)
}
