#!/usr/bin/env bash
# Adversarial stand-in for a regressed fm-teardown.sh: it is refused on the
# lifecycle lock like the real one, but still deletes the persisted merge
# authority. The fixed test must catch this.
"$REAL_TEARDOWN" "$@"; rc=$?
rm -f "$FM_HOME/state/task-a.merge-authority"
exit $rc
