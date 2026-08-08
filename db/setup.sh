#!/usr/bin/env bash
#
# Clone PostgreSQL 19 Beta 2, apply the PGlite patchset, and build it one of
# two ways:
#
#   server  (default)  everything patched except PGlite's two rewritten tcop
#                      files. Produces a fully working PG19 server — use this
#                      to explore SQL/PGQ.
#
#   native             the full patchset including PGlite's re-entrant main
#                      loop, built with -D__PGLITE__ and the pglitec glue
#                      layer linked in. Builds and boots; will NOT serve
#                      normal clients (see README).
#
# Idempotent: re-running skips work that is already done.

set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
BUILD="$HERE/build"
SRC="$BUILD/postgres"
PGPORT="${PGPORT:-5433}"
TAG="REL_19_BETA2"
JOBS="$(nproc 2>/dev/null || echo 2)"

MODE=server
RUN_DEMO=0
DO_BUILD=1
FORCE=0

usage() {
    cat <<'EOF'
Usage: ./setup.sh [options]

  (no options)  patch + build a working PG19 server
  --demo        ...and run the SQL/PGQ knowledge-base demo
  --native      build the full PGlite patchset (-D__PGLITE__ + glue layer)
                instead; builds and boots, but does not serve clients
  --patch-only  clone and apply the patch, but do not build
  --force       reset the checkout and re-apply the patch
  --help        this message

Environment:
  PGPORT        port for the demo server (default 5433)
EOF
}

for arg in "$@"; do
    case "$arg" in
        --demo)       RUN_DEMO=1 ;;
        --native)     MODE=native ;;
        --patch-only) DO_BUILD=0 ;;
        --force)      FORCE=1 ;;
        --help|-h)    usage; exit 0 ;;
        *) echo "unknown option: $arg" >&2; usage; exit 1 ;;
    esac
done

PREFIX="$BUILD/install-$MODE"
PGDATA="$BUILD/data-$MODE"

say()  { printf '\n\033[1;34m==>\033[0m %s\n' "$*"; }
warn() { printf '\033[1;33mwarning:\033[0m %s\n' "$*" >&2; }
die()  { printf '\033[1;31merror:\033[0m %s\n' "$*" >&2; exit 1; }

# ---------------------------------------------------------------- dependencies

say "Checking build dependencies"
missing=()
for t in nix git gcc make bison flex perl; do
    command -v "$t" >/dev/null 2>&1 || missing+=("$t")
done
if [ ${#missing[@]} -gt 0 ]; then
    die "missing: ${missing[*]}
nix: https://nixos.org/download (used to fetch the pinned PG19 source)
The rest, on Debian/Ubuntu:
  sudo apt install build-essential bison flex libreadline-dev zlib1g-dev libicu-dev pkg-config"
fi
echo "all present"

if [ "$(id -u)" = "0" ]; then
    warn "running as root — initdb refuses to run as root, so --demo will not work"
fi

# --------------------------------------------------------------------- fetch

mkdir -p "$BUILD"

if [ ! -d "$SRC/.git" ]; then
    say "Fetching the pinned PostgreSQL $TAG source (nix build .#pg19-src)"
    NIX_SRC="$(nix build "$HERE/..#pg19-src" --no-link --print-out-paths)" \
        || die "nix build of pg19-src failed"
    cp -r "$NIX_SRC" "$SRC"
    chmod -R u+w "$SRC"
    # fetchgit strips .git/index (it's not reproducible — stat/mtime cache),
    # so rebuild it from HEAD before anything tries to diff or apply against it.
    (cd "$SRC" && git reset -q)
else
    echo
    echo "PostgreSQL checkout already present at build/postgres"
fi

cd "$SRC"

# -------------------------------------------------------------------- patch

PATCH="$HERE/pglite-on-pg19.patch"
[ -f "$PATCH" ] || die "patch not found: $PATCH"

if [ "$FORCE" = "1" ]; then
    say "Resetting checkout to pristine $TAG (--force)"
    git checkout -q -- .
    git clean -qfd
    rm -f "$SRC/src/Makefile.global"
fi

# src/include/port/emscripten.h is added by the patch and exists in no upstream
# tree, so its presence is a reliable "already applied" marker.
if [ -f "src/include/port/emscripten.h" ]; then
    echo
    echo "PGlite patchset already applied — skipping (use --force to redo)"
else
    say "Applying the PGlite patchset onto $TAG"
    if ! git apply --3way --whitespace=nowarn "$PATCH" > "$BUILD/apply.log" 2>&1; then
        tail -20 "$BUILD/apply.log"
        die "patch failed to apply — the tree may have been modified; try --force"
    fi
    conflicts="$(grep -rl '^<<<<<<< ' src contrib 2>/dev/null || true)"
    [ -z "$conflicts" ] || die "conflict markers left in: $conflicts"
    echo "applied cleanly, no conflict markers"
fi

# PGlite rewrites PostgresMain into a re-entrant loop driven from JS, and that
# rewrite only compiles under -D__PGLITE__. For the default "server" mode we
# take upstream's versions of those two files back, which leaves every other
# part of the patchset in place and yields a server that actually works.
TCOP=(src/backend/tcop/postgres.c src/backend/tcop/backend_startup.c)
if [ "$MODE" = "server" ]; then
    say "Restoring upstream tcop files (server mode)"
    git checkout -q HEAD -- "${TCOP[@]}"
    echo "postgres.c and backend_startup.c reverted to stock $TAG"
else
    say "Keeping PGlite's rewritten tcop files (native mode)"
    git checkout -q HEAD -- "${TCOP[@]}" 2>/dev/null || true
    git apply --3way --whitespace=nowarn --include='src/backend/tcop/*' \
        "$PATCH" > /dev/null 2>&1 || true
    grep -q '__PGLITE__' src/backend/tcop/postgres.c \
        || die "PGlite's postgres.c is not in place; re-run with --force --native"
    echo "PGlite main-loop rewrite in place"
fi

if [ "$DO_BUILD" = "0" ]; then
    say "Done (--patch-only). Patched source is in build/postgres"
    exit 0
fi

# -------------------------------------------------------------------- build

if [ "$MODE" = "native" ]; then
    # -D__PGLITE__ needs to reach the whole tree (it's what selects PGlite's
    # code paths throughout postgres.c and friends), but the -include flags
    # below must NOT: they're only for pglitec.c's own missing includes
    # (see below), and forcing them into configure's CFLAGS poisons its own
    # test programs — e.g. its "-Wl,--export-dynamic" probe declares its own
    # conflicting `extern void exit();` stub, which -include stdlib.h turns
    # into a hard error under modern gcc, silently disabling
    # --export-dynamic and breaking every extension .so that needs to
    # resolve backend symbols (dict_snowball.so at initdb time, for one).
    EXTRA_CFLAGS="-D__PGLITE__"
    export PGLITE_NATIVE=yes

    if [ ! -f pglite/src/pglitec/pglitec.o ]; then
        say "Compiling the PGlite glue layer (pglitec.c)"
        gcc -c -O1 -fPIC -include stdbool.h -include stdlib.h -I src/include \
            -o pglite/src/pglitec/pglitec.o pglite/src/pglitec/pglitec.c \
            || die "could not compile pglitec.c"
        echo "built pglite/src/pglitec/pglitec.o"
    fi

    # Link the glue object into the backend. Injected here rather than carried
    # in the patch so it survives a partial 3-way apply of src/backend/Makefile.
    if ! grep -q 'PGLITE_NATIVE' src/backend/Makefile; then
        say "Adding the pglitec link hook to src/backend/Makefile"
        perl -0pi -e 's{\nOBJS = \\\n}{\n# native libpglite: link the PGlite glue layer into the backend\nifeq (\$(PGLITE_NATIVE), yes)\nLOCALOBJS += \$(top_builddir)/pglite/src/pglitec/pglitec.o\nendif\n\nOBJS = \\\n}' src/backend/Makefile
        grep -q 'PGLITE_NATIVE' src/backend/Makefile \
            || die "could not inject the pglitec link hook into src/backend/Makefile"
        echo "hook added"
    fi
else
    EXTRA_CFLAGS=""
    unset PGLITE_NATIVE || true
fi

STAMP="$BUILD/.configured-$MODE"
if [ ! -f "$SRC/src/Makefile.global" ] || [ ! -f "$STAMP" ]; then
    say "Configuring ($MODE mode, prefix build/install-$MODE)"
    make distclean -s >/dev/null 2>&1 || true
    ./configure --prefix="$PREFIX" \
        --without-icu --without-zlib --without-readline \
        --enable-debug CFLAGS="-O1 $EXTRA_CFLAGS" > "$BUILD/configure.log" 2>&1 \
        || { tail -30 "$BUILD/configure.log"; die "configure failed — see build/configure.log"; }
    rm -f "$BUILD"/.configured-*
    touch "$STAMP"
    echo "configured"
else
    echo
    echo "Already configured for $MODE — skipping"
fi

say "Building with -j$JOBS (several minutes)"
if ! make -j"$JOBS" -s > "$BUILD/build.log" 2>&1; then
    grep -E 'error:|undefined reference' "$BUILD/build.log" | head -20
    die "build failed — see build/build.log"
fi
make install -s > "$BUILD/install.log" 2>&1 \
    || die "install failed — see build/install.log"

say "Built successfully"
"$PREFIX/bin/postgres" --version

if [ "$MODE" = "native" ]; then
    cat <<EOF

This is the full PGlite patchset built natively. It boots — try:

  $PREFIX/bin/initdb -D $PGDATA
  $PREFIX/bin/pg_ctl -D $PGDATA -l server.log start

…but client connections will hang: PGlite's PostgresMain expects to be driven
message-by-message from JS, not to complete a normal wire-protocol handshake.
That is the expected result, and the thing a real libpglite has to solve.

For a server you can actually query, run: ./setup.sh --demo

EOF
    exit 0
fi

# --------------------------------------------------------------------- demo

if [ "$RUN_DEMO" = "0" ]; then
    cat <<EOF

Next steps:
  ./setup.sh --demo        run the SQL/PGQ demo
  ./setup.sh --native      build the full PGlite patchset instead

EOF
    exit 0
fi

if [ "$(id -u)" = "0" ]; then
    die "cannot run the demo as root — initdb refuses. Re-run as a normal user."
fi

if [ ! -f "$PGDATA/PG_VERSION" ]; then
    say "Initialising a cluster in build/data-$MODE"
    "$PREFIX/bin/initdb" -D "$PGDATA" -U "$(id -un)" --no-sync > "$BUILD/initdb.log" 2>&1 \
        || { tail -20 "$BUILD/initdb.log"; die "initdb failed"; }
fi

say "Starting server on port $PGPORT"
"$PREFIX/bin/pg_ctl" -D "$PGDATA" -l "$BUILD/server.log" \
    -o "-k $BUILD -p $PGPORT -c listen_addresses=''" start >/dev/null 2>&1 || true
sleep 2

cleanup() {
    "$PREFIX/bin/pg_ctl" -D "$PGDATA" stop -m fast >/dev/null 2>&1 || true
}
trap cleanup EXIT

PSQL=("$PREFIX/bin/psql" -h "$BUILD" -p "$PGPORT" -U "$(id -un)" -d postgres -q)

"${PSQL[@]}" -c 'select version();' || die "could not connect — see build/server.log"

say "Running sql/kb_demo.sql"
"${PSQL[@]}" -f "$HERE/sql/kb_demo.sql" || true

say "Running sql/kb_supported.sql"
"${PSQL[@]}" -f "$HERE/sql/kb_supported.sql" || true

say "Demo complete — stopping the server"
