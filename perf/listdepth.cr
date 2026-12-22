require "../backend/src/burl"
{% if flag?(:parts) %}
  require "./listparts"
{% end %}

# How long a list a recipe's preview and run each stand, and what they cost
# (plan 430; burl-coordinator, 2026-12-22: a preview of 10000 tasks
# overflowed the stack and closed burl).
#
#   listdepth limit KIND HOW [top]     the longest list that ends, by trying
#   listdepth once KIND HOW ITEMS      one try, its time and memory
#
# KIND: move (burl's own Move), rows (Add rows), own (a person's verb that
# calls itself last), middle (one that calls itself before its last step),
# pages (one that makes a note for each row of a table).
# HOW: preview, run, or undo (a run, then its undo). Each try of `limit` is
# this program again, since an overflow ends the process.
#
# Built with -Dparts it says where the time went too (perf/listparts.cr).
OWN = <<-TEXT


  Verb: Log each of {t: task}
    Doc: Adds one row.
    t: the task
    Add a row to [[Log]] from t

  Verb: Log each of {ts: tasks}
    Doc: Logs the first task, then the rest.
    ts: the tasks
    Decompose ts as t and others
  %s

  Verb: Log each of {ts: no tasks}
    Doc: Nothing is left.
    ts: the tasks
  TEXT

LAST   = "  Log each of t\n  Log each of others"
MIDDLE = "  Log each of others\n  Log each of t"

PAGES = <<-TEXT
  Recipe: Late
    Rows of [[Team]] as team
    Make pages for team under [[People]]

  Verb: Make pages for {person: row} under {parent: note}
    Doc: Makes one page.
    person: one row
    parent: where it goes
    Make note "{name}" under parent from template [[Person]] with person

  Verb: Make pages for {team: rows} under {parent: note}
    Doc: Makes the first page, then the rest.
    team: the rows
    parent: where they go
    Decompose team as person and others
    Make pages for person under parent
    Make pages for others under parent

  Verb: Make pages for {team: no rows} under {parent: note}
    Doc: Nothing is left.
    team: the rows
    parent: where they go
  TEXT

def recipe(kind : String) : String
  return PAGES if kind == "pages"
  steps = case kind
          when "move" then "  Move late to [[Today]]"
          when "rows" then "  Add rows to [[Log]] from late"
          else             "  Log each of late"
          end
  own = kind.in?("own", "middle") ? OWN % (kind == "own" ? LAST : MIDDLE) : ""
  %(Recipe: Late\n  Tasks of [[Inbox]] with status "open" as late\n#{steps}#{own})
end

def once(kind : String, how : String, items : Int32) : Nil
  path = File.tempname("burl-listdepth", ".burl")
  db = Burl::Database.create(path)
  begin
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Inbox", Array.new(items) { |i| "Task #{i} +home" }.join('\n'), format: "todotxt")
    notes.create(nil, "Today", "", format: "todotxt")
    notes.create(nil, "Log", "| Task |\n|---|")
    if kind == "pages"
      notes.create(nil, "Team", "| name | due |\n|---|---|\n" + Array.new(items) { |i| "| Person #{i} | 2026-12-01 |" }.join('\n'))
      notes.create(nil, "People", "")
      notes.create(nil, "Person", "Due: {due}")
    end
    body = recipe(kind)
    note = notes.create(nil, "Late", body, format: "recipe")
    db.save
    vocabulary = Burl::Recipe::Vocabulary.of(notes)
    steps = Burl::Recipe::Run.plan(body, "recipe", vocabulary, note.id)
    abort "cannot run: #{steps}", 3 if steps.is_a?(String)
    run = Burl::Recipe::Run.new(notes, steps, vocabulary, Time.utc(2026, 12, 22))
    collections = GC.prof_stats.gc_no
    {% if flag?(:parts) %} Parts.start {% end %}
    start = Time.instant
    if how == "preview"
      sights = run.preview
      reason = sights.find(&.reason).try(&.reason)
      said = "#{sights.last.passes.size} passes"
    else
      run.run!
      reason = run.records.find(&.outcome.failed?).try(&.reason)
      said = "#{run.status}"
      if how == "undo" && reason.nil?
        ran = (Time.instant - start).total_seconds
        {% if flag?(:parts) %}
          puts "  the run:"
          Parts.report(Time.instant - start)
          Parts.start
          start = Time.instant
        {% end %}
        run.undo!
        said += ", ran in #{ran.round(2)} s, undone"
      end
    end
    span = Time.instant - start
    took = span.total_seconds
    {% if flag?(:parts) %} Parts.report(span) {% end %}
    top = File.read("/proc/self/status")[/VmHWM:\s+(\d+)/, 1].to_i // 1024
    puts "#{kind} #{how} #{items} items: #{took.round(2)} s, #{top} MB, #{GC.prof_stats.gc_no - collections} collections, #{said}#{reason.try { |text| ", stopped: #{text}" }}"
  ensure
    db.close
    File.delete?(path)
  end
end

def stands?(kind : String, how : String, items : Int32) : Bool
  said = IO::Memory.new
  status = Process.run(Process.executable_path.not_nil!, ["once", kind, how, items.to_s], output: said, error: said)
  lines = said.to_s.lines
  puts(status.success? ? "  #{lines.last?}" : "  #{kind} #{how} #{items} items: ended with #{status.exit_reason}, #{lines.first?}")
  STDOUT.flush
  status.success?
end

# The longest list that ends and the shortest that does not, a sixteenth
# apart, trying none longer than `top`.
def limit(kind : String, how : String, top : Int32) : Nil
  good, bad = 0, 250
  while stands?(kind, how, bad)
    good = bad
    return puts("#{kind} #{how}: #{good} items stand; none longer was tried") if good >= top
    bad = Math.min(bad * 2, top)
  end
  while bad - good > Math.max(good // 16, 10)
    mid = (good + bad) // 2
    stands?(kind, how, mid) ? (good = mid) : (bad = mid)
  end
  puts "#{kind} #{how}: #{good} items stand, #{bad} do not"
end

mode, kind, how = ARGV[0], ARGV[1], ARGV[2]
if mode == "once"
  once(kind, how, ARGV[3].to_i)
else
  limit(kind, how, (ARGV[3]? || "10000").to_i)
end
