#!/bin/sh
# Lays the plugin API types the typecheck reads into .claude-plugin/types/, with no login: only an interactive session
# writes them, so this starts `claude --plugin-dir .` under a pseudo-terminal, waits until all four are there, and
# stops it (docs/findings.md, *Where the mod's API types come from*). It waits until they're written or claude ends,
# with no time limit of its own (*No budgets*).
set -eu
cd -P "$(dirname "$0")/.."
types=.claude-plugin/types
rm -rf "$types"

# The answers an interactive start waits on, onboarding done and this folder trusted, go into a throwaway config
# folder only. ~/.claude.json and ~/.claude are never read or written.
config=$(mktemp -d)
session=
# The shell reports each job it stops as Terminated, which is this script working, not a failure: its notices are
# dropped, and nothing else.
stop() {
  if [ -n "$session" ]; then
    children=$(pgrep -P "$session" || true)
    {
      for child in $children; do kill "$child" || true; done
      kill "$session" || true
      pkill -P $$ -x tail || true
      wait || true
    } 2>/dev/null
    for child in $children; do
      while kill -0 "$child" 2>/dev/null; do sleep 0.1; done
    done
  fi
  rm -rf "$config"
}
trap stop EXIT
here=$(pwd -P | sed 's/[\\"]/\\&/g')
printf '{"hasCompletedOnboarding":true,"projects":{"%s":{"hasTrustDialogAccepted":true}}}\n' "$here" > "$config/.claude.json"

laid() {
  for file in claude-code/index.d.ts claude-code-tools/index.d.ts claude-code-mcp/index.d.ts tsconfig.json; do
    [ -f "$types/$file" ] || return 1
  done
}

# The session's input is a pipe that stays open until it's stopped, so it never reads an end of input as a reason to
# quit. `script` can't take a FIFO there: it asks its input for terminal settings, which a FIFO refuses.
tail -f /dev/null | CLAUDE_CONFIG_DIR="$config" script -q /dev/null claude --plugin-dir . >/dev/null 2>&1 &
session=$!
until laid; do
  if ! kill -0 "$session" 2>/dev/null; then
    laid && break
    echo "api-types: claude ended before it wrote the API types into $types/. Run 'claude --plugin-dir .' here interactively to see what it stops on." >&2
    exit 1
  fi
  sleep 0.2
done
