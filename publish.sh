#!/usr/bin/env bash
# Publish the burl site from a subtree of a burl notebook.
#
#   ./publish.sh --cut        take a new version of the site from the notebook
#   ./publish.sh --status     say when the kept version was cut, and which
#                             notes have changed in the notebook since
#   ./publish.sh              build docs/ from the kept version; commit nothing
#   ./publish.sh --commit     also commit docs/ when it changed
#   ./publish.sh --push       commit, then push to origin
#   ./publish.sh --selftest   prove the subtree check fails when it should
#
# The site's pages are notes: one note (SITE_ROOT) and its descendants in
# the project's notebook (SITE_NOTEBOOK). Those notes move ahead of the
# site as work is done, so the site is not built from them directly.
# --cut forks the subtree out into a notebook of its own, checks the fork
# holds nothing else, and keeps it (SITE_PUBLISHED). Every build has burl
# write that kept version as static HTML into docs/, which GitHub Pages
# serves. The site changes only when someone cuts.
#
# The kept version is site.burl in this repository, committed with the
# pages it wrote (Paul, 2026-12-02), so the repository holds the fork the
# site came from and its history. It is a notebook, so it shows more than
# the pages do: the names and public keys of the machines that sign the
# home notebook, and which program on which host wrote each line and when.
#
# Needs burl-backend (1.80.2 or newer), sqlite3 and jq on PATH.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
notebook=${SITE_NOTEBOOK:-$HOME/repos/burl/burl.burl}
# The note titled "burl" under the site plan. A stable id, so it survives
# the note being moved or renamed.
root=${SITE_ROOT:-01a2376cb5237c078b5fe944e887a958}
kept=${SITE_PUBLISHED:-$here/site.burl}
# The site's own domain, written to docs/CNAME for GitHub Pages. Its DNS
# must point at GitHub Pages before this is changed.
domain=${SITE_DOMAIN:-burl.developmeh.com}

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
case "$mode" in ""|--commit|--push|--cut|--status) ;; *) fail "unknown argument: $mode" ;; esac
for tool in burl-backend sqlite3 jq; do
  command -v "$tool" >/dev/null || fail "$tool is not on PATH"
done

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ro() { sqlite3 -readonly "file:$1?mode=ro" "$2"; }

# The site's subtree as the notebook has it now: one "stable id" per line.
home_ids() {
  [ -f "$notebook" ] || fail "no notebook at $notebook (set SITE_NOTEBOOK)"
  ro "$notebook" "
    WITH RECURSIVE sub(id) AS (
      SELECT id FROM notes WHERE stable_id = '$root'
      UNION ALL
      SELECT n.id FROM notes n JOIN sub ON n.parent_id = sub.id)
    SELECT stable_id FROM notes WHERE id IN (SELECT id FROM sub);" > "$work/home.ids"
  [ -s "$work/home.ids" ] || fail "no note with stable id $root in $notebook"
}

if [ "$mode" = "--cut" ]; then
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
  home_ids
  ro "$work/site.burl" "SELECT stable_id FROM notes;" > "$work/fork.ids"
  [ -s "$work/fork.ids" ] || fail "the fork holds no notes"
  if ! strangers=$(only_subtree "$work/fork.ids" "$work/home.ids"); then
    fail "the fork holds notes outside the site's subtree, nothing was kept: $strangers"
  fi
  guidance=$(ro "$work/site.burl" "SELECT count(*) FROM guidance_blocks;")
  [ "$guidance" = 0 ] || fail "the fork carries $guidance line(s) of guidance, nothing was kept"

  # 3. Keep it, as one file with nothing left beside it. Earlier versions
  #    are in this repository's history.
  sqlite3 "$work/site.burl" "PRAGMA journal_mode = DELETE;" > /dev/null
  mkdir -p "$(dirname "$kept")"
  rm -f "$kept-shm" "$kept-wal"
  mv -f "$work/site.burl" "$kept"
  date -u +%Y-%m-%dT%H:%M:%SZ > "$kept.cut"
  echo "publish: cut a version of $(wc -l < "$work/fork.ids") note(s) from note $root, kept at $kept"
  echo "publish: the site is unchanged until you run ./publish.sh --push"
  exit 0
fi

[ -f "$kept" ] || fail "no kept version at $kept; run ./publish.sh --cut first"
cut_at=$(cat "$kept.cut" 2>/dev/null || echo "an unrecorded time")
# Read from a copy, so nothing is written beside the kept file.
cp "$kept" "$work/kept.burl"

if [ "$mode" = "--status" ]; then
  home_ids
  ids=$(sed "s/.*/'&'/" "$work/home.ids" | paste -sd,)
  # One line per note: stable id, title, and a hash of title and body.
  row="stable_id, replace(title, '|', '/'), hex(sha3(title || char(0) || body))"
  ro "$notebook" "SELECT $row FROM notes WHERE stable_id IN ($ids) ORDER BY 1;" > "$work/now"
  ro "$work/kept.burl" "SELECT $row FROM notes ORDER BY 1;" > "$work/then"
  echo "publish: the kept version was cut at $cut_at and holds $(wc -l < "$work/then") note(s)"
  changed=0
  while IFS='|' read -r sid title _; do
    then_row=$(grep "^$sid|" "$work/then" || true)
    now_row=$(grep "^$sid|" "$work/now")
    if [ -z "$then_row" ]; then echo "  new in the notebook: $title"; changed=$((changed + 1))
    elif [ "$then_row" != "$now_row" ]; then echo "  changed in the notebook: $title"; changed=$((changed + 1)); fi
  done < "$work/now"
  while IFS='|' read -r sid title _; do
    grep -q "^$sid|" "$work/now" || { echo "  gone from the notebook: $title"; changed=$((changed + 1)); }
  done < "$work/then"
  [ "$changed" != 0 ] || echo "  the notebook's site notes are the same as the kept version"
  [ "$changed" = 0 ] || echo "publish: $changed note(s) differ; ./publish.sh --cut takes them"
  exit 0
fi

# 4. burl writes the pages, from the kept version. Checked again here:
#    this file is what gets published, whenever it was cut.
guidance=$(ro "$work/kept.burl" "SELECT count(*) FROM guidance_blocks;")
[ "$guidance" = 0 ] || fail "the kept version carries $guidance line(s) of guidance, nothing was published"
cp "$work/kept.burl" "$work/site.burl"
burl-backend publish-html "$work/site.burl" "$work/out" > "$work/publish.out" 2>&1 \
  || { cat "$work/publish.out" >&2; fail "publish-html failed"; }
notes=$(ro "$work/kept.burl" "SELECT count(*) FROM notes;")
pages=$(find "$work/out/notes" -maxdepth 1 -name '*.html' | wc -l)
[ "$pages" = "$notes" ] || fail "$notes note(s) in the kept version but $pages page(s) written"

# 5. The front page. publish-html writes index.html as a list of notes,
#    and the root note as notes/<id>-<title>.html. Until publish-html can
#    write a chosen note as index.html itself, the root note's page is
#    copied over the list: its "index" link and its title line are dropped
#    (the body opens with its own heading), and its links, which were
#    written relative to notes/, are pointed there.
root_id=$(ro "$work/kept.burl" "SELECT id FROM notes WHERE stable_id = '$root';")
[ -n "$root_id" ] || fail "the kept version has no note with stable id $root"
root_page=$(find "$work/out/notes" -maxdepth 1 -name "$root_id-*.html")
[ -f "$root_page" ] || fail "no page for the root note (id $root_id) in the published folder"
grep -q '^<nav class="burl-nav">' "$root_page" || fail "the root page has no nav line; publish-html's output changed, read step 5"
sed -e '/^<nav class="burl-nav">.*<\/nav>$/d' \
    -e '0,/^<h1>.*<\/h1>$/{/^<h1>.*<\/h1>$/d}' \
    -e 's#\(src\|href\)="\([0-9][0-9]*-[^"]*\)"#\1="notes/\2"#g' \
    "$root_page" > "$work/out/index.html"

# 6. Into docs/, whole: a page whose note is gone goes with it.
rm -rf "$here/docs"
cp -r "$work/out" "$here/docs"
touch "$here/docs/.nojekyll"
[ -z "$domain" ] || printf '%s\n' "$domain" > "$here/docs/CNAME"
echo "publish: wrote $notes page(s) to $here/docs from the version cut at $cut_at"

[ -n "$mode" ] || exit 0
cd "$here"
git add -A docs
case "$kept" in "$here"/*) git add -- "$kept" "$kept.cut" ;; esac
if git diff --cached --quiet; then
  echo "publish: nothing changed, nothing to commit"
else
  git commit -q -m "Publish the site from the version cut at $cut_at ($notes page(s))"
  echo "publish: committed $(git rev-parse --short HEAD)"
fi
if [ "$mode" = "--push" ]; then
  git push -q origin HEAD
  echo "publish: pushed"
fi
