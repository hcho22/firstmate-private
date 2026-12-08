#!/bin/bash
lib=$1; P=$(mktemp -d); for t in perl bash sleep ls; do ln -s "$(command -v $t)" $P/$t; done
( . "$lib"; PATH=$P fm_run_timed 5 bash -c 'if { : >&2; } 2>/dev/null; then echo "cmd fd2 OPEN -> $(ls -l /dev/fd/2 2>/dev/null | sed "s/.*-> //")"; else echo "cmd fd2 closed"; fi; echo e >&2; exit 4' ) 2>&-
echo "rc=$?"; rm -rf $P
