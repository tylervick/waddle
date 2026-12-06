#!/bin/bash
# Refuses an engine whose MIDI device order would change what a player hears
# without being asked. The order of midi_modules in Engine/woof/src/i_oalmusic.c
# decides it: a fresh config plays device 0, and I_SetMidiPlayer's last-resort
# fallback takes the first module that initialises. Two Waddle patches depend
# on it and no test would notice it moving:
#   - SONiVOX EAS first (#116): the wavetable synth the predecessor apps
#     used is the default on a fresh install.
#   - FluidSynth last (#607): upstream lists it first, and measured for #596
#     a fresh config then played FluidSynth unasked whenever a SoundFont or a
#     WAD's SNDFONT lump was present.
# A Woof re-vendor that takes upstream's order back would undo both with every
# other check green (review of PR #613), so this reads the array itself.
#
# Fails closed: a missing file, a missing array, or an array with no
# recognisable entries is an error, never a pass.
#
#   Scripts/check-midi-module-order.sh            # the repo's engine
#   Scripts/check-midi-module-order.sh <file>     # another i_oalmusic.c (tests)
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="${1:-$ROOT/Engine/woof/src/i_oalmusic.c}"

[ -f "$SRC" ] || { echo "error: $SRC not found" >&2; exit 1; }

# The module entries of the midi_modules initialiser, in order, one per line.
# Preprocessor lines and comments inside it are skipped; an entry guarded by
# #if still counts, since the shipped build defines every guard it uses.
entries="$(awk '
    /^static stream_module_t \*midi_modules\[\] =/ { inside = 1; next }
    inside && /^};/ { inside = 0; done = 1; exit }
    # An entry may carry a trailing // or /* */ comment (review of PR #620).
    inside && /^[ \t]*&stream_[a-z0-9_]+_module,?[ \t]*(\/\/.*|\/\*.*\*\/[ \t]*)?$/ {
        match($0, /stream_[a-z0-9_]+_module/); print substr($0, RSTART, RLENGTH)
    }
    END { if (!done) exit 3 }
' "$SRC")" || {
    echo "error: no complete midi_modules initialiser in $SRC" >&2
    echo "       (upstream renamed or restructured it: re-check the order by hand" >&2
    echo "       and update this check)" >&2
    exit 1
}

[ -n "$entries" ] || { echo "error: midi_modules in $SRC has no module entries" >&2; exit 1; }

first="$(printf '%s\n' "$entries" | head -1)"
last="$(printf '%s\n' "$entries" | tail -1)"
order="$(printf '%s\n' "$entries" | tr '\n' ' ')"
bad=0
if [ "$first" != stream_eas_module ]; then
    echo "error: midi_modules must start with stream_eas_module (SONiVOX EAS, #116); it starts with $first" >&2
    bad=1
fi
if [ "$last" != stream_fl_module ]; then
    echo "error: midi_modules must end with stream_fl_module (FluidSynth, #607); it ends with $last" >&2
    bad=1
fi
if [ "$bad" -ne 0 ]; then
    echo "       order: $order" >&2
    echo "       See the midi_modules notes in Engine/WOOF_UPSTREAM.md's iOS patch set." >&2
    exit 1
fi
echo "midi_modules order ok: $order"
