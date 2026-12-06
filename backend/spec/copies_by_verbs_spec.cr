require "./spec_helper"
require "./support/drain_canon"
require "../src/burl/phone_engine"
require "../src/burl/phone_views"

# Plan 2184 RECORDS-7a (ADR-0069, records decided R1): the record of each
# copy, `published_copies`, is reached through `Copies` where copies are
# made, forgotten and read back (`Database`, `Fork`, the phone, a sync's
# claims), never by table name. The drains, a checkout and a desk's pull
# move in RECORDS-7b, with their own spec.
#
# Every round trip was recorded before the move, and is held to that
# record (`fixtures/copies_by_verbs_baseline.txt`): rows as `DrainCanon`
# digests, and the answers the readers give. Helpers are prefixed `cpv_`,
# since every backend spec shares one binary.

# The files this half moves, as compiled.
CPV_SOURCES = {
  "database.cr"     => {{ read_file("#{__DIR__}/../src/burl/database.cr") }},
  "fork.cr"         => {{ read_file("#{__DIR__}/../src/burl/fork.cr") }},
  "phone_engine.cr" => {{ read_file("#{__DIR__}/../src/burl/phone_engine.cr") }},
  "phone_views.cr"  => {{ read_file("#{__DIR__}/../src/burl/phone_views.cr") }},
  "sync_up.cr"      => {{ read_file("#{__DIR__}/../src/burl/sync_up.cr") }},
}

CPV_TOUCH = /\b(?:FROM|JOIN|INTO|UPDATE)\s+(?:main\.|#\{[a-z]+\}\.)?published_copies\b/

private CPV_BASELINE = "#{__DIR__}/fixtures/copies_by_verbs_baseline.txt"

# As drain_by_verbs_spec pins it: line ordinals carry the device.
private CPV_PINNED_DEVICE = "0123456789abcdef0123456789abcdef"

private def cpv_pinned(&)
  previous = ENV[Burl::DeviceId::ENV_VAR]?
  ENV[Burl::DeviceId::ENV_VAR] = CPV_PINNED_DEVICE
  begin
    yield
  ensure
    if previous
      ENV[Burl::DeviceId::ENV_VAR] = previous
    else
      ENV.delete(Burl::DeviceId::ENV_VAR)
    end
  end
end

# Each write that names a checkpoint waits for the next millisecond, as
# sync_by_verbs_spec's `sbv_tick` says why.
private def cpv_tick : Nil
  sleep 2.milliseconds
end

private def cpv_note(db : Burl::Database, title : String) : Burl::Note
  Burl::Notes.new(db.db).all.find! { |n| n.title == title }
end

private def cpv_baseline(key : String, db : Burl::Database, prefix : String,
                         answers : Array({String, String}) = [] of {String, String}) : Nil
  all = DrainCanon.rows(db, "#{prefix}.") + answers.map { |(name, text)| DrainCanon.row("answer.#{name}", text) }
  got = DrainCanon.digest(all)
  if path = ENV["CPV_RECORD"]?
    File.open(path, "a") { |f| got.keys.sort!.each { |table| f.puts "#{key}\t#{table}\t#{got[table]}" } }
    return
  end
  want = {} of String => String
  File.each_line(CPV_BASELINE) do |line|
    next if line.starts_with?('#') || line.blank?
    k, table, digest = line.split('\t', 3)
    want[table] = digest if k == key
  end
  want.should_not be_empty
  got.keys.sort.should eq(want.keys.sort)
  want.each { |table, digest| {key, table, got[table]}.should eq({key, table, digest}) }
end

private def cpv_listed(home : Burl::Database) : String
  home.published_copies.map { |c| {c.copy_id, c.fork_root, c.consumed_at.nil?} }.inspect
end

private def cpv_home(&)
  cpv_pinned do
    with_test_db do |home|
      notes = Burl::Notes.new(home.db)
      plan = notes.create(nil, "Plan", body: "p1\np2")
      cpv_tick
      notes.create(plan.id, "Step", body: "s1")
      cpv_tick
      home.save
      cpv_tick
      yield home
    end
  end
end

describe "the record of each copy reached through Copies, where copies are made (plan 2184, RECORDS-7a)" do
  it "names published_copies nowhere in the files this half moves" do
    touches = {} of String => Array(String)
    CPV_SOURCES.each do |file, source|
      found = source.lines.select { |line| line =~ CPV_TOUCH && !line.lstrip.starts_with?('#') }.map(&.strip)
      touches[file] = found unless found.empty?
    end
    touches.should eq({} of String => Array(String))
  end

  # A whole-notebook copy: home records it and pins it, the copy marks
  # its own row as the copy, and home can list it and forget it.
  it "round-trips a published copy, listed and forgotten" do
    cpv_home do |home|
      with_scratch_path do |copy_path|
        copy_id = home.publish_copy_to(copy_path)
        cpv_tick
        answers = [{"listed", cpv_listed(home)}]
        copy = Burl::Database.open(copy_path)
        begin
          answers << {"copy-fork-id", copy.fork_copy_id.inspect}
          cpv_baseline("copy", copy, "copy", [{"copy_id", copy_id}])
        ensure
          copy.close
        end
        answers << {"forgot", home.forget_copy!(copy_id).to_s}
        answers << {"forgot-again", home.forget_copy!(copy_id).to_s}
        answers << {"listed-after", cpv_listed(home)}
        cpv_baseline("published", home, "home", answers)
      end
    end
  end

  # A fork: the fork file records itself as the copy, home records it as
  # published; the phone reads its own copy id and the tree home holds
  # whole; a fork built elsewhere is adopted by home.
  it "round-trips a fork, what the phone reads of it, and a fork adopted" do
    cpv_home do |home|
      plan = cpv_note(home, "Plan")
      with_scratch_path do |fork_path|
        result = Burl::Fork.write!(home, plan.id, fork_path)
        cpv_tick
        fork = Burl::Database.open(fork_path)
        begin
          engine = Burl::PhoneEngine.new(fork)
          answers = [{"held-copy-id", engine.held_copy_id.inspect},
                     {"held", engine.held.try(&.copy_id).inspect},
                     {"fork-copy-id", fork.fork_copy_id.inspect},
                     {"result-copy-id", result.copy_id}]
          cpv_baseline("fork", fork, "fork", answers)
        ensure
          fork.close
        end
        with_scratch_path do |built_path|
          built = Burl::Fork.build_only!(home, plan.id, built_path)
          cpv_tick
          root = Burl::Fork.adopt!(home, built.copy_id, built_path, reason: Burl::Fork::SERVED_REASON, holder: "code")
          cpv_tick
          cpv_baseline("forked-home", home, "home", [{"listed", cpv_listed(home)}, {"adopted-root", root}])
        end
      end
    end
  end

  # A served fork's retirement: refused for another holder and for a fork
  # that has not moved past what home holds unless its root proves it;
  # forgotten for its holder with the root home recorded.
  it "round-trips a served fork's retirement" do
    cpv_home do |home|
      plan = cpv_note(home, "Plan")
      with_scratch_path do |built_path|
        built = Burl::Fork.build_only!(home, plan.id, built_path)
        cpv_tick
        root = Burl::Fork.adopt!(home, built.copy_id, built_path, reason: Burl::Fork::SERVED_REASON, holder: "SHA256:phone")
        cpv_tick
        answers = [] of {String, String}
        answers << {"unknown", Burl::Fork.retire!(home, "0" * 32, root, "SHA256:phone").to_s}
        answers << {"other-holder", Burl::Fork.retire!(home, built.copy_id, root, "SHA256:other").to_s}
        answers << {"no-root", Burl::Fork.retire!(home, built.copy_id, nil, "SHA256:phone").to_s}
        answers << {"retired", Burl::Fork.retire!(home, built.copy_id, root, "SHA256:phone").to_s}
        answers << {"listed-after", cpv_listed(home)}
        cpv_baseline("retire", home, "home", answers)
      end
    end
  end
end
