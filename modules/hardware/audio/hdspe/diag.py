"""Read-only RME HDSPe stall classifier (no sudo, no ALSA control writes, no resets).

Why: `state: RUNNING` alone lies on snd-hdspe. Live MMIO RD_STATUS0 shows whether the
hardware DMA engine moves even when IRQs stop, IRQ totals show interrupt delivery, and
ALSA hw_ptr shows whether the PCM core advances. Only /proc is read.
"""

import argparse
import json
import pathlib
import re
import sys
import time

RING_FRAMES = 16384  # AIO/RayDAT fixed DMA ring is 16K frames per channel


def find_card():
    cards = pathlib.Path("/proc/asound/cards")
    if cards.is_file():
        for line in cards.read_text().splitlines():
            m = re.match(r"\s*(\d+)\s+\[", line)
            if m and "hdsp" in line.lower():
                return int(m.group(1))
    dirs = sorted(pathlib.Path("/proc/asound").glob("card[0-9]*"))
    return int(dirs[0].name[4:]) if len(dirs) == 1 else None


def parse_kv(text):
    out = {}
    for line in text.splitlines():
        if ":" in line:
            k, v = line.split(":", 1)
            out[k.strip()] = v.strip()
    return out


def snapshot(card):
    cdir = pathlib.Path(f"/proc/asound/card{card}")
    statuses = sorted(cdir.glob("pcm*p/sub0/status"))
    if not statuses:
        raise FileNotFoundError(f"no playback PCM status under {cdir}")
    sub = statuses[0].parent
    st = parse_kv(sub.joinpath("status").read_text())
    hw = parse_kv(sub.joinpath("hw_params").read_text())

    rate = int(re.match(r"(\d+)", hw.get("rate", "48000")).group(1))
    period = int(re.match(r"(\d+)", hw.get("period_size", "256")).group(1))

    cached_buf = None
    m = re.search(r"BUF_PTR\s*:\s*(\d+)", (cdir / "hdspe").read_text())
    if m:
        # hdspe proc prints BUF_PTR field << 6 (byte offset); >>2 converts to S32 frames.
        cached_buf = (int(m.group(1)) >> 2) & (RING_FRAMES - 1)

    live_buf = None
    debug = cdir / "debug"
    if debug.is_file():
        for line in debug.read_text().splitlines():
            if line.startswith("0000"):
                word = int(line.split()[1], 16)
                live_buf = ((word & 0xFFC0) >> 6) << 4
                break

    irq_total = None
    for line in pathlib.Path("/proc/interrupts").read_text().splitlines():
        if "snd_hdspe" in line and ":" in line:
            tail = line.split(":", 1)[1]
            irq_total = sum(int(tok) for tok in tail.split() if tok.isdigit())
            break

    return {
        "state": st.get("state", "UNKNOWN"),
        "hw_ptr": int(st.get("hw_ptr", "0")),
        "delay": int(st.get("delay", "0")),
        "avail": int(st.get("avail", "0")),
        "cached_buf": cached_buf,
        "live_buf": live_buf,
        "irq": irq_total,
        "rate": rate,
        "period_size": period,
    }


def take_measurements(window):
    card = find_card()
    if card is None:
        raise FileNotFoundError(
            "no RME HDSPe card found in /proc/asound/cards"
        )
    s1 = snapshot(card)
    t0 = time.monotonic()
    time.sleep(window)
    s2 = snapshot(card)
    dt = time.monotonic() - t0

    expected_frames = s1["rate"] * dt
    expected_irq = expected_frames / s1["period_size"]
    return {
        "card": card,
        "window_s": round(dt, 4),
        "state": s2["state"],
        "rate": s1["rate"],
        "period_size": s1["period_size"],
        "has_live_mmio": s1["live_buf"] is not None
        and s2["live_buf"] is not None,
        "d_live_buf": (
            (s2["live_buf"] - s1["live_buf"]) % RING_FRAMES
            if s1["live_buf"] is not None and s2["live_buf"] is not None
            else None
        ),
        "d_cached_buf": (
            (s2["cached_buf"] - s1["cached_buf"]) % RING_FRAMES
            if s1["cached_buf"] is not None and s2["cached_buf"] is not None
            else None
        ),
        "d_hw_ptr": s2["hw_ptr"] - s1["hw_ptr"],
        "d_irq": (
            (s2["irq"] - s1["irq"])
            if s1["irq"] is not None and s2["irq"] is not None
            else None
        ),
        "expected_frames": int(expected_frames),
        "expected_irq": round(expected_irq, 1),
    }


def classify(m):
    """Return (verdict_id, exit_code, summary, advice) for measured deltas."""
    expected_f = m["expected_frames"]
    irq_min = max(1, int(m["expected_irq"] * 0.25))
    dma_moving = (
        m["d_live_buf"] >= max(m["period_size"], int(expected_f * 0.25))
        if m["d_live_buf"] is not None
        else None
    )
    irq_moving = (
        m["d_irq"] >= irq_min
        if m["d_irq"] is not None
        else (m["d_cached_buf"] or 0) > 0
    )

    if dma_moving is False:
        return (
            "FAULT_DMA_ENGINE",
            1,
            "live hardware DMA position (RD_STATUS0 BUF_PTR) is frozen: DMA/clock engine stopped",
            "Only a PCIe reset clears it (`just hdspe-reset`). Save this output before resetting.",
        )
    if not irq_moving:
        extra = (
            "hardware DMA is still advancing, but snd_hdspe IRQs stopped"
            if dma_moving
            else "IRQ delivery stopped"
        )
        return (
            "FAULT_IRQ",
            1,
            f"{extra} (d_irq={m['d_irq']}, expected ~{m['expected_irq']})",
            "PCM reopen re-asserts IE_AUDIO via snd_hdspe_prepare; if still stuck, recover with `just hdspe-reset`.",
        )
    if m["state"] != "RUNNING":
        return (
            "PCM_IDLE",
            0,
            f"DMA and IRQs are alive; playback PCM is {m['state']} (not running, so ALSA hw_ptr may stand)",
            "No DMA stall. Start playback or check PipeWire links/mixer if you expected sound.",
        )
    if m["d_hw_ptr"] < int(expected_f * 0.5):
        return (
            "FAULT_HW_PTR",
            1,
            f"IRQs/DMA run but ALSA hw_ptr is stuck or starved ({m['d_hw_ptr']} vs ~{int(expected_f)} frames expected)",
            "`just hdspe-reset` is the known recovery; a plain PipeWire restart does not reset the card.",
        )
    return (
        "HEALTHY",
        0,
        "DMA, interrupts and ALSA hw_ptr all advance at full rate",
        "Not a DMA/driver stall. If silent, check hardware mixer (hdspe-init-mixer), PipeWire links or CamillaDSP.",
    )


def self_test():
    base = {
        "state": "RUNNING",
        "rate": 48000,
        "period_size": 256,
        "has_live_mmio": True,
        "d_live_buf": 9600,
        "d_cached_buf": 9472,
        "d_hw_ptr": 9472,
        "d_irq": 37,
        "expected_frames": 9600,
        "expected_irq": 37.5,
    }

    def run(**over):
        m = dict(base)
        m.update(over)
        return classify(m)

    assert run()[1] == 0 and run()[0] == "HEALTHY"
    assert (
        run(d_live_buf=0, d_cached_buf=0, d_hw_ptr=0, d_irq=0)[0]
        == "FAULT_DMA_ENGINE"
    )
    assert (
        run(d_live_buf=9600, d_cached_buf=0, d_hw_ptr=256, d_irq=0)[0]
        == "FAULT_IRQ"
    )
    # 1-quantum-per-second degraded graph: over 0.2 s ~256 frames move instead of ~9600
    assert run(d_hw_ptr=0, d_cached_buf=9472, d_irq=37)[0] == "FAULT_HW_PTR"
    assert (
        run(d_hw_ptr=512)[0] == "FAULT_HW_PTR"
    )  # 1 period in 0.2 s (~5% of real rate)
    assert run(state="PREPARED", d_hw_ptr=0)[0] == "PCM_IDLE"
    # Without /proc debug fallback still catches IRQ stall and frozen hw_ptr
    assert run(has_live_mmio=False, d_live_buf=None)[0] == "HEALTHY"
    assert (
        run(has_live_mmio=False, d_live_buf=None, d_cached_buf=0, d_irq=0)[0]
        == "FAULT_IRQ"
    )
    print("hdspe-diag self-test: all 9 branch assertions passed")
    return 0


def main():
    p = argparse.ArgumentParser(
        prog="hdspe-diag",
        description="Read-only check of RME HDSPe DMA, IRQ and ALSA hw_ptr progress (exit 0 OK/idle, 1 fault, 2 no card).",
    )
    p.add_argument(
        "--window",
        type=float,
        default=0.2,
        help="sample window in seconds (0.05..0.3, default 0.2)",
    )
    p.add_argument(
        "--json", action="store_true", help="print machine-readable JSON"
    )
    p.add_argument(
        "--self-test",
        action="store_true",
        help="run classification unit checks without hardware",
    )
    args = p.parse_args()

    if args.self_test:
        return self_test()
    if not 0.05 <= args.window <= 0.3:
        p.error(
            "--window must be between 0.05 and 0.3 s (ring wrap is ~0.34 s at 48 kHz)"
        )

    try:
        m = take_measurements(args.window)
    except (FileNotFoundError, OSError) as e:
        if args.json:
            print(json.dumps({"ok": False, "error": str(e)}))
        else:
            print(f"hdspe-diag: cannot inspect card: {e}", file=sys.stderr)
        return 2

    vid, rc, summary, advice = classify(m)
    result = dict(m, verdict=vid, ok=(rc == 0), summary=summary, advice=advice)

    if args.json:
        print(json.dumps(result))
        return rc

    live_str = (
        f"+{m['d_live_buf']} frames"
        if m["d_live_buf"] is not None
        else "unavailable (/proc debug)"
    )
    cached_str = (
        f"+{m['d_cached_buf']}" if m["d_cached_buf"] is not None else "n/a"
    )
    irq_str = f"+{m['d_irq']}" if m["d_irq"] is not None else "n/a"
    print(
        f"Card: ALSA card {m['card']} (HDSPe)   window: {m['window_s']} s   rate/period: {m['rate']}/{m['period_size']}"
    )
    print(
        f"  hardware DMA (live MMIO BUF_PTR): {live_str}   [~{m['expected_frames']} expected]"
    )
    print(f"  IRQ-cached BUF_PTR:               {cached_str} frames")
    print(
        f"  snd_hdspe IRQs:                   {irq_str}   [~{m['expected_irq']} expected]"
    )
    print(
        f"  ALSA state / hw_ptr delta:        {m['state']} / {m['d_hw_ptr']:+d} frames"
    )
    print(f"VERDICT [{vid}]: {summary}")
    print(f"NEXT: {advice}")
    return rc


if __name__ == "__main__":
    sys.exit(main())
