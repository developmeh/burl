#!/bin/sh
# Crystal needs no build to extract: hand every .cr file under the source
# root to tools/index-files.sh, the way GitHub's Ruby and the
# codeql-kaleidoscope packs do.
#
# The extractor option `paths` (codeql-extractor.yml) narrows that to the
# .cr files under the directories it lists, which the CLI hands this
# script as CODEQL_EXTRACTOR_CRYSTAL_OPTION_PATHS.
#
# With `--extractor-option crystal.expansions=PATH`, tools/expansions.sh
# then loads the macro expansions in PATH. Without the option nothing
# about macro expansion is read or written. An expansion in a file that
# `paths` left out is left out too.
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

"${CODEQL_DIST}/codeql" database index-files \
  --include-extension=.cr \
  "$@" \
  --size-limit=5m \
  --language=crystal \
  --working-dir=. \
  "$CODEQL_EXTRACTOR_CRYSTAL_WIP_DATABASE"

if [ -n "${CODEQL_EXTRACTOR_CRYSTAL_OPTION_EXPANSIONS:-}" ]; then
  "${CODEQL_EXTRACTOR_CRYSTAL_ROOT}/tools/expansions.sh" "$CODEQL_EXTRACTOR_CRYSTAL_OPTION_EXPANSIONS"
fi
