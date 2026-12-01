#!/bin/bash
# axe with retries: session creation times out now and then on this busy Mac.
# usage: ax.sh tap X Y | ax.sh <any axe subcommand and args>
U=FD2CD427-8A05-4F0F-B295-8A5A09A8CB51
if [ "$1" = tap ]; then set -- touch -x "$2" -y "$3" --down --up --delay 0.15; fi
for i in 1 2 3 4 5; do
  out=$(timeout 45 axe "$@" --udid "$U" 2>&1)
  case "$out" in *"Timed out"*) sleep 3 ;; *) echo "${out:-ok}" | tail -1; exit 0 ;; esac
done
echo "axe failed after retries: $*"; exit 1
