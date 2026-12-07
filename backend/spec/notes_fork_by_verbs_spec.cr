require "./spec_helper"
require "./support/drain_canon"

# Plan 2184 RECORDS-9a (ADR-0069, records decided R1): a fork reaches the
# notes layer (`notes`, `blocks`, `blocks_deferred`, and `guidance_blocks`)
# through `Notes`, `Blocks` and `Guidance`, never by table name. The drain,
# a checkout and the sync move in RECORDS-9b to 9d.
#
# The fork's digest is a 64-digit hex value, which the canon labels as an
# id, so the round trips answer whether it matches home's for that fork.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/notes_fork_by_verbs_baseline.txt`): rows as
# `DrainCanon` digests, and the answers the readers give. Helpers are
# prefixed `nfv_`, since every backend spec shares one binary.

# The files this part moves, as compiled.
NFV_SOURCES = {
  "fork.cr"       => {{ read_file("#{__DIR__}/../src/burl/fork.cr") }},
  "fork_carry.cr" => {{ read_file("#{__DIR__}/../src/burl/fork_carry.cr") }},
  "fork_fresh.cr" => {{ read_file("#{__DIR__}/../src/burl/fork_fresh.cr") }},
  "fork_held.cr"  => {{ read_file("#{__DIR__}/../src/burl/fork_held.cr") }},
}

NFV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?(?:notes|blocks|blocks_deferred|links|guidance_blocks)\b/

private NFV_BASELINE = "#{__DIR__}/fixtures/notes_fork_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private NFV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def nfv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  saved = Burl::Attribution.process
  ENV[Burl::DeviceId::ENV_VAR] = NFV_PINNED_DEVICE
  # Lines carry attribution, so a fork's identity rows have lines to cut.
  Burl::Attribution.process = Burl::Attribution::Writer.new("paul", "cli", "laptop")
  begin
    yield
  ensure
    Burl::Attribution.process = saved
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

# Each write that names a checkpoint waits for the next millisecond, as
# sync_by_verbs_spec's `sbv_tick` says why.
private def nfv_tick : Nil
  sleep 2.milliseconds
end

private def nfv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  # The full-text index is left out: it is derived from `notes` and
  # `blocks`, which are here, and its segments carry a bound link's stable
  # id inside a blob the canon cannot label, so they differ on every run.
  rows = DrainCanon.rows(db, "#{prefix}.").reject(&.table.starts_with?("#{prefix}.notes_fts"))
  all = rows + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["NFV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(NFV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

# Home: "Rules" with guidance at the top, "Plan" under it with its own
# guidance, a rich-span line, a child, and a link to "Elsewhere" outside.
private def nfv_home(&)
  nfv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      rules = notes.create(nil, "Rules", body: "r1")
      nfv_tick
      plan = notes.create(rules.id, "Plan", body: "p1\nsee [[Elsewhere]]\np3")
      nfv_tick
      notes.create(plan.id, "Step", body: "s1\ns2")
      nfv_tick
      notes.create(nil, "Elsewhere", body: "e1")
      nfv_tick
      guidance = Burl::Guidance.new(home.db)
      guidance.set(rules.id, ["a rule from the top"])
      guidance.set(plan.id, ["plan's own rule"])
      [rules, plan].each { |n| guidance.accept!(n.id) }
      nfv_tick
      home.save
      nfv_tick
      yield home, plan
    end
  end
end

describe "a fork reaches the notes layer through Notes, Blocks and Guidance (plan 2184, RECORDS-9a)" do
  it "names no notes-layer table in the fork files" do
    touches = {} of String => Array(String)
    NFV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ NFV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A served fork with guidance, children and links: the fork's rows, its
  # digest, and home's list of held forks naming the note.
  it "round-trips a fork with guidance, children and a link out" do
    nfv_home do |home, plan|
      with_scratch_path do |fork_path|
        Burl::Fork.write!(home, plan.id, fork_path, reason: Burl::Fork::SERVED_REASON)
        nfv_tick
        fork = Burl::Database.open(fork_path)
        begin
          held = Burl::Fork.held_forks(home).map(&.note).inspect
          nfv_baseline("fork", fork, "fork", [{"matches-home", (Burl::Fork::Fresh.of_copy(fork) == Burl::Fork::Fresh.of_home(home, plan.id)).to_s}, {"held", held}])
        ensure
          fork.close
        end
      end
    end
  end

  # The same note forked with no guidance, no children and no links.
  it "round-trips a bare fork" do
    nfv_home do |home, plan|
      with_scratch_path do |fork_path|
        choices = Burl::Fork::Choices.new(children: false, links_out: false, guidance: false)
        Burl::Fork.write!(home, plan.id, fork_path, choices)
        nfv_tick
        fork = Burl::Database.open(fork_path)
        begin
          nfv_baseline("bare", fork, "fork", [{"matches-home", (Burl::Fork::Fresh.of_copy(fork) == Burl::Fork::Fresh.of_home(home, plan.id, choices)).to_s}])
        ensure
          fork.close
        end
      end
    end
  end
end
