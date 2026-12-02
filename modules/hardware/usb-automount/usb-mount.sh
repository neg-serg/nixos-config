#!/bin/sh
PATH=$PATH:/run/current-system/sw/bin

usage() {
  echo "Usage: $0 {add|remove} device_name (e.g. sdb1)"
  echo "$1"
  echo "$2"
  exit 1
}

if [ $# -ne 2 ]; then
  usage "$@"
fi

ACTION=$1
DEVBASE=$2
DEVICE="/dev/${DEVBASE}"

# See if this exact drive is already mounted, and if so where. Multiple targets
# are ambiguous: fail closed instead of unmounting only the top/first mount.
MOUNT_POINT=$(findmnt -rn -S "${DEVICE}" -o TARGET)
case "${MOUNT_POINT}" in
  *"
"*)
    echo "Error: ${DEVICE} has multiple mount points" >&2
    exit 1
    ;;
esac

do_mount() {
  if [ -n "${MOUNT_POINT}" ]; then
    echo "Warning: ${DEVICE} is already mounted at ${MOUNT_POINT}"
    exit 1
  fi

  # Read only the required value instead of evaluating device-controlled metadata.
  ID_FS_TYPE=$(blkid -s TYPE -o value "${DEVICE}" 2> /dev/null || true)

  # The udev rules fire for whole disks (sda) as well as for their partitions
  # (sda1). A partitioned disk holds no filesystem of its own, so mounting it
  # always fails (journal: "fsconfig() failed: /dev/sda: Can't open blockdev")
  # and the unit is reported failed on every boot with such a stick attached.
  # Its partitions raise their own add events and mount themselves, so skip the
  # container device quietly. Devices without partitions (superfloppy) still
  # have no child entries under /sys/class/block/<dev>/ and mount normally.
  if [ -z "${ID_FS_TYPE}" ] && ls -d /sys/class/block/"${DEVBASE}"/"${DEVBASE}"[0-9]* > /dev/null 2>&1; then
    echo "Skipping ${DEVICE}: has partitions, they mount themselves"
    exit 0
  fi

  # Figure out a mount point to use. Labels cannot escape /mnt or inject shell
  # syntax; an empty or dot-only label falls back to the kernel device name.
  LABEL=$(blkid -s LABEL -o value "${DEVICE}" 2> /dev/null | tr -cd 'A-Za-z0-9._-' | sed 's/^[.]*//')
  if [ -z "${LABEL}" ]; then
    LABEL=${DEVBASE}
  fi
  MOUNT_POINT="/mnt/${LABEL}"
  if findmnt -rn -M "${MOUNT_POINT}" > /dev/null 2>&1; then
    # Already in use, make a unique one.
    MOUNT_POINT="/mnt/${LABEL}-${DEVBASE}"
  fi
  if findmnt -rn -M "${MOUNT_POINT}" > /dev/null 2>&1; then
    echo "Error: mount point ${MOUNT_POINT} is already in use" >&2
    exit 1
  fi

  echo "Mount point: ${MOUNT_POINT}"

  mkdir -p -- "${MOUNT_POINT}"

  # USB media are untrusted: never honor setuid bits, device nodes or executables.
  OPTS="rw,noatime,nosuid,nodev,noexec"

  # Keep the users group writable without granting world access.
  case "${ID_FS_TYPE}" in
    vfat) OPTS="${OPTS},users,gid=100,umask=0007,shortname=mixed,utf8=1,flush" ;;
    exfat) OPTS="${OPTS},gid=100,fmask=0007,dmask=0007" ;;
  esac

  if ! mount -o "${OPTS}" -- "${DEVICE}" "${MOUNT_POINT}"; then
    echo "Error mounting ${DEVICE} (status = $?)"
    rmdir -- "${MOUNT_POINT}"
    exit 1
  fi

  echo "**** Mounted ${DEVICE} at ${MOUNT_POINT} ****"
}

do_unmount() {
  if [ -z "${MOUNT_POINT}" ]; then
    echo "Warning: ${DEVICE} is not mounted"
  else
    if ! umount -l -- "${MOUNT_POINT}"; then
      echo "Error unmounting ${DEVICE} from ${MOUNT_POINT}" >&2
      exit 1
    fi
    echo "**** Unmounted ${DEVICE}"
    # Remove only this device's former mount point, never unrelated /mnt dirs.
    case "${MOUNT_POINT}" in
      /mnt/*)
        if rmdir -- "${MOUNT_POINT}" 2> /dev/null; then
          echo "**** Removed mount point ${MOUNT_POINT}"
        fi
        ;;
    esac
  fi
}

case "${ACTION}" in
  add)
    do_mount
    ;;
  remove)
    do_unmount
    ;;
  *)
    usage "$@"
    ;;
esac
