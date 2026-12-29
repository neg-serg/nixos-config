set -euo pipefail
amixer_bin=@alsaUtils@/bin/amixer

# The card id carries the serial (HDSPe24048964) and changes with the card, so
# read the index from /proc/asound/cards instead of keeping a list of ids.
# No card is not an error: this unit also runs at boot, and `just hdspe-reset`
# restarts it after a rebind.
if [ ! -r /proc/asound/cards ]; then
  exit 0
fi
card=""
while read -r idx rest; do
  if [[ ${rest,,} == *hdspe* ]]; then
    card=$idx
    break
  fi
done < /proc/asound/cards
if [ -z "$card" ]; then
  exit 0
fi

# The controls are interface MIXER, name "Chn", index 1..16 — not "Chn 1".
# The space form fails with "Unable to find simple control 'Chn 1',0", and the
# old `|| true` turned that into a silent no-op: the unit reported success
# while setting nothing, so a rebind that zeroed the mixer left the AES pair
# silent. AIO Pro has up to 16 output channels at single speed; unity is 64.
ok=0
for ((chn = 1; chn <= 16; chn++)); do
  if "$amixer_bin" -c "$card" sset "Chn,$chn" 64 > /dev/null 2>&1; then
    ok=$((ok + 1))
  fi
done
if [ "$ok" -eq 0 ]; then
  echo "hdspe-init-mixer: card $card exposes no 'Chn,N' controls" >&2
  exit 1
fi

# The monitors hang on the AES pair. 'Chn,N' indexes matrix cell (N-1, N-1) by
# hardware/DMA channel, where AES is 8/9 on AIO Pro (ports.out 3=AES.L is a
# logical port index, not the Chn index); claim only when Chn,9/10 read at unity.
for chn in 9 10; do
  value=$("$amixer_bin" -c "$card" sget "Chn,$chn" 2> /dev/null || true)
  if [[ $value != *"100%"* ]]; then
    echo "hdspe-init-mixer: AES channel Chn,$chn is not at unity on card $card" >&2
    exit 1
  fi
done
