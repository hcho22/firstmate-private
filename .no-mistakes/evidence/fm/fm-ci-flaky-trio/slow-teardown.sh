#!/usr/bin/env bash
# Stand-in for a slow CI host: run the real fm-teardown.sh, then stall 1.5 s
# before returning, as a descheduled runner would between cleanup's refusal and
# the case's next step.
"$REAL_TEARDOWN" "$@"; rc=$?
sleep 1.5
exit $rc
