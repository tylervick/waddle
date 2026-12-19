#!/bin/bash
# Works out how long ui-tests.yml's "Run UI tests" step may take: what is
# left of the job when the step is about to start, less a reserve for the
# steps after it, and never more than the caller's own cap.
#
# Why it exists: a test step that outlives its job leaves nothing behind. On
# 2026-12-19 both iPad shards of the nightly (run 50492237245) were stopped
# by the job's limit, 91 and 77 minutes into this step, with no job log,
# simulator log or result bundle. A fixed number cannot be right: settling
# the simulator took 17 and 32 minutes there, 12 to 16 as a rule and 67 once.
# docs/learnings/a-step-that-outlives-its-job-leaves-no-evidence.md
#
# RESERVE is the sum of the limits of the steps that keep the evidence
# (describe 2, result bundle 3, retry bundle 2, collect the simulator log 5,
# upload it 3, unmount report 1), and 1 for the job's own clean-up. The suite
# adds them up from the workflow. STOP is for Scripts/ui-test-watchdog.sh to
# end xcodebuild between the tests' deadline and the step's limit.
#
# The slowest full shard measured (job 147283142845, 2026-12-08) started its
# tests 18.4 minutes in and needed 84.3. Of a 125-minute job it gets 87.
#
# With fewer than MINIMUM minutes for the tests it fails instead, and they
# are not started: the time left is the evidence's.
#
# Usage: Scripts/ui-test-step-budget.sh <job-start-epoch> <job-limit-minutes> [cap-minutes]
#   Prints three lines for GITHUB_OUTPUT: minutes (for the tests), deadline
#   (the same as an epoch, for the watchdog), step (the step's
#   timeout-minutes). An empty cap is no cap. Exit 1 when there is too little
#   time, 2 on anything that is not a whole number; nothing is printed then.
# Knob, for the suite: UI_TEST_BUDGET_NOW, the epoch to use as now.
set -euo pipefail

RESERVE=17
STOP=2
MINIMUM=5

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
budget=$((limit - elapsed - RESERVE - STOP))
if [ "$budget" -lt "$MINIMUM" ]; then
    echo "::error title=UI tests not started::$elapsed of the job's $limit minutes were gone before the UI tests could start (a slow simulator settle, as a rule), so no test ran. The rest is kept for the logs. Re-run the job." >&2
    exit 1
fi
if [ -n "$cap" ] && [ "$budget" -gt "$cap" ]; then budget="$cap"; fi
echo "UI tests get $budget minutes: $elapsed of the job's $limit are gone, $STOP are kept to stop xcodebuild and $RESERVE for the logs and uploads${cap:+; the cap is $cap}." >&2
echo "minutes=$budget"
echo "deadline=$((now + budget * 60))"
echo "step=$((budget + STOP))"
