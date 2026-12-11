#!/bin/sh
# mcs doctor check; the logic is the Swift check of the same id.
exec "$(dirname "$0")/../../libexec/xcrew" doctor --check mobilebuildmcp/project-config
