require "../spec_helper"

# The gate's specs run against git repositories they build from
# fixtures/gate/tree, never against the repository muta-cr sits in: a
# nix build's source has no `.git`, and the gate's answers are about
# whichever tree it is pointed at. Each example names the bash selftest
# case it ports (mutation/selftest-gate.sh) or says it is new, and
# gate-mutants.tsv names the one guard each example watches.
module GateSupport
  FIX    = File.join(SpecSupport::FIXTURES, "gate")
  SYNTH  = File.join(FIX, "results-synthetic.tsv")
  REAL   = File.join(FIX, "results-40-at-122a8889.tsv")
  HEADER = "# burl mutation survivors -- #532"
  MARKER = "Mutation: unmeasured -- #532 run follows on {box} against {sha}"
  POLICY = Muta::Gate::Ratchet::Policy.new(
    [/\A(?:mutation\/survivors\.tsv)\z/, /\A(?:VERSION)\z/, /\A(?:docs\/release\/v[0-9][0-9.]*\.md)\z/],
    MARKER)

  ENV["HOME"] ||= Dir.tempdir

  def self.git(dir : String, *args : String) : String
    captured = IO::Memory.new
    err = IO::Memory.new
    argv = ["-C", dir, "-c", "user.email=selftest@muta", "-c", "user.name=selftest"] + args.to_a
    status = Process.run("git", argv, output: captured, error: err)
    raise "git #{args.join(" ")} in #{dir} failed: #{err}" unless status.success?
    captured.to_s.strip
  end

  def self.tmp(name : String) : String
    File.join(Dir.tempdir, "muta-gate-#{name}-#{Random::Secure.hex(6)}")
  end

  # The synthetic tree, committed once. `head` is its commit, and `surv`
  # the survivors file for the synthetic results measured at it.
  class World
    getter root : String
    getter clean : String
    getter head : String
    getter surv : String

    def initialize
      @root = GateSupport.tmp("world")
      @clean = File.join(@root, "repo")
      Dir.mkdir_p(@clean)
      FileUtils.cp_r(File.join(FIX, "tree", "src"), File.join(@clean, "src"))
      GateSupport.git(@clean, "init", "-q", ".")
      GateSupport.git(@clean, "add", "-A")
      GateSupport.git(@clean, "commit", "-q", "-m", "fixture tree")
      @head = GateSupport.git(@clean, "rev-parse", "HEAD")
      # survivors.sh's own output for this tree, with this repository's
      # commit put back. Writing it with muta-cr's writer would make every
      # example depend on the code under test, and a neutered guard there
      # would stop the suite before any example ran.
      @surv = File.join(@root, "surv.tsv")
      recorded = File.read_lines(File.join(FIX, "survivors-synthetic.bash.tsv"))
      File.write(@surv, recorded.map { |l|
        l.starts_with?("# operator-set\t") ? "# commit\t#{@head}\n#{l}\n" : "#{l}\n"
      }.join)
    end

    # A clone of the fixture tree, for a case that changes it.
    def clone(name : String) : String
      dir = File.join(@root, name)
      GateSupport.git(@root, "clone", "-q", @clean, dir)
      dir
    end

    # A clone holding the survivors file, VERSION and release notes,
    # committed: the measured commit plus the release's own files.
    def release(name : String) : String
      dir = clone(name)
      Dir.mkdir_p(File.join(dir, "mutation"))
      Dir.mkdir_p(File.join(dir, "docs", "release"))
      FileUtils.cp(@surv, File.join(dir, "mutation", "survivors.tsv"))
      File.write(File.join(dir, "VERSION"), "9.9.9\n")
      File.write(File.join(dir, "docs", "release", "v9.9.9.md"), "notes\n")
      GateSupport.git(dir, "add", "-A")
      GateSupport.git(dir, "commit", "-q", "-m", "release bookkeeping")
      dir
    end

    # A copy of `surv` with each line passed through the block.
    def edited(name : String, & : String -> String?) : String
      path = File.join(@root, name)
      lines = File.read_lines(@surv).compact_map { |l| yield l }
      File.write(path, lines.map { |l| "#{l}\n" }.join)
      path
    end
  end

  class_getter world : World { World.new }

  def self.options(results : String, worktree : String, at : String, population = "whole",
                   runner_paths = [] of String) : Muta::Gate::Survivors::Options
    Muta::Gate::Survivors::Options.new(results: results, worktree: worktree, at: at,
      population: population, header: HEADER, runner_paths: runner_paths, recorded: Time.unix(0))
  end

  def self.write(o : Muta::Gate::Survivors::Options) : String
    io = IO::Memory.new
    Muta::Gate::Survivors.write(o, io)
    io.to_s
  end

  # The results file `src` with each row's fields passed through the
  # block (header untouched); a nil drops the row.
  def self.doctored(src : String, & : Array(String), Int32 -> Array(String)?) : String
    lines = File.read_lines(src)
    out_path = tmp("doctored") + ".tsv"
    rows = [lines[0]]
    lines[1..].each_with_index do |l, i|
      if f = yield(l.split('\t'), i + 1)
        rows << f.join('\t')
      end
    end
    File.write(out_path, rows.map { |l| "#{l}\n" }.join)
    out_path
  end
end

Spec.after_suite { FileUtils.rm_rf(GateSupport.world.root) }

# Asserts the block refuses, and that the refusal names itself with `want`.
def refuses(want : String, &)
  ex = expect_raises(Muta::Gate::Refusal) { yield }
  (ex.message || "").should contain(want)
end
