# The paths PGlite's own runtime uses, and which both WASM modules have
# compiled-in expectations about.
#
# Read out of ElectricSQL's `dist/index.js` (pinned as `packages.pglite-js`),
# not invented: `WASM_PREFIX = "/pglite"`, and everything else hangs off it.
# Changing any of these means the modules stop finding their own install.
module PGlite
  module Paths
    # Emscripten's `WASM_PREFIX`. The read-only Postgres installation —
    # bin/, lib/, share/, icu/ — unpacked from pglite.data.
    ROOT = "/pglite"

    # `ENV.PGDATA`. The one directory whose contents are the user's database,
    # and therefore the only part of the filesystem a `.burl` file holds
    # (ADR-0010).
    DATA = "#{ROOT}/data"

    ICU      = "#{ROOT}/icu"
    INITDB   = "#{ROOT}/bin/initdb"
    POSTGRES = "#{ROOT}/bin/postgres"

    # PGlite's JS reopens the module's stdin/stdout onto these before driving
    # the wire protocol; they are files in the VFS, not host pipes.
    STDIN  = "#{ROOT}/pgstdin"
    STDOUT = "#{ROOT}/pgstdout"

    HOME = "/home/postgres"

    # Canned output for `locale -a`. PGlite ships it as a file precisely
    # because there is no shell to run the command in; `postgres --single`
    # asks for it while importing system collations, and refuses to continue
    # without it.
    LOCALE_A = "#{ROOT}/locale-a"

    # The environment both modules are started with. Emscripten exposes this
    # through `environ_get`/`environ_sizes_get`, which is exactly the pair the
    # C constructors already reach for.
    def self.environment(database : String = "postgres", user : String = "postgres") : Hash(String, String)
      {
        "HOME"       => HOME,
        "USER"       => user,
        "LOGNAME"    => user,
        "PGDATA"     => DATA,
        "PGUSER"     => user,
        "PGDATABASE" => database,
        "ICU_DATA"   => ICU,
        # PGlite pins all three to the same value; the collation the database
        # is initialised with has to match what it is later opened with.
        "LANG"       => "en_US.UTF-8",
        "LC_COLLATE" => "en_US.UTF-8",
        "LC_CTYPE"   => "en_US.UTF-8",
        "TZ"         => "UTC",
      }
    end

    # What PGlite passes `initdb`. `--locale-provider=libc` with `C.UTF-8`
    # matters: the ICU provider would need the collation data loaded, and
    # trust auth matters because there is no other user to authenticate as.
    INITDB_ARGS = [
      "--allow-group-access",
      "--encoding", "UTF8",
      "--locale=C.UTF-8",
      "--locale-provider=libc",
      "--auth=trust",
    ]

    # What PGlite passes `postgres`. `--single` is the whole reason this
    # works in one process: no postmaster, no forking, one backend driven by
    # `PostgresMainLoopOnce`.
    POSTGRES_ARGS = [
      "--single", "-F", "-O", "-j",
      "-c", "search_path=public",
      "-c", "exit_on_error=false",
      "-c", "log_checkpoints=false",
      "-c", "max_worker_processes=0",
      "-c", "max_parallel_workers=0",
      "-c", "max_parallel_workers_per_gather=0",
      "-c", "io_method=sync",
      "-c", "max_parallel_maintenance_workers=0",
    ]
  end
end
