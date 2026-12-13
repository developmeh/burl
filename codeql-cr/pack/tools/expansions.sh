#!/bin/sh
# expansions.sh FILE...: loads macro expansions into the database being
# made. Each FILE is what codeql-cr/expanded/run.sh printed for one run of
# the compiler, and a directory stands for the *.jsonl files in it.
# autobuild.sh and qltest.sh call this after the source files are in, from
# the source root; with no expansions to load they do not call it, and
# the database is the code as written and nothing else.
#
# The reading is the parser's, like the rest of the extractor. Nothing
# here runs the compiler.
set -eu

list=$(mktemp)
trap 'rm -f "$list"' EXIT

# The files of the database are the ones the extractor copied into the
# source archive, each under its absolute path.
archive=$CODEQL_EXTRACTOR_CRYSTAL_SOURCE_ARCHIVE_DIR
if [ -d "$archive" ]; then
  (cd "$archive" && find . -type f -name '*.cr' | sed 's/^\.//') >"$list"
fi

for input in "$@"; do
  if [ -d "$input" ]; then
    set -- "$@" "$input"/*.jsonl
  else
    set -- "$@" "$input"
  fi
  shift
done

"${CODEQL_EXTRACTOR_CRYSTAL_ROOT}/tools/${CODEQL_PLATFORM}/codeql-cr-extractor" expansions \
  --source-root "$PWD" \
  --file-list "$list" \
  --output-dir "$CODEQL_EXTRACTOR_CRYSTAL_TRAP_DIR" \
  "$@"
