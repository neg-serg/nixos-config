"""Feed aurora's scope FIFO from `pw-record` without backpressuring PipeWire.

Writes lines of 64 space-separated `%.4f` samples, the format `Scope::push_text`
parses. `pw-record` is always drained: samples are dropped while no reader holds
the FIFO or while the FIFO is full, never by blocking the PipeWire stream.
"""

import array
import os
import select
import signal
import subprocess
import sys
import time

BATCH = 64
CHUNK_BYTES = 65536
RETRY_SEC = 0.5


def take_samples(carry: bytes, chunk: bytes) -> tuple[bytes, list[float]]:
    data = carry + chunk
    whole = len(data) // 4 * 4
    if whole == 0:
        return data, []
    values = array.array("f")
    values.frombytes(data[:whole])
    if sys.byteorder != "little":
        values.byteswap()
    return data[whole:], values.tolist()


def format_line(values: list[float]) -> bytes:
    return (" ".join(f"{v:.4f}" for v in values) + "\n").encode()


def main() -> int:
    fifo, rate, pw_record = sys.argv[1], sys.argv[2], sys.argv[3]
    # `stream.capture.sink` with `--target` selects game-stereo's monitor ports
    # instead of the default source (C920 mic); `-a` suppresses the .snd header.
    cmd = [
        pw_record,
        "-a",
        "--target",
        "game-stereo",
        "-P",
        "{ node.name = aurora-scope, stream.capture.sink = true, node.passive = true, node.dont-reconnect = true }",
        # Power-of-two 256-frame node latency matches the RME period; the default
        # 100 ms request caused link xruns (growing ERR on aurora-scope in pw-top).
        "--latency",
        "256",
        "--rate",
        rate,
        "--channels",
        "1",
        "--format",
        "f32",
        "-",
    ]
    signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
    proc = subprocess.Popen(
        cmd, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, bufsize=0
    )
    out_fd = proc.stdout.fileno()
    os.set_blocking(out_fd, False)

    fifo_fd = None
    carry = b""
    next_open = 0.0

    def close_fifo() -> None:
        nonlocal fifo_fd
        if fifo_fd is not None:
            try:
                os.close(fifo_fd)
            except OSError:
                pass
            fifo_fd = None

    try:
        while True:
            wait = (
                max(0.0, next_open - time.monotonic())
                if fifo_fd is None
                else 0.5
            )
            r, _, _ = select.select([out_fd], [], [], min(wait, 0.5))
            if r:
                try:
                    chunk = os.read(out_fd, CHUNK_BYTES)
                except BlockingIOError:
                    chunk = None
                if chunk == b"":
                    return 1  # pw-record died; systemd restarts the pair
                if chunk:
                    carry, values = take_samples(carry, chunk)
                    if values and fifo_fd is not None:
                        for i in range(0, len(values), BATCH):
                            line = format_line(values[i : i + BATCH])
                            try:
                                # <= PIPE_BUF: one line is written atomically or not at all.
                                os.write(fifo_fd, line)
                            except BlockingIOError:
                                break
                            except OSError:
                                close_fifo()
                                next_open = time.monotonic() + RETRY_SEC
                                break
            if fifo_fd is None and time.monotonic() >= next_open:
                try:
                    fifo_fd = os.open(
                        fifo, os.O_WRONLY | os.O_NONBLOCK | os.O_CLOEXEC
                    )
                except OSError:
                    next_open = time.monotonic() + RETRY_SEC
    finally:
        close_fifo()
        proc.terminate()
        try:
            proc.wait(timeout=2)
        except subprocess.TimeoutExpired:
            proc.kill()
            proc.wait()


if __name__ == "__main__":
    sys.exit(main())
