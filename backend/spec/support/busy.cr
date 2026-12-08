# The suite's two answers to the five-second busy timeout (#382, plan 281
# BUSYWAIT): a way for an example to meet a held write lock without
# waiting the whole of `Database::BUSY_TIMEOUT_MS` for it, and a guard
# that fails an example which waits it anyway without saying so.
#
# Measured on master 04866caf9 (desk, 2026-12-08): 47 examples sat on a
# multiple of five seconds, 371 s of the suite's 892, because each met a
# lock a spec held on purpose and the connection waited out the full
# timeout before refusing. The refusal is what they test; the five
# seconds were the cost of reaching it.
#
# Neither half is reachable from production. Both reopen a class from
# here, in `spec/`, which only the spec binary compiles; `src/` has no
# hook, flag or setter for them, and `busy_seam_spec.cr` holds that line.

module Burl::SpecBusy
  # The busy timeout a database opened inside `with_short_busy_timeout`
  # gets, or nil outside one.
  class_property override_ms : Int32? = nil

  # How many SQLITE_BUSY errors have been raised on a connection whose
  # busy timeout was a real wait (`FULL_FLOOR_MS` or more).
  class_property full_waits = 0

  # A connection waiting at least this long is waiting the ordinary
  # timeout, not a short one a spec or a scope chose.
  FULL_FLOOR_MS = 1_000

  # The busy timeout `with_short_busy_timeout` uses: long enough that a
  # lock released at once is still won, short enough to cost nothing.
  SHORT_MS = 100
end

# Opens every database inside the block with a busy timeout of `ms`
# rather than `Database::BUSY_TIMEOUT_MS`. For an example that holds a
# write lock to see a refusal: the refusal is the same, it comes sooner.
# The databases must be opened inside the block; a connection keeps the
# timeout it was opened with.
def with_short_busy_timeout(ms : Int32 = Burl::SpecBusy::SHORT_MS, &)
  previous = Burl::SpecBusy.override_ms
  Burl::SpecBusy.override_ms = ms
  begin
    yield
  ensure
    Burl::SpecBusy.override_ms = previous
  end
end

# The override below replaces `Database.pool_on_existing` only while its
# parameters are the source's, name for name: a def with any other list
# is an overload beside it, or (batch s27, RO-SIDEFILES' `immutable:`) a
# replacement that every caller passing the new parameter fails to
# compile against, as "no parameter named". So the build stops here
# first, naming both lists, when database.cr's def changes.
{% begin %}
  {% found = Burl::Database.class.methods.select { |m| m.name == "pool_on_existing" } %}
  {% names = found.map { |m| m.args.map(&.name.stringify) } %}
  {% want = %w(path params read_only defensive immutable) %}
  {% unless names.size == 1 && names[0] == want %}
    {% raise "spec/support/busy.cr overrides Burl::Database.pool_on_existing(#{want.join(", ").id}), and database.cr now defines (#{names.map(&.join(", ")).join(" | ").id}): give the override the same parameters and pass them all to previous_def" %}
  {% end %}
{% end %}

module Burl
  class Database
    # Every open builds its connections here (`.connect`, `.open_reader`,
    # the held open, the locked-down open), so this is the one place the
    # timeout can be swapped for a spec without a production seam.
    protected def self.pool_on_existing(path : String, params : String, read_only : Bool = false,
                                        defensive : Bool = false, immutable : Bool = false) : DB::Database
      if ms = Burl::SpecBusy.override_ms
        params = params.gsub(/(?<![a-z_])busy_timeout=\d+/, "busy_timeout=#{ms}")
      end
      previous_def(path, params, read_only, defensive, immutable)
    end
  end
end

# Counts a SQLITE_BUSY raised on a connection that was waiting a real
# timeout. Primary code 5 covers the extended BUSY codes too. The timeout
# is read off the connection after the error, so a `WriteTransaction`
# scope's own timeout counts as itself.
class SQLite3::Exception
  def initialize(db)
    previous_def
    if @code & 0xff == 5 && Burl::SpecBusy.busy_timeout_of(db) >= Burl::SpecBusy::FULL_FLOOR_MS
      Burl::SpecBusy.full_waits += 1
    end
  end
end

module Burl::SpecBusy
  def self.busy_timeout_of(db) : Int64
    stmt = Pointer(Void).null.as(LibSQLite3::Statement)
    return -1_i64 unless LibSQLite3.prepare_v2(db, "PRAGMA busy_timeout", -1, pointerof(stmt), nil) == 0
    begin
      LibSQLite3.step(stmt) == 100 ? LibSQLite3.column_int64(stmt, 0) : -1_i64
    ensure
      LibSQLite3.finalize(stmt)
    end
  end
end

# The guard. An example that met a held lock on a full-timeout connection
# AND ran at least nine tenths of the timeout waited it out; one that is
# not tagged `busy_wait` fails, as a second result under its own line, so
# the run's ordinary summary still names it. The time floor keeps out a
# BUSY that SQLite returns at once (a deadlock it refuses to wait on); the
# count keeps out an example that is slow for any other reason. Neither
# depends on how loaded the machine is: a real wait is never shorter than
# the timeout.
#
# Tag an example `busy_wait` only when the wait is what it tests.
Spec.around_each do |example|
  before = Burl::SpecBusy.full_waits
  start = Time.instant
  example.run
  took = start.elapsed
  waits = Burl::SpecBusy.full_waits - before
  e = example.example
  if waits > 0 && took >= (Burl::Database::BUSY_TIMEOUT_MS * 9 // 10).milliseconds &&
     !e.all_tags.includes?("busy_wait")
    Spec.cli.root_context.report(:fail, "#{e.description} [busy guard]", e.file, e.line, took,
      Spec::AssertionFailed.new(
        "waited out the #{Burl::Database::BUSY_TIMEOUT_MS} ms busy timeout (#{waits} BUSY) on a lock it held; " \
        "open its databases inside `with_short_busy_timeout`, or tag it `busy_wait` if the wait is what it tests",
        e.file, e.line))
  end
end
