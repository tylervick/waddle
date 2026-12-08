#!/bin/bash
# Tests for Scripts/check-midi-module-order.sh.
#
# Fully HERMETIC: every case is a copy of the real i_oalmusic.c, edited in
# $TMP. Nothing here builds or touches the engine.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
CHECK="$ROOT/Scripts/check-midi-module-order.sh"
REAL="$ROOT/Engine/woof/src/i_oalmusic.c"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

fail() { echo "FAIL: $1" >&2; exit 1; }
pass() { echo "ok - $1"; }

# The midi_modules initialiser of a fixture, rewritten to the given entries
# (each "name" or "#if X"/"#endif"), everything else in the file untouched.
fixture() { # out entries...
    local out="$1"; shift
    { printf 'static stream_module_t *midi_modules[] =\n{\n'
      for e in "$@"; do
          case "$e" in
              \#*) printf '%s\n' "$e" ;;
              *) printf '    &%s,\n' "$e" ;;
          esac
      done
      printf '};\n'; } > "$TMP/block"
    awk -v block="$TMP/block" '
        /^static stream_module_t \*midi_modules\[\] =/ {
            while ((getline l < block) > 0) print l; skip = 1; next }
        skip && /^};/ { skip = 0; next }
        !skip { print }' "$REAL" > "$out"
    grep -q 'midi_modules\[\]' "$out" || fail "fixture lost the array"
}

expect_fail() { # file reason-grep name
    if "$CHECK" "$1" > "$TMP/out" 2>&1; then fail "$3: accepted"; fi
    grep -q "$2" "$TMP/out" || fail "$3: wrong message: $(cat "$TMP/out")"
}

# 1. The real engine passes. If this fails, the patch set lost the order.
"$CHECK" > "$TMP/out" 2>&1 || { cat "$TMP/out" >&2; fail "the real i_oalmusic.c was refused"; }
grep -q 'stream_eas_module stream_opl_module stream_fl_module' "$TMP/out" \
    || fail "the real order was not reported: $(cat "$TMP/out")"
pass "accepts the engine as it is"

# 2. Upstream's order: FluidSynth first. This is the shape a re-vendor brings
# back, and the one that made a fresh config play FluidSynth unasked (#596).
fixture "$TMP/upstream.c" '#if defined (HAVE_FLUIDSYNTH)' stream_fl_module '#endif' \
    '#if defined (HAVE_SONIVOX)' stream_eas_module '#endif' stream_opl_module
expect_fail "$TMP/upstream.c" 'must start with stream_eas_module' "upstream order"
grep -q 'must end with stream_fl_module' "$TMP/out" \
    || fail "upstream order: only one of the two violations named: $(cat "$TMP/out")"
pass "refuses upstream's order, naming both violations"

# 3. EAS lost its first place to OPL3 (the pre-#116 default).
fixture "$TMP/opl-first.c" stream_opl_module stream_eas_module stream_fl_module
expect_fail "$TMP/opl-first.c" 'must start with stream_eas_module' "OPL3 first"
pass "refuses OPL3 ahead of EAS"

# 4. FluidSynth not last: between EAS and OPL3 it is still the fallback for
# nothing, but a SoundFont would shift OPL3's saved index.
fixture "$TMP/fl-middle.c" stream_eas_module stream_fl_module stream_opl_module
expect_fail "$TMP/fl-middle.c" 'must end with stream_fl_module' "FluidSynth in the middle"
pass "refuses FluidSynth anywhere but last"

# 5. FluidSynth gone from the array: the order check cannot pass by default.
fixture "$TMP/no-fl.c" stream_eas_module stream_opl_module
expect_fail "$TMP/no-fl.c" 'must end with stream_fl_module' "FluidSynth missing"
pass "refuses an array without FluidSynth"

# 5b. An entry with a trailing comment is still an entry (review of PR #620):
# the check used to read "&stream_fl_module, // FluidSynth" as no entry at
# all and refuse a correct order.
fixture "$TMP/commented.c" stream_eas_module stream_opl_module stream_fl_module
sed -i.bak -e 's|&stream_fl_module,|\&stream_fl_module, // FluidSynth, last (#607)|' \
    -e 's|&stream_eas_module,|\&stream_eas_module, /* SONiVOX */|' "$TMP/commented.c"
grep -q 'stream_fl_module, // FluidSynth' "$TMP/commented.c" || fail "commented fixture did not apply"
"$CHECK" "$TMP/commented.c" > "$TMP/out" 2>&1 || fail "a commented entry was not read: $(cat "$TMP/out")"
grep -q 'stream_eas_module stream_opl_module stream_fl_module' "$TMP/out" \
    || fail "commented entries read wrongly: $(cat "$TMP/out")"
pass "reads entries that carry a trailing comment"

# 6. Fails closed: the array renamed, the file missing, the array empty.
sed 's/midi_modules\[\] =/midi_players[] =/' "$REAL" > "$TMP/renamed.c"
expect_fail "$TMP/renamed.c" 'no complete midi_modules initialiser' "renamed array"
expect_fail "$TMP/does-not-exist.c" 'not found' "missing file"
fixture "$TMP/empty.c" '#if 0' '#endif'
expect_fail "$TMP/empty.c" 'has no module entries' "empty array"
pass "fails closed on a renamed array, a missing file and an empty array"

echo "All check-midi-module-order tests passed."
