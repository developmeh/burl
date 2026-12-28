require "../spec_helper"

# The runner's specs run against processes they start and git trees they
# build, never against a real compile: a stub `crystal` on PATH behaves
# as the mutated line's own comment says, so each verdict of the loop is
# reached in well under a second. spec/runner/mutants.tsv names the guard
# each example watches.
module RunnerSupport
  ENV["HOME"] ||= Dir.tempdir

  def self.tmp(name : String) : String
    dir = File.join(Dir.tempdir, "muta-runner-#{name}-#{Random::Secure.hex(6)}")
    Dir.mkdir_p(dir)
    dir
  end

  def self.git(dir : String, *args : String) : String
    captured = IO::Memory.new
    err = IO::Memory.new
    argv = ["-C", dir, "-c", "user.email=selftest@muta", "-c", "user.name=selftest"] + args.to_a
    status = Process.run("git", argv, output: captured, error: err)
    raise "git #{args.join(" ")} in #{dir} failed: #{err}" unless status.success?
    captured.to_s.strip
  end

  # Runs the block and fails the example when it has not answered in
  # `span`. A guard that is gone often shows as a wait that never ends,
  # and an example that hangs takes the whole suite's verdict with it.
  def self.within(span : Time::Span, what : String, &block : -> T) : T forall T
    answer = Channel(T | Exception).new(1)
    spawn do
      answer.send(block.call)
    rescue ex
      answer.send(ex)
    end
    select
    when got = answer.receive
      raise got if got.is_a?(Exception)
      got
    when timeout(span)
      fail "#{what} had not answered after #{span.total_seconds} s"
    end
  end

  def self.alive?(pid : Int64) : Bool
    state = Muta::Runner::Supervised.stat_fields(pid).try(&.[0]?)
    !state.nil? && state != "Z"
  end

  # Waits until the pid is gone, at most `span`.
  def self.gone?(pid : Int64, span : Time::Span = 3.seconds) : Bool
    deadline = Time.instant + span
    while Time.instant < deadline
      return true unless alive?(pid)
      sleep 50.milliseconds
    end
    !alive?(pid)
  end

  def self.refusal(&) : Muta::Runner::Refusal
    yield
    fail "no refusal was raised"
  rescue ex : Muta::Runner::Refusal
    ex
  end

  NO_KERNEL_LOG = Muta::Runner::Outcome::KernelLog.new { |_since| nil.as(String?) }

  # A JUnit file as Crystal writes it: `<testcase>` and what it holds on
  # separate lines.
  def self.junit(dir : String, pass : Int32, failures : Array(String) = [] of String) : Nil
    Dir.mkdir_p(dir)
    File.open(File.join(dir, "output.xml"), "w") do |f|
      f << %(<?xml version="1.0"?>\n<testsuite tests="#{pass + failures.size}">\n)
      pass.times { |i| f << %(  <testcase file="a_spec.cr" classname="a" name="passes #{i}" line="1" time="0.0"/>\n) }
      failures.each do |name|
        f << %(  <testcase file="a_spec.cr" classname="a" name="#{name}" line="2" time="0.0">\n)
        f << %(    <failure message="x">x</failure>\n  </testcase>\n)
      end
      f << "</testsuite>\n"
    end
  end

  # One more row, in a JUnit file of its own, as a reporter of the suite's
  # own adds it (`Spec.cli.root_context.report`, or a hook that reports a
  # second result for an example): `failing` gives it a `<failure>`.
  def self.report(dir : String, file : String, classname : String, name : String,
                  failing : Bool = true, line : Int32 = 96) : Nil
    Dir.mkdir_p(dir)
    File.open(File.join(dir, "report-#{Random::Secure.hex(4)}.xml"), "w") do |f|
      f << %(<?xml version="1.0"?>\n<testsuite tests="1">\n)
      f << %(  <testcase file="#{file}" classname="#{classname}" name="#{name}" line="#{line}" time="0.0")
      f << (failing ? %(>\n    <failure message="x">x</failure>\n  </testcase>\n) : "/>\n")
      f << "</testsuite>\n"
    end
  end

  LEAK_FILE  = "spec/support/leak_guard.cr"
  LEAK_CLASS = "spec.support.leak_guard"
  LEAK_NAME  = "the ui suite leaves nothing open or behind"

  # The names `junit(dir, n)` gives its passing rows, as a baseline holds them.
  def self.passing_ids(n : Int32) : Array(String)
    (0...n).map { |i| "a.passes #{i}" }
  end

  # What the stub does is decided by the comment on the line the tree's
  # diff added (`# mutant: <behaviour>`), so a sites row picks a verdict
  # by the line it names. With no diff it is the baseline, or a run of
  # single examples when `file:line` arguments name some, read as the
  # compiler reads them (spec/integration/spec_lines_spec.cr): `--location`
  # loses its value, and the lines alone compile only their own files.
  # A file in `STUB_DIR` changes every run after it: `green` passes the
  # example that is red in every run, `drift` fails the example it names,
  # as a changed machine does, and `rerun-dies` ends a run of single
  # examples with status 9. `no-lines` leaves the line out of every JUnit
  # row.
  STUB = <<-'SH'
    #!/bin/sh
    cmd="$1"; shift
    mark="$(git diff --unified=0 2>/dev/null | sed -n 's/^+[^+].*# mutant: \([a-z0-9-]*\).*/\1/p' | head -1)"
    only=""
    at() { case "$1" in "is less"*) echo 1 ;; "is more"*) echo 2 ;; draws) echo 3 ;; "holds together") echo 4 ;; "stays up") echo 5 ;; *) echo 6 ;; esac; }
    skip() { [ -n "$only" ] && case "$only " in *" s.cr:$(at "$1") "*) false ;; *) true ;; esac; }
    ok()   { if skip "$2"; then return; fi; if [ "$(cat "$STUB_DIR/drift" 2>/dev/null)" = "$2" ]; then bad "$1" "$2" failure; return; fi; printf '  <testcase file="s.cr" classname="%s" name="%s" line="%s" time="0.0"/>\n' "$1" "$2" "$(at "$2")" >> "$junit"; }
    bad()  { if skip "$2"; then return; fi; red=1; printf '  <testcase file="s.cr" classname="%s" name="%s" line="%s" time="0.0">\n    <%s message="x">x</%s>\n  </testcase>\n' "$1" "$2" "$(at "$2")" "$3" "$3" >> "$junit"; }
    open() { if [ -d "$junit" ]; then junit=/dev/null; else printf '<?xml version="1.0"?>\n<testsuite>\n' > "$junit"; fi; }
    shut() { [ -e "$STUB_DIR/no-lines" ] && sed -i 's/ line="[0-9]*"//' "$junit"; printf '</testsuite>\n' >> "$junit"; }
    case "$cmd" in
    build)
      target=""; for a in "$@"; do target="$a"; done
      echo "build $target ${mark:-clean}" >> "$STUB_LOG"
      if [ -n "$IN_FLIGHT_PROBE" ] && [ -n "$mark" ]; then cat "$IN_FLIGHT_PROBE" >> "$STUB_DIR/in-flight-seen" 2>/dev/null; fi
      case "$target" in */broken_spec.cr) echo "Error: undefined method 'helper'"; exit 1 ;; esac
      case "$mark" in
        stillborn*) echo "In src/calc.cr:6:3"; echo "Error: no overload matches 'Int32#<='"; exit 1 ;;
        buildfail) echo "error: cannot connect to the daemon"; exit 1 ;;
      esac
      if [ -e "$STUB_DIR/break-the-build" ]; then echo "Error: the tree does not build"; exit 1; fi
      exit 0 ;;
    spec)
      junit=""; target=""; red=0; all=""
      while [ $# -gt 0 ]; do
        case "$1" in
          --junit_output) junit="$2"; shift 2 ;;
          --link-flags) echo "link-flags $2" >> "$STUB_LOG"; shift 2 ;;
          --location) echo "location --location must be file:line"; exit 1 ;;
          --no-color) shift ;;
          *.cr:[0-9]*) only="$only $1"; shift ;;
          spec) all=1; shift ;;
          *) target="$1"; shift ;;
        esac
      done
      if [ -n "$only" ] && [ -z "$target$all" ]; then echo "Error: undefined method 'helper'"; exit 1; fi
      echo "spec ${target:-suite} ${mark:-clean}$only" >> "$STUB_LOG"
      if [ -n "$target" ]; then
        case "$mark" in
          crash) echo "Invalid memory access (signal 11) at address 0x0"; exit 11 ;;
          quiet) exit 1 ;;
          dnf) exit 124 ;;
          hang) exec sleep 30 ;;
          dirty) echo stray > stray.txt ;;
          leak)
            cp "$(command -v bash)" "$CRYSTAL_CACHE_DIR/crystal-run-spec.tmp"
            setsid "$CRYSTAL_CACHE_DIR/crystal-run-spec.tmp" -c 'echo $$ > "$0"; while :; do sleep 1; done' "$STUB_DIR/leaked.pid" > /dev/null 2>&1 &
            while [ ! -s "$STUB_DIR/leaked.pid" ]; do sleep 0.05; done ;;
        esac
        open
        case "$mark" in
          affine-failure) bad calc "is less" failure; ok calc "is more"; shut; exit 1 ;;
          affine-error)   ok calc "is less"; bad calc "is more" error; shut; exit 1 ;;
          *)              ok calc "is less"; ok calc "is more"; shut; exit "$red" ;;
        esac
      fi
      if [ -z "$mark" ] && [ -e "$STUB_DIR/baseline-writes" ]; then echo stray > stray.txt; fi
      open
      if [ "$mark" = short ]; then ok calc "is less"; echo "Unhandled exception: boom"; shut; exit 1; fi
      ok calc "is less"; ok calc "is more"; ok widgets "draws"
      if [ "$mark" = suite-failure ]; then bad suite "holds together" failure; else ok suite "holds together"; fi
      if [ "$mark" = suite-error ]; then bad suite "stays up" error; else ok suite "stays up"; fi
      if [ "$mark" = suite-report ]; then red=1; printf '  <testcase file="spec/support/leak_guard.cr" classname="spec.support.leak_guard" name="the ui suite leaves nothing open or behind" line="96">\n    <failure message="x">x</failure>\n  </testcase>\n' >> "$junit"; fi
      if [ "$mark" = busy-report ]; then bad calc "is less [busy guard]" failure; fi
      if [ -z "$mark" ] && [ -s "$STUB_DIR/baseline-flaky" ]; then
        left="$(cat "$STUB_DIR/baseline-flaky")"
        if [ "$left" -gt 0 ]; then bad calc "is more [busy guard]" failure; echo $((left - 1)) > "$STUB_DIR/baseline-flaky"; fi
      fi
      if [ -e "$STUB_DIR/green" ]; then ok help "is red in every run"; else bad help "is red in every run" failure; fi
      if [ -n "$only" ] && [ -e "$STUB_DIR/rerun-dies" ]; then shut; exit 9; fi
      shut; exit "$red" ;;
    esac
    echo "stub crystal: unknown command $cmd" >&2; exit 64
    SH

  MARKS = %w(affine-failure affine-error suite-failure suite-error none stillborn crash quiet
    dnf hang buildfail short dirty leak suite-report busy-report)

  # A project in a git tree of its own, with one root (`app`), the stub
  # `crystal` first on PATH and a private cache. `site("crash")` is the
  # sites row whose mutant makes the stub crash.
  class World
    getter dir : String
    getter work : String
    getter head : String
    property now = Time.utc(2026, 12, 28, 3, 40)
    property key : String? = nil
    getter dest : String
    getter stub_log : String
    getter stub_dir : String
    getter cache : String
    getter stdout = IO::Memory.new
    getter stderr = IO::Memory.new

    def initialize(config : String = "", extra : Hash(String, String) = {} of String => String)
      @work = RunnerSupport.tmp("world")
      @dir = File.join(@work, "tree")
      @dest = File.join(@work, "out")
      @stub_dir = File.join(@work, "stub")
      @stub_log = File.join(@stub_dir, "log")
      @cache = File.join(@work, "cache")
      [@stub_dir, @cache, File.join(@dir, "app/src/widgets"), File.join(@dir, "app/spec")].each { |d| Dir.mkdir_p(d) }
      File.write(File.join(@stub_dir, "crystal"), STUB + "\n")
      File.chmod(File.join(@stub_dir, "crystal"), 0o755)
      File.write(@stub_log, "")
      lines = MARKS.map { |m| "  a < b # mutant: #{m}" }
      # Five more stillborn lines, for a streak.
      lines += (2..6).map { |i| "  a < b # mutant: stillborn#{i}" }
      File.write(File.join(@dir, "app/src/calc.cr"), "def calc(a, b)\n#{lines.join("\n")}\nend\n")
      File.write(File.join(@dir, "app/src/lonely.cr"), "def lonely(a, b)\n  a < b # mutant: none\nend\n")
      File.write(File.join(@dir, "app/src/broken.cr"), "def broken(a, b)\n  a < b # mutant: none\nend\n")
      File.write(File.join(@dir, "app/src/widgets/thing.cr"), "def thing(a, b)\n  a < b # mutant: none\nend\n")
      %w(calc widgets broken).each do |n|
        File.write(File.join(@dir, "app/spec/#{n}_spec.cr"), "# #{n}\n")
      end
      File.write(File.join(@dir, "muta-cr.yml"),
        "version: 1\nroots:\n  - name: app\n    dir: app\n#{config}" \
        "runner_paths: [\"*/spec/__mut_entry.cr\"]\n")
      extra.each do |rel, text|
        Dir.mkdir_p(File.dirname(File.join(@dir, rel)))
        File.write(File.join(@dir, rel), text)
      end
      RunnerSupport.git(@dir, "init", "-q")
      RunnerSupport.git(@dir, "add", "-A")
      RunnerSupport.git(@dir, "commit", "-q", "-m", "fixture")
      @head = RunnerSupport.git(@dir, "rev-parse", "HEAD")
    end

    def project : Muta::Project
      Muta::Project.load(File.join(@dir, "muta-cr.yml"))
    end

    def root : Muta::Root
      project.roots.first
    end

    def env : Hash(String, String)
      {"PATH" => "#{@stub_dir}:#{ENV["PATH"]}", "HOME" => @work, "CRYSTAL_CACHE_DIR" => @cache,
       "STUB_LOG" => @stub_log, "STUB_DIR" => @stub_dir}
    end

    def site(mark : String) : String
      "app/src/calc.cr:#{MARKS.index!(mark) + 2}:CMP_BOUNDARY:<"
    end

    def stillborn(i : Int32) : String
      i == 1 ? site("stillborn") : "app/src/calc.cr:#{MARKS.size + i}:CMP_BOUNDARY:<"
    end

    def sites_file(rows : Array(String), rev : String? = @head) : String
      path = File.join(@work, "sites-#{Random::Secure.hex(4)}.txt")
      File.write(path, (rev ? "#rev #{rev}\n" : "") + rows.join("\n") + "\n")
      path
    end

    def options(rows : Array(String), full_budget : Int32? = nil,
                limits : Muta::Runner::Limits = Muta::Runner::Limits.new(deadline: 20.seconds, mem_max_mb: 0_i64, grace: 500.milliseconds),
                floor : Int32 = 5, env : Hash(String, String) = self.env, resume : Bool = false,
                chunk : Int32? = nil, min_free_mb : Int64 = 0_i64,
                free_kb : Muta::Runner::Disk::Probe = Muta::Runner::Disk::DF) : Muta::Runner::Run::Options
      Muta::Runner::Run::Options.new(project, sites_file(rows), @dest, full_budget, limits, floor, env,
        @stdout, @stderr, NO_KERNEL_LOG, resume, chunk, min_free_mb, free_kb, key, -> { now })
    end

    # Runs the sites and answers the rows written.
    def run(rows : Array(String), **named) : Array(Muta::Gate::Results::Row)
      status(rows, **named)
      self.rows
    end

    # Runs the sites and answers the run's exit status.
    def status(rows : Array(String), **named) : Int32
      RunnerSupport.within(60.seconds, "the run") { Muta::Runner::Run.new(options(rows, **named)).run }
    end

    def rows : Array(Muta::Gate::Results::Row)
      Muta::Gate::Results.read(File.join(@dest, "results.tsv"))
    end

    def verdicts(rows : Array(String), **named) : Array(String)
      run(rows, **named).map(&.verdict)
    end

    def stub_calls : Array(String)
      File.read_lines(@stub_log)
    end

    def dirt : String
      RunnerSupport.git(@dir, "status", "--porcelain")
    end

    # Sets a behaviour of the stub: a file in its directory.
    def stub(name : String, text : String = "") : Nil
      File.write(File.join(@stub_dir, name), text)
    end

    # Commits an edit of a file the sites do not name.
    def commit(text : String) : Nil
      File.write(File.join(@dir, "app/src/lonely.cr"), text)
      RunnerSupport.git(@dir, "commit", "-qam", "more")
      @head = RunnerSupport.git(@dir, "rev-parse", "HEAD")
    end

    # How many times the whole unmutated suite was run.
    def baselines : Int32
      stub_calls.count("spec suite clean")
    end

    def close : Nil
      FileUtils.rm_rf(@work)
    end
  end

  def self.world(config : String = "", extra : Hash(String, String) = {} of String => String, &)
    w = World.new(config, extra)
    begin
      yield w
    ensure
      w.close
    end
  end
end
