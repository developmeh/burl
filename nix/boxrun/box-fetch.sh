# box-fetch.sh: sourced by box-goldens.sh and box-render.sh, never run.
#
# While the desktop is reserved, burl-route pins a build to one builder's
# store (`NIX_CONFIG+=store = ssh-ng://...`, the "pinned to one builder's
# store" line of `burl-route plan`). Two things follow for a script that
# builds with `nix build --expr`:
#
#   - the expression is evaluated against that remote store, which does not
#     hold the evaluator's own inputs, and nix fails with "path
#     ...-user-environment is not valid". `--eval-store auto` evaluates
#     here and sends only the derivation over.
#   - the result stays in that store. The path nix prints exists only
#     there, and `cat "$out/rc"` finds nothing.
#
# box_fetch_out OUT NEEDS prints a local directory holding OUT's files. An
# OUT that exists here (the usual case: nothing is pinned, so the build
# copied its result back) is printed as it is and nothing is asked. A
# missing one is looked for in the stores the router would pin this run to,
# and read out of the first that holds it, because `nix copy` from an
# untrusted client is refused for lack of a signature. It comes as one
# stream (`box_fetch_stream`), and file by file where that fails
# (`box_fetch_files`). The caller removes a directory that is not OUT.
box_fetch_out() {
  local out=$1 needs=$2 stores s stage
  if [ -e "$out" ]; then printf '%s\n' "$out"; return 0; fi
  stores=$(box_stores "$needs")
  [ -n "$stores" ] || { echo "$out is not on this machine, and the router names no pinned store to read it from" >&2; return 1; }
  while IFS= read -r s; do
    nix path-info --store "$s" "$out" > /dev/null 2>&1 || continue
    stage=$(mktemp -d -t burl-box-out-XXXXXXXX) || return 1
    if ! box_fetch_stream "$s" "$out" "$stage/out"; then
      echo "box-fetch: $out did not come whole as one stream; reading it file by file, which is slow" >&2
      rm -rf "$stage/out"
      box_fetch_files "$s" "$out" "$stage/out" || {
        rm -rf "$stage"
        echo "box-fetch: the copy of $out from $s is incomplete; nothing of it is kept" >&2
        return 1
      }
    fi
    # The caller removes the directory printed, so it is the only one.
    mv "$stage/out" "$stage.out" && rmdir "$stage" || return 1
    printf '%s\n' "$stage.out"
    return 0
  done <<< "$stores"
  echo "$out is on none of the stores the router would pin to: $(tr '\n' ' ' <<< "$stores")" >&2
  return 1
}

# box_fetch_stream STORE OUT DIR unpacks OUT into DIR, which must not exist,
# from one NAR stream. It is whole only when the unpacked tree hashes to what
# the store says OUT hashes to, which also settles every byte of it.
box_fetch_stream() {
  local s=$1 out=$2 dir=$3 want got
  want=$(nix path-info --json --store "$s" "$out" 2> /dev/null | sed -n 's/.*"narHash": *"\([^"]*\)".*/\1/p')
  [ -n "$want" ] || return 1
  nix store dump-path --store "$s" "$out" 2> /dev/null | nix-store --restore "$dir" 2> /dev/null
  [ "${PIPESTATUS[*]}" = "0 0" ] || return 1
  got=$(nix hash path --sri "$dir" 2> /dev/null)
  [ "$got" = "$want" ] || return 1
  # The file-by-file road brings regular files only, and so does this one.
  find "$dir" -type l -delete
}

# box_fetch_files STORE OUT DIR reads OUT's regular files into DIR, one
# `nix store cat` each. A listing that fails, or a file that does not come,
# fails the whole: a part of a result is not a result.
box_fetch_files() {
  local s=$1 out=$2 dir=$3 listing f
  listing=$(nix store ls --store "$s" -lR "$out") || { echo "could not list $out on $s" >&2; return 1; }
  mkdir -p "$dir" || return 1
  # `-l` marks a regular file with a leading `-`; a directory is made
  # when its first file is written.
  while IFS= read -r f; do
    [ -n "$f" ] || continue
    mkdir -p "$dir/$(dirname "$f")" &&
      nix store cat --store "$s" "$out/$f" > "$dir/$f" || { echo "could not read $out/$f from $s" >&2; return 1; }
  done < <(sed -n 's/^-[^ ]* *[0-9]* \.\///p' <<< "$listing")
}

# box_stores NEEDS prints the stores the router would pin a boxbuild to,
# one a line, or nothing when no reservation pins it.
box_stores() {
  local route=${BURL_ROUTE:-$HOME/.local/state/burl-route/burl-route/bin/burl-route}
  BURL_NEEDS=$1 BURL_BUILD_KIND=boxbuild "$route" plan boxbuild nix build x 2> /dev/null |
    sed -n 's/^pin: on [^ ]*: NIX_CONFIG+=store = //p'
}

# box_path_info REF and box_log DRV are `nix path-info REF` and `nix log
# DRV` for a build that went through a pinned store: the result, and the
# log, are in that store and not here. Here is tried first, so an unpinned
# run asks nothing else. REF is a flake ref, evaluated here (`--eval-store
# auto`) and looked up there. Both answer as nix would: success, or not.
box_path_info() {
  local s
  nix path-info "$@" > /dev/null 2>&1 && return 0
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    nix path-info --eval-store auto --store "$s" "$@" > /dev/null 2>&1 && return 0
  done < <(box_stores "${BURL_NEEDS-}")
  return 1
}
box_log() {
  local s
  nix log "$1" 2> /dev/null && return 0
  while IFS= read -r s; do
    [ -n "$s" ] || continue
    nix log --store "$s" "$1" 2> /dev/null && return 0
  done < <(box_stores "${BURL_NEEDS-}")
  return 1
}

# nix_tail LOG DRV prints the build-log lines nix quoted in LOG, a build's
# own output, when DRV failed: its "Last N log lines", each without its
# `> ` prefix, read up to the next `error:` line, which starts another
# derivation's block. An ssh-ng store has no log operation, so on the route
# that builds in the desktop's own store box_log reads nothing, and this
# tail is the only log there is.
nix_tail() {
  awk -v d="'$2'" '
    index($0, "Cannot build " d) || index($0, "builder for " d) { on = 1; next }
    /^error:/ { on = 0 }
    on && /^ *>( |$)/ { sub(/^ *> ?/, ""); print }' "$1"
}
