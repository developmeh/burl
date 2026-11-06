#!/usr/bin/env bash
# Specs for bin/burl-notebook, the launcher Claude Code starts as the mod's
# own MCP server. `claude plugin test` runs only TypeScript, so
# checks.claude-mod-launcher runs this file instead.
#
#   tests/launcher-spec.sh <path to burl-notebook>
#
# A fake burl-mcp on PATH stands for the real one: it prints the path it
# was given and the two variables the mod reads, and exits. So "served X"
# means the launcher ran burl-mcp on X, and anything the stand-in prints is
# the stand-in.
set -u

launcher=$(realpath "$1")
work=$(mktemp -d)
trap 'chmod -R u+rwx "$work"; rm -rf "$work"' EXIT
failures=0

fail() { echo "FAILED: $*"; failures=$((failures + 1)); }
pass() { echo "ok: $*"; }

mkdir -p "$work/bin"
# Its first line names bash by path: a build sandbox has no /usr/bin/env.
{ echo "#!$(command -v bash)"; cat <<'EOF'; } >"$work/bin/burl-mcp"
echo "burl-mcp $*"
echo "state=${BURL_MOD_NOTEBOOK_STATE-<unset>}"
echo "notebook=${BURL_MOD_NOTEBOOK-<unset>}"
EOF
chmod +x "$work/bin/burl-mcp"

# Runs the launcher from `dir` with HOME at $work/home, the fake burl-mcp
# first on PATH, and the rest of the environment as given. Its input is one
# ping, so the stand-in, when it runs, answers with $pong and ends; the fake
# burl-mcp ignores it.
ping='{"jsonrpc":"2.0","id":9,"method":"ping"}'
pong='{"jsonrpc":"2.0","id":9,"result":{}}'
launch() {
  local dir=$1
  shift
  (cd "$dir" && env -i PATH="$work/bin:$PATH" HOME="$work/home" "$@" "$launcher" <<<"$ping" 2>"$work/stderr")
}

expect() {
  local name=$1 want=$2 got=$3
  if [ "$got" = "$want" ]; then pass "$name"; else fail "$name"$'\n'"  want: ${want//$'\n'/$'\n'        }"$'\n'"  got:  ${got//$'\n'/$'\n'        }"; fi
}

# A notebook as the launcher sees one: SQLite's 16-byte header, then
# user_version at bytes 60-63, which burl sets (33 in 1.71.0) and a SQLite
# file made by anything else leaves 0. The launcher reads only these 64
# bytes, so the rest is filler; `touch` makes a 0-byte file, which it must
# refuse. `foreign` is the same header with user_version 0, as a notebook
# restored through `sqlite3 .dump` has.
header() {
  printf 'SQLite format 3\000'
  head -c 44 /dev/zero
  printf "$1"
  printf 'filler'
}
mknb() {
  local path
  for path in "$@"; do header '\000\000\000\041' >"$path"; done
}
foreign() { header '\000\000\000\000' >"$1"; }

# A tree for the walk: $work/home is HOME, and repo/ is a checkout inside
# it, so the walk from repo/a/b stops at repo/.
mkdir -p "$work/home/repo/.git" "$work/home/repo/a/b"
home=$work/home
repo=$home/repo

# --- 1. BURL_MCP_SERVER: the stand-in runs, and no .burl is opened. -------
# project.burl here is a FIFO with no writer: anything opening it to read
# blocks, and `timeout` turns that into a failure.
mkfifo "$repo/a/b/project.burl"
out=$(cd "$repo/a/b" && env -i PATH="$work/bin:$PATH" HOME="$home" BURL_MCP_SERVER=burl-burl \
  timeout 5 "$launcher" <<<"$ping" 2>"$work/stderr")
status=$?
expect "aside: exits 0 at end of input" 0 "$status"
expect "aside: the stand-in answers, and burl-mcp never runs" "$pong" "$out"
expect "aside: one stderr line names the variable" \
  "burl-notebook: BURL_MCP_SERVER=burl-burl is set; this server runs empty on purpose." "$(cat "$work/stderr")"
rm "$repo/a/b/project.burl"

# Control: the same FIFO DOES block a launcher that opens it, so the
# assertion above can fail.
mkfifo "$work/fifo.burl"
if timeout 2 cat "$work/fifo.burl" >/dev/null 2>&1; then fail "CONTROL: reading the FIFO did not block"; else pass "CONTROL: reading the FIFO blocks"; fi
rm "$work/fifo.burl"

mknb "$repo/project.burl"
expect "aside: a blank BURL_MCP_SERVER counts as unset" \
  "burl-mcp $repo/project.burl"$'\n'"state=served"$'\n'"notebook=$repo/project.burl" \
  "$(launch "$repo" BURL_MCP_SERVER='   ')"
rm "$repo/project.burl"

# --- 2. BURL_NOTEBOOK. -----------------------------------------------------
mknb "$work/elsewhere.burl" "$repo/a/rel.burl" "$repo/project.burl"
expect "notebook: an absolute path is served" \
  "burl-mcp $work/elsewhere.burl"$'\n'"state=served"$'\n'"notebook=$work/elsewhere.burl" \
  "$(launch "$repo/a/b" BURL_NOTEBOOK="$work/elsewhere.burl")"
expect "notebook: a relative path resolves against the starting directory" \
  "burl-mcp $repo/a/rel.burl"$'\n'"state=served"$'\n'"notebook=$repo/a/rel.burl" \
  "$(launch "$repo/a" BURL_NOTEBOOK=rel.burl)"
expect "notebook: beats a project.burl the walk would find" \
  "burl-mcp $work/elsewhere.burl"$'\n'"state=served"$'\n'"notebook=$work/elsewhere.burl" \
  "$(launch "$repo" BURL_NOTEBOOK="$work/elsewhere.burl")"
out=$(launch "$repo" BURL_NOTEBOOK="$work/missing.burl")
expect "notebook: a missing file runs the stand-in, not burl-mcp" "$pong" "$out"
expect "notebook: a missing file is said on stderr" \
  "burl-notebook: BURL_NOTEBOOK names $work/missing.burl, which does not exist." "$(cat "$work/stderr")"
rm "$work/elsewhere.burl" "$repo/a/rel.burl" "$repo/project.burl"

# --- 3. The walk. ----------------------------------------------------------
mknb "$repo/project.burl"
expect "walk: finds project.burl two levels up" \
  "burl-mcp $repo/project.burl"$'\n'"state=served"$'\n'"notebook=$repo/project.burl" \
  "$(launch "$repo/a/b")"
mknb "$repo/a/notes.burl"
expect "walk: the nearest directory wins" \
  "burl-mcp $repo/a/notes.burl"$'\n'"state=served"$'\n'"notebook=$repo/a/notes.burl" \
  "$(launch "$repo/a/b")"
mknb "$repo/a/project.burl"
expect "walk: project.burl beats another .burl in the same directory" \
  "burl-mcp $repo/a/project.burl"$'\n'"state=served"$'\n'"notebook=$repo/a/project.burl" \
  "$(launch "$repo/a/b")"
rm "$repo/a/project.burl"
mknb "$repo/a/more.burl"
out=$(launch "$repo/a/b")
expect "walk: several .burl files run the stand-in" "$pong" "$out"
expect "walk: several .burl files are named on stderr" \
  "burl-notebook: several notebooks in $repo/a, so none was chosen: more.burl notes.burl" "$(cat "$work/stderr")"
rm "$repo/a/notes.burl" "$repo/a/more.burl" "$repo/project.burl"

# What this repository's own checkout holds: a session started there with
# no BURL_MCP_SERVER is served nothing, and is told both names.
mknb "$repo/burl.burl" "$repo/burl-light.burl"
out=$(launch "$repo")
expect "walk: burl.burl beside burl-light.burl runs the stand-in" "$pong" "$out"
expect "walk: burl.burl beside burl-light.burl names both" \
  "burl-notebook: several notebooks in $repo, so none was chosen: burl-light.burl burl.burl" "$(cat "$work/stderr")"
rm "$repo/burl.burl" "$repo/burl-light.burl"

mkdir "$repo/a/folder.burl"
mknb "$repo/project.burl"
expect "walk: a folder named .burl is not a notebook" \
  "burl-mcp $repo/project.burl"$'\n'"state=served"$'\n'"notebook=$repo/project.burl" \
  "$(launch "$repo/a/b")"
rmdir "$repo/a/folder.burl"
rm "$repo/project.burl"

# Where the walk looks (F1, Paul's ruling "Below home, git root first"):
# below HOME it walks up to the first folder holding .git and never into
# HOME itself; started in HOME or outside it, it looks only where it
# started, and HOME's own notebook only by BURL_NOTEBOOK. Each case pairs
# the absence with a notebook placed where it may look, as its control.

# The walk stops at the checkout: a notebook in the folder above it is not
# taken. code/ is below HOME, so only the .git can stop the walk there.
mkdir -p "$home/code/repo2/.git" "$home/code/repo2/sub"
mknb "$home/code/project.burl"
expect "walk: stops at the folder holding .git" "$pong" "$(launch "$home/code/repo2/sub")"
mknb "$home/code/repo2/project.burl"
expect "walk: CONTROL: a notebook at the checkout's top is found" \
  "burl-mcp $home/code/repo2/project.burl"$'\n'"state=served"$'\n'"notebook=$home/code/repo2/project.burl" \
  "$(launch "$home/code/repo2/sub")"
rm "$home/code/repo2/project.burl"
# A worktree's .git is a file, and stops the walk the same way.
mkdir -p "$home/code/wt/x"
echo "gitdir: elsewhere" >"$home/code/wt/.git"
expect "walk: a .git file stops it too" "$pong" "$(launch "$home/code/wt/x")"
mknb "$home/code/wt/project.burl"
expect "walk: CONTROL: a notebook beside the .git file is found" \
  "burl-mcp $home/code/wt/project.burl"$'\n'"state=served"$'\n'"notebook=$home/code/wt/project.burl" \
  "$(launch "$home/code/wt/x")"
rm "$home/code/wt/project.burl" "$home/code/project.burl"

# burl-support's case: a session started in ~/Downloads/x, in no checkout,
# never reaches a lone notebook in HOME.
mkdir -p "$home/Downloads/x"
mknb "$home/notes.burl"
expect "walk: a notebook in HOME is not taken from below it" "$pong" "$(launch "$home/Downloads/x")"
mknb "$home/Downloads/notes.burl"
expect "walk: CONTROL: below HOME it still walks up to the folder under HOME" \
  "burl-mcp $home/Downloads/notes.burl"$'\n'"state=served"$'\n'"notebook=$home/Downloads/notes.burl" \
  "$(launch "$home/Downloads/x")"
rm "$home/Downloads/notes.burl"

# Started in HOME itself: HOME is never looked in, so its notebook is used
# only when BURL_NOTEBOOK names it.
mknb "$home/project.burl"
expect "walk: started in HOME, HOME's notebook is not taken" "$pong" "$(launch "$home")"
expect "walk: CONTROL: BURL_NOTEBOOK serves HOME's notebook" \
  "burl-mcp $home/project.burl"$'\n'"state=served"$'\n'"notebook=$home/project.burl" \
  "$(launch "$home" BURL_NOTEBOOK="$home/project.burl")"
rm "$home/project.burl" "$home/notes.burl"

# Outside HOME it looks only in the folder it started in: /tmp-like, two
# levels below a notebook, finds nothing.
mkdir -p "$work/out/a/b"
mknb "$work/out/a/project.burl"
expect "walk: outside HOME, a notebook two levels up is not taken" "$pong" "$(launch "$work/out/a/b")"
mknb "$work/out/a/b/project.burl"
expect "walk: CONTROL: outside HOME, the starting folder's notebook is found" \
  "burl-mcp $work/out/a/b/project.burl"$'\n'"state=served"$'\n'"notebook=$work/out/a/b/project.burl" \
  "$(launch "$work/out/a/b")"
rm "$work/out/a/b/project.burl" "$work/out/a/project.burl"

# --- 4. Nothing found. -----------------------------------------------------
out=$(launch "$repo/a/b")
expect "none: runs the stand-in" "$pong" "$out"
expect "none: says how to create one" \
  "burl-notebook: no notebook found from $repo/a/b; create one with: burl-backend create project.burl" "$(cat "$work/stderr")"

# --- The state the mod reads, set before the stand-in runs. ----------------
# Read the way the mod reads it: off /proc/<pid>/environ of the running
# stand-in, held open on a FIFO until the read is done. Each variable is
# printed as `NAME=value`, a value with newlines in it kept whole.
environ_of() {
  local dir=$1 entry
  shift
  mkfifo "$work/in"
  (cd "$dir" && exec env -i PATH="$work/bin:$PATH" HOME="$home" "$@" "$launcher" <"$work/in" 2>/dev/null) &
  local pid=$!
  exec 9>"$work/in"
  sleep 0.3
  local notebook='<unset>' state='<unset>'
  while IFS= read -r -d '' entry; do
    case $entry in
      BURL_MOD_NOTEBOOK=*) notebook=${entry#*=} ;;
      BURL_MOD_NOTEBOOK_STATE=*) state=${entry#*=} ;;
    esac
  done <"/proc/$pid/environ"
  printf 'BURL_MOD_NOTEBOOK=%s\nBURL_MOD_NOTEBOOK_STATE=%s\n' "$notebook" "$state"
  exec 9>&-
  wait "$pid"
  rm "$work/in"
}
expect "state handed off: aside" \
  "BURL_MOD_NOTEBOOK="$'\n'"BURL_MOD_NOTEBOOK_STATE=aside" "$(environ_of "$repo/a/b" BURL_MCP_SERVER=burl-burl)"
expect "state handed off: none, naming project.burl where it would go" \
  "BURL_MOD_NOTEBOOK=$repo/a/b/project.burl"$'\n'"BURL_MOD_NOTEBOOK_STATE=none" "$(environ_of "$repo/a/b")"
expect "state handed off: missing" \
  "BURL_MOD_NOTEBOOK=$work/gone.burl"$'\n'"BURL_MOD_NOTEBOOK_STATE=missing" \
  "$(environ_of "$repo/a/b" BURL_NOTEBOOK="$work/gone.burl")"
mknb "$repo/a/x.burl" "$repo/a/y.burl"
expect "state handed off: several, one candidate per line" \
  "BURL_MOD_NOTEBOOK=$repo/a/x.burl"$'\n'"$repo/a/y.burl"$'\n'"BURL_MOD_NOTEBOOK_STATE=several" \
  "$(environ_of "$repo/a/b")"
rm "$repo/a/x.burl" "$repo/a/y.burl"

# --- No burl-mcp to run. ---------------------------------------------------
# PATH without the fake, holding only what the launcher itself calls.
mkdir -p "$work/nomcp"
for tool in bash env head od tr awk; do ln -s "$(command -v "$tool")" "$work/nomcp/$tool"; done
mknb "$repo/project.burl"
out=$(cd "$repo" && env -i PATH="$work/nomcp" HOME="$home" "$launcher" <<<"$ping" 2>"$work/stderr")
expect "no burl-mcp: runs the stand-in" "$pong" "$out"
expect "no burl-mcp: says so, naming the notebook it found" \
  "burl-notebook: burl-mcp is not installed, so $repo/project.burl cannot be served." "$(cat "$work/stderr")"
rm "$repo/project.burl"

# --- The stand-in's protocol. ----------------------------------------------
# Real framed requests, one JSON object per line, as Claude Code sends them.
requests='{"jsonrpc":"2.0","id":0,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"claude-code","version":"2.1.312"}}}
{"jsonrpc":"2.0","method":"notifications/initialized"}
{"jsonrpc":"2.0","id":1,"method":"tools/list","params":{}}
{"jsonrpc":"2.0","id":"two","method":"ping"}
{"jsonrpc":"2.0","id":3,"method":"resources/list","params":{}}
{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":3}}
{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"burl_tree","arguments":{"id":7}}}'
want='{"jsonrpc":"2.0","id":0,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"burl-notebook","version":"0"}}}
{"jsonrpc":"2.0","id":1,"result":{"tools":[]}}
{"jsonrpc":"2.0","id":"two","result":{}}
{"jsonrpc":"2.0","id":3,"error":{"code":-32601,"message":"Method not found"}}
{"jsonrpc":"2.0","id":4,"error":{"code":-32601,"message":"Method not found"}}'
got=$(cd "$repo/a/b" && printf '%s\n' "$requests" | env -i PATH="$work/bin:$PATH" HOME="$home" BURL_MCP_SERVER=x timeout 5 "$launcher" 2>/dev/null)
status=$?
expect "stand-in: answers each request, and no notification" "$want" "$got"
expect "stand-in: exits 0 at end of input" 0 "$status"

# --- A file that is not a notebook (F2). -----------------------------------
# burl-mcp exits at start on one, which Claude Code caches for 15 minutes,
# and writes a SQLite header into a 0-byte file. So the launcher reads the
# first 16 bytes and never starts burl-mcp on a file without the header.
printf 'just some text\n' >"$work/notes.txt"
out=$(launch "$repo" BURL_NOTEBOOK="$work/notes.txt")
expect "not a notebook: a text file named by BURL_NOTEBOOK runs the stand-in" "$pong" "$out"
expect "not a notebook: said on stderr" \
  "burl-notebook: $work/notes.txt is not a burl notebook, so it is not served." "$(cat "$work/stderr")"
expect "not a notebook: the text file is unchanged" "just some text" "$(cat "$work/notes.txt")"
: >"$repo/project.burl"
out=$(launch "$repo/a/b")
expect "not a notebook: a 0-byte project.burl found by the walk runs the stand-in" "$pong" "$out"
expect "not a notebook: the walk's 0-byte file is still 0 bytes" 0 "$(wc -c <"$repo/project.burl")"
rm "$repo/project.burl"
: >"$work/empty.burl"
out=$(launch "$repo" BURL_NOTEBOOK="$work/empty.burl")
expect "not a notebook: a 0-byte file named by BURL_NOTEBOOK runs the stand-in" "$pong" "$out"
expect "not a notebook: BURL_NOTEBOOK's 0-byte file is still 0 bytes" 0 "$(wc -c <"$work/empty.burl")"
expect "state handed off: not-a-notebook, naming the file" \
  "BURL_MOD_NOTEBOOK=$work/empty.burl"$'\n'"BURL_MOD_NOTEBOOK_STATE=not-a-notebook" \
  "$(environ_of "$repo" BURL_NOTEBOOK="$work/empty.burl")"
# A notebook restored from an old export or through `sqlite3 .dump` reads
# user_version 0 and keeps a modern schema; burl-mcp serves it and stamps
# the version (ADR-0025), so the launcher, reading only the 16-byte
# header, serves it too.
foreign "$work/restored.burl"
expect "notebook: one with user_version 0, as a .dump restore leaves it, is served" \
  "burl-mcp $work/restored.burl"$'\n'"state=served"$'\n'"notebook=$work/restored.burl" \
  "$(launch "$repo" BURL_NOTEBOOK="$work/restored.burl")"
rm "$work/restored.burl"
mknb "$work/real.burl"
expect "not a notebook: CONTROL: a file with the header is served" \
  "burl-mcp $work/real.burl"$'\n'"state=served"$'\n'"notebook=$work/real.burl" \
  "$(launch "$repo" BURL_NOTEBOOK="$work/real.burl")"
rm "$work/notes.txt" "$work/empty.burl" "$work/real.burl"

# --- The physical starting folder (F4). ------------------------------------
# The walk starts from `pwd -P`, whether or not PWD is passed. lnk is a
# symlink to repo/a/b from HOME: walked logically it would reach HOME and
# stop; walked physically it reaches repo's notebook.
ln -s "$repo/a/b" "$home/lnk"
mknb "$repo/project.burl"
expect "physical: a symlinked start walks the folders it points into" \
  "burl-mcp $repo/project.burl"$'\n'"state=served"$'\n'"notebook=$repo/project.burl" \
  "$(launch "$home/lnk" PWD="$home/lnk")"
mknb "$repo/a/rel.burl"
expect "physical: a relative BURL_NOTEBOOK resolves against the physical folder" \
  "burl-mcp $repo/a/b/../rel.burl"$'\n'"state=served"$'\n'"notebook=$repo/a/b/../rel.burl" \
  "$(launch "$home/lnk" PWD="$home/lnk" BURL_NOTEBOOK=../rel.burl)"
rm "$repo/a/rel.burl"
rm "$repo/project.burl"
# The control: a notebook beside the symlink, which only a logical walk
# would see.
mkdir -p "$home/code/lg"
ln -s "$repo/a/b" "$home/code/lg/in"
mknb "$home/code/lg/project.burl"
expect "physical: a notebook beside the symlink is not taken" "$pong" "$(launch "$home/code/lg/in" PWD="$home/code/lg/in")"
rm -r "$home/lnk" "$home/code/lg"

# --- The stand-in reads the top level only (F5). ---------------------------
requests='{"jsonrpc":"2.0","method":"tools/call","params":{"name":"x","arguments":{"id":7}},"id":3}
{"jsonrpc":"2.0","method":"notifications/progress","params":{"id":5}}
{"jsonrpc":"2.0","id":4,"method" : "ping"}
{"jsonrpc":"2.0","id":1.5,"method":"ping"}
{"jsonrpc":"2.0","id":2e3,"method":"tools/list"}
{"jsonrpc":"2.0","id":"a\"b","method":"ping"}
{"jsonrpc":"2.0","method":"ping","params":{"method":"initialize"},"id":6}
{"jsonrpc":"2.0","id":null,"method":"ping"}
{"jsonrpc":"2.0","method":"notifications/x","params":{"name":"x","id":5}}
{"jsonrpc":"2.0","id":10,"method":"ping","params":{"a":1,"method":"initialize"}}
{ "jsonrpc" : "2.0" , "id" : 8 , "method" : "initialize" }'
want='{"jsonrpc":"2.0","id":3,"error":{"code":-32601,"message":"Method not found"}}
{"jsonrpc":"2.0","id":4,"result":{}}
{"jsonrpc":"2.0","id":1.5,"result":{}}
{"jsonrpc":"2.0","id":2e3,"result":{"tools":[]}}
{"jsonrpc":"2.0","id":"a\"b","result":{}}
{"jsonrpc":"2.0","id":6,"result":{}}
{"jsonrpc":"2.0","id":10,"result":{}}
{"jsonrpc":"2.0","id":8,"result":{"protocolVersion":"2025-06-18","capabilities":{"tools":{}},"serverInfo":{"name":"burl-notebook","version":"0"}}}'
got=$(cd "$repo" && printf '%s\n' "$requests" | env -i PATH="$work/bin:$PATH" HOME="$home" BURL_MCP_SERVER=x timeout 10 "$launcher" 2>/dev/null)
expect "stand-in: the top-level id and method, raw numbers, and no reply without one" "$want" "$got"

# --- The stand-in on long lines. -------------------------------------------
# burl-support measured a bash scanner at 11 s for 100 KB in the C locale and
# 97 s in C.UTF-8, and a substr scan in BWK awk at 46 s. A line over 64 KB
# is skipped unanswered, and a shorter one is read in time linear in its
# length. Each input here must be handled inside 2 s, in C.UTF-8; the nix
# check runs this file under gawk and under nawk (BWK).
answer_ms() {
  local line=$1 t0 t1
  t0=$(date +%s%N)
  got=$(cd "$repo" && printf '%s\n' "$line" | env -i LC_ALL=C.UTF-8 PATH="$work/bin:$PATH" HOME="$home" BURL_MCP_SERVER=x timeout 20 "$launcher" 2>/dev/null)
  t1=$(date +%s%N)
  ms=$(((t1 - t0) / 1000000))
}
big=$(head -c 1000000 /dev/zero | tr '\0' 'a')
answer_ms '{"jsonrpc":"2.0","id":11,"method":"ping","params":{"x":"'"$big"'"}}'$'\n''{"jsonrpc":"2.0","id":13,"method":"ping"}'
expect "stand-in: a 1 MB line is skipped, and the ping after it answered" '{"jsonrpc":"2.0","id":13,"result":{}}' "$got"
expect "stand-in: the 1 MB line and the ping take under 2 s" "under 2 s" "$( ((ms < 2000)) && echo 'under 2 s' || echo "$ms ms")"
near=$(head -c 60000 /dev/zero | tr '\0' 'a')
answer_ms '{"jsonrpc":"2.0","id":14,"method":"ping","params":{"x":"'"$near"'"}}'
expect "stand-in: CONTROL: a 60 KB line, under the cap, is answered" '{"jsonrpc":"2.0","id":14,"result":{}}' "$got"
expect "stand-in: a 60 KB line is answered inside 2 s" "under 2 s" "$( ((ms < 2000)) && echo 'under 2 s' || echo "$ms ms")"
accents=$(for _ in $(seq 20000); do printf 'é'; done)
answer_ms '{"jsonrpc":"2.0","method":"ping","params":{"x":"'"$accents"'"},"id":12}'
expect "stand-in: a 20 KB line of é is answered" '{"jsonrpc":"2.0","id":12,"result":{}}' "$got"
expect "stand-in: a 20 KB line of é is answered inside 2 s" "under 2 s" "$( ((ms < 2000)) && echo 'under 2 s' || echo "$ms ms")"

# --- Odd names in a folder (F6). -------------------------------------------
mkdir -p "$home/code/odd"
mknb "$home/code/odd/two"$'\n'"lines.burl"
out=$(launch "$home/code/odd")
expect "odd names: a notebook whose name holds a newline is not served" "$pong" "$out"
expect "odd names: it is skipped with one stderr line" \
  "burl-notebook: skipped a .burl file in $home/code/odd whose name holds a newline."$'\n'"burl-notebook: no notebook found from $home/code/odd; create one with: burl-backend create project.burl" \
  "$(cat "$work/stderr")"
mknb "$home/code/odd/good.burl"
expect "odd names: CONTROL: the folder's only servable notebook is served" \
  "burl-mcp $home/code/odd/good.burl"$'\n'"state=served"$'\n'"notebook=$home/code/odd/good.burl" \
  "$(launch "$home/code/odd")"
rm -r "$home/code/odd"
# A folder whose name holds glob characters, with no notebook in it, finds
# none; the glob is not taken as a name.
mkdir -p "$home/code/g[1]*"
expect "odd names: an unmatched glob in a folder like g[1]* finds nothing" "$pong" "$(launch "$home/code/g[1]*")"
mknb "$home/code/g[1]*/project.burl"
expect "odd names: CONTROL: that folder's notebook is found" \
  "burl-mcp $home/code/g[1]*/project.burl"$'\n'"state=served"$'\n'"notebook=$home/code/g[1]*/project.burl" \
  "$(launch "$home/code/g[1]*")"
rm -r "$home/code/g[1]*"
# burl-support's case for nullglob: a folder the walk can pass through but
# not list (mode 311) holds a notebook literally named *.burl. The glob
# matches nothing there, and without nullglob the unmatched pattern is
# itself that file's name, so it would be served by accident.
mkdir -p "$home/code/xonly/sub"
mknb "$home/code/xonly/*.burl"
chmod 311 "$home/code/xonly"
expect "odd names: a folder that cannot be listed serves nothing, not even a file named *.burl" \
  "$pong" "$(launch "$home/code/xonly/sub")"
chmod 711 "$home/code/xonly"
expect "odd names: CONTROL: listable, that folder's file named *.burl is its only notebook" \
  "burl-mcp $home/code/xonly/*.burl"$'\n'"state=served"$'\n'"notebook=$home/code/xonly/*.burl" \
  "$(launch "$home/code/xonly/sub")"
rm -r "$home/code/xonly"
if [ "$failures" -eq 0 ]; then
  echo "launcher-spec: all passed"
else
  echo "launcher-spec: $failures FAILED"
  exit 1
fi
