import errno
import os
import select
import signal
import sys
import time
from collections import deque

MAGIC = b"KTRC01\n"
DONE_MAGIC = b"DONE01\n"
BLOCK_SIZE = 65536
TAIL_RESERVE = 16 * 1024 * 1024
MAX_TEXT_BYTES = BLOCK_SIZE - len(MAGIC) - 16
MAX_RECORD_SECS = 300


def region_offset(fd):
    size = os.lseek(fd, 0, os.SEEK_END)
    offset = (size - TAIL_RESERVE) & ~4095
    if offset < 0:
        raise SystemExit("kexec-kmsg-trace: block device smaller than reserve")
    return offset


def write_full_at(fd, data, offset):
    view = memoryview(data)
    pos = 0
    while pos < len(view):
        written = os.pwrite(fd, view[pos:], offset + pos)
        pos += written


def format_record(raw):
    text = raw.decode("utf-8", "replace")
    out = []
    for line in text.splitlines():
        head, sep, body = line.partition(";")
        mono = ""
        if sep:
            parts = head.split(",")
            if len(parts) >= 3 and parts[2].isdigit():
                mono = f"[{int(parts[2]) / 1000000:.6f}] "
        else:
            body = head
        out.append(f"{mono}{body}\n")
    return out


def run_record(device):
    kmsg_path = os.environ.get("KEXEC_TRACE_KMSG", "/dev/kmsg")
    deadline = time.monotonic() + MAX_RECORD_SECS

    def stop_handler(signum, frame):
        raise SystemExit(0)

    signal.signal(signal.SIGTERM, stop_handler)
    signal.signal(signal.SIGINT, stop_handler)

    dfd = os.open(device, os.O_RDWR)
    kfd = os.open(kmsg_path, os.O_RDONLY | os.O_NONBLOCK)
    try:
        try:
            os.lseek(kfd, 0, os.SEEK_END)
        except OSError:
            pass
        offset = region_offset(dfd)
        lines = deque(["kexec-kmsg-trace: recording started\n"])
        total = len(lines[0].encode("utf-8"))

        def flush():
            nonlocal total
            while total > MAX_TEXT_BYTES and len(lines) > 1:
                removed = lines.popleft()
                total -= len(removed.encode("utf-8"))
            body = "".join(lines).encode("utf-8", "replace")[-MAX_TEXT_BYTES:]
            chunk = MAGIC + body
            if len(chunk) < BLOCK_SIZE:
                chunk += b"\x00" * (BLOCK_SIZE - len(chunk))
            write_full_at(dfd, chunk, offset)
            os.fsync(dfd)

        flush()
        while time.monotonic() < deadline:
            ready, _, _ = select.select([kfd], [], [], 0.25)
            if not ready:
                continue
            batch = []
            while True:
                try:
                    raw = os.read(kfd, 65536)
                except BlockingIOError:
                    break
                except OSError as exc:
                    if exc.errno == errno.EAGAIN:
                        break
                    raise
                if not raw:
                    break
                batch.extend(format_record(raw))
                try:
                    extra = select.select([kfd], [], [], 0)[0]
                except OSError:
                    break
                if not extra:
                    break
            if batch:
                lines.extend(batch)
                total += sum(len(x.encode("utf-8")) for x in batch)
                flush()
    finally:
        os.close(kfd)
        os.close(dfd)


def start_daemon(device):
    pidfile = os.environ.get(
        "KEXEC_TRACE_PIDFILE", "/run/kexec-kmsg-trace.pid"
    )
    try:
        with open(pidfile) as f:
            old_pid = int(f.read().strip())
        if old_pid > 1 and old_pid != os.getpid():
            os.kill(old_pid, signal.SIGTERM)
            time.sleep(0.2)
    except (OSError, ValueError):
        pass
    pid = os.fork()
    if pid > 0:
        return 0
    os.setsid()
    devnull = os.open(os.devnull, os.O_RDWR)
    for fd in (0, 1, 2):
        try:
            os.dup2(devnull, fd)
        except OSError:
            pass
    if devnull > 2:
        os.close(devnull)
    try:
        cg = "/sys/fs/cgroup/kexec-trace"
        os.makedirs(cg, exist_ok=True)
        with open(os.path.join(cg, "cgroup.procs"), "w") as f:
            f.write(str(os.getpid()))
    except OSError:
        pass
    try:
        with open(pidfile, "w") as f:
            f.write(str(os.getpid()))
    except OSError:
        pass
    # systemd-shutdown's killall skips root processes with argv[0][0] == '@'
    # (ignore_proc -> argv_has_at in killall.c). fork() alone keeps python's
    # argv[0], so execve is required to actually survive the final SIGKILL.
    os.execve(
        sys.executable,
        ["@kexec-kmsg-trace", os.path.abspath(__file__), "record", device],
        os.environ,
    )


def dump_trace(device):
    dfd = os.open(device, os.O_RDWR)
    try:
        offset = region_offset(dfd)
        data = os.pread(dfd, BLOCK_SIZE, offset)
    finally:
        os.close(dfd)
    if not data.startswith(MAGIC):
        return 0
    # Clear marker before printing so a restart never replays the same trace.
    dfd = os.open(device, os.O_WRONLY)
    try:
        write_full_at(dfd, DONE_MAGIC, offset)
        os.fsync(dfd)
    finally:
        os.close(dfd)
    body = data[len(MAGIC) :].rstrip(b"\x00").decode("utf-8", "replace")
    sys.stdout.write(body)
    sys.stdout.flush()
    return 0


def main():
    if len(sys.argv) < 3:
        raise SystemExit(
            "usage: kexec-kmsg-trace {start|record|dump} <device>"
        )
    mode, device = sys.argv[1], sys.argv[2]
    if mode == "start":
        return start_daemon(device)
    if mode == "record":
        pidfile = os.environ.get(
            "KEXEC_TRACE_PIDFILE", "/run/kexec-kmsg-trace.pid"
        )
        try:
            run_record(device)
        finally:
            try:
                os.unlink(pidfile)
            except OSError:
                pass
        return 0
    if mode == "dump":
        return dump_trace(device)
    raise SystemExit(f"unknown mode: {mode}")


if __name__ == "__main__":
    sys.exit(main())
