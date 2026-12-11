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
# `script` starts claude as a process group's leader, and claude starts the plugin's MCP servers in that group, so the
# whole group is stopped and waited for, even after claude itself has ended; its id is the one claude's shell wrote.
# The shell reports each job stopped here as Terminated, which is this script working, not a failure, so this block's
# messages are dropped: what it stops has already done its part.
stop() {
  if [ -n "$session" ]; then
    {
      group=$(cat "$config/group" 2>/dev/null || true)
      [ -z "$group" ] || kill -- "-$group" || true
      kill "$session" || true
      pkill -P $$ -x tail || true
      wait || true
      [ -z "$group" ] || while pgrep -g "$group" >/dev/null; do sleep 0.1; done
    } 2>/dev/null
  fi
  rm -rf "$config"
}
trap stop EXIT
here=$(pwd -P | sed 's/[\\"]/\\&/g')
printf '{"hasCompletedOnboarding":true,"projects":{"%s":{"hasTrustDialogAccepted":true}}}\n' "$here" > "$config/.claude.json"

# Written: each of the four has content. Laid: written, and no size changed since the last look, so claude isn't
# stopped halfway through writing one.
sizes=
written() {
  now=
  for file in claude-code/index.d.ts claude-code-tools/index.d.ts claude-code-mcp/index.d.ts tsconfig.json; do
    [ -s "$types/$file" ] || return 1
    now="$now $(wc -c < "$types/$file")"
  done
}
laid() {
  written || return 1
  [ "$now" = "$sizes" ] && return 0
  sizes=$now
  return 1
}

# The session's input is a pipe that stays open until it's stopped, so it never reads an end of input as a reason to
# quit. `script` can't take a FIFO there: it asks its input for terminal settings, which a FIFO refuses.
echo "api-types: waiting for 'claude --plugin-dir .' to write the API types; it's stopped once they're written." >&2
# shellcheck disable=SC2016 # claude's own shell expands $$ and $1, to write its process group's id.
tail -f /dev/null | CLAUDE_CONFIG_DIR="$config" script -q /dev/null sh -c 'echo $$ > "$1/group" && exec claude --plugin-dir .' sh "$config" >/dev/null 2>&1 &
session=$!
until laid; do
  if ! kill -0 "$session" 2>/dev/null; then
    written && break
    echo "api-types: claude ended before it wrote the API types into $types/. Run 'claude --plugin-dir .' here interactively to see what it stops on." >&2
    exit 1
  fi
  sleep 0.2
done
