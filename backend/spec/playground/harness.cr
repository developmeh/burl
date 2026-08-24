require "file_utils"
require "../support/store"
require "../../src/burl"

# The playground's scenario harness (#221).
#
# ## Why this is a library and not a spec, and not a script either
#
# `play.cr` and `seed_playground.cr` grew into the only place several
# reintegration paths run end to end against real `.burl` files on a real
# disk -- and they print. A printing script cannot be wrong, only
# surprising, and nobody rereads a hundred lines of output looking for the
# line that changed. The obvious fix is to move the whole thing under
# `spec/` and let `nix flake check` judge it. The obvious fix loses the
# thing the playground is *for*: files you can point burl at afterwards
# and look at.
#
# Both, then, because the conflict is not real. What must not rot is the
# **assertion**; what must stay hand-runnable is the **world**. So a
# scenario is a named block that builds real files in a directory it is
# handed and states claims about them, with an assertion primitive of its
# own -- no `require "spec"` anywhere in this subtree, which is what lets
# `play.cr` require it. Two entry points, three lines each:
#
#   - `spec/playground_spec.cr` enumerates `Playground.scenarios` and runs
#     every one inside an `it`, so `nix flake check` judges them and a
#     scenario cannot silently stop being run.
#   - `play.cr -- scenarios [name]` runs them into `playground-scenarios/`
#     off the repo root and **leaves the files there**, which is the
#     playground half: `burl playground-scenarios/gen2-up/child.burl`.
#
# ## The #205 trap, closed twice
#
# `render-rules` reads its expectations file only `if File.exists?`, so
# seventeen render scenarios reported `ok` for months while asserting
# nothing at all. A harness where "nothing to check" and "everything
# checks out" produce the same green is worse than no harness. Two gates
# here, because the failure has two shapes:
#
#   - A scenario that finishes having asserted **nothing** fails, in
#     `.perform` below. Not warns.
#   - A scenario that is registered but never **run** cannot happen,
#     because the spec enumerates the registry rather than listing names
#     it has to remember to update.
#
# ## What a scenario is worth asserting here
#
# Not what `backend/spec/import_spec.cr` already asserts -- that suite
# owns the unit-level truth about lineages and it is not repeated. What
# this layer reaches that a unit spec cannot: whole files opened, saved,
# closed and reopened between every step, so a merge that lives only in
# a connection's memory fails; WAL checkpoints, which is where the
# "source is not at rest" gate lives; and the polyglot lean tail, a ZIP
# of markdown appended past the last SQLite page at save time, which no
# assertion about rows can see. `Run#tail_names` is the one that most
# often has teeth, because it fails when a save did not happen at all.
module Burl::Playground
  # A claim a scenario made that was not true. Carries the scenario name
  # and the claim in its message, because both entry points print it and
  # neither has anything else to go on.
  class Failed < Exception
  end

  # One named end-to-end scenario. `summary` is a sentence, not a label:
  # it is what `play.cr -- scenarios` lists and what a reader deciding
  # whether this covers their bug actually reads.
  record Scenario, name : String, summary : String, body : Run ->

  @@scenarios = [] of Scenario

  # Register a scenario. Called at the top level of `scenarios.cr`, so
  # the registry is populated before either entry point looks at it.
  def self.scenario(name : String, summary : String, &body : Run ->) : Nil
    if @@scenarios.any? { |s| s.name == name }
      raise ArgumentError.new("two playground scenarios named #{name.inspect}")
    end
    @@scenarios << Scenario.new(name, summary, body)
  end

  def self.scenarios : Array(Scenario)
    @@scenarios
  end

  def self.named(name : String) : Scenario?
    @@scenarios.find { |s| s.name == name }
  end

  # Build the scenario's world under `root` and judge its claims.
  #
  # The empty-assertion refusal is `.judge`'s rather than either caller's,
  # so that adding a third entry point cannot leave it behind.
  def self.perform(scenario : Scenario, root : String) : Run
    judge(Run.new(scenario.name, File.join(root, scenario.name))) { |run| scenario.body.call(run) }
  end

  # The same vocabulary, applied to files somebody else made and to a
  # question that is not a scenario: `play.cr -- fork` asking whether the
  # pair it just built is really in the state `just shots` needs. No
  # directory of its own, and the same #205 gate, because "the check ran
  # and checked nothing" is exactly as bad here.
  def self.check(name : String, &) : Run
    judge(Run.new(name, nil)) { |run| yield run }
  end

  private def self.judge(run : Run, &) : Run
    yield run
    if run.assertions.zero?
      raise Failed.new(
        "#{run.name}: finished without asserting anything.\n" \
        "  Something that checks nothing reports the same green as something\n" \
        "  that checks everything -- which is #205, and is why this is a\n" \
        "  failure rather than a warning.")
    end
    run
  end

  # One scenario's run: the directory it owns, the claims it has made,
  # and the vocabulary it makes them in.
  class Run
    getter name : String
    # The directory this run owns, or nil for a `.check` that judges
    # files it did not make.
    getter dir : String?
    # How many claims this scenario has actually judged. Read by
    # `.perform` for the #205 gate, and printed by both entry points so
    # that a scenario which quietly *shrank* is visible too -- the gate
    # only catches a scenario that shrank all the way to zero.
    getter assertions = 0
    getter log = [] of String

    def initialize(@name : String, @dir : String?)
      if dir = @dir
        FileUtils.rm_rf(dir)
        Dir.mkdir_p(dir)
      end
    end

    # A path inside this scenario's own directory. Every file a scenario
    # touches goes through here, which is what makes "run it by hand and
    # then open the files" work without a scenario having to know whether
    # it is running from a spec or from `play.cr`.
    def path(basename : String) : String
      File.join(@dir || raise(Failed.new("#{@name}: this run owns no directory")), basename)
    end

    # Narration. Deliberately not an assertion and deliberately not
    # counted: it is for the shape of the story ("home publishes, the
    # copy copies itself"), and a scenario made only of these fails.
    def say(line : String) : Nil
      @log << "      #{line}"
    end

    def eq(claim : String, actual, expected) : Nil
      @assertions += 1
      unless actual == expected
        raise Failed.new(
          "#{@name}: #{claim}\n" \
          "    expected: #{expected.inspect}\n" \
          "    actual:   #{actual.inspect}")
      end
      @log << "  ok  #{claim}"
    end

    def is(claim : String, actual : Bool) : Nil
      eq(claim, actual, true)
    end

    def not(claim : String, actual : Bool) : Nil
      eq(claim, actual, false)
    end

    # A drain that must be refused, and the refusal's own sentence
    # returned so the caller can assert on it. A precondition failure is
    # a `Refused`, which is not an `Error` in the "something broke"
    # sense: it is an answer, and the answer's wording is part of what
    # #149 shipped.
    def refuses(claim : String, &) : String
      @assertions += 1
      begin
        yield
      rescue ex : Burl::Import::Refused
        @log << "  ok  #{claim}\n      -- #{ex.message}"
        return ex.message.to_s
      end
      raise Failed.new("#{@name}: #{claim}\n    nothing was refused")
    end

    # Open a `.burl`, do something to it, and leave it **at rest**: saved,
    # closed, WAL folded back into the file by `#save`'s TRUNCATE
    # checkpoint. That last part is not decoration -- `Import` refuses a
    # source whose `-wal` is non-empty, so a scenario that skipped the
    # close would be testing a file no drain will accept.
    def with_file(path : String, &) : Nil
      db = Burl::Database.open(path)
      begin
        yield db, Burl::Notes.new(db.db), Burl::Blocks.new(db.db)
      ensure
        db.save
        db.close
      end
    end

    # The engine's own honesty checks, asked after every apply: the hashes
    # describe the rows, the bodies describe the blocks, and nothing in
    # the store names bytes that are not there.
    def coherent(db : Burl::Database) : Nil
      who = File.basename(db.path)
      is "#{who}: the merkle tree still describes its rows", db.merkle.consistent?
      is "#{who}: the blocks still describe their bodies", Burl::Blocks.new(db.db).consistent?
      eq "#{who}: nothing in the store names bytes that are gone",
        Burl::Support.dangling_object_refs(db), [] of String
    end

    # The lean tail names this note -- the assertion no unit spec can
    # make, because the tail does not exist until a save writes it.
    #
    # A `.burl` is a polyglot: a SQLite database with a ZIP of every note
    # as markdown appended past its last page, rebuilt on every `#save`.
    # The entries are `notes/<id>-<title>.md`, and a ZIP stores its
    # filenames uncompressed in both the local headers and the central
    # directory, so the title is findable in the bytes whatever the
    # deflate did to the body. Searching for `-<title>.md` rather than
    # the whole entry name because the note's row id is not a scenario's
    # business.
    #
    # What this actually catches: a drain that updated rows inside a
    # transaction nobody saved, and a save that raised past its `ensure`.
    # Both leave every row assertion in a scenario perfectly green.
    def tail_names(claim : String, path : String, title : String) : Nil
      is claim, contains?(bytes_of(path), "-#{title}.md".to_slice)
    end

    def tail_does_not_name(claim : String, path : String, title : String) : Nil
      not claim, contains?(bytes_of(path), "-#{title}.md".to_slice)
    end

    private def bytes_of(path : String) : Bytes
      File.open(path, "rb") do |file|
        buffer = Bytes.new(file.size)
        file.read_fully(buffer)
        buffer
      end
    end

    # Byte-for-byte substring search, and not `String#includes?`, because
    # the haystack is mostly SQLite pages: `String.new(bytes)` over
    # arbitrary binary produces a String whose char-indexed scanning means
    # nothing. Naive and O(n*m) on purpose -- these files are tens of
    # kilobytes and this runs a handful of times per scenario.
    private def contains?(haystack : Bytes, needle : Bytes) : Bool
      return true if needle.empty?
      return false if haystack.size < needle.size
      (0..haystack.size - needle.size).each do |i|
        return true if haystack[i, needle.size] == needle
      end
      false
    end
  end
end
