#!/bin/sh
# Called by `codeql test run` in each test directory: hand the directory's
# .cr files to tools/index-files.sh, as autobuild.sh does for a source
# root. A database a test run leaves behind (`*.testproj`) is passed over.
set -eu

exec "${CODEQL_DIST}/codeql" database index-files \
  --prune="**/*.testproj" \
  --include-extension=.cr \
  --size-limit=5m \
  --language=crystal \
  --working-dir=. \
  "$CODEQL_EXTRACTOR_CRYSTAL_WIP_DATABASE"
