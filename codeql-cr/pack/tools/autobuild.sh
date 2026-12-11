#!/bin/sh
# Crystal needs no build to extract: hand every .cr file under the source
# root to tools/index-files.sh, the way GitHub's Ruby and the
# codeql-kaleidoscope packs do.
set -eu

exec "${CODEQL_DIST}/codeql" database index-files \
  --include-extension=.cr \
  --size-limit=5m \
  --language=crystal \
  --working-dir=. \
  "$CODEQL_EXTRACTOR_CRYSTAL_WIP_DATABASE"
