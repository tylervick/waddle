#!/bin/bash
# Prints how many minutes ui-tests.yml's "Run UI tests" step may take: what
# is left of the job when the step is about to start, less a reserve for the
# steps after it, and never more than the caller's own cap.
#
# Why it exists: a test step that outlives its job leaves nothing behind. On
# 2026-12-19 both iPad shards of the nightly (run 50492237245) were stopped
# by the job's 110 minutes, 91 and 77 minutes into this step, with no job
# log, simulator log or result bundle. A fixed number cannot be right:
# settling the simulator took 17 and 32 minutes there, 12 to 16 as a rule
# and 67 once, and the tests of a green iPad shard have taken 81.
# docs/learnings/a-step-that-outlives-its-job-leaves-no-evidence.md
#
# The reserve is 8 minutes. The steps after the tests took 70 to 296 s in the
# 43 shard jobs that finished between 2026-12-15 and 12-17, and the latest
# green shard's tests ended 100.7 minutes into its 110 (job 153245667505),
# so 10 would have cut a run that passed.
#
# It prints at least 5, with a warning, when the settle has eaten the job: the
# step then fails at once with the evidence, which is the point, rather than
# being given a timeout of nothing.
#
# Usage: Scripts/ui-test-step-budget.sh <job-start-epoch> <job-limit-minutes> [cap-minutes]
#   An empty cap is no cap. Exit 2 on anything that is not a whole number:
#   a job that cannot work out its limit must say so, not run without one.
# Knob, for the suite: UI_TEST_BUDGET_NOW, the epoch to use as now.
set -euo pipefail

RESERVE=8
FLOOR=5

whole() { case "$1" in ''|*[!0-9]*) return 1 ;; esac; }

if [ $# -lt 2 ] || [ $# -gt 3 ] || ! whole "$1" || ! whole "$2" || { [ -n "${3:-}" ] && ! whole "$3"; }; then
    echo "usage: $0 <job-start-epoch> <job-limit-minutes> [cap-minutes], in whole numbers; got: $*" >&2
    exit 2
fi
start="$1" limit="$2" cap="${3:-}"
now="${UI_TEST_BUDGET_NOW:-$(date +%s)}"
if [ "$now" -lt "$start" ]; then
    echo "the job's start ($start) is after now ($now)" >&2
    exit 2
fi

# Rounded up, so that the part of a minute is never given away twice.
elapsed=$(( (now - start + 59) / 60 ))
budget=$((limit - elapsed - RESERVE))
if [ -n "$cap" ] && [ "$budget" -gt "$cap" ]; then budget="$cap"; fi
if [ "$budget" -lt "$FLOOR" ]; then
    echo "::warning::$elapsed of the job's $limit minutes were gone before the UI tests started; they get $FLOOR minutes and will not finish." >&2
    budget="$FLOOR"
fi
echo "UI tests get $budget minutes: $elapsed of the job's $limit are gone, $RESERVE are kept for the logs and uploads${cap:+, cap $cap}." >&2
echo "$budget"
