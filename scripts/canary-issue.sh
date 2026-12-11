#!/bin/sh
# Opens the issue the weekly canary files, from how its job ended ($1, GitHub's job.status), its run's address ($2) and
# the file its failing step left its errors in ($3). A scheduled run ends cancelled when a step hung until GitHub's job
# limit, or when someone cancels it by hand, so that issue says which is likely, and leaves out the errors file, which
# a step that passed may have written.
set -eu
status=$1
run=$2
reasons=$3
if [ "$status" = cancelled ]; then
  title="Canary hung"
  body="The weekly canary was cancelled, most likely at GitHub's job limit: a step waited on something that never came, such as a dialog in a new release. Its log shows which: $run

If someone cancelled it by hand, close this."
else
  title="Canary failed"
  body="The weekly canary failed against the newest upstream versions: $run"
  if [ -s "$reasons" ]; then body=$(printf '%s\n\n%s' "$body" "$(cat "$reasons")"); fi
fi
title="$title $(date -u +%Y-%m-%d)"
# A repository without the canary label still gets the issue.
gh issue create --title "$title" --label canary --body "$body" || gh issue create --title "$title" --body "$body"
