#!/bin/sh
# Called by `codeql test run` in each test directory: hand the directory's
# .cr files to tools/index-files.sh, as autobuild.sh does for a source
# root. A database a test run leaves behind (`*.testproj`) is passed over.
#
# A test directory with *.expansions.jsonl files gets those loaded too, by
# tools/expansions.sh: that is how a test of expanded code has any.
set -eu

"${CODEQL_DIST}/codeql" database index-files \
  --prune="**/*.testproj" \
  --include-extension=.cr \
  --size-limit=5m \
  --language=crystal \
  --working-dir=. \
  "$CODEQL_EXTRACTOR_CRYSTAL_WIP_DATABASE"

for expansions in ./*.expansions.jsonl; do
  [ -e "$expansions" ] || exit 0
done
"${CODEQL_EXTRACTOR_CRYSTAL_ROOT}/tools/expansions.sh" ./*.expansions.jsonl
