#!/usr/bin/env bash
# no-burl-check.sh <shard-dir>: codeql-cr stays extractable from burl.
#
# Refuses, naming each file and line:
#   - `Burl::` anywhere under <shard-dir>/src, comments included, because
#     a comment that names burl's namespace is where a reference starts;
#   - a relative `require` under src whose path leaves <shard-dir>, which
#     would compile burl's sources into the extractor without naming Burl::.
#
# Exit 0 clean, 1 refused, 2 usage. checks.codeql-cr-no-burl runs it on
# the shard and on two planted copies, and requires the copies refused.
set -euo pipefail
shard="${1:?usage: no-burl-check.sh <shard-dir>}"
src="$shard/src"
[ -d "$src" ] || { echo "no-burl-check: $src is not a directory" >&2; exit 2; }
shard_abs="$(cd "$shard" && pwd -P)"

bad=0
while IFS= read -r hit; do
  echo "no-burl-check: $hit: codeql-cr names burl's namespace" >&2
  bad=1
done < <(grep -rn --include='*.cr' 'Burl::' "$src" || true)

while IFS=: read -r file line text; do
  path="$(sed -n 's/^[[:space:]]*require[[:space:]]*"\(\.[^"]*\)".*/\1/p' <<<"$text")"
  [ -n "$path" ] || continue
  target="$(realpath -m "$(dirname "$file")/$path")"
  case "$target" in
    "$shard_abs"/*) ;;
    *)
      echo "no-burl-check: $file:$line: require \"$path\" leaves codeql-cr ($target)" >&2
      bad=1
      ;;
  esac
done < <(grep -rn --include='*.cr' '^[[:space:]]*require[[:space:]]*"\.' "$src" || true)

if [ "$bad" -ne 0 ]; then
  echo "no-burl-check: REFUSED -- codeql-cr must not depend on burl (codeql-cr/shard.yml)." >&2
  exit 1
fi
echo "no-burl-check: $(find "$src" -name '*.cr' | wc -l) files under $src name nothing of burl's"
