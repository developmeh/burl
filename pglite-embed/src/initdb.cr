# Running `initdb` to completion: the milestone ADR-0009 names as the point
# at which the storage decision stops being a bet (HANDOFF.md B5).
#
# The shape of the problem is not obvious from the outside. `initdb` is a
# separate WASM module, and it does not create the catalog itself — it shells
# out to `postgres --boot`, several times. PGlite's own runtime handles that
# by replacing `system()`/`popen()` inside initdb with callbacks that call
# `main()` on the *other* module, and the two exchange data through files.
# The pieces:
#
#   * `pgl_set_system_fn`, `pgl_set_popen_fn`, `pgl_set_pclose_fn` take a C
#     function pointer — a WASM table index — that initdb will call instead
#     of the real thing.
#   * Both modules share one `VFS`, so `postgres --boot` writes the data
#     directory that initdb then goes on to populate. (PGlite's JS has to
#     PROXYFS-mount one module's filesystem into the other to get this.)
#   * initdb's end of the pipe is `fopen("/pglite/pgstdout")` for reading and
#     `fopen("/pglite/pgstdin")` for writing; postgres' own stdin and stdout
#     are pointed at the same two files with `pgl_freopen`.
#   * **postgres' linear memory is snapshotted and restored around every
#     run.** Postgres keeps process-global state that does not reset, so the
#     second `--boot` invocation would otherwise start from the wreckage of
#     the first.
require "wasmer"
require "./instance"
require "./command_line"
require "./paths"
require "./vfs"

module PGlite
  class Initdb
    # `pgl_freopen(path, mode, which)` — 0 is stdin, 1 is stdout.
    STDIN_SLOT  = 0
    STDOUT_SLOT = 1

    getter log : IO?

    def initialize(@store : Wasmer::Store, @initdb : Instance, @postgres : Instance,
                   @vfs : VFS, @log : IO? = nil)
      @read_handle = 0
      @write_handle = 0
      @pending_write = false
      @last_command = [] of String
      @last_status = 0
      # Filled in by `run`, once the stdio redirection is in place — see
      # there for why it cannot be taken here.
      @postgres_snapshot = Bytes.empty
    end

    # Wires the three callbacks and the two stdio redirections, then runs
    # initdb's `main`. Returns its exit status.
    def run(arguments : Array(String) = Paths::INITDB_ARGS, data_dir : String = Paths::DATA) : Int32
      log.try &.puts("initdb: redirecting postgres stdio")
      redirect_postgres_stdio
      log.try &.puts("initdb: installing postgres' own popen handler")
      install_postgres_callbacks
      # *After* the redirection, not before: `freopen` rewrites postgres'
      # `stdout` FILE structure in linear memory, so a snapshot taken earlier
      # would quietly undo the redirection on the first restore — and the
      # symptom is not an error but silence, with initdb reporting that the
      # command returned no data.
      @postgres_snapshot = @postgres.snapshot_memory
      log.try &.puts("initdb: opening pipe handles")
      open_pipe_handles
      log.try &.puts("initdb: installing system/popen/pclose callbacks")
      install_callbacks
      log.try &.puts("initdb: calling main")
      @initdb.call_main(arguments + ["-D", data_dir])
    end

    # postgres reads its "pipe" input from /pglite/pgstdin and writes its
    # output to /pglite/pgstdout. These are ordinary VFS files, which is what
    # lets two WASM modules with separate address spaces talk at all.
    private def redirect_postgres_stdio : Nil
      mark = @postgres.stack_mark
      @postgres.call("pgl_freopen", @postgres.push_string(Paths::STDIN), @postgres.push_string("r"), STDIN_SLOT)
      @postgres.call("pgl_freopen", @postgres.push_string(Paths::STDOUT), @postgres.push_string("w"), STDOUT_SLOT)
      @postgres.restore_stack(mark)
    end

    # initdb's end of the same two files, as `FILE*` values its own libc
    # understands — which is why they have to come from initdb's `fopen`
    # rather than from anything on the host side.
    private def open_pipe_handles : Nil
      mark = @initdb.stack_mark
      @read_handle = @initdb.call("fopen", @initdb.push_string(Paths::STDOUT), @initdb.push_string("r"))
      @write_handle = @initdb.call("fopen", @initdb.push_string(Paths::STDIN), @initdb.push_string("w"))
      @initdb.restore_stack(mark)
      raise "initdb.wasm could not fopen its pipe endpoints" if @read_handle == 0 || @write_handle == 0
    end

    # postgres shells out too — `pg_import_system_collations` runs
    # `locale -a` — so it needs the same treatment as initdb. There is no
    # shell and no other process, but PGlite ships the answer as a file, so
    # `popen` hands back a handle onto that file and nothing has to be
    # executed at all.
    #
    # Installed before the memory snapshot is taken, so every restored run
    # still has the handlers registered.
    private def install_postgres_callbacks : Nil
      popen_fn = ->(args : Array(Wasmer::Value)) do
        command = parse_command(@postgres.machine.cstring(args[0].as_i))
        if command.first? == "locale"
          mark = @postgres.stack_mark
          handle = @postgres.call("fopen", @postgres.push_string(Paths::LOCALE_A), @postgres.push_string("r"))
          @postgres.restore_stack(mark)
          handle
        else
          log.try &.puts("postgres: refusing to execute #{command.join(" ").inspect}")
          0
        end
      end

      pclose_fn = ->(args : Array(Wasmer::Value)) do
        handle = args[0].as_i
        @postgres.call("fclose", handle) unless handle == 0
        0
      end

      # `system()` has no output to deliver, so success is the whole answer.
      system_fn = ->(_args : Array(Wasmer::Value)) { 0 }

      indices = @postgres.install_callbacks(@store, [
        {1, system_fn},
        {2, popen_fn},
        {1, pclose_fn},
      ])
      @postgres.call("pgl_set_system_fn", indices[0])
      @postgres.call("pgl_set_popen_fn", indices[1])
      @postgres.call("pgl_set_pclose_fn", indices[2])
    end

    private def install_callbacks : Nil
      system_fn = ->(args : Array(Wasmer::Value)) do
        run_postgres(parse_command(@initdb.machine.cstring(args[0].as_i)))
      end

      popen_fn = ->(args : Array(Wasmer::Value)) do
        @last_command = parse_command(@initdb.machine.cstring(args[0].as_i))
        mode = @initdb.machine.cstring(args[1].as_i)
        case mode
        when "r"
          # Reading from the command: run it now, then hand back the file its
          # output landed in.
          @last_status = run_postgres(@last_command)
          @read_handle
        when "w"
          # Writing to the command: the caller fills the input file first, so
          # the command cannot run until `pclose`. A fresh cycle starts from
          # an *empty* file — writing over the previous run's longer input
          # (973 KB of BKI, followed by much shorter setup SQL) leaves a
          # stale tail past the new end, and postgres reads its stdin to EOF.
          @vfs.truncate(Paths::STDIN, 0_i64) if @vfs.exists?(Paths::STDIN)
          @vfs.fds_for(Paths::STDIN).each { |handle| handle.pos = 0_i64 }
          @pending_write = true
          @write_handle
        else
          raise "initdb popen'd with unexpected mode #{mode.inspect}"
        end
      end

      pclose_fn = ->(args : Array(Wasmer::Value)) do
        handle = args[0].as_i
        if handle == @read_handle || handle == @write_handle
          if @pending_write
            @pending_write = false
            # initdb has been writing the bootstrap input through buffered
            # stdio; without this the file is still empty when postgres reads
            # it, and postgres reports a scanner failure on empty input.
            @initdb.call("fflush", handle)
            @last_status = run_postgres(@last_command)
          end
          @last_status
        else
          # Not one of ours — a genuine pipe, which initdb closes normally.
          @initdb.call("pclose", handle)
        end
      end

      indices = @initdb.install_callbacks(@store, [
        {1, system_fn},
        {2, popen_fn},
        {1, pclose_fn},
      ])
      @initdb.call("pgl_set_system_fn", indices[0])
      @initdb.call("pgl_set_popen_fn", indices[1])
      @initdb.call("pgl_set_pclose_fn", indices[2])
    end

    # Runs `postgres` with the given argument vector, from a pristine module.
    private def run_postgres(words : Array(String)) : Int32
      command = words.dup
      program = command.shift? || raise "initdb tried to execute an empty command"
      unless program == Paths::POSTGRES
        raise "initdb tried to execute #{program.inspect}, but only #{Paths::POSTGRES} is available"
      end
      log.try &.puts("initdb: running postgres #{command.join(" ")}")
      @postgres.restore_memory(@postgres_snapshot)
      # Restoring memory puts postgres' `stdin`/`stdout` FILE structures back,
      # but they name descriptors its previous run already closed on `exit` —
      # and the descriptor table is the host's, not part of the snapshot. So
      # redo the redirection rather than reusing it: fresh descriptors, and
      # FILE structures that agree with them.
      redirect_postgres_stdio
      rewind_exchange_files
      status = @postgres.call_main(command)
      captured = @vfs.exists?(Paths::STDOUT) ? @vfs.read_file(Paths::STDOUT).size : -1
      log.try &.puts("initdb: postgres exited #{status}, #{captured} bytes out")
      status
    end

    # The two files the modules talk through outlive any single run, and only
    # the *memory* side of postgres is restored — descriptor positions live
    # in the host's VFS and are not. Left alone, the second `postgres` run
    # reads its input from wherever the first one stopped, which surfaces as
    # "input in flex scanner failed" rather than as anything about position.
    private def rewind_exchange_files : Nil
      @vfs.fds_for(Paths::STDIN).each { |handle| handle.pos = 0_i64 }
      # Output is per-run: initdb reads it straight after, so it must not
      # accumulate across runs.
      @vfs.truncate(Paths::STDOUT, 0_i64) if @vfs.exists?(Paths::STDOUT)
      @vfs.fds_for(Paths::STDOUT).each { |handle| handle.pos = 0_i64 }
    end

    private def parse_command(line : String) : Array(String)
      CommandLine.parse(line)
    end
  end
end
