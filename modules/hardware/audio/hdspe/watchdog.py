"""Auto-heal RME HDSPe IRQ/DMA stalls that happen during active playback.

A recovery needs two consecutive diag.py stall verdicts ~1 s apart with playback
PCM in RUNNING state, so an idle/suspended card is never reset. Auto recoveries
are spaced by MIN_GAP_S and capped by MAX_PER_WINDOW per WINDOW_S; `--force`
bypasses detection and cooldown for a manual test run. Root work runs through
the fixed oneshot unit hdspe-reset-card.service (polkit start-only grant).
"""

import argparse
import json
import os
import socket
import subprocess
import sys
import time
from pathlib import Path

STALL_VERDICTS = frozenset({"FAULT_DMA_ENGINE", "FAULT_IRQ", "FAULT_HW_PTR"})
MIN_GAP_S = 60
WINDOW_S = 1800
MAX_PER_WINDOW = 3

# Same stop/start sets as hdspe/reset-dma.sh: camilladsp-route first so it cannot
# respawn CamillaDSP mid-reset, and camilladsp-route last on the way back up.
USER_STOP = [
    "camilladsp-route.service",
    "camilladsp.service",
    "pipewire.socket",
    "pipewire-pulse.socket",
    "pipewire.service",
    "pipewire-pulse.service",
    "wireplumber.service",
]
USER_START = [
    "pipewire.socket",
    "pipewire-pulse.socket",
    "wireplumber.service",
    "pipewire.service",
    "pipewire-pulse.service",
    "camilladsp-route.service",
]


def is_stall(m):
    return (
        m is not None
        and m.get("state") == "RUNNING"
        and m.get("verdict") in STALL_VERDICTS
    )


def cooldown_check(
    history, now, min_gap=MIN_GAP_S, window=WINDOW_S, max_count=MAX_PER_WINDOW
):
    recent = [t for t in history if 0 <= now - t < window]
    if recent and now - max(recent) < min_gap:
        return False, recent, "last recovery less than %d s ago" % min_gap
    if len(recent) >= max_count:
        return (
            False,
            recent,
            "%d recoveries inside %d s window" % (len(recent), window),
        )
    return True, recent, "ok"


def mpd_quote(s):
    if "\n" in s or "\r" in s:
        raise ValueError("newline in MPD argument")
    return '"' + s.replace("\\", "\\\\").replace('"', '\\"') + '"'


def _mpd_read_reply(f):
    lines = []
    while True:
        raw = f.readline(4096)
        if not raw:
            raise ConnectionError("MPD closed connection")
        line = raw.decode("utf-8", errors="replace").rstrip("\n")
        if line.startswith("ACK"):
            raise RuntimeError("MPD command returned ACK")
        if line == "OK" or line.startswith("OK "):
            return lines
        lines.append(line)


def mpd_query(cmds, host="127.0.0.1", port=6601, password=None, timeout=2.0):
    with socket.create_connection((host, port), timeout=timeout) as sock:
        sock.settimeout(timeout)
        f = sock.makefile("rb")
        banner = f.readline(4096)
        if not banner.startswith(b"OK MPD"):
            raise ConnectionError("unexpected MPD banner")
        if password is not None:
            sock.sendall(("password " + mpd_quote(password) + "\n").encode())
            _mpd_read_reply(f)
        out = []
        for cmd in cmds:
            sock.sendall((cmd + "\n").encode())
            out.append(_mpd_read_reply(f))
        return out


def mpd_state_and_play(password_file, do_play=False, retries=1):
    pw_path = Path(password_file)
    if not pw_path.is_file():
        return None
    password = pw_path.read_text().strip()
    for attempt in range(retries):
        try:
            state_lines = mpd_query(["status"], password=password)[0]
            state = None
            for line in state_lines:
                if line.startswith("state: "):
                    state = line.split(": ", 1)[1].strip()
                    break
            if do_play and state is not None and state != "play":
                mpd_query(["play"], password=password)
                state_lines = mpd_query(["status"], password=password)[0]
                for line in state_lines:
                    if line.startswith("state: "):
                        state = line.split(": ", 1)[1].strip()
                        break
            return state
        except (OSError, ConnectionError, RuntimeError):
            if attempt + 1 < retries:
                time.sleep(1.0)
    return None


def run_diag(diag_path):
    try:
        p = subprocess.run(
            [sys.executable, diag_path, "--window", "0.25", "--json"],
            capture_output=True,
            text=True,
            timeout=10,
        )
        return json.loads(p.stdout)
    except (OSError, ValueError, subprocess.TimeoutExpired):
        return None


def run_cmd(cmd, timeout=30):
    return subprocess.run(cmd, capture_output=True, text=True, timeout=timeout)


def run_user_user(args, timeout=30):
    return run_cmd(["systemctl", "--user", *args], timeout=timeout)


def notify(title, body):
    run_cmd(["notify-send", "-u", "normal", title, body], timeout=5)


def recover(diag_path, root_unit):
    camilla_was_active = (
        run_user_user(
            ["is-active", "--quiet", "camilladsp.service"], timeout=10
        ).returncode
        == 0
    )
    aurora_was_active = (
        run_user_user(
            ["is-active", "--quiet", "aurora-daemon.service"], timeout=10
        ).returncode
        == 0
    )
    aurora_was_playing = False
    if aurora_was_active:
        aurora_was_playing = (
            mpd_state_and_play("/run/secrets/mpd-password") == "play"
        )

    ok = True
    run_user_user(["stop", *USER_STOP], timeout=25)
    try:
        r = run_cmd(["systemctl", "start", root_unit], timeout=90)
        if r.returncode != 0:
            ok = False
            print(
                "hdspe-watchdog: root reset failed rc=%d: %s"
                % (r.returncode, r.stderr.strip()[-400:]),
                flush=True,
            )
    except subprocess.TimeoutExpired:
        ok = False
        print("hdspe-watchdog: root reset timed out", flush=True)
    finally:
        # Always bring the user graph back, even on a failed root step.
        run_user_user(["reset-failed", *USER_START], timeout=20)
        g = run_user_user(["start", *USER_START], timeout=30)
        if g.returncode != 0:
            ok = False
            print(
                "hdspe-watchdog: graph start failed: %s"
                % g.stderr.strip()[-300:],
                flush=True,
            )
        if camilla_was_active:
            run_user_user(["start", "camilladsp.service"], timeout=20)
        time.sleep(3.0)
        if aurora_was_active:
            run_user_user(["start", "aurora-daemon.service"], timeout=20)
            if aurora_was_playing:
                state = mpd_state_and_play(
                    "/run/secrets/mpd-password", do_play=True, retries=10
                )
                print(
                    "hdspe-watchdog: aurora state after recovery: %s" % state,
                    flush=True,
                )

    post = run_diag(diag_path)
    verdict = (post or {}).get("verdict", "unknown")
    print(
        "hdspe-watchdog: recovery done ok=%s post_verdict=%s"
        % (ok and not is_stall(post), verdict),
        flush=True,
    )
    try:
        notify(
            "RME HDSPe: звук восстановлен автоматически",
            "Прерывания карты восстановлены (итог: %s)." % verdict,
        )
    except OSError:
        pass
    return ok and not is_stall(post)


def self_test():
    n = 0

    def check(cond):
        nonlocal n
        assert cond
        n += 1

    check(is_stall({"state": "RUNNING", "verdict": "FAULT_IRQ"}))
    check(is_stall({"state": "RUNNING", "verdict": "FAULT_DMA_ENGINE"}))
    check(is_stall({"state": "RUNNING", "verdict": "FAULT_HW_PTR"}))
    check(not is_stall({"state": "PREPARED", "verdict": "FAULT_IRQ"}))
    check(not is_stall({"state": "SETUP", "verdict": "FAULT_DMA_ENGINE"}))
    check(not is_stall({"state": "RUNNING", "verdict": "HEALTHY"}))
    check(not is_stall({"state": "RUNNING", "verdict": "PCM_IDLE"}))
    check(not is_stall({"ok": False, "error": "no card"}))

    ok, hist, _ = cooldown_check([], 1000)
    check(ok and hist == [])
    ok, _, _ = cooldown_check([970], 1000)
    check(not ok)
    ok, hist, _ = cooldown_check([900], 1000)
    check(ok and hist == [900])
    ok, _, _ = cooldown_check([100, 700, 900], 1000)
    check(not ok)
    ok, hist, _ = cooldown_check([100, 700], 2000)
    check(ok and hist == [700])
    check(mpd_quote('ab"c\\d') == '"ab\\"c\\\\d"')
    try:
        mpd_quote("a\nb")
        check(False)
    except ValueError:
        check(True)

    print("hdspe-watchdog self-test: %d assertions passed" % n)
    return 0


def main():
    p = argparse.ArgumentParser(description="RME HDSPe stall watchdog")
    p.add_argument("--diag", required=True, help="path to diag.py")
    p.add_argument("--root-unit", default="hdspe-reset-card.service")
    p.add_argument(
        "--force",
        action="store_true",
        help="run one recovery now, ignoring detection/cooldown",
    )
    p.add_argument("--self-test", action="store_true")
    args = p.parse_args()

    if args.self_test:
        return self_test()

    if args.force:
        ok = recover(args.diag, args.root_unit)
        return 0 if ok else 1

    first = run_diag(args.diag)
    if not is_stall(first):
        return 0
    time.sleep(1.0)
    second = run_diag(args.diag)
    if not is_stall(second):
        print(
            "hdspe-watchdog: transient stall cleared itself, no reset",
            flush=True,
        )
        return 0

    xdg = os.environ.get("XDG_RUNTIME_DIR") or ("/run/user/%d" % os.getuid())
    hist_path = Path(xdg) / "hdspe-watchdog-history"
    try:
        history = [
            int(x)
            for x in hist_path.read_text().split()
            if x.strip().lstrip("-").isdigit()
        ]
    except (OSError, ValueError):
        history = []
    now = int(time.time())
    allowed, recent, reason = cooldown_check(history, now)
    if not allowed:
        print(
            "hdspe-watchdog: stall confirmed (%s) but cooldown blocks reset: %s"
            % (second.get("verdict"), reason),
            flush=True,
        )
        return 0
    hist_path.write_text("".join("%d\n" % t for t in recent + [now]))
    print(
        "hdspe-watchdog: confirmed %s while PCM RUNNING (irq delta %s, expected %s) -> recovering"
        % (
            second.get("verdict"),
            second.get("d_irq"),
            second.get("expected_irq"),
        ),
        flush=True,
    )
    recover(args.diag, args.root_unit)
    return 0


if __name__ == "__main__":
    sys.exit(main())
