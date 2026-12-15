#!/bin/sh
# Fails when the installed Claude Code words the notice for a result it saved to a file so that xcrew
# no longer reads the result back: the notice is built from the executable's own template.
# scripts/saved-notice.sh <Claude Code's executable>   the test bed is XCREW_TESTBED, else the clone beside this repository
set -eu
cd "$(dirname "$0")/.."
testbed=${XCREW_TESTBED:-../xcrew-testbed}
folder=$(mktemp -d)
# Laid out as Claude Code saves one: <config>/projects/<project>/<session>/tool-results/<file>.
saved="$folder/projects/-work-App/session/tool-results/mcp-test_sim-1.txt"
mkdir -p "$(dirname "$saved")"
# A real test run's JSON, which lists each test, as MobileBuildMCP returns it beside its text: the test bed's serial run.
plutil -extract structuredContent json -o "$saved" "$testbed/captures/raw/serial.json"
# A template literal, or, once the executable is compiled ahead of time, the two constants the path sits
# between: one ends "Output has been saved to ", and ".\nFormat: " follows the path. The first `${…}` of a
# template is the saved file, the rest its format. Exits 2 when the words are there but neither form can be read.
status=0
notice=$(SAVED="$saved" perl -0777 -ne '
  if (/(Output has been saved to \$\{[^}]*\}[^`]*)`/) {
    my ($t, $n) = ($1, 0); $t =~ s/\$\{[^}]*\}/$n++ ? "JSON" : $ENV{SAVED}/ge;
    print "Error: result (121,948 characters) exceeds maximum allowed tokens. $t"; exit 0
  }
  if (/\) exceeds maximum allowed tokens\. Output has been saved to / && /\.\nFormat: /) {
    print "Error: result (121,948 characters) exceeds maximum allowed tokens. Output has been saved to $ENV{SAVED}.\nFormat: JSON\n"; exit 0
  }
  exit(/Output has been saved to/ ? 2 : 1)' "$1") || status=$?
case $status in
  0) ;;
  2) echo "Claude Code's executable has the words 'Output has been saved to' but no template with them as text, so this check can't read the notice: rework scripts/saved-notice.sh" >&2; exit 1 ;;
  *) echo "Claude Code's executable has no 'Output has been saved to \${…}' notice: xcrew finds the saved file by its path, so check that the new notice still names it, then update the words scripts/saved-notice.sh looks for" >&2; exit 1 ;;
esac
printf '%s' "$notice" | libexec/xcrew report --server MobileBuildMCP --kind test | grep -qF "the full result is in $saved" && exit 0
echo "xcrew didn't read back a result saved under Claude Code's notice, which now reads \"$notice\": xcrew finds the saved file by an existing path in a tool-results folder, so check that the notice still names one" >&2
exit 1
