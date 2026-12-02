#!/usr/bin/env bash
# Publish the burl.app site from a subtree of a burl notebook.
#
#   ./publish.sh              build docs/ from the notebook; commit nothing
#   ./publish.sh --commit     also commit docs/ when it changed
#   ./publish.sh --push       commit, then push to origin
#   ./publish.sh --selftest   prove the subtree check fails when it should
#
# The site's pages are notes: one note (SITE_ROOT) and its descendants in
# the project's notebook (SITE_NOTEBOOK). A publish forks that subtree out
# into a notebook of its own, checks the fork holds nothing else, and has
# burl write it as static HTML into docs/, which GitHub Pages serves.
#
# Needs burl-backend (1.80.2 or newer), sqlite3 and jq on PATH.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
notebook=${SITE_NOTEBOOK:-$HOME/repos/burl/burl.burl}
# The note titled "burl" under the site plan. A stable id, so it survives
# the note being moved or renamed.
root=${SITE_ROOT:-01a2376cb5237c078b5fe944e887a958}
# Set once DNS points at GitHub Pages; until then the site is served at
# https://developmeh.github.io/burl/ and a CNAME file would break that.
domain=${SITE_DOMAIN:-}

fail() { echo "publish: $*" >&2; exit 1; }

# Every id in $1 (the fork's notes) must be in $2 (the subtree at home).
# Prints the strangers and returns 1 when there are any.
only_subtree() {
  local strangers
  strangers=$(comm -23 <(sort -u "$1") <(sort -u "$2"))
  [ -z "$strangers" ] && return 0
  echo "$strangers"
  return 1
}

if [ "${1:-}" = "--selftest" ]; then
  t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
  printf 'a\nb\n' > "$t/home"
  printf 'a\nb\n' > "$t/same"
  printf 'a\nb\nc\n' > "$t/extra"
  only_subtree "$t/same" "$t/home" >/dev/null || fail "selftest: a fork equal to the subtree was not allowed"
  if only_subtree "$t/extra" "$t/home" >/dev/null; then
    fail "selftest: a fork holding a note outside the subtree was allowed"
  fi
  echo "publish: selftest passed (an equal fork is allowed, a fork with a stranger is not)"
  exit 0
fi

mode=${1:-}
case "$mode" in ""|--commit|--push) ;; *) fail "unknown argument: $mode" ;; esac
for tool in burl-backend sqlite3 jq; do
  command -v "$tool" >/dev/null || fail "$tool is not on PATH"
done
[ -f "$notebook" ] || fail "no notebook at $notebook (set SITE_NOTEBOOK)"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# 1. Fork the subtree. No linked notes, no backlinks, no guidance: only
#    the root and its descendants leave home.
burl-backend fork "$notebook" "$root" "$work/site.burl" \
  --children=true --links-out=false --backlinks=false --guidance=false \
  > "$work/fork.json" 2> "$work/fork.err" \
  || { cat "$work/fork.err" >&2; fail "the fork failed"; }
copy_id=$(jq -r '.copy_id // empty' "$work/fork.json")
[ -n "$copy_id" ] || fail "the fork printed no copy_id: $(cat "$work/fork.json")"

# This fork is published, never merged back, so home need not remember it.
burl-backend forget "$notebook" "$copy_id" > "$work/forget.out" 2>&1 \
  || { cat "$work/forget.out" >&2; fail "could not forget fork $copy_id"; }

# 2. The fork holds only the subtree. Compared by stable id, which a fork
#    keeps; the subtree is read from home, read-only.
sqlite3 -readonly "file:$notebook?mode=ro" "
  WITH RECURSIVE sub(id) AS (
    SELECT id FROM notes WHERE stable_id = '$root'
    UNION ALL
    SELECT n.id FROM notes n JOIN sub ON n.parent_id = sub.id)
  SELECT stable_id FROM notes WHERE id IN (SELECT id FROM sub);" > "$work/home.ids"
[ -s "$work/home.ids" ] || fail "no note with stable id $root in $notebook"
sqlite3 -readonly "file:$work/site.burl?mode=ro" "SELECT stable_id FROM notes;" > "$work/fork.ids"
[ -s "$work/fork.ids" ] || fail "the fork holds no notes"
if ! strangers=$(only_subtree "$work/fork.ids" "$work/home.ids"); then
  fail "the fork holds notes outside the site's subtree, nothing was published: $strangers"
fi
guidance=$(sqlite3 -readonly "file:$work/site.burl?mode=ro" "SELECT count(*) FROM guidance_blocks;")
[ "$guidance" = 0 ] || fail "the fork carries $guidance line(s) of guidance, nothing was published"

# 3. burl writes the pages.
burl-backend publish-html "$work/site.burl" "$work/out" > "$work/publish.out" 2>&1 \
  || { cat "$work/publish.out" >&2; fail "publish-html failed"; }
notes=$(wc -l < "$work/fork.ids")
pages=$(find "$work/out/notes" -maxdepth 1 -name '*.html' | wc -l)
[ "$pages" = "$notes" ] || fail "$notes note(s) in the fork but $pages page(s) written"

# 4. The front page. publish-html writes index.html as a list of notes,
#    and the root note as notes/<id>-<title>.html. Until publish-html can
#    write a chosen note as index.html itself, the root note's page is
#    copied over the list: its "index" link and its title line are dropped
#    (the body opens with its own heading), and its links, which were
#    written relative to notes/, are pointed there.
root_id=$(sqlite3 -readonly "file:$work/site.burl?mode=ro" "SELECT id FROM notes WHERE stable_id = '$root';")
root_page=$(find "$work/out/notes" -maxdepth 1 -name "$root_id-*.html")
[ -f "$root_page" ] || fail "no page for the root note (id $root_id) in the published folder"
grep -q '^<nav class="burl-nav">' "$root_page" || fail "the root page has no nav line; publish-html's output changed, read step 4"
sed -e '/^<nav class="burl-nav">.*<\/nav>$/d' \
    -e '0,/^<h1>.*<\/h1>$/{/^<h1>.*<\/h1>$/d}' \
    -e 's#\(src\|href\)="\([0-9][0-9]*-[^"]*\)"#\1="notes/\2"#g' \
    "$root_page" > "$work/out/index.html"

# 5. Into docs/, whole: a page whose note is gone goes with it.
rm -rf "$here/docs"
cp -r "$work/out" "$here/docs"
touch "$here/docs/.nojekyll"
[ -z "$domain" ] || printf '%s\n' "$domain" > "$here/docs/CNAME"
echo "publish: wrote $notes page(s) to $here/docs from note $root"

[ -n "$mode" ] || exit 0
cd "$here"
git add -A docs
if git diff --cached --quiet; then
  echo "publish: docs/ is unchanged, nothing to commit"
else
  git commit -q -m "Publish the site from the notebook ($notes page(s))"
  echo "publish: committed $(git rev-parse --short HEAD)"
fi
if [ "$mode" = "--push" ]; then
  git push -q origin HEAD
  echo "publish: pushed"
fi
