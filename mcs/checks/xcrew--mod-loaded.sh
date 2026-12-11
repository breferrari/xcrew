#!/bin/sh
# mcs doctor check; the logic is the Swift check of the same id.
exec "$(dirname "$0")/../../libexec/xcrew" doctor --check xcrew/mod-loaded
