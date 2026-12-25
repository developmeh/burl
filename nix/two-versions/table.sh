#!/usr/bin/env bash
# What a released burl and this build do together, one row for each thing a person does: WORKS or FAILS, what became of
# the files, and the words shown. A refusal is a row too. The rows are compared with tables/<OLD>.rows, and a row that
# differs fails the run; `run.sh --table --record OLD` writes that file. Read its diff against the release notes.
#
# "home" is the computer that serves, "other" is the second computer and the phone; "old" is the release, "new" this
# build. Each scenario has its own files, HOMEs and ports, and they all run at the same time.
. "$LIB"

# Only what is wrong is said, one line each, so that it is a row.
ok() { :; }
bad() { echo "FAIL|$SCEN|$1"; }
says() {
  local want=$1 what=$2 out rc=0; shift 2
  out=$("$@" 2>&1) || rc=$?
  [ "$rc" = 0 ] && [[ $out == *"$want"* ]] || bad "$what (exit $rc, wanted \"$want\")|$(tr '\n' ' ' <<<"$out")"
}
holds() { has "$1" "$2" "$3" "$4" "$5" || bad "$6|$(as "$1" peer "$2" body "$3" "$4" 2>&1 | tr '\n' ' ')"; }
# Up to 30 seconds, looked at ten times a second.
await() { local i; for i in $(seq 1 300); do "$@" && return 0; sleep 0.1; done; return 1; }

# A release before 1.86 lists a serve's code with the others; from 1.86 it is asked for by the served file's path.
serve_code() {
  local code
  code=$(as host be "$h" code 2>&1 | sed -n 's/^code \([0-9]*\) .*plain\.burl.*/\1/p')
  [ -n "$code" ] || code=$(as host be "$h" code "$t/host/plain.burl" 2>&1 | sed -n 's/^code \([0-9]*\) .*/\1/p')
  echo "$code"
}
# Where the sides differ, the notebooks were made before either was updated. The ports are this scenario's own, below
# the range a connection is given one from.
eval "$(declare -f setup | sed '1s/^setup /setup_as /')"
setup() {
  local hh=$h cc=$c
  [ "$h" = "$c" ] || { h=old c=old; }
  setup_as
  as host peer "$h" questions "$t/host/pocket.burl" || exit 1
  h=$hh c=$cc
  rport=$port sport=$((port + 1))
}

ver() { [ -e "$1" ] && sqlite3 "file:$1?mode=ro" 'PRAGMA user_version' 2>/dev/null || echo none; }
snap() { [ -e "$1" ] || { echo absent; return; }; sqlite3 "file:$1?mode=ro" "select title from notes order by 1; select text from blocks order by note_id, ordinal; select count(*) from imports" 2>/dev/null | md5sum | cut -c1-8; }
words() { tr '\n' ' ' | sed "s|$t|T|g"; }
# What home holds, read by this build from a copy, so that home's own file is not touched.
at_home() { # NOTEBOOK TITLE
  rm -f "$t/look.burl"*
  sqlite3 "file:$t/host/$1.burl?mode=ro" ".backup $t/look.burl" && as host peer new body "$t/look.burl" "$2" 2>&1
}
line_held() { echo "home holds \"$2\" $(at_home "$1" Active | grep -cxF -- "$2") time(s)"; }
# Home's mark on each question the phone was asked to answer, up to LAST: an answer that waited shows up in a later
# round, and one that arrived twice shows two marks.
answers_held() { # LAST
  local n body out="home's answers:"
  for n in $(seq 2 "$1"); do
    body=$(at_home pocket "Question $n")
    [[ $body != *"## Ship it?"* ]] || body=$(grep -F -- '- [x]' <<<"$body" || echo none)
    out+=" $n=$(words <<<"$body")"
  done
  echo "$out"
}
# row LABEL TARGET SOURCE COMMAND...: TARGET is the file the command would write, SOURCE the one it reads from ("-" for none).
row() {
  local label=$1 tgt=$2 src=$3; shift 3
  local tv0 sv0 s0 out rc=0 res
  tv0=$(ver "$tgt") sv0=$(ver "$src") s0=$(snap "$tgt")
  out=$("$@" 2>&1) || rc=$?
  if [ "$rc" = 0 ]; then res=WORKS; else res="FAILS($rc)"; fi
  local changed=unchanged; [ "$(snap "$tgt")" = "$s0" ] || changed=changed
  echo "ROW|$SCEN|home=$h other=$c|$label|$res|target v$tv0->v$(ver "$tgt") $changed|source v$sv0->v$(ver "$src")|$(words <<<"$out")${held:+|$("${held[@]}")}"
}

# Each send and each answer is a new one, so that a round's row is about that round and not about the pairing's.
sent=0 asked=1
code_ops() {
  local url="http://127.0.0.1:$sport"
  as host peer "$h" edit "$t/host/plain.burl" "host line" >/dev/null 2>&1
  row "typed code: related" "$t/desk/plain.burl" - as desk be "$c" related "$t/desk/plain.burl" "$url" --code="$(serve_code)"
  row "typed code: pull" "$t/desk/got.burl" "$t/host/plain.burl" as desk be "$c" pull "$t/desk/plain.burl" "$url" "$t/desk/got.burl" --code="$(serve_code)"
  row "typed code: merge the pulled file" "$t/desk/plain.burl" "$t/desk/got.burl" as desk be "$c" merge "$t/desk/plain.burl" "$t/desk/got.burl"
  sent=$((sent + 1))
  as desk peer "$c" edit "$t/desk/plain.burl" "desk line $sent" >/dev/null 2>&1
  held=(line_held plain "desk line $sent")
  row "typed code: send" "$t/host/plain.burl" "$t/desk/plain.burl" as desk be "$c" send "$t/desk/plain.burl" "$url" --code="$(serve_code)"
  held=
  row "typed code: fetch the whole file" "$t/desk/whole.burl" "$t/host/plain.burl" as desk be "$c" fetch "$url" "$t/desk/whole.burl" --code="$(serve_code)"
  row "open the fetched file" "$t/desk/whole.burl" - as desk peer "$c" body "$t/desk/whole.burl" Active
}
# QUIET: nobody writes at home first, so that no window upgrades home's notebook.
signed_ops() {
  local url="http://127.0.0.1:$rport/n/shared"
  [ -n "${quiet:-}" ] || as host peer "$h" edit "$t/host/shared.burl" "host signed" >/dev/null 2>&1
  row "signed sync: pull" "$t/desk/s-got.burl" "$t/host/shared.burl" as desk peer "$c" pull "$t/desk/shared.burl" "$url" "$t/desk/s-got.burl" "$t/desk_key"
  row "signed sync: merge what came" "$t/desk/shared.burl" "$t/desk/s-got.burl" as desk be "$c" merge "$t/desk/shared.burl" "$t/desk/s-got.burl"
  sent=$((sent + 1))
  as desk peer "$c" edit "$t/desk/shared.burl" "desk signed $sent" >/dev/null 2>&1
  held=(line_held shared "desk signed $sent")
  row "signed sync: send" "$t/host/shared.burl" "$t/desk/shared.burl" as desk peer "$c" send "$t/desk/shared.burl" "$url" "$t/desk_key"
  held=
}
phone_ops() {
  local url="http://127.0.0.1:$rport/n/pocket" ph="$t/phone/notebook/phone.burl"
  [ -n "${quiet:-}" ] || as host peer "$h" edit "$t/host/pocket.burl" "host for phone" >/dev/null 2>&1
  asked=$((asked + 1))
  held=(answers_held "$asked")
  row "phone: answer and sync" "$t/host/pocket.burl" "$ph" as desk peer "$c" phone "$t/phone" "$url" "$t/phone_key" 0 "Question $asked"
  row "phone: sync again" "$ph" "$t/host/pocket.burl" as desk peer "$c" phone "$t/phone" "$url" "$t/phone_key"
  held=
}
file_ops() {
  mkdir -p "$t/x"
  cp "$t/desk/plain.burl" "$t/x/from-other.burl"; cp "$t/host/plain.burl" "$t/x/home-copy.burl"
  cp "$t/host/plain.burl" "$t/x/from-home.burl"; cp "$t/desk/plain.burl" "$t/x/other-copy.burl"
  cp "$t/x/from-other.burl" "$t/x/open1.burl"; cp "$t/x/from-home.burl" "$t/x/open2.burl"
  row "file: home opens the other's file" "$t/x/open1.burl" - as host peer "$h" body "$t/x/open1.burl" Active
  row "file: other opens home's file" "$t/x/open2.burl" - as desk peer "$c" body "$t/x/open2.burl" Active
  row "file: home merges the other's file" "$t/x/home-copy.burl" "$t/x/from-other.burl" as host be "$h" merge "$t/x/home-copy.burl" "$t/x/from-other.burl"
  row "file: other merges home's file" "$t/x/other-copy.burl" "$t/x/from-home.burl" as desk be "$c" merge "$t/x/other-copy.burl" "$t/x/from-home.burl"
}
# What a person runs on a home whose router will not serve a notebook yet. upgrade_home [--yes]
upgrade_home() {
  local n
  for n in shared pocket; do
    row "home: router upgrade $n${1:+ $1}" "$t/host/$n.burl" - as host be new router upgrade "$n" "$@"
  done
}
# The request is allowed on the host, as a person would, while the command waits.
pairrow() { # LABEL NOTEBOOK COMMAND...
  local label=$1 name=$2; shift 2
  "$@" >"$t/asked" 2>&1 & local asked=$! rc=0 i
  for i in $(seq 1 150); do is_waiting "$name" && break; kill -0 "$asked" 2>/dev/null || break; sleep 0.1; done
  is_waiting "$name" && allow "$name" >/dev/null 2>&1
  wait "$asked" || rc=$?
  local res=WORKS; [ "$rc" = 0 ] || res="FAILS($rc)"
  # The phone says why it stopped and exits 0.
  [[ $(<"$t/asked") != stopped:* ]] || res="FAILS(stopped)"
  echo "ROW|$SCEN|home=$h other=$c|$label|$res|host/$name v$(ver "$t/host/$name.burl")|desk/$name v$(ver "$t/desk/$name.burl")|$(words <"$t/asked")"
}
pairs() {
  pairrow "pair" shared as desk peer "$c" pair "$t/desk/shared.burl" "http://127.0.0.1:$rport/n/shared" "$(router_code shared)" "$t/desk_key"
  pairrow "phone: add" pocket as desk peer "$c" add "$t/phone" "http://127.0.0.1:$rport/n/pocket" "$(router_code pocket)" Active "$t/phone_key"
}
formats() { echo "FMT|$SCEN|home: plain v$(ver "$t/host/plain.burl") shared v$(ver "$t/host/shared.burl") pocket v$(ver "$t/host/pocket.burl")|other: plain v$(ver "$t/desk/plain.burl") shared v$(ver "$t/desk/shared.burl") phone v$(ver "$t/phone/notebook/phone.burl")"; }
say() { echo "SAY|$SCEN|$1|$(words <<<"$2")"; }
kept() { ls -A "$(dirname "$1")" | grep -F "$(basename "$1")"; }
# Paired and synced while both sides were old.
met() { begin old old && pair_both && everything 0; }

sc_home_updated() {
  SCEN="paired old, then home updated"
  met || return
  formats; h=new; start_host new; formats
  signed_ops; phone_ops; upgrade_home; formats
  SCEN="paired old, home updated and notebooks upgraded"
  signed_ops; phone_ops; code_ops; file_ops; formats
}
sc_other_updated() {
  SCEN="paired old, then other updated"
  met || return
  formats; c=new
  signed_ops; phone_ops; code_ops; file_ops; formats
}
sc_new_other() {
  SCEN="never paired, home old"
  begin old new || return
  formats; pairs; signed_ops; phone_ops; code_ops; file_ops; formats
}
sc_new_home() {
  SCEN="never paired, home new"
  begin new old || return
  formats; pairs; upgrade_home; upgrade_home --yes; formats
  SCEN="never paired, home new, notebooks upgraded"
  pairs; signed_ops; phone_ops; code_ops; file_ops; formats
}
sc_router_old_files() {
  SCEN="router updated, notebooks still old"
  met || return
  h=new; start_host new; formats; quiet=1; signed_ops; phone_ops; formats
  SCEN="router updated, after router upgrade --yes"
  upgrade_home --yes; formats; quiet=; signed_ops; phone_ops; formats
}
sc_window_upgrades() {
  SCEN="router updated, a window upgrades the notebooks while it runs"
  met || return
  h=new; start_host new; formats; signed_ops; phone_ops; formats
  SCEN="router updated, restarted"
  start_host new; signed_ops; phone_ops; formats
}
# The phone's sync is stopped by a home that was updated first, and the phone is updated after it.
sc_stuck_phone() {
  SCEN="old phone paired with a new home, then updated"
  begin new old || return
  upgrade_home --yes; pairs
  local ph="$t/phone/notebook/phone.burl"
  phone_ops; formats
  say "phone files" "$(kept "$ph")"
  c=new
  phone_ops
  say "phone Question 2 after" "$(as desk peer new body "$ph" "Question 2" 2>&1)"
  # The answer the old phone kept in its write log: after the update it waits on the sheet, and is taken there.
  say "phone write log after updating" "$(sqlite3 "file:$ph?mode=ro" 'select count(*) from write_log' 2>&1) row(s)"
  row "phone: take the kept answer" "$ph" "$t/host/pocket.burl" as desk peer new take "$t/phone" "Question 2"
  say "phone Question 2 once taken" "$(as desk peer new body "$ph" "Question 2" 2>&1)"
  say "home imports" "$(sqlite3 "file:$t/host/pocket.burl?mode=ro" 'select count(*) from imports' 2>&1)"
  phone_ops
  say "phone files after" "$(kept "$ph")"
}
# Up to 10 seconds for the router to notice, then the row is what it says.
sc_router_notices() {
  SCEN="new router, a notebook upgraded while it runs"
  met || return
  h=new; start_host new
  local n=0 i
  pull_once() { n=$((n + 1)); as desk peer "$c" pull "$t/desk/shared.burl" "http://127.0.0.1:$rport/n/shared" "$t/desk/p-$n.burl" "$t/desk_key"; }
  probe() { n=$((n + 1)); row "$1" "$t/desk/p-$n.burl" - as desk peer "$c" pull "$t/desk/shared.burl" "http://127.0.0.1:$rport/n/shared" "$t/desk/p-$n.burl" "$t/desk_key"; }
  probe "pull before"
  as host peer "$h" edit "$t/host/shared.burl" "a window's line" >/dev/null 2>&1
  say "home shared now" "v$(ver "$t/host/shared.burl")"
  for i in $(seq 1 20); do pull_once >/dev/null 2>&1 && break; sleep 0.5; done
  probe "pull within 10 s of a window upgrading it"
  row "router list" "$t/host/shared.burl" - as host be new router list
  row "router upgrade on an upgraded notebook" "$t/host/shared.burl" - as host be new router upgrade shared --yes
  probe "pull after router upgrade"
  row "router pause" "$t/host/shared.burl" - as host be new router pause shared
  row "router resume" "$t/host/shared.burl" - as host be new router resume shared
  probe "pull after pause and resume"
}
sc_fetch_and_type() {
  SCEN="old computer fetches a whole notebook from a new home"
  begin new old || return
  local url="http://127.0.0.1:$sport" f="$t/desk/whole.burl"
  as host peer new edit "$t/host/plain.burl" "home line" >/dev/null 2>&1
  row "fetch" "$f" "$t/host/plain.burl" as desk be old fetch "$url" "$f" --code="$(serve_code)"
  # A release that cannot fetch from this home gets the file by hand: what it does with it is still to be seen.
  [ -e "$f" ] || { cp "$t/host/plain.burl" "$f"; say "no file came, so it is copied by hand" "v$(ver "$f")"; }
  row "type a line on old" "$f" - as desk peer old edit "$f" "typed on old"
  say "files" "$(kept "$f")"
  say "old reads" "$(as desk peer old body "$f" Active 2>&1)"
  say "format on disk" "v$(ver "$f")"
  row "open on new as the window does" "$f" - as desk peer new replay "$f"
  row "open on new" "$f" - as desk peer new body "$f" Active
  row "type a line on new" "$f" - as desk peer new edit "$f" "typed on new"
  say "new reads" "$(as desk peer new body "$f" Active 2>&1)"
  say "files after" "$(kept "$f")"
}
# The way most people go: home first, its notebooks upgraded, then the rest. What the phone was given while only home
# was updated has to arrive afterwards, with the pairings as they were.
sc_both_updated() {
  SCEN="paired old, then both updated"
  met || return
  local url
  h=new; start_host new; upgrade_home --yes
  url="http://127.0.0.1:$rport/n/pocket"
  held=(answers_held 2)
  row "phone: answer No while only home is updated" "$t/host/pocket.burl" - as desk peer old phone "$t/phone" "$url" "$t/phone_key" 1 "Question 2"
  c=new
  quiet=1
  signed_ops
  held=(answers_held 2)
  row "phone: first sync once updated" "$t/host/pocket.burl" - as desk peer new phone "$t/phone" "$url" "$t/phone_key"
  held=
  formats
}
# Each side adds a note at the same place, which leaves two siblings under one sort key at home. Then only home is
# updated.
sc_same_place() {
  SCEN="two notes at one place, both old"
  met || return
  as host peer "$h" twin "$t/host/shared.burl" "From home" >/dev/null 2>&1
  as desk peer "$c" twin "$t/desk/shared.burl" "From the desk" >/dev/null 2>&1
  quiet=1
  # signed_ops pulls into a file it expects not to be there.
  twice() {
    signed_ops
    rm -f "$t/desk/s-got.burl"*
    signed_ops
    rm -f "$t/desk/s-got.burl"*
  }
  twice
  SCEN="two notes at one place, home updated"
  h=new; start_host new; upgrade_home --yes
  twice
  local f
  for f in host desk; do
    say "$f titles" "$(sqlite3 "file:$t/$f/shared.burl?mode=ro" 'select title from notes order by 1' 2>&1)"
  done
  formats
}

# What differs from one run to the next says nothing about either version. A trailing space goes too: the log the rows
# are recorded from drops it.
steady() {
  sed -E -e 's/(127\.0\.0\.1|localhost):[0-9]+/\1:PORT/g' \
    -e 's/v2:[A-Za-z0-9+\/_-]{20,}=*/v2:KEY/g' -e 's/SHA256:[A-Za-z0-9+\/]{20,}=*/SHA256:KEY/g' \
    -e 's/\b[0-9a-f]{12}…/HASH…/g' -e 's/\b([0-9a-f]{64}|[0-9a-f]{32})\b/ID/g' \
    -e 's/[0-9]+ bytes/N bytes/g' -e 's/[0-9]{4}-[0-9]{2}-[0-9]{2}T[0-9:.]+Z/TIME/g' -e 's/[[:space:]]+$//'
}

scenarios=(sc_home_updated sc_other_updated sc_new_other sc_new_home sc_router_old_files sc_window_upgrades
  sc_stuck_phone sc_router_notices sc_fetch_and_type sc_both_updated sc_same_place)
echo "old: $OLD_BE"; echo "new: $NEW_BE"
pids=() i=0
for s in "${scenarios[@]}"; do
  (
    port=$((21000 + i * 10)) SCEN=$s
    trap stop_host EXIT
    started_at=$SECONDS
    "$s"
    echo "TIME|$s|$((SECONDS - started_at)) s"
  ) >"$root/$s.out" 2>&1 &
  pids+=($!) i=$((i + 1))
done
for p in "${pids[@]}"; do wait "$p"; done

for s in "${scenarios[@]}"; do
  grep -E '^(ROW|SAY|FMT|FAIL)\|' "$root/$s.out" | steady >>"$root/now"
  grep -q '^ROW|' "$root/$s.out" || { echo "FAIL|$s|no rows" >>"$root/now"; sed 's/^/          /' "$root/$s.out"; }
  grep '^TIME|' "$root/$s.out"
done
cp "$root/now" "${out:?}/table"
echo "== table"; cat "$root/now"; echo "== end table"

# A row is named by its scenario, sides and label, and by which of that name it is.
cat >"$root/compare.awk" <<'AWK'
{
  if ($1 == "ROW") key = $2 " | " $3 " | " $4
  else if ($1 == "FMT") key = $2 " | formats"
  else key = $2 " | " $1 " " $3
  nth = ++seen[FILENAME, key]
  if (nth > 1) key = key " (" nth ")"
  if (FILENAME == ARGV[1]) { was[key] = $0; order[++n] = key }
  else { is[key] = $0; if (!(key in was)) order[++n] = key }
}
END {
  for (i = 1; i <= n; i++) {
    key = order[i]
    if ((key in was) && (key in is) && was[key] == is[key]) continue
    print "  DIFFERS  " key
    print "    recorded: " ((key in was) ? was[key] : "(no such row)")
    print "    now:      " ((key in is) ? is[key] : "(no such row)")
    differ++
  }
  print ""
  print differ + 0 " failure(s)"
  exit differ > 0
}
AWK
if [ -n "${RECORD:-}" ]; then
  # A scenario that fell over must not be recorded as what the versions do.
  if grep -q '|no rows$' "$root/now"; then echo; echo "1 failure(s)"; exit 1; fi
  echo; echo "0 failure(s)"
elif [ -s "${TABLE:-}" ]; then
  awk -F'|' -f "$root/compare.awk" "$TABLE" "$root/now"
else
  echo; echo "no table is recorded for this release; run.sh --table --record makes one"; exit 1
fi
