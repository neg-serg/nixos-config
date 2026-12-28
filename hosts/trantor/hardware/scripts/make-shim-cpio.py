import sys


def entry(ino, name, mode, data):
    nb = name.encode("utf-8") + b"\x00"
    fields = [ino, mode, 0, 0, 1, 0, len(data), 0, 0, 0, 0, len(nb), 0]
    hdr = b"070701" + "".join(f"{v:08x}" for v in fields).encode("ascii")
    out = hdr + nb
    out += b"\x00" * ((-len(out)) % 4)
    out += data
    out += b"\x00" * ((-len(data)) % 4)
    return out


data = open(sys.argv[1], "rb").read()
out = entry(1, "kexec-init-shim", 0o100755, data)
out += entry(2, "TRAILER!!!", 0, b"")
sys.stdout.buffer.write(out)
