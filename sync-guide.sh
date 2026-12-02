#!/usr/bin/env bash
# Bring burl's user guide into the site's notes.
#
#   ./sync-guide.sh           create the guide's notes, fill the empty ones
#   ./sync-guide.sh --check   write nothing; say what a sync would do
#
# This is how the guide's notes were first filled, on 2026-12-02, from
# docs/guide/*.md in burl's repository at tag v1.80.2: one note per page,
# under a note titled "Guide", itself under the site's top note.
#
# Since then the notes are the source (Paul, 2026-12-02) and are edited
# in burl. What is left for this script is --check, which names each note
# that differs from the repository's page.
#
# What it changes in a page on the way in:
#   - the "# Title" line is dropped; the note's title carries it
#   - a link to another guide page becomes a wiki link to that page's note
#     (the "#section" part is dropped: published pages have no anchors yet)
#   - a link to docs/how-to, docs/man or the README becomes a link to that
#     file on sourcehut, at the same release
#   - a picture under img/ is attached to the note
#
# It never overwrites. A note that already has text and differs from the
# repository's page is reported and left alone.
#
# Needs burl-mcp (the INSTALLED one; see BURL_MCP below), sqlite3, jq,
# perl and git on PATH.
set -euo pipefail

notebook=${SITE_NOTEBOOK:-$HOME/repos/burl/burl.burl}
root=${SITE_ROOT:-01a2376cb5237c078b5fe944e887a958}
repo=${BURL_REPO:-$HOME/repos/burl}
# burl-mcp migrates a notebook to its own format when it opens it, one way.
# So this must be the installed release, never a build of a checkout.
mcp=${BURL_MCP:-$HOME/.nix-profile/bin/burl-mcp}
web=https://git.sr.ht/~ninjapanzer/burl

fail() { echo "sync-guide: $*" >&2; exit 1; }

mode=${1:-}
case "$mode" in ""|--check) ;; *) fail "unknown argument: $mode" ;; esac
for tool in sqlite3 jq perl git; do
  command -v "$tool" >/dev/null || fail "$tool is not on PATH"
done
[ -x "$mcp" ] || fail "no burl-mcp at $mcp (set BURL_MCP to the installed one)"
[ -f "$notebook" ] || fail "no notebook at $notebook (set SITE_NOTEBOOK)"
# The release the site's guide describes: the newest tag on master.
ref=${GUIDE_REF:-$(git -C "$repo" describe --tags --abbrev=0 master)}
git -C "$repo" rev-parse -q --verify "$ref^{commit}" >/dev/null || fail "no commit $ref in $repo"

work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

q() { sqlite3 -readonly "file:$notebook?mode=ro" "$1"; }
sql_str() { printf "'%s'" "$(printf '%s' "$1" | sed "s/'/''/g")"; }
format_before=$(q "PRAGMA user_version;")

# One tool call against the notebook; prints the tool's JSON answer.
call() {
  local tool=$1 args=$2 out
  out=$({
    echo '{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05","capabilities":{},"clientInfo":{"name":"sync-guide","version":"1"}}}'
    echo '{"jsonrpc":"2.0","method":"notifications/initialized"}'
    jq -cn --arg t "$tool" --argjson a "$args" '{jsonrpc:"2.0",id:2,method:"tools/call",params:{name:$t,arguments:$a}}'
  } | "$mcp" --attach-root "$work" "$notebook" 2>"$work/mcp.err" | jq -c 'select(.id==2)')
  [ -n "$out" ] || { cat "$work/mcp.err" >&2; fail "$tool gave no answer"; }
  if [ "$(jq -r '.error != null or .result.isError == true' <<<"$out")" = true ]; then
    fail "$tool failed: $(jq -c '.error // .result.content' <<<"$out")"
  fi
  jq -r '.result.content[0].text' <<<"$out"
}

root_id=$(q "SELECT id FROM notes WHERE stable_id = '$root';")
[ -n "$root_id" ] || fail "no note with stable id $root in $notebook"

# The guide's pages, in the order its README lists them, README first.
git -C "$repo" show "$ref:docs/guide/README.md" > "$work/README.md"
{ echo README.md; grep -o '^- \[[^]]*\]([a-z-]*\.md)' "$work/README.md" | sed 's/.*(\(.*\))/\1/'; } > "$work/files"
listed=$(($(wc -l < "$work/files") - 1))
in_repo=$(git -C "$repo" ls-tree --name-only "$ref" docs/guide/ | grep -c '\.md$')
[ "$((listed + 1))" = "$in_repo" ] || fail "the guide's README lists $listed page(s) but docs/guide holds $in_repo .md file(s) at $ref"

# The note for a title under a parent: prints "id<TAB>stable_id", making
# the note when it is missing (in --check, prints nothing for a missing one).
note_for() {
  local parent=$1 title=$2 row
  row=$(q "SELECT id || char(9) || stable_id FROM notes WHERE parent_id = $parent AND title = $(sql_str "$title") AND archived = 0;")
  [ "$(printf '%s' "$row" | grep -c .)" -le 1 ] || fail "more than one note titled \"$title\" under note $parent"
  if [ -z "$row" ] && [ -z "$mode" ]; then
    call burl_note_create "$(jq -cn --arg t "$title" --argjson p "$parent" '{title:$t,parent_id:$p}')" > /dev/null
    row=$(q "SELECT id || char(9) || stable_id FROM notes WHERE parent_id = $parent AND title = $(sql_str "$title") AND archived = 0;")
    [ -n "$row" ] || fail "made a note titled \"$title\" and cannot find it"
    echo "sync-guide: made the note \"$title\"" >&2
  fi
  printf '%s' "$row"
}

# Pass 1: a note for every page. map: file, note id, stable id, title.
: > "$work/map"
missing=0
guide_id=
while read -r f; do
  git -C "$repo" show "$ref:docs/guide/$f" > "$work/$f"
  title=$(sed -n '1s/^# //p' "$work/$f")
  [ -n "$title" ] || fail "$f does not open with a \"# Title\" line"
  if [ "$f" = README.md ]; then
    title=Guide
    row=$(note_for "$root_id" "$title")
    guide_id=${row%%$'\t'*}
  elif [ -n "$guide_id" ]; then
    row=$(note_for "$guide_id" "$title")
  else
    row=
  fi
  if [ -z "$row" ]; then missing=$((missing + 1)); echo "sync-guide: would make the note \"$title\""; continue; fi
  printf '%s\t%s\t%s\n' "$f" "$row" "$title" >> "$work/map"
done < "$work/files"
if [ "$missing" -gt 0 ]; then
  echo "sync-guide: $missing note(s) to make; run without --check"
  exit 0
fi

# Pass 2: each page's text, with its links pointed at the notes.
transform() {
  MAP="$work/map" REF="$ref" WEB="$web" perl -e '
    my %n;
    open my $m, "<", $ENV{MAP} or die;
    while (<$m>) { chomp; my ($f, $id, $sid, $t) = split /\t/; $n{$f} = [$sid, $t]; }
    my ($web, $ref) = ($ENV{WEB}, $ENV{REF});
    my @l = <STDIN>;
    shift @l;                               # the "# Title" line
    shift @l while @l && $l[0] =~ /^\s*$/;
    for (@l) {
      # A table row cannot hold the "|" of a labelled wiki link.
      my $row = /^\|/;
      s{\[([^\]]+)\]\(([a-z-]+\.md|README\.md)(?:#[^)]*)?\)}{
        my ($text, $f) = ($1, $2);
        die "link to $f, which is not a guide page\n" unless $n{$f};
        $row ? "[[$n{$f}[1]::$n{$f}[0]]]" : "[[$n{$f}[1]::$n{$f}[0]|$text]]"
      }ge;
      # A link to a heading on the same page: the words stay, the link goes.
      s{\[([^\]]+)\]\(#[^)]*\)}{$1}g;
      s{\]\(img/([^)]+)\)}{]($1)}g;
      s{\]\(\.\./\.\./README\.md(#[^)]*)?\)}{"]($web" . ($1 // "") . ")"}ge;
      s{\]\(\.\./(how-to|man)/([^)]*)\)}{]($web/tree/$ref/item/docs/$1/$2)}g;
      s{/\)}{)}g if m{/item/docs/};
    }
    print @l;
  '
}

made=0 same=0 differ=0
while IFS=$'\t' read -r f id sid title; do
  transform < "$work/$f" > "$work/$f.out"
  # Nothing may still point at a file beside the page. "](name)" is the
  # guide showing what burl writes for a dropped picture, not a link.
  left=$(grep -o '\]([^)]*)' "$work/$f.out" | grep -v -e '^](https\?://' -e '^](name)$' -e '^]([^/]*\.png)$' || true)
  [ -z "$left" ] || fail "$f still has link(s) this script does not know how to point: $left"
  for pic in $(grep -o '\](img/[^)]*)' "$work/$f" | sed 's/^](img\/\(.*\))$/\1/' | sort -u); do
    have=$(q "SELECT count(*) FROM sqlar WHERE note_id = $id AND filename = $(sql_str "$pic");")
    [ "$have" != 0 ] && continue
    if [ -n "$mode" ]; then echo "sync-guide: would attach $pic to \"$title\""; continue; fi
    git -C "$repo" show "$ref:docs/guide/img/$pic" > "$work/$pic"
    call burl_attachment_add "$(jq -cn --argjson n "$id" --arg p "$work/$pic" '{note_id:$n,path:$p,mime:"image/png"}')" > /dev/null
    echo "sync-guide: attached $pic to \"$title\""
  done
  q "SELECT body FROM notes WHERE id = $id;" > "$work/$f.now"
  # Compared without trailing blank lines: sqlite3 adds a newline of its own.
  trim() { perl -0pe 's/\s+\z/\n/' "$1"; }
  if [ ! -s "$work/$f.now" ] || [ -z "$(tr -d '[:space:]' < "$work/$f.now")" ]; then
    if [ -n "$mode" ]; then echo "sync-guide: would fill \"$title\""; made=$((made + 1)); continue; fi
    call burl_note_set_body "$(jq -cn --argjson n "$id" --rawfile b "$work/$f.out" '{id:$n,body:$b,force:true}')" > /dev/null
    made=$((made + 1))
  elif diff -q <(trim "$work/$f.now") <(trim "$work/$f.out") > /dev/null; then
    same=$((same + 1))
  else
    differ=$((differ + 1))
    echo "sync-guide: \"$title\" (note $id) differs from docs/guide/$f at $ref; left alone"
  fi
done < "$work/map"

format_after=$(q "PRAGMA user_version;")
[ "$format_before" = "$format_after" ] || fail "the notebook's format moved from $format_before to $format_after: $mcp is not the release that wrote it. Tell Paul before anything else opens this file."
verb=filled; [ -z "$mode" ] || verb="to fill"
echo "sync-guide: guide at $ref -- $made $verb, $same already the same, $differ differ"
[ "$differ" = 0 ] || exit 3
