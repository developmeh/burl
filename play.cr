# The playground: poke at the #153 retention/revert and #149
# reintegration machinery by hand, and run the named scenarios (#221)
# that assert what poking at it used to only print.
#
# By hand, against playground.burl (run seed_playground.cr first):
#
#   crystal run play.cr -- list             what is named, what exists
#   crystal run play.cr -- revert <name>    whole-tree checkout to that root
#   crystal run play.cr -- compact          prune by policy, then gc + vacuum
#   crystal run play.cr -- compact-all      prune EVERY history root first
#   crystal run play.cr -- fork             publish playground-travel.burl, diverge both sides
#   crystal run play.cr -- merge [path]     drain the copy back (default playground-travel.burl)
#
# Asserted, against files it builds itself:
#
#   crystal run play.cr -- scenarios         run them all
#   crystal run play.cr -- scenarios <name>  run one
#   crystal run play.cr -- scenarios --list  what there is
#   crystal run play.cr -- scenarios ops-random --seed N   one seed of #408's sequence
#
# The scenarios build whole `.burl` files under `playground-scenarios/`
# and leave them there, which is the half a spec cannot give you:
#
#   ./result-ui/bin/burl-ui playground-scenarios/gen2-up/child.burl
#
# Their bodies live in `backend/spec/playground/scenarios.cr` and are the
# same ones `nix flake check` runs, through
# `backend/spec/playground_spec.cr`. `backend/spec/playground/harness.cr`
# explains the arrangement; the short version is that what must not rot
# is the assertion and what must stay hand-runnable is the world, and
# there is no reason those have to be the same file.
#
# Safe to run while burl has the file open -- same two-writer discipline
# the MCP server uses; the app picks the write up within a frame.
require "./backend/src/burl"
require "./backend/spec/playground/scenarios"

# Dispatched before the abort below rather than inside the `case` after
# it, because the scenarios build their own worlds and need no
# playground.burl: a fresh checkout runs them without seeding anything.
if (ARGV[0]? || "") == "scenarios"
  root = "#{__DIR__}/playground-scenarios"

  # `--seed N`, anywhere after `scenarios` (#408): the seed a seeded
  # scenario draws its operations from, in place of the fixed one `just
  # check` runs. Taken out of ARGV before the name is read, so
  # `scenarios ops-random --seed 7` and `scenarios --seed 7 ops-random`
  # mean the same.
  if at = ARGV.index("--seed")
    raw = ARGV[at + 1]? || abort "--seed needs a number -- try: crystal run play.cr -- scenarios ops-random --seed 7"
    seed = raw.to_u64? || abort "--seed #{raw.inspect} is not a non-negative whole number"
    Burl::Playground.seed = seed
    ARGV.delete_at(at, 2)
  end

  if ARGV[1]? == "--list"
    Burl::Playground.scenarios.each { |s| puts "  #{s.name.ljust(16)} #{s.summary}" }
    exit 0
  end

  chosen =
    if name = ARGV[1]?
      found = Burl::Playground.named(name)
      abort "no scenario #{name.inspect} -- try: crystal run play.cr -- scenarios --list" unless found
      [found]
    else
      Burl::Playground.scenarios
    end

  failures = 0
  chosen.each do |scenario|
    begin
      run = Burl::Playground.perform(scenario, root)
      puts "#{scenario.name}: ok, #{run.assertions} assertions"
      run.log.each { |line| puts line }
    rescue ex : Burl::Playground::Failed
      failures += 1
      puts "#{scenario.name}: FAILED"
      puts ex.message
    end
    puts
  end

  puts "#{chosen.size} scenario(s), #{failures} failed"
  puts "files left in #{root}/ -- open one:"
  puts "  ./result-ui/bin/burl-ui #{root}/#{chosen.first.name}/parent.burl"
  exit(failures.zero? ? 0 : 1)
end

path = "#{__DIR__}/playground.burl"
abort "no playground.burl -- run seed_playground.cr first" unless File.exists?(path)

db = Burl::Database.open(path)
begin
  notes = Burl::Notes.new(db.db)
  merkle = db.merkle

  case ARGV[0]? || "list"
  when "list"
    puts "-- named roots (merkle_roots) --"
    merkle.roots.each do |r|
      puts "  #{r.kind.ljust(7)} #{r.name}"
      puts "          #{r.created_at}  #{r.reason}" if r.reason || r.kind == "history"
    end
    puts "-- notes --"
    notes.all.sort_by(&.id).each do |n|
      puts "  ##{n.id} #{n.title.inspect} (#{n.format}) -- #{n.body.lines.first?.to_s.inspect}"
    end
    puts "-- store --"
    puts "  #{merkle.object_count} objects, #{merkle.garbage_count} unreachable (#{merkle.garbage_bytes} B reclaimable)"
  when "revert"
    name = ARGV[1]? || abort "usage: crystal run play.cr -- revert <root-name>"
    kept = db.revert_to!(name)
    db.save
    puts "reverted to #{name}"
    puts "the tree it replaced is retained as: #{kept}"
    puts "(so revert it back with: crystal run play.cr -- revert #{kept})"
  when "compact"
    db.compact!
    puts "compacted; #{merkle.roots("history").size} history root(s) survive policy"
  when "compact-all"
    db.compact!(history_keep: 0, history_max_age_days: 0)
    puts "pruned everything; #{merkle.roots("history").size} history root(s) left -- deletes before now are gone for good"
  when "fork"
    # One edit of every merge tier, published with the real stamp --
    # what fork_playground.cr did with a hand-made pin before the
    # engine existed.
    travel_path = "#{__DIR__}/playground-travel.burl"
    File.delete(travel_path) if File.exists?(travel_path)
    by_title = notes.all.index_by(&.title)
    copy_id = db.publish_copy_to(travel_path)
    puts "published #{travel_path} as copy #{copy_id}"

    blocks = Burl::Blocks.new(db.db)
    if idea = by_title["Old idea"]?
      # Same block rewritten on both sides -- the tier-3 conflict.
      blocks.set_text(blocks.of(idea.id)[0].stable_id, "a thing HOME polished up on the desktop")
    end
    if burlh = by_title["Burl history"]?
      notes.set_body(burlh.id, burlh.body + "\nhome: wrote more after publishing")
    end
    if entry = by_title["2026-08-22"]?
      # Deleted at home, edited on the road: deletion loses to edit.
      notes.delete(entry.id)
    end
    notes.create(nil, "Written at home", body: "only the desktop has this")
    db.save
    puts "home diverged: edited, conflicted, deleted, created"

    travel = Burl::Database.open(travel_path)
    begin
      travel_notes = Burl::Notes.new(travel.db)
      travel_blocks = Burl::Blocks.new(travel.db)
      travel_by_title = travel_notes.all.index_by(&.title)
      if idea = travel_by_title["Old idea"]?
        travel_blocks.set_text(travel_blocks.of(idea.id)[0].stable_id, "a thing the LAPTOP reworked on the train")
      end
      if entry = travel_by_title["2026-08-22"]?
        travel_notes.set_body(entry.id, entry.body + "\ntravel: kept journaling offline")
      end
      if (burlh = travel_by_title["Burl history"]?) && (home_note = travel_by_title["Home"]?)
        travel_notes.move(burlh.id, home_note.id, Burl::SortKey.key_between(nil, nil, "travel-device"))
      end
      travel_notes.create(nil, "Written on the road", body: "only the laptop has this")
      travel.save
      puts "travel diverged: edited the deleted one, conflicted, moved, created"
      puts "now: crystal run play.cr -- merge"
    ensure
      travel.close
    end

    # The postcondition, asserted rather than assumed (#221).
    #
    # `just shots` and docs/how-to/regenerate-screenshots.sh photograph
    # this pair in one specific state -- diverged, and not yet drained --
    # and until now nothing could tell that state from a drained one. A
    # drained pair still opens, still renders, and is silently the wrong
    # picture; the justfile says exactly that in prose, and prose cannot
    # fail a build.
    #
    # `Import.report` rather than a query about rows, because it is the
    # question the app's own merge dialog asks and the dialog is what the
    # screenshots are of. It writes to neither file.
    Burl::Playground.check("fork") do |run|
      report = db.import_report(travel_path)
      run.not "the pair is not already drained", report.nothing_to_do
      run.is "the copy is unconsumed", db.published_copies.none?(&.consumed?)
      run.is "and there is a conflict for the resolver to show", report.conflict_count > 0
      run.log.each { |line| puts line }
    end
  when "merge"
    source = ARGV[1]? || "#{__DIR__}/playground-travel.burl"
    result = db.import_from!(source)
    if result.nothing_to_do
      puts "nothing to do: #{result.detail}"
    else
      db.save
      puts "import #{result.import_id} merged to #{result.merged_root.to_s[0, 12]}…"
      puts "#{result.conflict_count} conflict(s) queued"
      db.db.query(<<-SQL) do |rs|
        SELECT c.import_id, c.note_stable_id, c.block_stable_id, n.title
        FROM merge_conflicts c LEFT JOIN notes n ON n.stable_id = c.note_stable_id
        WHERE c.resolved_at IS NULL ORDER BY c.created_at
        SQL
        rs.each do
          import = rs.read(String)
          note_sid = rs.read(String)
          block_sid = rs.read(String)
          title = rs.read(String?)
          kind = note_sid == block_sid ? "note scalars" : "block"
          puts "  pending: #{title.inspect} #{kind} (import #{import[0, 8]})"
        end
      end
    end
  else
    abort "unknown command #{ARGV[0].inspect}"
  end
ensure
  db.close
end
