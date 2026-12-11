#!/bin/sh
# Writes the title, then the body, of the issue the weekly canary opens, from how its job ended ($1, GitHub's
# job.status), its run's address ($2) and the file its failing step left its errors in ($3). A scheduled run ends
# cancelled only when a step hung until GitHub's job limit, so that issue says so, and leaves out the errors file,
# which a step that passed may have written.
set -eu
status=$1
run=$2
reasons=$3
if [ "$status" = cancelled ]; then
  echo "Canary hung"
  echo "The weekly canary was cancelled at GitHub's job limit: a step waited on something that never came, such as a dialog in a new release. Its log shows which: $run"
  exit 0
fi
echo "Canary failed"
echo "The weekly canary failed against the newest upstream versions: $run"
if [ -s "$reasons" ]; then
  echo
  cat "$reasons"
fi
