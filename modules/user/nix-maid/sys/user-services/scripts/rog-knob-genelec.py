#!/usr/bin/env python3
# Translate the ASUSTek ROG SPEEDNOVA keyboard roller's vendor HID reports
# into Genelec SAM volume steps. The receiver's consumer-control interface
# (0b05:1ad0, HID interface 3) advertises standard Consumer Page volume usages
# but the roller sends only vendor report 0x04, command 0x72, payload 0x01
# (up) / 0x04 (down) on its hidraw node. Hyprland's XF86Audio* binds never see
# a key, so each detent goes to the bar's Genelec plugin (`Genelec.turn ±1`),
# falling back to `genlc volume --by=±1` when the bar is not answering.
#
# Usage: rog-knob-genelec.py <pleamar> <genlc> <timeout>

import os
import select
import subprocess
import sys
import time

PLEAMAR, GENLC, TIMEOUT = sys.argv[1:4]

UP = 0x01
DOWN = 0x04


def find_node():
    """Return the hidraw node of the receiver's consumer-control interface."""
    try:
        entries = os.listdir("/sys/class/hidraw")
    except OSError:
        return None
    for entry in sorted(entries):
        uevent = f"/sys/class/hidraw/{entry}/device/uevent"
        try:
            with open(uevent, encoding="utf-8") as file:
                fields = dict(
                    line.rstrip("\n").split("=", 1)
                    for line in file
                    if "=" in line
                )
        except OSError:
            continue
        if fields.get("HID_ID") != "0003:00000B05:00001AD0":
            continue
        if not fields.get("HID_PHYS", "").endswith("/input3"):
            continue
        return f"/dev/{entry}"
    return None


def turn(direction):
    try:
        result = subprocess.run(
            [
                TIMEOUT,
                "3",
                PLEAMAR,
                "--say",
                "bar",
                f"emit Genelec.turn {direction}",
            ],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )
        if result.returncode == 0:
            return
    except OSError:
        pass
    subprocess.run(
        [GENLC, "volume", f"--by={direction}"],
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=False,
    )


def main():
    while True:
        node = find_node()
        if node is None:
            time.sleep(1)
            continue
        try:
            fd = os.open(node, os.O_RDONLY | os.O_NONBLOCK)
        except OSError:
            time.sleep(1)
            continue
        try:
            while True:
                ready, _, _ = select.select([fd], [], [], 1.0)
                if not ready:
                    continue
                try:
                    data = os.read(fd, 64)
                except BlockingIOError:
                    continue
                except OSError:
                    break
                if not data:
                    break
                if len(data) >= 3 and data[0] == 0x04 and data[1] == 0x72:
                    if data[2] == UP:
                        turn(1)
                    elif data[2] == DOWN:
                        turn(-1)
        finally:
            os.close(fd)
        time.sleep(1)


if __name__ == "__main__":
    main()
