# usage: mount_refusals.sh BURL_MOUNT BURL_BACKEND
# What burl-mount refuses before it mounts anything.
set -u
mount=$1
backend=$2
cd "$(mktemp -d)" || exit 1

fail() { echo "FAIL $1: $2"; exit 1; }

# $1 names the arm, $2 is what the refusal must say, the rest is the command.
refused() {
  arm=$1 want=$2
  shift 2
  said=$("$@" 2>&1)
  got=$?
  [ "$got" -ne 0 ] || fail "$arm" "exit 0"
  echo "$said" | grep -qF -- "$want" || fail "$arm" "said: $said"
  echo "ok $arm"
}

"$mount" --version | grep -q '^burl-mount ' || fail version "no version line"
"$mount" --help | grep -q '^usage: burl-mount \[--write\] \[--note ID\] NOTEBOOK FOLDER' || fail help "no usage"
refused arguments "usage: burl-mount" "$mount" only-one

"$backend" create n.burl >/dev/null || fail setup "no notebook"
mkdir empty full
touch full/file
ln -s empty link

refused missing "no notebook at none.burl" "$mount" none.burl empty
refused write-missing "no notebook at none.burl" "$mount" --write none.burl empty
refused not-empty "is not empty" "$mount" n.burl full
refused link "is a link" "$mount" n.burl link
refused no-folder "does not exist" "$mount" n.burl nowhere
refused not-folder "is not a folder" "$mount" n.burl full/file

refused no-fusermount "programs.fuse.enable = true;" env PATH=/nowhere "$mount" n.burl empty
refused no-fusermount-elsewhere "install the fuse3 package" env PATH=/nowhere "$mount" n.burl empty
refused note-id "--note takes a note's id" "$mount" --note Top n.burl empty
refused note-absent "no note with that id" "$mount" --write --note 0123456789abcdef0123456789abcdef n.burl empty

sqlite3 n.burl 'PRAGMA wal_checkpoint(TRUNCATE); PRAGMA user_version = 45' >/dev/null
before=$(sha256sum n.burl)
refused older "notebook format v45" "$mount" n.burl empty
refused write-older "format v45" "$mount" --write n.burl empty
[ "$before" = "$(sha256sum n.burl)" ] || fail older "the notebook changed"
[ "$(sqlite3 'file:n.burl?mode=ro' 'PRAGMA user_version')" = 45 ] || fail older "upgraded"
echo "ok unchanged"
