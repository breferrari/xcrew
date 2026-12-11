#!/bin/sh
# Type-checks the mod against the API types Claude Code writes into .claude-plugin/types/ when an interactive session
# loads it. They are gitignored (they list the MCP tools connected on the machine that wrote them); scripts/api-types.sh
# lays them without a login, as CI does before it runs this.
set -eu
cd "$(dirname "$0")/.."
if [ ! -f .claude-plugin/types/claude-code/index.d.ts ]; then
  echo "typecheck: no API types yet. Run scripts/api-types.sh, which lays them without a login, then rerun." >&2
  exit 1
fi
exec npx --yes --package typescript@5.6.3 tsc -p . --noEmit
