#!/bin/sh
# Crystal needs no build to extract: hand every .cr file under the source
# root to tools/index-files.sh, the way GitHub's Ruby and the
# codeql-kaleidoscope packs do.
#
# The extractor option `paths` (codeql-extractor.yml) narrows that to the
# .cr files under the directories it lists, which the CLI hands this
# script as CODEQL_EXTRACTOR_CRYSTAL_OPTION_PATHS.
set -eu

set --
if [ -n "${CODEQL_EXTRACTOR_CRYSTAL_OPTION_PATHS:-}" ]; then
  old_ifs=$IFS
  IFS=,
  for dir in $CODEQL_EXTRACTOR_CRYSTAL_OPTION_PATHS; do
    set -- "$@" "--also-match=${dir%/}/**"
  done
  IFS=$old_ifs
fi

exec "${CODEQL_DIST}/codeql" database index-files \
  --include-extension=.cr \
  "$@" \
  --size-limit=5m \
  --language=crystal \
  --working-dir=. \
  "$CODEQL_EXTRACTOR_CRYSTAL_WIP_DATABASE"
