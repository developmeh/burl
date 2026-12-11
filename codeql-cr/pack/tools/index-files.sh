#!/bin/sh
# Called by `codeql database index-files` with a file holding the list of
# files to extract.
set -eu

exec "${CODEQL_EXTRACTOR_CRYSTAL_ROOT}/tools/${CODEQL_PLATFORM}/codeql-cr-extractor" extract \
  --file-list "$1" \
  --source-archive-dir "$CODEQL_EXTRACTOR_CRYSTAL_SOURCE_ARCHIVE_DIR" \
  --output-dir "$CODEQL_EXTRACTOR_CRYSTAL_TRAP_DIR"
