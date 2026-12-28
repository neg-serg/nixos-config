import errno
import hashlib
import os
import select
import signal
import sys
import time
import traceback
from collections import deque

TRACE_MAGIC = b"KTRC02\n"
STAT_MAGIC = b"KSTAT2\n"
SHIM_MAGIC = b"NKTRC01\n"
SHIM_SLOT_BYTES = 1024 * 1024
DONE_MAGIC = b"DONE0000"
BLOCK_SIZE = 65536
TAIL_RESERVE = 16 * 1024 * 1024
MAX_TEXT_BYTES = BLOCK_SIZE - len(TRACE_MAGIC) - 16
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

    dfd = None
    kfd = None
    try:
        dfd = os.open(device, os.O_WRONLY)
        trace_off = region_offset(dfd)
    except Exception:
        # Best-effort stderr log into /dev/kmsg before giving up (captured by journald if alive).
        tb = traceback.format_exc()
        try:
            kerr = os.open("/dev/kmsg", os.O_WRONLY)
            try:
                for line in (
                    "kexec-trace: recorder open failed:\n" + tb
                ).splitlines(True):
                    os.write(
                        kerr,
                        ("3,0,0,-;kexec-trace: " + line).encode(
                            "utf-8", "replace"
                        ),
                    )
            finally:
                os.close(kerr)
        except OSError:
            pass
        raise

    try:
        offset = trace_off
        stat_off = trace_off + BLOCK_SIZE
        kfd = os.open(kmsg_path, os.O_RDONLY | os.O_NONBLOCK)
        try:
            os.lseek(kfd, 0, os.SEEK_END)
        except OSError:
            pass

        stat_lines = deque(
            [
                f"kexec-trace: recorder started device={device} offset={offset} pid={os.getpid()}\n"
            ]
        )
        lines = deque(["kexec-kmsg-trace: recording started\n"])
        total = sum(len(x.encode("utf-8")) for x in lines)
        stat_total = sum(len(x.encode("utf-8")) for x in stat_lines)
        flushes = 0
        flush_errors = 0
        last_flush_ok = False
        dirty = True

        def note_stat(msg):
            nonlocal stat_total
            line = f"[{time.monotonic():.3f}] {msg}\n"
            stat_lines.append(line)
            stat_total += len(line.encode("utf-8"))

        def flush_stat():
            nonlocal stat_total
            while stat_total > MAX_TEXT_BYTES and len(stat_lines) > 1:
                removed = stat_lines.popleft()
                stat_total -= len(removed.encode("utf-8"))
            body = "".join(stat_lines).encode("utf-8", "replace")[
                -MAX_TEXT_BYTES:
            ]
            chunk = STAT_MAGIC + body
            chunk += b"\x00" * (BLOCK_SIZE - len(chunk))
            try:
                write_full_at(dfd, chunk, stat_off)
                os.fsync(dfd)
            except OSError as exc:
                note_stat(
                    f"stat slot write error: errno={exc.errno} {exc.strerror}"
                )

        def flush_trace():
            nonlocal total, flushes, flush_errors, last_flush_ok, dirty
            while total > MAX_TEXT_BYTES and len(lines) > 1:
                removed = lines.popleft()
                total -= len(removed.encode("utf-8"))
            body = "".join(lines).encode("utf-8", "replace")[-MAX_TEXT_BYTES:]
            chunk = TRACE_MAGIC + body
            chunk += b"\x00" * (BLOCK_SIZE - len(chunk))
            try:
                write_full_at(dfd, chunk, offset)
                os.fsync(dfd)
                flushes += 1
                last_flush_ok = True
                dirty = False
            except OSError as exc:
                flush_errors += 1
                last_flush_ok = False
                note_stat(
                    f"trace flush failed #{flush_errors}: errno={exc.errno} {exc.strerror} (will retry)"
                )
                dirty = True

        flush_trace()
        flush_stat()
        while time.monotonic() < deadline:
            ready, _, _ = select.select([kfd], [], [], 0.5)
            if ready:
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
                if batch:
                    lines.extend(batch)
                    total += sum(len(x.encode("utf-8")) for x in batch)
                    dirty = True
            if dirty or flush_errors > 0:
                # Retry periodically until swap is off and raw pwrite succeeds.
                flush_trace()
            if flushes % 4 == 1 or not last_flush_ok:
                note_stat(
                    f"heartbeat flushes={flushes} flush_errors={flush_errors} lines={len(lines)}"
                )
                flush_stat()
    except SystemExit:
        raise
    except BaseException:
        tb = traceback.format_exc()
        try:
            note_stat("FATAL EXCEPTION:\n" + tb)
            flush_stat()
        except Exception:
            pass
        raise
    finally:
        if kfd is not None:
            os.close(kfd)
        if dfd is not None:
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
    try:
        os.dup2(devnull, 0)
        os.dup2(devnull, 1)
        # Keep stderr attached to a tmpfs file so daemon startup errors are never lost silently.
        err_path = os.environ.get(
            "KEXEC_TRACE_ERRLOG", "/run/kexec-kmsg-trace.stderr"
        )
        errfd = os.open(
            err_path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600
        )
        os.dup2(errfd, 2)
        if errfd > 2:
            os.close(errfd)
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
    os.execve(
        sys.executable,
        ["@kexec-kmsg-trace", os.path.abspath(__file__), "record", device],
        os.environ,
    )


def dump_trace(device):
    # Open read-only first: swap activation on next boot may block O_RDWR writes,
    # and the trace must be printed even when marker cleanup is impossible.
    rfd = os.open(device, os.O_RDONLY)
    try:
        size = os.lseek(rfd, 0, os.SEEK_END)
        offset = region_offset(rfd)
        trace_data = os.pread(rfd, BLOCK_SIZE, offset)
        stat_data = os.pread(rfd, BLOCK_SIZE, offset + BLOCK_SIZE)
        shim_off = (size - 32 * 1024 * 1024) & ~4095
        shim_data = (
            os.pread(rfd, SHIM_SLOT_BYTES, shim_off) if shim_off > 0 else b""
        )
    finally:
        os.close(rfd)

    out = []
    clear_blocks = []
    for label, magic, data, coff in (
        ("trace", TRACE_MAGIC, trace_data, offset),
        ("status", STAT_MAGIC, stat_data, offset + BLOCK_SIZE),
        ("init-shim", SHIM_MAGIC, shim_data, shim_off),
    ):
        if data.startswith(magic):
            body = (
                data[len(magic) :].rstrip(b"\x00").decode("utf-8", "replace")
            )
            out.append(f"=== kexec-kmsg-trace {label} ===\n{body}\n")
            clear_blocks.append(coff)

    if out:
        sys.stdout.write("".join(out))
        sys.stdout.flush()

    # Best-effort marker clear after printing; never fail the dump on ETXTBSY/EPERM.
    try:
        wfd = os.open(device, os.O_WRONLY)
        try:
            for off in clear_blocks:
                write_full_at(wfd, DONE_MAGIC, off)
            os.fsync(wfd)
        finally:
            os.close(wfd)
    except OSError:
        pass

    # Also replay EFI pstore records (decompressed by pstorefs; systemd-pstore
    # archives and erases them into /var/lib/systemd/pstore/<epoch>/ early at boot).
    pstore_dir = os.environ.get("KEXEC_TRACE_PSTORE_DIR", "/sys/fs/pstore")
    archive_dir = os.environ.get(
        "KEXEC_TRACE_ARCHIVE_DIR", "/var/lib/systemd/pstore"
    )
    seen_file = os.environ.get(
        "KEXEC_TRACE_SEEN_FILE", "/var/lib/kexec-kmsg-trace-seen"
    )
    seen = set()
    seen_order = []
    try:
        with open(seen_file, "r") as f:
            for line in f:
                h = line.strip()
                if h and h not in seen:
                    seen.add(h)
                    seen_order.append(h)
    except OSError:
        pass
    pstore_texts = []

    def collect_file(path, label):
        try:
            with open(path, "r", errors="replace") as f:
                body = f.read()
        except OSError:
            return
        if not body:
            return
        key = hashlib.sha256(body.encode("utf-8", "replace")).hexdigest()
        if key in seen:
            return
        seen.add(key)
        seen_order.append(key)
        pstore_texts.append(f"=== EFI pstore record {label} ===\n{body}\n")

    try:
        for name in sorted(os.listdir(pstore_dir)):
            full = os.path.join(pstore_dir, name)
            if os.path.isfile(full):
                collect_file(full, f"pstorefs/{name}")
    except OSError:
        pass

    now = time.time()
    try:
        for name in sorted(os.listdir(archive_dir)):
            sub = os.path.join(archive_dir, name)
            if not os.path.isdir(sub):
                continue
            try:
                if now - os.stat(sub).st_mtime > 7200:
                    continue
            except OSError:
                continue
            combined = []
            parts = []
            for root, _, files in os.walk(sub):
                for fname in sorted(files):
                    fpath = os.path.join(root, fname)
                    if fname == "dmesg.txt":
                        combined.append(fpath)
                    elif os.path.isfile(fpath):
                        parts.append(fpath)
            for fpath in (combined if combined else parts):
                rel = os.path.relpath(fpath, archive_dir)
                collect_file(fpath, rel)
    except OSError:
        pass

    if pstore_texts:
        sys.stdout.write("".join(pstore_texts))
        sys.stdout.flush()
        try:
            with open(seen_file, "w") as f:
                for h in seen_order[-200:]:
                    f.write(h + "\n")
        except OSError:
            pass

    # Read legacy VGA text buffers from physical memory via /dev/mem to see
    # compressed-boot __putstr() output ("early console in extract_kernel", error
    # messages, do_pf_error CR2/RIP) even when UEFI GOP display is inactive.
    devmem_path = os.environ.get("KEXEC_TRACE_DEVMEM", "/dev/mem")
    try:
        mfd = os.open(devmem_path, os.O_RDONLY)
        try:
            for base in (0xB8000, 0xB0000):
                try:
                    raw = os.pread(mfd, 16384, base)
                except OSError as exc:
                    sys.stdout.write(
                        f"=== VGA buffer 0x{base:x} pread error errno={exc.errno} ({exc.strerror}) ===\n"
                    )
                    continue
                text_lines = []
                chars = raw[0::2]
                for row in range(0, len(chars) - 80, 80):
                    s = (
                        chars[row : row + 80]
                        .decode("ascii", "replace")
                        .replace("\x00", "")
                        .rstrip()
                    )
                    if len(s) >= 3 and all(32 <= ord(c) <= 126 for c in s):
                        text_lines.append(s)
                sys.stdout.write(
                    f"=== VGA buffer 0x{base:x} ({len(raw)} bytes, nonempty rows={len(text_lines)}) ===\n"
                )
                if text_lines:
                    sys.stdout.write("\n".join(text_lines) + "\n")
        finally:
            os.close(mfd)
    except OSError as exc:
        sys.stdout.write(
            f"=== VGA /dev/mem open failed errno={exc.errno} ({exc.strerror}) ===\n"
        )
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
