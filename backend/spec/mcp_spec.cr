require "./spec_helper"
require "../src/burl/mcp"
require "./support/legacy_delete"

# Two layers, and the split between them is the reason both are testable
# at all: `Protocol` turns bytes into decisions and knows nothing about
# notes; `Tools` turns decisions into `Burl::Notes` calls and never sees a
# pipe. Neither of these specs spawns a process, and between them they
# still cover every rule the stdio contract imposes.
#
# What is deliberately *not* mocked: the database. Every tool here runs
# against a real `.burl` from `with_test_db`, because half of what these
# tools have to get right is D7's link maintenance firing off `create`/
# `rename`/`set_body`, and a stubbed `Notes` would assert the calls
# happened rather than that they did anything.

# Multi-line GLSL with the characters a round trip through a
# newline-delimited transport mangles: a `#` directive in column one, real
# line breaks, a tab, an embedded quote in a comment and a backslash. Used
# by the framing spec below rather than a one-liner, because a one-liner
# would pass the one assertion that matters here for the wrong reason.
private SPINNING_DIAMOND = <<-GLSL
  #version 330

  in vec2 fragTexCoord;
  out vec4 finalColor;

  uniform float frame;
  uniform float open;
  uniform vec4 accent;

  void main() {
  \t// the "diamond", drawn as |x| + |y| < r \\ nothing else
      float spin = frame * (0.02 + 0.08 * open);
      vec2 p = fragTexCoord - vec2(0.5);
      float c = cos(spin), s = sin(spin);
      p = vec2(c * p.x - s * p.y, s * p.x + c * p.y);
      finalColor = abs(p.x) + abs(p.y) < 0.35 ? accent : vec4(0.0);
  }

  GLSL

# A `Notes` that lets a second writer land *inside* a tool's own read
# (tickets #355 and #356).
#
# The alternative was two fibers and a sleep, and it would have been the
# wrong instrument twice over: the window this is about is microseconds
# wide, so a timing-based example is flaky when it passes and useless
# when it fails. Hooking one read makes the interleaving the example
# *states* rather than one it hopes for.
#
# `#find` is the hook because it is the read every one of these tools
# already performed before either fix -- the tools' first act is to fetch
# the note. So an example written against this seam describes the bug
# rather than the patch, and fails against the old code rather than
# failing to compile against it.
#
# One shot, and `nth` says which read it lands after. A peer that fired
# on every read would write on the tool's own re-reads too, which is a
# different scenario; and the two windows these examples are about are
# genuinely different reads. `nth: 1` is the tool's first fetch, which is
# the window #355 and #356 were reported against. `nth: 2` is the read
# inside `Notes#find_with_hash` itself -- between the note row and the
# hash -- which is the window the snapshot closes and nothing else does.

# Counts `Notes#find` calls, for #538's guard: the archived refusal must
# not add a read to the mutating path. A comment saying so is a promise;
# this is the check.
private class CountingNotes < Burl::Notes
  getter finds = 0

  def find(id : Int64, on : Burl::Merkle::Session = @db) : Burl::Note?
    @finds += 1
    super
  end
end

private class PeerBetweenReads < Burl::Notes
  @peer : Proc(Nil)? = nil
  @peer_after = 1
  @finds = 0

  def peer_after_find(nth : Int32 = 1, &block : -> Nil) : Nil
    @peer = block
    @peer_after = nth
    @finds = 0
  end

  def find(id : Int64, on : Burl::Merkle::Session = @db) : Burl::Note?
    note = super
    @finds += 1
    if (peer = @peer) && @finds == @peer_after
      @peer = nil
      peer.call
    end
    note
  end
end

# Plan 409's window, made deterministic: a peer writes after
# `burl_note_insert_lines` has built its line list and before the body
# write opens its transaction (burl-ff, 2026-10-14). Both writes the tool
# can make are hooked, `#merge_body_lines` under base and under force
# (a forced write is a merge since plan 284 slice 1). One shot.
private class PeerBeforeLineWrite < Burl::Notes
  @peer : Proc(Nil)? = nil

  def peer_before_write(&block : -> Nil) : Nil
    @peer = block
  end

  # The writers' full signatures, `remap_spans:` included (#554): an
  # override that left it out would no longer be the one the tools call,
  # and the peer would never fire.
  def merge_body_lines(id : Int64, lines : Array({String?, String}), base : Array(Burl::Blocks::Block),
                       side : Burl::Blocks::Side, require_line : String? = nil,
                       remap_spans : Bool = false,
                       force : Bool = false) : Burl::Blocks::BufferMerge
    fire
    super
  end

  def set_body_lines(id : Int64, lines : Array({String?, String}), require_line : String? = nil,
                     remap_spans : Bool = false) : Array(String)
    fire
    super
  end

  private def fire : Nil
    if peer = @peer
      @peer = nil
      peer.call
    end
  end
end

# #412's window, made deterministic, and a different boundary from
# `PeerBetweenReads` above.
#
# That seam fires between a *reader's* two reads. This one fires between
# a **writer's** two commits: every body mutator commits its rows inside
# `Blocks#deferring`'s window and only then calls `Merkle#touch!` in a
# second `WriteTransaction` (`Notes#set_body`, `#append_body`,
# `#merge_body_lines`, `#merge_body`). Between those two commits the
# rows are new and `note_hashes` still names the old object, so a read
# landing there gets a body and a hash that describe different versions
# -- the pairing `#find_with_hash`'s header names and argues costs
# nothing.
#
# The hook is `Merkle#touch!` rather than any of the four mutators,
# which is what makes an example written against it describe the bug
# rather than the patch: all four reach it, so none of them has to be
# named, and a fix that keeps the two commits separate still fires it.
#
# One shot, armed after the fixture's own writes have settled, because
# `#create` touches too.
private class HashHookedMerkle < Burl::Merkle
  @before_touch : Proc(Nil)? = nil
  getter touches = 0

  def before_next_touch(&block : -> Nil) : Nil
    @before_touch = block
  end

  def touch!(note_id : Int64?) : Nil
    if peer = @before_touch
      @before_touch = nil
      @touches += 1
      peer.call
    end
    super
  end
end

# A `Notes` whose store is the hooked one. `Notes` builds its own
# `Merkle` and shares it with its `Blocks` -- one store, not two views,
# for the read-counter reason `#initialize` gives -- so both are rebuilt
# here rather than only the first.
private class PeerBeforeHash < Burl::Notes
  getter hooked : HashHookedMerkle

  def initialize(db : DB::Database)
    super(db)
    @hooked = HashHookedMerkle.new(db)
    @merkle = @hooked
    @blocks = Burl::Blocks.new(db, @device_id, @hooked)
  end
end

# A `Notes` that lets a writer land between the search engine's scan and
# `burl_search_query`'s own re-read of a note it matched (#540).
#
# A third window, and a different one from the two above. `Search.run`
# reads every note through `#all`; the tool then fetches each matching
# note again through `#find`, because a result document carries ids and
# titles rather than bodies. Everything between those two reads is a
# line number that may have moved, which is why the tool re-resolves
# them through `TaskWrite.locate` instead of trusting them.
#
# The hook is `#all` rather than the tool's `#find` for the reason
# `HashHookedMerkle` hooks `touch!`: it is the read the *engine* makes,
# so an example written against it describes the window rather than this
# implementation's way of reaching it.
#
# One shot, so the peer does not fire again on the widening pass a
# hitless search makes.
private class PeerAfterScan < Burl::Notes
  @peer : Proc(Nil)? = nil

  def peer_after_scan(&block : -> Nil) : Nil
    @peer = block
  end

  def all(including_views : Bool = false) : Array(Burl::Note)
    found = super
    if peer = @peer
      @peer = nil
      peer.call
    end
    found
  end
end

private def with_tools(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    yield Burl::MCP::Tools.new(notes, db), notes, db
  end
end

private def with_protocol(&)
  with_tools do |tools, notes, db|
    yield Burl::MCP::Protocol.new(tools), notes, db
  end
end

private def args(json : String) : JSON::Any
  JSON.parse(json)
end

# A real file on disk, because that is what `burl_attachment_add` takes
# and what `Attachments#add_file` stats. There is nothing to stub here:
# the file's *size* is the input that decides whether the bytes are
# copied into the `.burl` or only its path is recorded, so a spec about
# that choice has to put real bytes somewhere real.
# A directory per file, rather than a unique prefix on the filename:
# `burl_attachment_add` stores the *basename* by default, and every
# assertion below is about the name a note ends up carrying. A
# `File.tempname`-style name would make each of those read
# `burl-spec-1845367137-hello.txt`, which is a spec asserting its own
# scratch path rather than the tool's behaviour.

# `lines` for a base-relative write (#548), built from the read whose
# hash is the base.
#
# **The ids come from the read and nowhere else**, which is the whole
# point of the rule this helper exists to exercise: a base-relative
# write says which line is which, and the only honest source for that is
# the answer the base names. A spec that reached for
# `notes.blocks.of(id)` instead would be reading ids the caller does not
# have, and would pass while a real client could not.
#
# `pairs` is `{index into the read's blocks, text}`, with a nil index
# for a line being added.
private def lines_arg(read : JSON::Any, pairs : Array({Int32?, String})) : String
  # `blocks` is bare ids under the default projection and
  # `{stable_id, text}` under `"blocks":"full"`; both are accepted here
  # so a spec cannot pass by asking for a shape a caller would not.
  ids = read["blocks"].as_a.map { |block| block.as_s? || block["stable_id"].as_s }
  JSON.build do |json|
    json.array do
      pairs.each do |(index, text)|
        json.object do
          index.try { |i| json.field "stable_id", ids[i] }
          json.field "text", text
        end
      end
    end
  end
end

private def with_file(size : Int32, name : String = "note.txt", &)
  dir = File.join(Dir.tempdir, "burl-spec-#{Random.rand(UInt32)}")
  Dir.mkdir_p(dir)
  path = File.join(dir, name)
  File.write(path, "x" * size)
  begin
    yield path
  ensure
    FileUtils.rm_rf(dir)
  end
end

# Runs the block with the working directory in a fresh, empty scratch
# directory, and puts it back. For the examples that pass a relative
# path to a tool that must refuse it: should that refusal ever break, the
# path resolves here and not in the checkout. A mutation run on lenovo
# inverted `burl_database_create`'s guard (plan 310, mutant 2868), and
# `"notes.burl"` became a real notebook in `backend/`, and the runner
# then stopped on the dirty tree. The working directory is process-wide,
# so these examples are the only ones that move it.
private def in_scratch_cwd(&)
  dir = File.join(Dir.tempdir, "burl-spec-cwd-#{Random.rand(UInt32)}")
  Dir.mkdir_p(dir)
  previous = Dir.current
  Dir.cd(dir)
  begin
    yield dir
  ensure
    Dir.cd(previous)
    FileUtils.rm_rf(dir)
  end
end

# A tool's result text, unwrapped from the MCP envelope. Every tool
# returns a JSON document as its `content[0].text`, so this is what
# "the tool's answer" means throughout.
private def payload(response : String) : JSON::Any
  JSON.parse(JSON.parse(response)["result"]["content"][0]["text"].as_s)
end

# The body every task example addresses into, and it is shaped around the
# one bug the task tools can have: a blank line, a *run* of blank lines,
# and a task after each.
#
# `Todotxt.parse` sees three tasks and calls them 0, 1 and 2. The note has
# them on lines 0, 3 and 5, and every number in those examples is the
# second kind -- which is the entire distinction `Burl::Tasks` exists to
# keep and the whole reason a spec here needs a body with holes in it.
TASKS_BODY = "Call Mom @Phone +Family\n\n\n(A) Pay rent +Home due:2026-09-01\n\nx 2026-08-20 Old thing +Home"

private def with_tasks(&)
  with_tools do |tools, notes, db|
    note = notes.create(nil, "Chores", body: TASKS_BODY, format: Burl::Tasks::FORMAT)
    yield tools, notes, note.id, db
  end
end

# `burl_task_list`'s rows, as an array — from the `open` list unless
# asked for the other one, since #539 split the answer in two.
#
# The default is `open` rather than the two concatenated because that is
# what the tool's own default answers. A helper that quietly assembled a
# third list would let every example below assert a shape no caller can
# actually receive, which is the failure mode the split exists to end.
private def listed(tools : Burl::MCP::Tools, arguments : String,
                   list : String = "open") : Array(JSON::Any)
  JSON.parse(tools.call("burl_task_list", args(arguments)))[list]["tasks"].as_a
end

# The `done` rows. The argument has to spell `include_done` itself:
# forgetting it is not a silent pass, it is an empty array where the
# example expects rows, which is #539's default doing exactly what it
# was built to do to a caller that did not ask.
private def listed_done(tools : Burl::MCP::Tools, arguments : String) : Array(JSON::Any)
  listed(tools, arguments, "done")
end

# Both lists, re-assembled in the note's own line order — what `listed`
# meant before #539 split the answer.
#
# For the examples that are about a *row* rather than about the split:
# what `source`, `depth`, `parent_line` or `raw` says is the same
# question it was, and rewriting those to walk two lists would be
# rewriting them to be about something else. It spells `include_done`
# rather than hiding it, and it is deliberately not what `listed`
# defaults to, because the tool's default answers one list and an
# example asserting a shape no caller receives is worth nothing.
private def listed_all(tools : Burl::MCP::Tools, arguments : String) : Array(JSON::Any)
  merged = arguments == "{}" ? %({"include_done":true}) : %(#{arguments.rchop},"include_done":true})
  answer = JSON.parse(tools.call("burl_task_list", args(merged)))
  (answer["open"]["tasks"].as_a + answer["done"]["tasks"].as_a)
    .sort_by { |task| {task["note_id"].as_i64, task["line"].as_i} }
end

# `TASKS_BODY`'s markdown counterpart (#273), shaped around what makes
# markdown addressing its own problem: prose above the items (so the
# first checkbox is nowhere near line 0), a shouted `[X]`, a fenced
# `- [ ]` that is text and not a task, and an item that wraps -- whose
# address must be its checkbox line, 9, not its last line. Tasks sit on
# lines 2, 3 and 9. `+NotATag` is bait: todotxt vocabulary in markdown
# prose, which no filter may bite on.
MD_TASKS_BODY = "# Plan\n\n- [ ] first +NotATag\n- [X] second\n\n```\n- [ ] fenced away\n```\n\n- [ ] wraps over\n  a second line"

private def with_markdown_tasks(&)
  with_tools do |tools, notes, db|
    note = notes.create(nil, "Plan", body: MD_TASKS_BODY, format: Burl::Tasks::MARKDOWN_FORMAT)
    yield tools, notes, note.id, db
  end
end

# The body #540's structured-search examples address into, and every
# line of it is carrying a distinction those examples have to be able to
# tell apart.
#
# `+burl` is on three tasks and `due:` on two of them, so a pair filter
# has a task to return AND a task to leave behind -- a filter that
# returned nothing would satisfy half of that on its own. One of the
# three is **done** and still carries its priority and its project, which
# is what separates "the vocabulary counts every task" from "the
# vocabulary happens to agree about the open ones". `@home` sits on one
# +burl task and one task that is not, so an exclusion has to cross the
# project rather than coincide with it. And the blank line is the same
# rule every task example in this file keeps: a line index is an index
# into the note, not a position in a listing.
SEARCH_BODY = "(A) Ship the drawer +burl @desk due:2026-09-20\n" \
              "Ship the manual +burl @home\n" \
              "x 2026-09-01 (B) Old ship +burl due:2026-08-01\n" \
              "\n" \
              "(C) Sweep the hall +chores @home"

# The same body as the tasks it holds, for counting against. Written as
# a derivation of `SEARCH_BODY` rather than as a second list, so a line
# edited above cannot leave a count below it describing the old text --
# which is the whole value of an arithmetic control.
SEARCH_TASK_LINES = SEARCH_BODY.lines.reject(&.blank?)

private def with_search_notes(&)
  with_tools do |tools, notes, db|
    tasks = notes.create(nil, "Errands", body: SEARCH_BODY, format: Burl::Tasks::FORMAT)
    # A second note with no tasks at all, so a title-only hit has
    # somewhere to come from and a scope has two notes to choose
    # between. Its body says "ship" as prose, which is the word that is
    # in no task vocabulary -- the separation the `kind` examples need.
    prose = notes.create(nil, "Shipping", body: "Everything ships on Friday.")
    yield tools, notes, tasks.id, prose.id, db
  end
end

# The `line` of every task `burl_search_query` returned, in order. The
# number that addresses a task, which is what these examples are about
# whenever they are about which tasks came back.
private def search_task_lines(tools : Burl::MCP::Tools, arguments : String,
                              list : String = "open") : Array(Int32)
  JSON.parse(tools.call("burl_search_query", args(arguments)))[list]["tasks"]
    .as_a.map(&.["line"].as_i)
end

# Both of a search's task lists, in line order — the pre-#539 `tasks`
# array, for the examples that are about *which lines matched* rather
# than about the split.
private def search_task_lines_all(tools : Burl::MCP::Tools, arguments : String) : Array(Int32)
  merged = arguments == "{}" ? %({"include_done":true}) : %(#{arguments.rchop},"include_done":true})
  answer = JSON.parse(tools.call("burl_search_query", args(merged)))
  (answer["open"]["tasks"].as_a + answer["done"]["tasks"].as_a)
    .map(&.["line"].as_i).sort
end

# The note that produced #298, rebuilt at the size that produced it.
#
# `TASKS_BODY` has three lines, and three lines cannot catch this bug:
# the *payload* is the bug. `burl_task_list` against note 39 of this
# repo's own `burl.burl` came back as 72,018 characters on one line —
# 159 tasks, mean 452 bytes a row — and the calling client refused it
# outright rather than putting it in front of a model, so the tool that
# hands out `{note_id, line}` addresses was the one whose answer could
# not be received.
#
# The count and the shape are both taken from that note rather than
# invented: 159 lines, each carrying a priority, a creation date, a
# project, a context, a `due:` and a second `key:value` pair around a
# sentence of prose. A row has to *weigh* what a real row weighs, or an
# example asserting bytes is only asserting its own fixture.
BIG_TASKS      = 159
BIG_TASKS_BODY = String.build do |io|
  BIG_TASKS.times do |i|
    io << "(A) " if i % 7 == 0
    io << "2026-08-01 Reintegration step #{i}: drain the copy that was published before "
    io << "the fork pins were checked, which is the case that keeps biting "
    io << "+burl @mcp due:2026-09-#{"%02d" % (i % 28 + 1)} id:#{i}\n"
  end
end

private def with_big_task_note(&)
  with_tools do |tools, notes|
    note = notes.create(nil, "Backlog", body: BIG_TASKS_BODY, format: Burl::Tasks::FORMAT)
    yield tools, note.id
  end
end

# #539's corpus: **both** lists longer than one page, and interleaved.
#
# Two properties, and neither is decoration.
#
# **Both lists exceed `DEFAULT_TASK_LIMIT`.** A pagination contract
# asserted over a corpus that fits in one page returns the same answer
# whether or not paging works at all — the positive control for "does
# offset do anything" is a second page that exists.
#
# **The done lines are interleaved rather than trailing.** With every
# completed task at the end of the note, a partition implemented as
# "the first N rows" and a partition implemented correctly agree on
# every assertion, so the fixture would be measuring nothing. Every
# third line here is done, which is also why the *lines* of one list are
# not contiguous — the thing that makes `line` an address rather than an
# index worth re-asserting once paging exists.
#
# Shaped on the note that produced the epic: *Open*, note 61 of this
# repo's own `burl.burl`, 334 tasks of mean 433 characters on
# 2026-09-13. A row has to weigh what a real row weighs or an example
# asserting bytes is asserting its own fixture.
PAGED_TASKS      = 190
PAGED_TASKS_DONE = PAGED_TASKS // 3
PAGED_TASKS_OPEN = PAGED_TASKS - PAGED_TASKS_DONE
PAGED_TASKS_BODY = String.build do |io|
  PAGED_TASKS.times do |i|
    done = i % 3 == 2
    io << "x 2026-09-0#{i % 9 + 1} " if done
    io << "(B) " if !done && i % 7 == 0
    io << "2026-08-01 Open list entry #{i}: a paragraph-length line of the kind that makes "
    io << "this note unreadable in one call, which is the whole reason the listing pages "
    io << "at all +burl @mcp due:2026-09-#{"%02d" % (i % 28 + 1)} id:#{i}\n"
  end
end

private def with_paged_task_note(&)
  with_tools do |tools, notes|
    note = notes.create(nil, "Open", body: PAGED_TASKS_BODY, format: Burl::Tasks::FORMAT)
    yield tools, note.id, notes
  end
end

# Every `line` of one list of one page, in order.
private def page_lines(tools : Burl::MCP::Tools, id : Int64, list : String,
                       offset : Int32, limit : Int32) : Array(Int32)
  arguments = %({"note_id":#{id},"offset":#{offset},"limit":#{limit},"include_done":true})
  JSON.parse(tools.call("burl_task_list", args(arguments)))[list]["tasks"]
    .as_a.map(&.["line"].as_i)
end

# A published copy that has moved on without home — the state
# `burl_merge_report` exists to describe.
#
# Built through the real verbs for `import_spec.cr`'s reason: the merge
# tiers are defined over *block identity*, so a fixture that forged
# stable ids would prove nothing about what a drain would actually do.
# `Blocks#set_text` is the editor-shaped edit that keeps a block's id;
# `set_body` re-mints identity on every changed line, which is a
# different scenario and would make the copy look like a rewrite.
private def with_diverged_copy(&)
  with_tools do |tools, notes, db|
    with_scratch_path do |copy_path|
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      db.save
      copy_id = db.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_notes = Burl::Notes.new(copy.db)
        copy_blocks = Burl::Blocks.new(copy.db)
        copy_alpha = copy_notes.all.find { |note| note.title == "Alpha" }.not_nil!
        copy_blocks.set_text(copy_blocks.of(copy_alpha.id)[0].stable_id, "THEIRS on the train")
        copy_notes.create(nil, "Written on the road", body: "new over there")
      ensure
        # At rest the way a second device hands a file back: saved,
        # closed, WAL folded in. The engine refuses a source whose WAL is
        # not empty, so a fixture that skipped this would be testing the
        # refusal.
        copy.save
        copy.close
      end

      yield tools, notes, db, copy_path, copy_id
    end
  end
end

# The same fork, drained, with one row left in the queue: both sides
# rewrote the same block in ways no character-region merge composes, so
# `Diff3` conflicts, mine stays in the note and theirs is parked.
private def with_queued_conflict_tools(&)
  with_tools do |tools, notes, db|
    with_scratch_path do |copy_path|
      notes.create(nil, "Alpha", body: "one\ntwo\nthree")
      db.save
      db.publish_copy_to(copy_path)

      copy = Burl::Database.open(copy_path)
      begin
        copy_blocks = Burl::Blocks.new(copy.db)
        copy_alpha = Burl::Notes.new(copy.db).all.find { |note| note.title == "Alpha" }.not_nil!
        copy_blocks.set_text(copy_blocks.of(copy_alpha.id)[0].stable_id, "THEIRS on the train")
      ensure
        copy.save
        copy.close
      end

      home_blocks = Burl::Blocks.new(db.db)
      home_alpha = notes.all.find { |note| note.title == "Alpha" }.not_nil!
      home_blocks.set_text(home_blocks.of(home_alpha.id)[0].stable_id, "MINE at the desk")
      db.save

      db.import_from!(copy_path).conflict_count.should eq(1)
      yield tools, notes, db
    end
  end
end

describe Burl::MCP::Protocol do
  describe "framing and the JSON-RPC envelope" do
    it "answers unparseable input with a parse error and a null id" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line("{not json").not_nil!)
        response["error"]["code"].should eq(Burl::MCP::Protocol::PARSE_ERROR)
        # The one case where a response carries a null id: the message we
        # could not parse is exactly the message whose id we cannot read.
        response["id"].raw.should be_nil
      end
    end

    it "says nothing at all to a notification" do
      with_protocol do |protocol|
        # `notifications/initialized` arrives on every single session.
        # Replying to it is a protocol violation -- there is no id to
        # reply to -- so the only correct output is none.
        protocol.handle_line(%({"jsonrpc":"2.0","method":"notifications/initialized"})).should be_nil
      end
    end

    it "says nothing to a notification naming a method it does not have" do
      with_protocol do |protocol|
        # The silence rule is about the absent id, not about the method.
        # A `-32601` addressed to nobody would be a second violation on
        # top of the first.
        protocol.handle_line(%({"jsonrpc":"2.0","method":"notifications/cancelled"})).should be_nil
      end
    end

    it "ignores blank lines" do
      with_protocol do |protocol|
        protocol.handle_line("").should be_nil
        protocol.handle_line("   \n").should be_nil
      end
    end

    it "rejects a batch array" do
      with_protocol do |protocol|
        # Batches were removed from MCP in 2025-06-18. One object per
        # line, and anything else is not a message.
        response = JSON.parse(protocol.handle_line(%([{"jsonrpc":"2.0","id":1,"method":"ping"}])).not_nil!)
        response["error"]["code"].should eq(Burl::MCP::Protocol::INVALID_REQUEST)
      end
    end

    it "never emits a response containing a raw newline, for any method" do
      with_protocol do |protocol, notes, db|
        # The framing rule: messages are delimited by newlines and MUST
        # NOT contain embedded ones. Break it and there is no error on
        # either side -- the client reads a fragment, cannot parse it,
        # and waits forever for the rest of a message that will never
        # come.
        #
        # Every method, not a representative one. An earlier version of
        # this spec checked only a tool result carrying a body with real
        # newlines in it, on the reasoning that a body is the thing most
        # likely to contain one. It missed the bug that actually shipped:
        # `tools/list` writes each tool's input schema through
        # `JSON::Builder#raw`, the schemas are indented heredocs, and the
        # response came out as 51 lines. The lesson is in the loop -- the
        # rule is about the transport, so it belongs to every message
        # rather than to the ones carrying suspicious-looking data.
        note = notes.create(nil, "Multi", body: "one\ntwo\nthree")
        # An attachment whose own filename carries a newline. An add
        # refuses one now, but a notebook can hold one from before or
        # from a copy, so the framing rule has to survive a listing
        # that quotes one back, and so does the delete failure that
        # quotes every filename the note has.
        Burl::WriteTransaction.open(db.db) do |conn|
          Burl::Attachments.new(db.db).insert_unhashed(conn, note.id, "two\nlines.txt", "bytes".to_slice)
        end
        [
          %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}),
          %({"jsonrpc":"2.0","id":2,"method":"tools/list"}),
          %({"jsonrpc":"2.0","id":3,"method":"ping"}),
          %({"jsonrpc":"2.0","id":4,"method":"server/discover"}),
          %({"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"burl_note_read","arguments":{"id":1}}}),
          %({"jsonrpc":"2.0","id":6,"method":"tools/call","params":{"name":"burl_note_read","arguments":{"id":404}}}),
          %({"jsonrpc":"2.0","id":7,"method":"tools/call","params":{"name":"burl_attachment_list","arguments":{"note_id":1}}}),
          %({"jsonrpc":"2.0","id":8,"method":"tools/call","params":{"name":"burl_attachment_delete","arguments":{"note_id":1,"filename":"absent.txt"}}}),
          # #511's line-addressed write, both ways it can answer. The
          # note above carries real newlines, so the success case is a
          # write into a multi-line body, and the refusal quotes an id
          # back at the caller -- the two shapes this tool can put on
          # the transport.
          %({"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"burl_note_set_line","arguments":{"id":1,"stable_id":#{notes.blocks.of(note.id).first.stable_id.to_json},"text":"ONE","force":true}}}),
          %({"jsonrpc":"2.0","id":10,"method":"tools/call","params":{"name":"burl_note_set_line","arguments":{"id":1,"stable_id":"deadbeef","text":"x","force":true}}}),
        ].each do |request|
          response = protocol.handle_line(request).not_nil!
          response.should_not contain('\n')
          # ...and each one is a whole message, not a prefix of one.
          JSON.parse(response)["jsonrpc"].should eq("2.0")
        end
      end
    end

    it "keeps a whole GLSL shader on one line, in and out" do
      with_protocol do |protocol|
        # The framing rule again, aimed at the tools most able to break
        # it. Every other payload on this wire is prose that *might*
        # contain a newline; a fragment shader is multi-line by
        # construction -- there is no such thing as a one-line `#version`
        # directive plus a `main()` -- so `burl_shader_set` and
        # `burl_shader_list` carry a guaranteed newline in both
        # directions, on the transport whose entire framing is newlines.
        #
        # Counting lines rather than only checking `should_not contain`,
        # because the failure this guards is exactly "one response
        # arrived as N lines" (see above), and the count is the shape the
        # symptom takes.
        source = SPINNING_DIAMOND.to_json # a JSON string literal, quotes included
        [
          %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_shader_set","arguments":{"name":"diamond","source":#{source}}}}),
          %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"burl_shader_list","arguments":{"name":"diamond"}}}),
          %({"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"burl_shader_delete","arguments":{"name":"diamond"}}}),
        ].each do |request|
          response = protocol.handle_line(request).not_nil!
          response.lines.size.should eq(1)
          response.should_not contain('\n')
          JSON.parse(response)["result"]["isError"].should be_false
        end
      end
    end

    it "gives the shader source back byte for byte through the envelope" do
      with_protocol do |protocol|
        # The other half of the rule: escaping the newlines is only
        # correct if they come back. A transport that flattened them
        # would satisfy the line count above and hand the user's GPU a
        # shader whose `//` comment had swallowed the rest of the
        # program.
        protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_shader_set","arguments":{"name":"diamond","source":#{SPINNING_DIAMOND.to_json}}}}))
        read = protocol.handle_line(
          %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"burl_shader_list","arguments":{"name":"diamond"}}})).not_nil!
        payload(read)["shaders"][0]["source"].should eq(SPINNING_DIAMOND)
      end
    end

    it "emits every tool's input schema as compact single-line JSON" do
      with_protocol do |protocol|
        # The other half of the fix above, asserted where it is produced
        # rather than only where it is framed: `Tools::Definition`
        # round-trips each literal through the parser at construction, so
        # a schema cannot be added in a shape that would break the
        # transport.
        response = protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"})).not_nil!
        schemas = JSON.parse(response)["result"]["tools"].as_a.map { |t| t["inputSchema"] }
        schemas.size.should eq(Burl::MCP::Tools::DEFINITIONS.size)
        Burl::MCP::Tools::DEFINITIONS.each do |definition|
          definition.input_schema.should_not contain('\n')
          # Parseable, so the round trip cannot have mangled it.
          JSON.parse(definition.input_schema)["type"].should eq("object")
        end
      end
    end
  end

  describe "the handshake" do
    it "answers server/discover with MethodNotFound so the client falls back" do
      with_protocol do |protocol|
        # This is the branch that makes the connection happen at all: a
        # dual-era client probes `server/discover` first and only falls
        # back to the legacy handshake when the probe fails to validate.
        # `-32601` specifically -- a client swallows MethodNotFound
        # silently and surfaces every other code as an error.
        response = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":0,"method":"server/discover"})).not_nil!)
        response["error"]["code"].should eq(Burl::MCP::Protocol::METHOD_NOT_FOUND)
      end
    end

    it "echoes back a protocol version it supports" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}})).not_nil!)
        response["result"]["protocolVersion"].should eq("2024-11-05")
      end
    end

    it "answers with its own version when asked for one it does not speak" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2026-07-28"}})).not_nil!)
        response["result"]["protocolVersion"].should eq(Burl::MCP::Protocol::VERSION)
      end
    end

    it "declares tools and nothing else" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}})).not_nil!)
        capabilities = response["result"]["capabilities"].as_h
        # Declaring a capability with nothing behind it is worse than
        # useless: a client gates `resources/list`/`prompts/list` on the
        # declaration and produces a specific "advertises X but does not
        # implement it" diagnostic when the call then fails.
        # `listChanged` is a promise this build keeps: a newer build that
        # takes the session over sends `notifications/tools/list_changed`
        # (MCPSELFUPGRADE).
        capabilities.keys.should eq(["tools"])
        capabilities["tools"].as_h.should eq({"listChanged" => JSON::Any.new(true)})
      end
    end

    it "answers ping with an empty result" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":2,"method":"ping"})).not_nil!)
        response["result"].as_h.should be_empty
      end
    end

    it "lists every tool with a parseable input schema" do
      with_protocol do |protocol|
        response = JSON.parse(protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/list"})).not_nil!)
        tools = response["result"]["tools"].as_a
        tools.map { |t| t["name"].as_s }.should contain("burl_note_create")
        # The schemas are written as raw JSON literals and passed
        # straight through the builder rather than parsed and re-emitted,
        # so nothing else would catch a typo in one of them.
        tools.each do |tool|
          tool["inputSchema"]["type"].should eq("object")
          tool["title"].as_s.should_not be_empty
          tool["description"].as_s.should_not be_empty
        end
      end
    end

    it "says the word task in the instructions, where a client reads it first" do
      # #294, and the same rule as "offers no way to drain a copy or
      # resolve a conflict" below: asserted rather than merely written
      # down, so that dropping it has to be somebody's decision.
      #
      # Four assistants in one wave were each told to record progress in
      # a todotxt note, and every one of them reached for
      # `burl_note_append` and put a second done-marked line beside the
      # open line that already said the same thing. The task surface is
      # four of the twenty-four tools and every one of their descriptions
      # is good; what was missing is that the preamble a client reads
      # *before* it sees a single tool had never used the word "task", so
      # the tool whose name matched the verb was the one they found.
      instructions = Burl::MCP::Protocol::INSTRUCTIONS
      instructions.should contain("task")
      instructions.should contain("burl_task_complete")
      # Both grammars by their constants rather than by spelling, for the
      # reason `DEFINITIONS` interpolates them: "notes hold tasks" is only
      # actionable if a client can tell *which* notes, and a format
      # renamed under this file must not leave the preamble naming one
      # that no longer exists. Markdown checkboxes (#273) are the half
      # nothing else in the preamble hints at.
      instructions.should contain(Burl::Tasks::FORMAT)
      instructions.should contain(Burl::Tasks::MARKDOWN_FORMAT)
      instructions.should contain("checkbox")
    end

    it "tells a client to page a long listing rather than raise the cap (#539)" do
      # The failure #539 was filed about is invisible from in here: a
      # listing too large for whatever is reading it is refused by the
      # CLIENT, after this server has answered, so nothing server-side
      # records that the answer never arrived. A tool description is
      # read once the tool has been chosen; the preamble is read first,
      # which is where a caller has to learn that the answer to a long
      # note is another page and not a bigger limit.
      instructions = Burl::MCP::Protocol::INSTRUCTIONS
      instructions.should contain("offset")
      instructions.should contain("fingerprint")
      instructions.should contain("never by raising the cap")
      # include_done is the tasks topic's (plan 1689), which the instructions name.
      instructions.should contain("burl_help")
      Burl::MCP::Tools::HELP_TOPICS["tasks"].should contain("include_done")
    end

    it "names no tool in the instructions that is not in the table" do
      # The other direction, and the cheaper half: prose naming a tool is
      # prose that goes stale silently when the tool is renamed, and a
      # client sent after `burl_task_finish` gets a `-32602` it cannot
      # act on. Nothing else compares the two.
      names = Burl::MCP::Tools::DEFINITIONS.map(&.name).to_set
      mentioned = Burl::MCP::Protocol::INSTRUCTIONS.scan(/burl_[a-z_]+/).map { |match| match[0] }.to_set
      mentioned.should_not be_empty
      (mentioned - names).should be_empty
    end
  end

  describe "the two error channels" do
    it "reports an unknown tool as a protocol error" do
      with_protocol do |protocol|
        # A name that was never in `tools/list` is a client bug, not
        # something a model can act on -- so it goes back where the model
        # will never see it.
        response = JSON.parse(protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_nope","arguments":{}}})).not_nil!)
        response["error"]["code"].should eq(Burl::MCP::Protocol::INVALID_PARAMS)
      end
    end

    it "reports a failing tool as a successful result with isError" do
      with_protocol do |protocol|
        # The distinction this whole design turns on. A missing note is
        # something the model can recover from by calling again
        # differently, and `isError` is the *only* channel whose text
        # reaches it. A JSON-RPC error here would hide the failure from
        # the one party able to fix it.
        response = JSON.parse(protocol.handle_line(
          %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"burl_note_read","arguments":{"id":404}}})).not_nil!)
        response["error"]?.should be_nil
        response["result"]["isError"].should be_true
        response["result"]["content"][0]["text"].as_s.should contain("404")
      end
    end
  end
end

describe Burl::MCP::Server do
  it "runs a whole session over a pair of pipes and stops at EOF" do
    with_tools do |tools|
      input = IO::Memory.new(
        %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n) +
        %({"jsonrpc":"2.0","method":"notifications/initialized"}\n) +
        %({"jsonrpc":"2.0","id":2,"method":"ping"}\n)
      )
      output = IO::Memory.new
      Burl::MCP::Server.new(Burl::MCP::Protocol.new(tools), input, output).run

      lines = output.to_s.lines
      # Two requests, one notification, two lines out. The notification
      # producing no line is the whole point of counting them.
      lines.size.should eq(2)
      lines.each { |line| JSON.parse(line)["jsonrpc"].should eq("2.0") }
      # `run` returning at all is the EOF rule: the client closing the
      # pipe is the only graceful-shutdown signal there is.
    end
  end
end

# An endpoint nothing is listening on, bound and closed rather than
# guessed -- the kernel has just confirmed the port is free, and a
# `Transport` pointed at it fails every POST with `ConnectionFailed`
# rather than a timeout, which is the fast and deterministic arrangement
# `burl-otel/spec/exporter_spec.cr`'s own `refused_endpoint` uses for the
# identical reason.
private def refused_traces_endpoint : String
  server = TCPServer.new("127.0.0.1", 0)
  port = server.local_address.port
  server.close
  "http://127.0.0.1:#{port}/v1/traces"
end

private SESSION_LINES = %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n) +
                        %({"jsonrpc":"2.0","method":"notifications/initialized"}\n) +
                        %({"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"burl_search","arguments":{"query":"x"}}}\n) +
                        %({"jsonrpc":"2.0","id":3,"method":"ping"}\n)

# `spec/support/mcp_trace_stdout_probe.cr`'s own header explains why the
# two stdout-hygiene reds below run this as a compiled SUBPROCESS rather
# than asserting on `Burl::MCP::Server`'s injected `@output`: a stray
# write from the export path never touches that `IO::Memory` at all, so
# an assertion built on it cannot fail on the one defect ADR-0044 exists
# to prevent (measured while writing this slice -- see that file's
# header for the mutation that exposed it).
#
# Built on first use and never at load. Several specs re-run this spec
# binary as a child process (`Process.executable_path`), and each child
# runs every file's top-level code until its own guard exits, so a
# top-level constant here was compiled once per child: 12 builds in one
# `burl-backend-spec` and 10 under `burl-coverage`, about 10-17 s and
# 0.9 GB each (plan 281, CHECKMEM, measured 2026-10-30).
private module McpTraceStdoutProbe
  @@binary : String?

  def self.binary : String
    @@binary ||= begin
      binary = File.tempname("burl-mcp-trace-stdout-probe")
      source = File.join(__DIR__, "support", "mcp_trace_stdout_probe.cr")
      status = Process.run("crystal", ["build", "--no-debug", "-o", binary, source])
      raise "could not build #{source}" unless status.success?
      binary
    end
  end
end

# Runs the probe against a fresh throwaway `.burl`, feeding it
# `SESSION_LINES` on stdin. `endpoint` is a full `.../v1/traces` URL to
# trace against, or `nil` to leave tracing off entirely -- the same
# binary, the same session, one argument apart.
private def run_stdout_probe(endpoint : String?, &)
  path = File.tempname("burl-mcp-stdout-probe", ".burl")
  Burl::Database.create(path).close
  begin
    stdout = IO::Memory.new
    stderr = IO::Memory.new
    status = Process.run(McpTraceStdoutProbe.binary, [path, endpoint || ""],
      input: IO::Memory.new(SESSION_LINES), output: stdout, error: stderr)
    status.success?.should be_true
    yield stdout.to_s, stderr.to_s
  ensure
    File.delete(path) if File.exists?(path)
  end
end

# #563 S4 -- ADR-0044's two MCP spans (`burl.mcp.request`,
# `burl.mcp.tool`), and the stdout-hygiene guarantee they must never
# cost. `burl-mcp`'s stdout IS the JSON-RPC protocol; every example here
# is either proving that stays true under tracing, or proving §3's
# refusal of tool arguments in a span.
#
# #563 S7 adds to the same block rather than starting its own, because
# both of its subjects are properties of THIS binary rather than of
# `burl-otel/`: the §7 stderr transition line, which `burl-mcp` has
# instead of a panel, and `burl.mcp.request.method`.
describe "ADR-0044 tracing (#563 S4, S7)" do
  it "writes only protocol lines to stdout with tracing enabled against an unreachable collector" do
    # The arrangement that actually catches a stray write: tracing OFF
    # never reaches the export path at all, so a clean run with it off
    # proves nothing about this. Tracing ON, pointed at a closed port,
    # forces every span through encode-and-POST -- including the
    # `ensure`/rescue paths inside `burl-otel/` -- while this SUBPROCESS's
    # own real stdout is what gets read back, not an injected buffer.
    run_stdout_probe(refused_traces_endpoint) do |stdout, _stderr|
      lines = stdout.lines
      # Four lines in, one notification -- three responses out. Same
      # count the "tracing off" example below asserts; tracing being
      # ENABLED and FAILING changes none of it.
      lines.size.should eq(3)
      lines.each { |line| JSON.parse(line)["jsonrpc"].should eq("2.0") }
    end
  end

  # ADR-0044 §7's third rendering (#563 S7): *a stderr line on each
  # working/failing transition for `burl-mcp` and the CLI, which have no
  # panel*. `burl-otel/spec/exporter_spec.cr` owns the edge itself --
  # including the no-flap control over forty failed exports, which needs
  # a collector this probe does not have. What is only assertable HERE
  # is the pair of properties a real process has: the line lands on
  # stderr, and stdout is still nothing but protocol.
  it "writes one stderr line for a failing collector, and nothing of it to stdout" do
    run_stdout_probe(refused_traces_endpoint) do |stdout, stderr|
      transitions = stderr.lines.select(&.starts_with?("burl-mcp-spec-probe: tracing "))

      # **One line, and the probe posts once per span** (see the comment
      # on its queue) -- so this session makes several failed export
      # attempts and a per-batch printer would report one line for each
      # of them rather than one for the outage.
      transitions.size.should eq 1
      transitions.first.should contain("tracing failing")
      transitions.first.should contain("ConnectionFailed")

      # And the stdout guarantee, taken again rather than inherited from
      # the example above: the transition reporter is a NEW writer in
      # this process, on the export fiber, which is the exact place
      # ADR-0044 §5 found both rejected shards writing onto a client's
      # JSON-RPC stream.
      lines = stdout.lines
      lines.size.should eq 3
      lines.each { |line| JSON.parse(line)["jsonrpc"].should eq("2.0") }
      stdout.should_not contain("tracing")
    end
  end

  it "emits nothing when tracing is off" do
    # `nil` leaves `Burl::Trace.tracer` at its untouched `Tracer.disabled`
    # default inside the probe -- the same binary and the same session as
    # the example above, one argument apart, so this is a same-instrument
    # comparison rather than two differently-built claims.
    run_stdout_probe(nil) do |stdout, stderr|
      lines = stdout.lines
      lines.size.should eq(3)
      lines.each { |line| JSON.parse(line)["jsonrpc"].should eq("2.0") }

      # #563 S7: **nothing is written at all when tracing is off**, and
      # that includes the transition reporter. The positive control for
      # this assertion is the example directly above, which drives the
      # identical session one argument apart and finds a line -- without
      # it, "no transition lines" would be satisfied by a reporter that
      # never worked in either arm.
      stderr.lines.select(&.includes?(": tracing ")).should be_empty
    end
  end

  # #563 S7. A JSON-RPC method name is protocol vocabulary -- the client
  # writes it, and nothing out of the person's notebook can reach it --
  # so ADR-0044 §3 permits it on the same terms as `burl.mcp.tool.name`.
  # `params` is the opposite: §3's refusal list names *MCP tool
  # arguments* explicitly, and a note's title, body and search query all
  # arrive in there.
  it "carries the JSON-RPC method on burl.mcp.request and never the params" do
    with_tools do |tools|
      spans = [] of Burl::OTel::Span
      sink = ->(span : Burl::OTel::Span) { spans << span; nil }
      tracer = Burl::OTel::Tracer.new(sink)

      # Planted inside `params` and nowhere else, so finding it in ANY
      # attribute of ANY span can only mean the params leaked. Long and
      # arbitrary rather than a word, because a short marker could
      # plausibly be a substring of something the encoder writes anyway.
      marker = "vqhw-params-are-content-not-protocol-vocabulary-4b81e2"

      Burl::Trace.with_tracer(tracer) do
        protocol = Burl::MCP::Protocol.new(tools)
        protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
                             %("params":{"name":"burl_search","arguments":{"query":#{marker.to_json}}}}))
      end

      request_spans = spans.select { |span| span.name == "burl.mcp.request" }
      request_spans.size.should eq 1
      request_spans.first.attributes["burl.mcp.request.method"].should eq("tools/call")

      # The whole span set, attributes and events both: the attribute
      # this example adds is on the request span, and the leak it is
      # guarding against could land on either span.
      spans.each do |span|
        span.attributes.each { |_, value| value.to_s.should_not contain(marker) }
        span.events.each { |event| event.attributes.each { |_, value| value.to_s.should_not contain(marker) } }
      end
    end
  end

  # The method name is whatever a client sent -- `Protocol#handle`'s
  # `case` has an `else`, on purpose -- so it is bounded rather than
  # trusted. Not a §3 leak (nothing of the person's reaches `method`),
  # and still an unbounded client string in a span attribute.
  it "bounds a method name a client made up" do
    with_tools do |tools|
      spans = [] of Burl::OTel::Span
      sink = ->(span : Burl::OTel::Span) { spans << span; nil }
      tracer = Burl::OTel::Tracer.new(sink)

      Burl::Trace.with_tracer(tracer) do
        protocol = Burl::MCP::Protocol.new(tools)
        protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":#{("z" * 5000).to_json}}))
      end

      value = spans.first.attributes["burl.mcp.request.method"].to_s
      value.size.should be <= 200

      # And the ordinary case is untouched by the bounding, which is
      # what makes the clamp a clamp rather than a mangler.
      spans.clear
      Burl::Trace.with_tracer(tracer) do
        Burl::MCP::Protocol.new(tools).handle_line(%({"jsonrpc":"2.0","id":1,"method":"ping"}))
      end
      spans.first.attributes["burl.mcp.request.method"].should eq("ping")
    end
  end

  # The negative half, and it is the one that stops `"unknown"` being
  # invented for a line that named no method. A collector can group by
  # an absent attribute; it cannot un-group a placeholder.
  it "leaves burl.mcp.request.method absent on a line that names no method" do
    with_tools do |tools|
      spans = [] of Burl::OTel::Span
      sink = ->(span : Burl::OTel::Span) { spans << span; nil }
      tracer = Burl::OTel::Tracer.new(sink)

      Burl::Trace.with_tracer(tracer) do
        protocol = Burl::MCP::Protocol.new(tools)
        protocol.handle_line(%({"jsonrpc":"2.0","id":1}))
        protocol.handle_line("not json at all")
      end

      spans.size.should eq 2
      spans.each { |span| span.attributes.has_key?("burl.mcp.request.method").should be_false }
    end
  end

  it "carries the tool name on burl.mcp.tool and never its arguments" do
    with_tools do |tools|
      spans = [] of Burl::OTel::Span
      sink = ->(span : Burl::OTel::Span) { spans << span; nil }
      tracer = Burl::OTel::Tracer.new(sink)

      # A value the argument carries and nothing else does, so finding it
      # anywhere in a span's attributes can only mean the argument leaked.
      marker = "zqxj-note-title-should-never-reach-a-span-7f3c1a"

      Burl::Trace.with_tracer(tracer) do
        protocol = Burl::MCP::Protocol.new(tools)
        protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
                             %("params":{"name":"burl_note_create","arguments":{"title":#{marker.to_json}}}}))
      end

      tool_spans = spans.select { |span| span.name == "burl.mcp.tool" }
      tool_spans.size.should eq(1)
      tool_spans.first.attributes["burl.mcp.tool.name"].should eq("burl_note_create")

      spans.each do |span|
        span.attributes.each do |_, value|
          value.to_s.should_not contain(marker)
        end
      end
    end
  end

  it "is silent about a tool's arguments across a whole request/tool pair" do
    with_tools do |tools|
      spans = [] of Burl::OTel::Span
      sink = ->(span : Burl::OTel::Span) { spans << span; nil }
      tracer = Burl::OTel::Tracer.new(sink)

      marker = "burl-note-body-is-content-not-a-measurement-9d20"

      Burl::Trace.with_tracer(tracer) do
        protocol = Burl::MCP::Protocol.new(tools)
        protocol.handle_line(%({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
                             %("params":{"name":"burl_note_create","arguments":{"title":"t","body":#{marker.to_json}}}}))
      end

      spans.map(&.name).should contain("burl.mcp.request")
      spans.map(&.name).should contain("burl.mcp.tool")
      spans.each do |span|
        span.attributes.each { |_, value| value.to_s.should_not contain(marker) }
        span.events.each { |event| event.attributes.each { |_, value| value.to_s.should_not contain(marker) } }
      end
    end
  end

  # The positive control for ADR-0044 §5's trap: `Log.setup(sources,
  # level, backend)` -- the single-argument form -- calls `builder.clear`
  # and silently unbinds every OTHER source in the process, so a redirect
  # that silences the whole process looks identical to one that works
  # unless something OTHER than the redirected source is checked. Run in
  # a subprocess (`crystal eval`) because `Log.setup` is global,
  # unscoped, process-wide state with no way to snapshot and restore it
  # -- calling it for real in this process would rebind every other
  # example in the suite for the rest of the run.
  it "Log.setup's block form with two binds leaves an unrelated source logging, to stderr" do
    code = <<-CODE
      require "log"
      Log.setup do |c|
        stderr = Log::IOBackend.new(STDERR)
        c.bind "*", :info, stderr
        c.bind "burl-otel.*", :warn, stderr
      end
      Log.for("some.other.source").info { "POSITIVE_CONTROL_MARKER" }
      CODE

    stdout = IO::Memory.new
    stderr = IO::Memory.new
    status = Process.run("crystal", ["eval"], input: IO::Memory.new(code), output: stdout, error: stderr)

    status.success?.should be_true
    stdout.to_s.should_not contain("POSITIVE_CONTROL_MARKER")
    stderr.to_s.should contain("POSITIVE_CONTROL_MARKER")
  end
end

describe Burl::MCP::Tools do
  describe "reads" do
    it "searches by full text, regexp and title" do
      with_tools do |tools, notes|
        notes.create(nil, "Storage engine", body: "SQLite with a lean tail")
        notes.create(nil, "Reading list", body: "Godel Escher Bach")

        payload_of = ->(json : String) { JSON.parse(tools.call("burl_search", args(json))) }

        text = payload_of.call(%({"query":"lean"}))
        text["results"].as_a.map { |r| r["title"] }.should eq(["Storage engine"])

        regexp = payload_of.call(%({"query":"G.del","mode":"regexp"}))
        regexp["results"].as_a.map { |r| r["title"] }.should eq(["Reading list"])

        titles = payload_of.call(%({"query":"engine","mode":"titles"}))
        titles["results"].as_a.map { |r| r["title"] }.should eq(["Storage engine"])
      end
    end

    it "refuses a search mode it does not have" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /mode must be/) do
          tools.call("burl_search", args(%({"query":"x","mode":"semantic"})))
        end
      end
    end

    it "leaves bodies out of a tree listing and puts them in a read" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root", body: "root body")
        notes.create(root.id, "Child", body: "child body")

        tree = JSON.parse(tools.call("burl_tree", args("{}")))
        tree["count"].should eq(2)
        # Orientation, not prose: a whole knowledge base's bodies
        # arriving as one tool result is both enormous and the wrong
        # granularity.
        tree["notes"].as_a.each { |note| note.as_h.has_key?("body").should be_false }

        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{root.id}}))))
        read["body"].should eq("root body")
      end
    end

    it "scopes a tree listing to a subtree" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root")
        child = notes.create(root.id, "Child")
        notes.create(child.id, "Grandchild")
        notes.create(nil, "Elsewhere")

        scoped = JSON.parse(tools.call("burl_tree", args(%({"id":#{root.id}}))))
        scoped["notes"].as_a.map { |n| n["title"] }.should eq(["Root", "Child", "Grandchild"])

        shallow = JSON.parse(tools.call("burl_tree", args(%({"id":#{root.id},"depth":1}))))
        shallow["notes"].as_a.map { |n| n["title"] }.should eq(["Root", "Child"])
      end
    end

    it "reports links in both directions and the path to a note" do
      with_tools do |tools, notes|
        # Written in the order people actually write in -- mention it,
        # then make it -- so this also exercises `resync_referrers!`.
        ideas = notes.create(nil, "Ideas", body: "see [[Reading list]]")
        reading = notes.create(ideas.id, "Reading list")

        back = JSON.parse(tools.call("burl_backlinks", args(%({"id":#{reading.id}}))))
        back["notes"].as_a.map { |n| n["title"] }.should eq(["Ideas"])

        out = JSON.parse(tools.call("burl_links_out", args(%({"id":#{ideas.id}}))))
        out["notes"].as_a.map { |n| n["title"] }.should eq(["Reading list"])

        # Breadcrumbs, root first and including the note itself -- which
        # is what makes the result usable as a path rather than needing
        # the caller to append the note it just asked about.
        path = JSON.parse(tools.call("burl_ancestors", args(%({"id":#{reading.id}}))))
        path["notes"].as_a.map { |n| n["title"] }.should eq(["Ideas", "Reading list"])
      end
    end

    # ADR-0030 slice 1 (ticket #274): one traversal shows containment,
    # association and absence, so an agent stops stitching burl_tree +
    # burl_links_out + burl_backlinks + burl_ancestors together — and
    # starts seeing the links those tools hide, the ones whose target
    # has no note yet.
    it "draws one graph over the tree, the links and what is missing" do
      with_tools do |tools, notes|
        hub = notes.create(nil, "Hub")
        alpha = notes.create(hub.id, "Alpha", body: "see [[Beta]] and [[Beamlet]]")
        beta = notes.create(hub.id, "Beta", body: "also [[beamlet]]")

        graph = JSON.parse(tools.call("burl_links_graph", args("{}")))
        graph["node_count"].should eq(4)
        graph["edge_count"].should eq(5)
        graph["truncated"].should eq(false)

        nodes = graph["nodes"].as_a
        # Real nodes carry the rowid every other tool takes, so a
        # follow-up read needs no lookup call per node.
        real = nodes.reject { |n| n["virtual"].as_bool }
        real.map { |n| {n["id"], n["title"]} }
          .should eq([{hub.id, "Hub"}, {alpha.id, "Alpha"}, {beta.id, "Beta"}])

        # Two spellings of one missing title are one virtual node — the
        # id is derived from the resolution-normalized title, so every
        # spelling that would resolve to one note once written is one
        # node now. `virtual: true`, and no rowid because there is no
        # row.
        virtual = nodes.select { |n| n["virtual"].as_bool }
        virtual.size.should eq(1)
        ghost = virtual[0]
        ghost["id"].raw.should be_nil
        ghost["title"].should eq("Beamlet")
        ghost["stable_id"].should eq(Burl::LinkIdentity.derived_stable_id("beamlet"))
        ghost["stable_id"].as_s.should match(/^virtual:1:[0-9a-f]{32}$/)

        edges = graph["edges"].as_a
        by_kind = edges.group_by { |e| e["kind"].as_s }
        by_kind.keys.sort.should eq(["link", "shadow", "tree"])

        # Tree edges carry the sibling ordinal in reading order; the
        # other kinds carry none at all rather than a null one.
        by_kind["tree"].map { |e| {e["src"], e["dst"], e["ordinal"]} }.should eq([
          {hub.stable_id, alpha.stable_id, 0},
          {hub.stable_id, beta.stable_id, 1},
        ])
        by_kind["link"].map { |e| {e["src"], e["dst"]} }
          .should eq([{alpha.stable_id, beta.stable_id}])
        by_kind["shadow"].map { |e| {e["src"], e["dst"]} }.should eq([
          {alpha.stable_id, ghost["stable_id"].as_s},
          {beta.stable_id, ghost["stable_id"].as_s},
        ])
        (by_kind["link"] + by_kind["shadow"]).each do |edge|
          edge.as_h.has_key?("ordinal").should be_false
        end

        # Byte-identical on an unchanged database: nothing here is
        # stored, minted or clocked, so nothing can vary between calls.
        tools.call("burl_links_graph", args("{}"))
          .should eq(tools.call("burl_links_graph", args("{}")))
      end
    end

    it "centres the graph on a note, ancestors always, depth honoured" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root")
        mid = notes.create(root.id, "Mid")
        leaf = notes.create(mid.id, "Leaf")
        notes.create(nil, "Other", body: "[[Leaf]]")
        notes.create(nil, "Far away", body: "[[Other]]")

        # One hop from Leaf reaches Mid (tree, upward) and Other (a
        # backlink — hops follow any edge in either direction), and the
        # ancestor chain rides along whole; two hops out stays out.
        near = JSON.parse(tools.call("burl_links_graph", args(%({"id":#{leaf.id},"depth":1}))))
        near["nodes"].as_a.map { |n| n["title"] }.should eq(["Root", "Mid", "Leaf", "Other"])

        whole = JSON.parse(tools.call("burl_links_graph", args(%({"id":#{leaf.id}}))))
        whole["nodes"].as_a.map { |n| n["title"] }
          .should eq(["Root", "Mid", "Leaf", "Other", "Far away"])
      end
    end

    it "truncates the edge listing at limit, never the nodes" do
      with_tools do |tools, notes|
        hub = notes.create(nil, "Hub")
        3.times { |i| notes.create(hub.id, "Child #{i}") }

        cut = JSON.parse(tools.call("burl_links_graph", args(%({"limit":2}))))
        cut["edge_count"].should eq(3)
        cut["edges"].as_a.size.should eq(2)
        cut["truncated"].should eq(true)
        cut["nodes"].as_a.size.should eq(4)

        expect_raises(Burl::MCP::Tools::ToolFailure, /limit must be between/) do
          tools.call("burl_links_graph", args(%({"limit":0})))
        end
      end
    end

    it "keeps the graph read-only: not MUTATING, and no tool reaches a virtual note" do
      # A virtual note is not a row: no rowid, and a stable id in a
      # namespace no minted id can occupy (wrong length, `:` is not
      # hex). Every other tool addresses notes by integer id, so the
      # graph can *name* what does not exist yet without anything being
      # able to edit, move or delete it — reach stays exactly where
      # ADR-0015 put it. Promotion is deliberately not here (ADR-0030's
      # out-of-scope list); writing a note with that title is what makes
      # a virtual node real.
      Burl::MCP::Tools::MUTATING.includes?("burl_links_graph").should be_false
      names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
      names.should contain("burl_links_graph")
    end
  end

  describe "writes" do
    # Ticket #511. These four used to answer with the whole note and
    # then `blocks`, spelling the body a second time with a 32-character
    # id per line -- a read's worth of bytes on top of a write whose
    # arguments already carried the text. On a large note that answer is
    # refused by the client outright, so a write that had succeeded and
    # been made durable came back unreadable.
    #
    # **These are negative assertions on purpose, and the read beside
    # them is what makes them mean anything.** An assertion that a write
    # carries the new fields passes just as happily on a tree where the
    # old ones are still there and merely ignored; it is the absence that
    # goes red if somebody puts `blocks` back. And asserting absence
    # alone would pass on a tree where `blocks` had been deleted from the
    # server entirely, so the read is asserted in the same example: the
    # claim is that these two shapes *differ*, not that one field is
    # gone.
    describe "the shape a write answers with" do
      it "carries the note's identity and the merge verdict, and neither its text nor its blocks" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Big", body: "alpha\nbeta\ngamma")

          created = JSON.parse(tools.call("burl_note_create",
            args(%({"title":"Made","body":#{"one\ntwo".to_json}}))))
          appended = JSON.parse(tools.call("burl_note_append",
            args(%({"id":#{note.id},"text":"delta"}))))
          replaced = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"body":#{"alpha\nbeta".to_json},"force":true}))))
          lined = JSON.parse(tools.call("burl_note_set_line",
            args(%({"id":#{note.id},"stable_id":#{notes.blocks.of(note.id).first.stable_id.to_json},"text":"ALPHA","force":true}))))

          # All four, not the three that existed when this was written.
          # `burl_note_set_line` is the newest and the likeliest to be
          # rewritten, so leaving it out would have left the guard
          # pointing away from the tool most likely to need it.
          {created, appended, replaced, lined}.each do |result|
            hash = result.as_h
            # The two that grow with the note, and the whole of #511.
            hash.has_key?("body").should be_false
            hash.has_key?("blocks").should be_false
            # `icon` and `rich_spans` ride with `body` through
            # `#write_note_fields`; named here so that restoring any one
            # of the three is what fails rather than only the first.
            hash.has_key?("icon").should be_false
            hash.has_key?("rich_spans").should be_false

            # Fixed-size whatever the note holds, and each load-bearing.
            # `hash` is the one a caller needs to write twice without
            # reading in between -- dropping it would have bought bytes
            # and charged a round trip.
            hash.has_key?("id").should be_true
            hash.has_key?("hash").should be_true
            hash.has_key?("write_conflicts").should be_true
            hash.has_key?("merge").should be_true
            hash.has_key?("format").should be_true
            hash.has_key?("parent_id").should be_true
          end

          # The control, and the reason the assertions above are about
          # writes rather than about the server having lost a feature.
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          read.as_h.has_key?("body").should be_true
          read.as_h.has_key?("blocks").should be_true
        end
      end

      # The acceptance criterion stated as an inequality rather than a
      # byte count, because a number here would be a fact about this
      # fixture that rots the moment somebody edits it -- and the claim
      # that matters is the ordering, which holds at every size.
      it "answers a write in fewer bytes than a read of the same note" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Long", body: (1..200).map { |i| "line #{i}" }.join("\n"))

          written = tools.call("burl_note_append", args(%({"id":#{note.id},"text":"one more"})))
          read = tools.call("burl_note_read", args(%({"id":#{note.id}})))

          written.bytesize.should be < read.bytesize
        end
      end
    end

    # Ticket #511 option B. `burl_note_set_body` could already change one
    # line through `lines`, and the cost was the caller sending every
    # other line back to do it. These examples are about the line that
    # was *not* edited as much as the one that was: passing every id
    # through unchanged is what stops a one-line edit re-minting the
    # note, and a re-mint is invisible in the body and fatal to every
    # `base` a caller is holding.
    # #511 option C. `blocks` repeated the body a second time with a
    # 32-character id on every line, and that -- not the prose -- is
    # what a client refused: measured on this repo's own notes, a 27 KB
    # body read back as 75 KB and was refused, where the cap sits
    # between 57.6K delivered and 63.2K refused.
    # #511 option D. Paging is the DEFAULT because the acceptance
    # criterion says "with default arguments" and Paul read that as no
    # arguments at all: an opt-in cursor leaves a fresh session asking
    # for the whole note and being refused.
    # #511's own acceptance criterion, and it is about the transport
    # rather than the size: ADR-0015 gives stdout to the protocol, one
    # compact JSON object per line, and a response carrying a raw
    # newline makes the client hang with no error on either side. A
    # paged body is the most newline-heavy payload this server sends,
    # so it is the one worth asserting.
    it "511: a paged response is one line, however many newlines the page holds" do
      with_tools do |tools, notes|
        body = (0...600).map { |i| "Line #{i}: #{"prose " * 16}" }.join('\n')
        note = notes.create(nil, "Long", body: body)
        protocol = Burl::MCP::Protocol.new(tools)

        arguments = %({"id":#{note.id}})
        pages = 0
        20.times do
          request = %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":) +
                    %({"name":"burl_note_read","arguments":#{arguments}}})
          line = protocol.handle_line(request).not_nil!
          pages += 1

          line.should_not contain('\n')
          page = JSON.parse(JSON.parse(line)["result"]["content"][0]["text"].as_s)
          # The page really does carry newlines -- otherwise this would
          # be asserting the transport over a payload with nothing to
          # escape, which is the shape that passes without testing.
          page["body"].as_s.should contain('\n')

          break unless nxt = page["next"].as_s?
          arguments = %({"id":#{note.id},"after":#{nxt.to_json}})
        end
        pages.should be > 1
      end
    end

    it "511: a note that fits comes back whole, with next present and null" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Small", body: "alpha\nbeta\ngamma")
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))

        read["body"].as_s.should eq("alpha\nbeta\ngamma")
        read["from"].as_i.should eq(0)
        read["line_count"].as_i.should eq(3)
        # **Present and null, not absent.** A key that only appeared on
        # a truncated read would make "you have it all" and "this build
        # does not page" one observation, and the caller that suffers is
        # the one that never learns it is holding half a note. This is
        # the example that stops somebody tidying the field away when it
        # is empty.
        read.as_h.has_key?("next").should be_true
        read["next"].raw.should be_nil
      end
    end

    it "511: a note too large for one response pages, and the pages rebuild it exactly" do
      with_tools do |tools, notes|
        # Past `MAX_PAGE_CHARS` on purpose: 600 lines of ~100 characters
        # is ~60,000, so this takes more than one page and fewer than
        # the line cap -- which is what says the BYTE budget bounded it
        # rather than the count.
        body = (0...600).map { |i| "Line #{i}: #{"prose " * 16}" }.join('\n')
        note = notes.create(nil, "Long", body: body)

        pages = [] of JSON::Any
        arguments = %({"id":#{note.id}})
        # Bounded, and the bound is what turns a non-terminating cursor
        # into a red rather than a hang -- #539's own control, one layer
        # over.
        20.times do
          page = JSON.parse(tools.call("burl_note_read", args(arguments)))
          pages << page
          break unless nxt = page["next"].as_s?
          arguments = %({"id":#{note.id},"after":#{nxt.to_json}})
        end

        pages.size.should be > 1
        pages.last["next"].raw.should be_nil
        # Every page's own claim about where it starts, and the whole
        # note rebuilt from the parts: no line twice, none missing, in
        # order.
        pages.first["from"].as_i.should eq(0)
        pages.map(&.["body"].as_s).join('\n').should eq(body)
        pages.each { |page| page["line_count"].as_i.should eq(600) }
      end
    end

    it "511: blocks carries this page's ids, not the whole note's" do
      with_tools do |tools, notes|
        body = (0...600).map { |i| "Line #{i}: #{"prose " * 16}" }.join('\n')
        note = notes.create(nil, "Long", body: body)

        first = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        ids = first["blocks"].as_a.map(&.as_s)
        ids.size.should eq(first["body"].as_s.split('\n').size)
        ids.size.should be < 600
        # And the cursor is this page's last line, so `after` resumes
        # immediately past it, at the version this page came from
        # (PAGESTITCH).
        first["next"].as_s.should eq("#{ids.last}@#{first["hash"].as_s}")
      end
    end

    it "511: hash is the whole note's version, so base still works from a page" do
      with_tools do |tools, notes|
        body = (0...600).map { |i| "Line #{i}: #{"prose " * 16}" }.join('\n')
        note = notes.create(nil, "Long", body: body)

        paged = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        # The same hash a read with no blocks at all reports: a page is
        # a slice of the answer, never of the version.
        whole = JSON.parse(tools.call("burl_note_read",
          args(%({"id":#{note.id},"blocks":false}))))
        paged["hash"].as_s.should eq(whole["hash"].as_s)
      end
    end

    it "511: refuses a cursor whose line is gone rather than returning a plausible page" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Doc", body: "alpha\nbeta\ngamma")
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        ids = read["blocks"].as_a.map(&.as_s)
        version = read["hash"].as_s

        # This is the property `after` has and an offset does not: a
        # position would have returned *a* page, silently the wrong one.
        expect_raises(Burl::MCP::Tools::ToolFailure, /after names no line/) do
          tools.call("burl_note_read",
            args(%({"id":#{note.id},"after":#{"#{"0" * 32}@#{version}".to_json}})))
        end

        # And a line of that version still resolves, so the refusal is
        # about the line being gone rather than about cursors being
        # refused.
        resumed = JSON.parse(tools.call("burl_note_read",
          args(%({"id":#{note.id},"after":#{"#{ids[0]}@#{version}".to_json}}))))
        resumed["body"].as_s.should eq("beta\ngamma")
        resumed["from"].as_i.should eq(1)
      end
    end

    it "511: a line longer than the whole budget is sent alone, so paging terminates" do
      with_tools do |tools, notes|
        # The failure this rules out is an empty page whose `next` names
        # the cursor it was given -- a caller looping for ever, which is
        # #539's hang seen from the other side.
        giant = "x" * (Burl::MCP::Tools::MAX_PAGE_CHARS + 5_000)
        note = notes.create(nil, "Giant", body: "#{giant}\nafterwards")

        first = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        first["body"].as_s.should eq(giant)
        first["blocks"].as_a.size.should eq(1)
        nxt = first["next"].as_s
        nxt.should_not be_nil

        second = JSON.parse(tools.call("burl_note_read",
          args(%({"id":#{note.id},"after":#{nxt.to_json}}))))
        second["body"].as_s.should eq("afterwards")
        second["next"].raw.should be_nil
      end
    end

    it "511: limit caps a page, and the byte budget can cut it shorter" do
      with_tools do |tools, notes|
        body = (0...600).map { |i| "Line #{i}: #{"prose " * 16}" }.join('\n')
        note = notes.create(nil, "Long", body: body)

        # Asked for 5, gets 5: the cap is honoured when the budget is
        # not the binding constraint.
        small = JSON.parse(tools.call("burl_note_read",
          args(%({"id":#{note.id},"limit":5}))))
        small["blocks"].as_a.size.should eq(5)

        # Asked for all 600, gets fewer: `limit` means AT MOST here as
        # it does everywhere else in this server, and the budget is what
        # actually bounds a page.
        asked_all = JSON.parse(tools.call("burl_note_read",
          args(%({"id":#{note.id},"limit":600}))))
        asked_all["blocks"].as_a.size.should be < 600
        asked_all["next"].raw.should_not be_nil
      end
    end

    it "511: returns the line ids alone by default, which is what a write needs" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Log", body: "alpha\nbeta\ngamma")
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))

        ids = read["blocks"].as_a.map(&.as_s)
        ids.size.should eq(3)
        ids.each { |id| id.should match(/\A[0-9a-f]{32}\z/) }

        # The property the default rests on: the ids line up with the
        # body split on newlines, because that split is how the note is
        # stored. A caller zips them and needs no text.
        read["body"].as_s.split('\n').size.should eq(ids.size)

        # And they really are addresses -- the write half works from
        # this read alone, which is the whole claim of the default.
        JSON.parse(tools.call("burl_note_set_line",
          args(%({"id":#{note.id},"stable_id":#{ids[1].to_json},"text":"beta edited","base":#{read["hash"].as_s.to_json}}))))
        notes.find(note.id).not_nil!.body.should eq("alpha\nbeta edited\ngamma")
      end
    end

    it "511: full repeats each line's text, and false leaves the field out" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Log", body: "alpha\nbeta")

        full = JSON.parse(tools.call("burl_note_read",
          args(%({"id":#{note.id},"blocks":"full"}))))["blocks"].as_a
        full.map(&.["text"].as_s).should eq(["alpha", "beta"])
        full.map(&.["stable_id"].as_s).each { |id| id.should match(/\A[0-9a-f]{32}\z/) }

        # Null rather than absent: a key that comes and goes makes "you
        # asked me not to" and "this build has no blocks" one
        # observation.
        none = JSON.parse(tools.call("burl_note_read",
          args(%({"id":#{note.id},"blocks":false}))))
        none.as_h.has_key?("blocks").should be_true
        none["blocks"].raw.should be_nil
        # The body is still there -- `false` thins the repetition, not
        # the note.
        none["body"].as_s.should eq("alpha\nbeta")
      end
    end

    it "511: each projection is smaller than the one above it, measured" do
      with_tools do |tools, notes|
        # Forty lines of realistic prose rather than three words: the
        # claim is about the ratio between a body and its repetition,
        # and three-character lines make the id scaffolding dominate in
        # a way no real note does.
        body = (0...40).map { |i| "Line #{i}: a sentence of ordinary prose about the note." }.join('\n')
        note = notes.create(nil, "Long", body: body)

        full = tools.call("burl_note_read", args(%({"id":#{note.id},"blocks":"full"}))).bytesize
        ids = tools.call("burl_note_read", args(%({"id":#{note.id}}))).bytesize
        none = tools.call("burl_note_read", args(%({"id":#{note.id},"blocks":false}))).bytesize

        ids.should be < full
        none.should be < ids
        # The default is the one that has to earn its place: it must be
        # nearer the body than to a second copy of it.
        (ids - none).should be < (full - ids)
      end
    end

    it "511: refuses a projection it does not know rather than choosing the nearest" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Log", body: "alpha")
        # `true` and `"text"` are both things a caller could plausibly
        # mean, which is exactly why neither is guessed (ADR-0039 at
        # argument level).
        [%("text"), "true", "0"].each do |bad|
          expect_raises(Burl::MCP::Tools::ToolFailure, /blocks must be/) do
            tools.call("burl_note_read", args(%({"id":#{note.id},"blocks":#{bad}})))
          end
        end
      end
    end

    it "511: says in its own description that ids are enough to write with" do
      # The sentence a caller reads before it ever sees a payload. If
      # this goes, the next model asks for "full" on every read and the
      # default buys nothing.
      read = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_note_read" }.not_nil!
      read.description.should contain("Ids alone are enough to write a line")
      read.description.should contain("zip blocks with body's lines")
      JSON.parse(read.input_schema)["properties"]["blocks"]["enum"].as_a
        .map(&.to_s).should eq(["full", "ids", "false"])
    end

    describe "replacing one line" do
      it "changes the named line, and leaves every other line's text and identity alone" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: "alpha\nbeta\ngamma")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          before = read["blocks"].as_a.map(&.as_s)

          tools.call("burl_note_set_line", args(
            %({"id":#{note.id},"stable_id":#{before[1].to_json},"text":"BETA","base":#{read["hash"].as_s.to_json}})))

          notes.find(note.id).not_nil!.body.should eq("alpha\nBETA\ngamma")

          after = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          after["blocks"].as_a.map(&.as_s).should eq(before)
        end
      end

      it "merges: a line somebody else changed since the base survives this edit" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: "alpha\nbeta\ngamma")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s
          target = read["blocks"].as_a[0].as_s

          # Somebody else — the owner's app, another assistant — changes
          # a different line, durably, after this caller's read.
          notes.set_body(note.id, "alpha\nbeta\nGAMMA")

          result = JSON.parse(tools.call("burl_note_set_line", args(
            %({"id":#{note.id},"stable_id":#{target.to_json},"text":"ALPHA","base":#{base.to_json}}))))

          # Both edits are in the note. That is the whole reason this
          # takes a `base` rather than writing the line straight through.
          notes.find(note.id).not_nil!.body.should eq("ALPHA\nbeta\nGAMMA")
          result["merge"]["diverged"].should be_true
          result["merge"]["conflicts"].should eq(0)
        end
      end

      it "refuses a stable_id this note does not carry, rather than guessing which line was meant" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: "alpha")
          other = notes.create(nil, "Other", body: "elsewhere")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          stranger = JSON.parse(tools.call("burl_note_read",
            args(%({"id":#{other.id}}))))["blocks"].as_a[0].as_s

          # Ids are globally unique, so one from another note's read
          # arrives here looking perfectly well-formed, and the refusal
          # names the note it came from (plan 2270, MCP-SHAPES-2 B).
          expect_raises(Burl::MCP::Tools::ToolFailure, /belongs to note #{other.id} \("Other"\), not note #{note.id}/) do
            tools.call("burl_note_set_line", args(
              %({"id":#{note.id},"stable_id":#{stranger.to_json},"text":"x","base":#{read["hash"].as_s.to_json}})))
          end

          notes.find(note.id).not_nil!.body.should eq("alpha")
        end
      end

      it "refuses a newline in text, and refuses neither or both of base and force" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: "alpha")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s
          target = read["blocks"].as_a[0].as_s

          expect_raises(Burl::MCP::Tools::ToolFailure, /must be one line/) do
            tools.call("burl_note_set_line", args(
              %({"id":#{note.id},"stable_id":#{target.to_json},"text":#{"a\nb".to_json},"base":#{base.to_json}})))
          end

          expect_raises(Burl::MCP::Tools::ToolFailure, /needs either base/) do
            tools.call("burl_note_set_line", args(
              %({"id":#{note.id},"stable_id":#{target.to_json},"text":"x"})))
          end

          expect_raises(Burl::MCP::Tools::ToolFailure, /not both/) do
            tools.call("burl_note_set_line", args(
              %({"id":#{note.id},"stable_id":#{target.to_json},"text":"x","base":#{base.to_json},"force":true})))
          end

          notes.find(note.id).not_nil!.body.should eq("alpha")
        end
      end

      # #511's acceptance criterion, and the only example here that is
      # about bytes rather than behaviour. Stated against the same edit
      # expressed as a whole-body write, so it measures the difference
      # this tool exists to make rather than a number that depends on
      # how long the fixture happens to be.
      it "costs a fraction of the same edit sent as a whole body" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Long", body: (1..200).map { |i| "line #{i}" }.join("\n"))
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s
          target = read["blocks"].as_a[7].as_s

          line_args = %({"id":#{note.id},"stable_id":#{target.to_json},"text":"line eight","base":#{base.to_json}})
          answer = tools.call("burl_note_set_line", args(line_args))

          body = (1..200).map { |i| i == 8 ? "line eight" : "line #{i}" }.join("\n")
          body_args = %({"id":#{note.id},"body":#{body.to_json},"force":true})

          line_args.bytesize.should be < (body_args.bytesize // 10)
          answer.bytesize.should be < 1024
        end
      end
    end

    # Plan 409, slice 1. The fixture is the plan's: a 200-line note, three
    # lines after line 120.
    describe "inserting lines" do
      long = (1..200).map { |i| "line #{i}" }.join("\n")
      three = %w(new-a new-b new-c)
      with_three = ->(body : String) do
        rows = body.split('\n')
        at = rows.index("line 120").not_nil!
        (rows[0..at] + three + rows[(at + 1)..]).join("\n")
      end

      it "adds exactly those lines after the named one, and the request carries only them (AC 1)" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Long", body: long)
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          before = read["blocks"].as_a.map(&.as_s)

          call = %({"id":#{note.id},"after":#{before[119].to_json},"lines":#{three.to_json},"base":#{read["hash"].as_s.to_json}})
          result = JSON.parse(tools.call("burl_note_insert_lines", args(call)))

          notes.find(note.id).not_nil!.body.should eq(with_three.call(long))
          result["merge"]["diverged"].should be_false
          # Every line that was there keeps its identity, in order, with
          # three new ones after line 120.
          after = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))["blocks"].as_a.map(&.as_s)
          (after[0..119] + after[123..]).should eq(before)
          (after[120..122] & before).should be_empty
          call.bytesize.should be < 400
          call.bytesize.should be < (long.bytesize // 10)
        end
      end

      it "keeps a concurrent edit to another line, and the inserted lines (AC 2)" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Long", body: long)
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          anchor = read["blocks"].as_a[119].as_s

          # The owner types on line 50 between the read and the insert.
          typed = long.sub("line 50\n", "line 50, typed\n")
          notes.set_body(note.id, typed)

          result = JSON.parse(tools.call("burl_note_insert_lines", args(
            %({"id":#{note.id},"after":#{anchor.to_json},"lines":#{three.to_json},"base":#{read["hash"].as_s.to_json}}))))

          notes.find(note.id).not_nil!.body.should eq(with_three.call(typed))
          result["merge"]["diverged"].should be_true
          result["merge"]["conflicts"].should eq(0)
        end
      end

      it "refuses an anchor deleted since the read, naming it, and writes nothing (AC 3)" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Long", body: long)
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          anchor = read["blocks"].as_a[119].as_s
          gone = long.sub("line 120\n", "")
          notes.set_body(note.id, gone)

          # Both ways of writing: the merge would otherwise put the lines
          # where the anchor was, and force would otherwise not look.
          [%("base":#{read["hash"].as_s.to_json}), %("force":true)].each do |mode|
            message = expect_raises(Burl::MCP::Tools::ToolFailure, /not in this note now/) do
              tools.call("burl_note_insert_lines", args(
                %({"id":#{note.id},"after":#{anchor.to_json},"lines":#{three.to_json},#{mode}})))
            end.message.not_nil!
            message.should contain(anchor)
          end

          notes.find(note.id).not_nil!.body.should eq(gone)
        end
      end

      # The same refusal when the deletion lands after the tool has built
      # its lines and before its write: the check is the write
      # transaction's, not a read ahead of it (burl-ff, 2026-10-14).
      it "refuses an anchor deleted between building the insert and writing it, under base and force" do
        with_test_db do |db|
          notes = PeerBeforeLineWrite.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Doc", body: "alpha\nbeta\ngamma")
          gone = "alpha\ngamma"

          [true, false].each do |forced|
            notes.set_body(note.id, "alpha\nbeta\ngamma")
            read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
            anchor = read["blocks"].as_a[1].as_s
            mode = forced ? %("force":true) : %("base":#{read["hash"].as_s.to_json})
            fired = false
            notes.peer_before_write do
              notes.set_body(note.id, gone)
              fired = true
            end

            message = expect_raises(Burl::MCP::Tools::ToolFailure, /not in this note now/) do
              tools.call("burl_note_insert_lines", args(
                %({"id":#{note.id},"after":#{anchor.to_json},"lines":["NEW"],#{mode}})))
            end.message.not_nil!
            fired.should be_true
            message.should contain(anchor)
            notes.find(note.id).not_nil!.body.should eq(gone)
          end
        end
      end

      it "replaces an empty note's one empty line rather than leaving it below" do
        with_tools do |tools, notes|
          [%("force":true), nil].each do |mode|
            note = notes.create(nil, "Empty", body: "")
            read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
            m = mode || %("base":#{read["hash"].as_s.to_json})
            tools.call("burl_note_insert_lines", args(%({"id":#{note.id},"lines":["x","y"],#{m}})))
            notes.find(note.id).not_nil!.body.should eq("x\ny")

            other = notes.create(nil, "Empty too", body: "")
            read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{other.id}}))))
            floor = read["blocks"].as_a[0].as_s
            m = mode || %("base":#{read["hash"].as_s.to_json})
            tools.call("burl_note_insert_lines", args(%({"id":#{other.id},"after":#{floor.to_json},"lines":["x"],#{m}})))
            notes.find(other.id).not_nil!.body.should eq("x")
          end
        end
      end

      it "inserts at the top when after is omitted, and under force" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: "alpha\nbeta")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          tools.call("burl_note_insert_lines", args(
            %({"id":#{note.id},"lines":["top"],"base":#{read["hash"].as_s.to_json}})))
          notes.find(note.id).not_nil!.body.should eq("top\nalpha\nbeta")

          last = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))["blocks"].as_a[2].as_s
          tools.call("burl_note_insert_lines", args(
            %({"id":#{note.id},"after":#{last.to_json},"lines":["end", ""],"force":true})))
          notes.find(note.id).not_nil!.body.should eq("top\nalpha\nbeta\nend\n")
        end
      end

      it "refuses no lines, a newline in one, a stranger's id, an id newer than the base, and neither or both of base and force" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: "alpha\nbeta")
          other = notes.create(nil, "Other", body: "elsewhere")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s.to_json
          anchor = read["blocks"].as_a[0].as_s.to_json
          stranger = JSON.parse(tools.call("burl_note_read", args(%({"id":#{other.id}}))))["blocks"].as_a[0].as_s.to_json

          {
            %({"id":#{note.id},"after":#{anchor},"lines":[],"base":#{base}})                 => /nothing to insert/,
            %({"id":#{note.id},"after":#{anchor},"lines":["a\\nb"],"base":#{base}})          => /must be one line/,
            %({"id":#{note.id},"after":#{stranger},"lines":["x"],"base":#{base}})            => /not a line of the version you read/,
            %({"id":#{note.id},"after":#{anchor},"lines":["x"]})                             => /needs either base/,
            %({"id":#{note.id},"after":#{anchor},"lines":["x"],"base":#{base},"force":true}) => /not both/,
          }.each do |call, refusal|
            expect_raises(Burl::MCP::Tools::ToolFailure, refusal) { tools.call("burl_note_insert_lines", args(call)) }
          end
          notes.find(note.id).not_nil!.body.should eq("alpha\nbeta")

          # A line added after the read has an id the read's version
          # never held; sent with that older base it names no line of it.
          tools.call("burl_note_append", args(%({"id":#{note.id},"text":"gamma"})))
          newer = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))["blocks"].as_a.last.as_s
          expect_raises(Burl::MCP::Tools::ToolFailure, /not a line of the version you read/) do
            tools.call("burl_note_insert_lines", args(
              %({"id":#{note.id},"after":#{newer.to_json},"lines":["x"],"base":#{base}})))
          end
          notes.find(note.id).not_nil!.body.should eq("alpha\nbeta\n\ngamma")
        end
      end
    end

    # Plan 409, slice 2.
    describe "replacing a run of lines" do
      doc = ["# Title", "", "one", "two", "three", "four", "five", "", "## Section", "s1", "s2", "", "## Next", "n1"]

      it "replaces a five-line paragraph with two, carrying only the new text, and leaves the rest alone" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: doc.join("\n"))
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          before = read["blocks"].as_a.map(&.as_s)

          call = %({"id":#{note.id},"from":#{before[2].to_json},"to":#{before[6].to_json},"lines":["first","second"],"base":#{read["hash"].as_s.to_json}})
          result = JSON.parse(tools.call("burl_note_replace_lines", args(call)))

          notes.find(note.id).not_nil!.body.should eq((doc[0..1] + %w(first second) + doc[7..]).join("\n"))
          result["merge"]["diverged"].should be_false
          after = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))["blocks"].as_a.map(&.as_s)
          (after[0..1] + after[4..]).should eq(before[0..1] + before[7..])
          call.bytesize.should be < 300
        end
      end

      it "deletes a heading's section when sent no lines" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: doc.join("\n"))
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          ids = read["blocks"].as_a.map(&.as_s)

          tools.call("burl_note_replace_lines", args(
            %({"id":#{note.id},"from":#{ids[8].to_json},"to":#{ids[11].to_json},"lines":[],"base":#{read["hash"].as_s.to_json}})))

          notes.find(note.id).not_nil!.body.should eq((doc[0..7] + doc[12..]).join("\n"))
        end
      end

      it "keeps a concurrent edit outside the run, and one inside it beside the replacement" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: doc.join("\n"))
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          ids = read["blocks"].as_a.map(&.as_s)

          # Somebody edits "n1" (outside the run) and "three" (inside it).
          edited = doc.map { |line| line == "n1" ? "n1 edited" : (line == "three" ? "three edited" : line) }
          notes.set_body(note.id, edited.join("\n"))

          result = JSON.parse(tools.call("burl_note_replace_lines", args(
            %({"id":#{note.id},"from":#{ids[2].to_json},"to":#{ids[6].to_json},"lines":["first","second"],"base":#{read["hash"].as_s.to_json}}))))

          # Deletion loses to edit: the edited line in the run outlives
          # the run, and the line outside it is simply kept.
          body = notes.find(note.id).not_nil!.body.split('\n')
          body.should contain("n1 edited")
          body.should contain("three edited")
          (body - ["three edited"]).should eq(doc[0..1] + %w(first second) + doc[7..12] + ["n1 edited"])
          result["merge"]["diverged"].should be_true
        end
      end

      # burl-ff's X3: under force there is no read version, so a line
      # that is gone is named as gone, not as missing from a read.
      it "refuses a from deleted since the read under force as not in the note now" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: "alpha\nbeta\ngamma")
          ids = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))["blocks"].as_a.map(&.as_s)
          notes.set_body(note.id, "beta\ngamma")

          message = expect_raises(Burl::MCP::Tools::ToolFailure, /not in this note now/) do
            tools.call("burl_note_replace_lines", args(
              %({"id":#{note.id},"from":#{ids[0].to_json},"to":#{ids[1].to_json},"lines":["x"],"force":true})))
          end.message.not_nil!
          message.should_not contain("version you read")
          notes.find(note.id).not_nil!.body.should eq("beta\ngamma")
        end
      end

      it "replaces one line when from and to are the same, and refuses to before from" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Doc", body: "alpha\nbeta\ngamma")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          ids = read["blocks"].as_a.map(&.as_s)
          base = read["hash"].as_s.to_json

          expect_raises(Burl::MCP::Tools::ToolFailure, /comes before from/) do
            tools.call("burl_note_replace_lines", args(
              %({"id":#{note.id},"from":#{ids[2].to_json},"to":#{ids[0].to_json},"lines":["x"],"base":#{base}})))
          end
          expect_raises(Burl::MCP::Tools::ToolFailure, /not a line of the version you read/) do
            tools.call("burl_note_replace_lines", args(
              %({"id":#{note.id},"from":"deadbeef","to":#{ids[0].to_json},"lines":["x"],"base":#{base}})))
          end
          notes.find(note.id).not_nil!.body.should eq("alpha\nbeta\ngamma")

          tools.call("burl_note_replace_lines", args(
            %({"id":#{note.id},"from":#{ids[1].to_json},"to":#{ids[1].to_json},"lines":["B1","B2"],"base":#{base}})))
          notes.find(note.id).not_nil!.body.should eq("alpha\nB1\nB2\ngamma")
        end
      end
    end

    it "creates a note whose body links resolve immediately" do
      with_tools do |tools, notes|
        target = notes.create(nil, "Target")
        created = JSON.parse(tools.call("burl_note_create",
          args(%({"title":"Source","body":"go to [[Target]]"}))))
        notes.backlinks(target.id).map(&.title).should eq(["Source"])
        created["format"].should eq("markdown")
      end
    end

    it "appends with exactly one blank line, and does not drift on repeat" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Log", body: "first")
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"second"})))
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"third"})))
        # A single `\n` would be a markdown soft break, gluing the new
        # paragraph onto the last sentence of the old one; absorbing the
        # existing trailing newlines is what stops the gap widening on
        # every append.
        notes.find(note.id).not_nil!.body.should eq("first\n\nsecond\n\nthird")
      end
    end

    it "appends to an empty note without a leading blank line" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Empty")
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"first"})))
        notes.find(note.id).not_nil!.body.should eq("first")
      end
    end

    it "appends without re-minting the identity of a line above it" do
      # Ticket #315. This tool used to be a whole-body rewrite, and
      # `Blocks#replace_all` re-mints the `stable_id` of every line whose
      # text moved index -- which for an append is none of them, but only
      # because nothing else was writing. The property worth asserting is
      # the stronger one it has now: an append reads and writes the tail
      # and nothing else, so there is no read for a second writer to make
      # stale.
      with_tools do |tools, notes|
        note = notes.create(nil, "Log", body: "one\ntwo")
        before = notes.blocks.of(note.id).map(&.stable_id)

        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"three"})))

        notes.blocks.of(note.id).map(&.stable_id)[0, before.size].should eq(before)
        notes.find(note.id).not_nil!.body.should eq("one\ntwo\n\nthree")
      end
    end

    it "tells the caller to try again when another writer holds the file" do
      with_short_busy_timeout do
        # Ticket #315. What reached the model before was `database is
        # locked` -- a SQLite string, which says nothing about whether
        # anything was written and nothing about what to do. Both halves of
        # the replacement matter, and "nothing changed" is the one that
        # makes calling again safe rather than a way to append twice.
        with_tools do |tools, notes, db|
          note = notes.create(nil, "Log", body: "one")
          failure = nil.as(Exception?)
          holding_the_write_lock(db.path) do
            begin
              tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
            rescue ex
              failure = ex
            end
          end

          failure.should be_a(Burl::MCP::Tools::ToolFailure)
          failure.try(&.message).should eq(Burl::MCP::Tools::RETRY_ADVICE)
          failure.try(&.message).to_s.should contain("Nothing changed")
          notes.find(note.id).not_nil!.body.should eq("one")

          tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
          notes.find(note.id).not_nil!.body.should eq("one\n\ntwo")
        end
      end
    end

    # The opposite of the example above. After the notebook is replaced on
    # disk and the pool's connection is gone, its next connection would
    # open the replacement (crystal-db opens by path). The held-key step
    # refuses it and marks the notebook replaced, and every write is
    # refused before it commits (plan 285, A1). The answer says nothing
    # was written and not to retry: calling again can never work until the
    # server restarts. A write that committed before the replacement is "a
    # notebook replaced on disk, seen by a tool call".
    it "refuses a write once the file was replaced, saying nothing was written and not to retry" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Log", body: "one")
        db.save
        replacement = "#{db.path}.replacement.burl"
        # A copy, so the note exists in the file a write would reach.
        File.copy(db.path, replacement)
        File.rename(replacement, db.path)
        db.db.close
        # The setup, controlled: the reconnect is refused, so this is
        # about a replaced notebook and not one that still saves.
        expect_raises(Burl::ReplacedRefused) { db.db.scalar("SELECT 1") }

        failure = nil.as(Exception?)
        begin
          tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
        rescue ex
          failure = ex
        end

        failure.should be_a(Burl::MCP::Tools::ToolFailure)
        failure.try(&.message).should eq(Burl::MCP::Tools::REPLACED_BEFORE_WRITE_ADVICE)
        failure.try(&.message).to_s.should contain("Do not retry")
        # Read off the file, since this handle can no longer read at all.
        reader = Burl::Database.open_reader(db.path, checkpoint_on_close: false)
        begin
          Burl::Notes.new(reader.db).find(note.id).not_nil!.body.should eq("one")
        ensure
          reader.close
        end
      end
    end

    it "keeps a richtext note's spans indexing text that is still there" do
      # Ticket #299. `richtext` is in `Note::FORMATS` and both
      # `burl_note_create` and `burl_note_set_format` accept it, so this
      # is reachable from this side alone -- and the usual way a note
      # gets spans in the first place is the owner's app, which is
      # exactly the two-writer situation ADR-0015 is about.
      with_tools do |tools, notes|
        note = notes.create(nil, "Styled", body: "alpha beta", format: "richtext")
        notes.set_rich_spans(note.id, %([{"from":6,"to":10,"bold":true}]))

        tools.call("burl_note_set_body", args(%({"id":#{note.id},"body":"beta","force":true})))

        # A forced body no longer replaces a line with text (plan 284
        # slice 1), so "alpha beta" stays and the run still indexes the
        # text that is there. This site's remap is exercised by the next
        # example, where a forced write adds text before the run.
        notes.find(note.id).not_nil!.body.should eq("alpha beta")
        notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":6,"to":10,"bold":true}]))
        notes.merkle.consistent?.should be_true
        # ...and an append only ever adds at the end, so the same run
        # stays exactly where it is. Asserted rather than assumed: the
        # tool is safe here by construction, and nothing said so.
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"gamma"})))
        notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":6,"to":10,"bold":true}]))
      end
    end

    # Ticket #297. `burl_note_set_body` was last-writer-wins: a body
    # computed from a stale read replaced everything written since,
    # completely and durably, with nothing corrupt anywhere. The WAL and
    # the `flock` are for a different failure and did not touch this one.
    #
    # These drive the tool rather than `Notes#merge_body` because the
    # protocol half is most of what #297 decided: which string is the
    # base, that a read reports it, and that a base the store has lost is
    # a refusal rather than a silent downgrade.
    describe "merging a whole-body write" do
      # The observed case, in miniature: several writers appending to one
      # note while somebody needs a line removed from it.
      it "keeps a concurrent line and the caller's removal both" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha\nbeta\ngamma")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          # Somebody else appends -- the owner's app, another assistant,
          # `burl` in a terminal. Their write is complete and durable.
          notes.set_body(note.id, "alpha\nbeta\ngamma\ndelta")

          # ...and the caller, holding the three lines it read, removes
          # one of them and says which version it edited.
          result = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha"}, {2, "gamma"}])},"base":#{base.to_json}}))))

          notes.find(note.id).not_nil!.body.should eq("alpha\ngamma\ndelta")
          # The reporting half: the note spells a line this body did not,
          # so the caller must not trust its own text. Since #511 the
          # answer *says* that rather than carrying the merged body --
          # the text is one `burl_note_read` away, and `diverged` on the
          # next line is what sends a caller to fetch it.
          #
          # This example used to assert the returned body right here,
          # under a comment saying that without it a merged write and a
          # clean one were indistinguishable to the caller. **That was
          # false where it stood**: `diverged` is asserted on the very
          # next line and is exactly the signal that distinguishes them.
          # The body was a convenience on top of it, and #511 measured
          # what the convenience cost -- on a note large enough, the
          # whole answer is refused by the client and the caller learns
          # nothing at all, `diverged` included.
          result["merge"]["diverged"].should be_true
          result["merge"]["conflicts"].should eq(0)
          result["merge"]["base"].should eq(base)
        end
      end

      it "leaves the owner's line alone and queues this write's version when the two edits collide" do
        with_tools do |tools, notes, db|
          note = notes.create(nil, "Line", body: "alpha")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          notes.set_body(note.id, "alpha two")
          result = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha one"}])},"base":#{base.to_json}}))))

          # Ticket #338. This example used to assert
          # `"alpha one\nalpha two"` -- both lines, the caller's on top
          # -- and the assertion was right about the code and wrong
          # about the product: the doubling was silent, permanent, and
          # decided *against* the person at the screen, who got an extra
          # line they did not write and no way to be rid of it.
          #
          # The body now holds only what the owner last saved. This
          # write's version is not lost, it is queued against that
          # block for them to answer, and this side is told so in as
          # many words rather than being left to infer it from a count.
          notes.find(note.id).not_nil!.body.should eq("alpha two")
          result["merge"]["conflicts"].should eq(1)
          result["merge"]["diverged"].should be_true
          result["merge"]["awaiting_resolution"].should be_true

          # It also still proves the successor map found the foreign
          # edit -- `Notes#set_body` re-mints a line's id in the same
          # slot, and the base blocks a hash reconstructs have no
          # ordinals of their own to match it by. The queued row is
          # anchored to the *live* id, which is the re-minted one.
          queued = Burl::WriteConflicts.pending(db)
          queued.size.should eq(1)
          queued[0].mine_text.should eq("alpha two")
          queued[0].theirs_text.should eq("alpha one")
          queued[0].base_text.should eq("alpha")
        end
      end

      it "composes two edits to one line that do not overlap" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Line", body: "the task")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          notes.set_body(note.id, "the task +tag")
          tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "a task"}])},"base":#{base.to_json}})))

          # `Diff3` inside one block, which is the granularity it was
          # scoped to: the two edits claim disjoint character ranges of
          # the base, so neither is a conflict and neither is dropped.
          notes.find(note.id).not_nil!.body.should eq("a task +tag")
        end
      end

      it "does not overwrite when force is given: a line it drops stays, and the merge says so" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha\nbeta")
          notes.set_body(note.id, "alpha\nbeta\ngamma")

          result = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"body":#{"alpha\nbeta".to_json},"force":true}))))

          # Until plan 284 slice 1 this was the unconditional overwrite and
          # "gamma" was gone. A person's line is kept now (Paul, 2026-11-22),
          # and the answer says the note spells more than was sent. `base`
          # is null: nothing was read.
          notes.find(note.id).not_nil!.body.should eq("alpha\nbeta\ngamma")
          result["merge"]["diverged"].as_bool.should be_true
          result["merge"]["base"].raw.should be_nil
        end
      end

      # #548, and the rule Paul chose over the two options that were
      # priced first: **if a base is passed, lines is required.**
      #
      # `#merge_body` assigns a stable id to each of the caller's lines
      # by position against the base, so its premise is "line i of this
      # body is base's block i" -- true only when the base is the exact
      # version the body came from. `#blocks_at` accepts any *real*
      # older version of the note by design, so a caller reusing the
      # hash from a read it has already written against shifts every
      # identity after the first difference, and the three-way merge
      # then does its correct work on the wrong lines: a duplicated
      # line, `conflicts: 0`, and in the owner-also-edited variant a
      # #338 gutter mark showing the owner their own line back as this
      # caller's proposal.
      #
      # **The fix removes the path rather than guarding it.** The two
      # alternatives both failed on the same axis and this is where that
      # is recorded, because neither leaves a trace in the code: a
      # block-count refusal fires where it has no standing -- on every
      # ordinary append, and in `merge_buffer` on every concurrent
      # foreign insert including the editor's own flush -- and still
      # cannot see a same-count stale base. A per-process memory of the
      # newest hash handed out is one writer's private view of a shared
      # file, which is Paul's objection and it is about the model rather
      # than the cost.
      it "refuses body with base, and says which argument to send instead" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha\nbeta")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          message = expect_raises(Burl::MCP::Tools::ToolFailure) do
            tools.call("burl_note_set_body",
              args(%({"id":#{note.id},"body":#{"alpha\nBETA".to_json},"base":#{base.to_json}})))
          end.message.to_s

          # The refusal is the feature: this is a visible break for a
          # client that worked yesterday, and what makes that acceptable
          # is that the next step is obvious from the message alone.
          # Asserted rather than described, because a message nobody
          # reads back is a message that rots.
          message.should contain("NOT applied")
          message.should contain("lines")
          message.should contain("burl_note_read")
          message.should contain("stable_id")
          # **The distinguishing pair, and both halves are needed.**
          #
          # The four assertions above all survive a wording that says
          # `burl_note_read` returns blocks as `{stable_id, text}` --
          # which is what this message said until a `burl-shape` failure
          # put it on screen, and which is **false**:
          # `Shared#block_projection` defaults to `BlockProjection::Ids`,
          # so `blocks` is a list of bare id strings, and the object
          # form arrives only under `"blocks":"full"`. An assertion that
          # cannot tell the corrected wording from the wrong one is not
          # asserting the thing that matters.
          #
          # **The positive half proves the new text is there; the
          # negative half proves the old text is gone.** Without the
          # second, an edit that appends the correction above the old
          # claim passes while the message still says both.
          #
          # And this message states a fact about *another method*, which
          # makes it a comment about the world in the sense this project
          # means: **if the default projection ever changes, this example
          # is what has to go red.**
          message.should contain("pair the ids")
          message.should_not contain("{stable_id, text}")

          # And nothing was written on the way to the refusal.
          notes.find(note.id).not_nil!.body.should eq("alpha\nbeta")
        end
      end

      # The other half of the same rule, and the reason the refusal is
      # not a blunt instrument: the supported shape still merges, and it
      # merges a *same-count* edit -- the case no block-count predicate
      # could ever have distinguished from a correct one.
      it "still merges a base-relative write that carries lines" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha\nbeta\ngamma")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          # A concurrent writer, so this is a real merge rather than a
          # write with nothing to merge against.
          notes.set_body(note.id, "alpha\nbeta\ngamma\ndelta")

          result = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha"}, {1, "BETA"}, {2, "gamma"}])},"base":#{base.to_json}}))))

          notes.find(note.id).not_nil!.body.should eq("alpha\nBETA\ngamma\ndelta")
          result["merge"]["diverged"].should be_true
          result["merge"]["conflicts"].should eq(0)
        end
      end

      # **The no-standing case, and it is the one a test suite built
      # around the two above would never write.**
      #
      # A guard has two failure modes -- not firing when it should, and
      # firing where it has no standing -- and every example before this
      # one is built around the first. The block-count predicate this
      # replaced would have failed *here*: it refuses an ordinary append
      # against a correct base, and at `merge_buffer` it would refuse a
      # concurrent foreign insert at the editor's own flush.
      #
      # So: the paths that pass no caller-supplied base, and an append,
      # and a concurrent foreign write. **Correct behaviour is silence**,
      # and silence is what a guard firing out of turn would break
      # without any of the assertions above noticing.
      it "fires on nothing else: an append, a foreign write, and a base-free path" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          # 1. An append against a correct base -- a line count that
          #    differs from the base by construction, which is exactly
          #    what a count predicate would have refused.
          JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha"}, {nil, "beta"}])},"base":#{base.to_json}}))))
          notes.find(note.id).not_nil!.body.should eq("alpha\nbeta")

          # 2. A concurrent foreign insert between read and write, with
          #    a correct base. This is the case `merge_buffer` exists
          #    for (#270) and the case a base-vs-current count predicate
          #    would have refused at every caller.
          second = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          notes.set_body(note.id, "alpha\nbeta\nforeign")
          JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(second, [{0, "ALPHA"}, {1, "beta"}])},"base":#{second["hash"].as_s.to_json}}))))
          notes.find(note.id).not_nil!.body.should eq("ALPHA\nbeta\nforeign")

          # 3. A body with no base at all: it raises nothing of #548's and
          #    it keeps the text there (plan 284 slice 1), so a forced
          #    "replaced" over three lines leaves them.
          tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"body":"replaced","force":true})))
          notes.find(note.id).not_nil!.body.should eq("ALPHA\nbeta\nforeign")

          # 4. And the task tools, whose base is their own read inside
          #    one transaction (`find_with_hash`) and never a caller's
          #    string. They still reach `Notes#merge_body`, which is why
          #    it was not retired.
          task = notes.create(nil, "Tasks", body: "(A) one", format: "todotxt")
          tools.call("burl_task_complete", args(%({"note_id":#{task.id},"line":0})))
          notes.find(task.id).not_nil!.body.should contain("x ")
        end
      end

      it "refuses a write with neither base nor force, and refuses both together" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha")

          expect_raises(Burl::MCP::Tools::ToolFailure, /needs either base.*or force/) do
            tools.call("burl_note_set_body", args(%({"id":#{note.id},"body":"beta"})))
          end
          notes.find(note.id).not_nil!.body.should eq("alpha")

          base = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))["hash"].as_s
          expect_raises(Burl::MCP::Tools::ToolFailure, /exactly one of base or force/) do
            tools.call("burl_note_set_body",
              args(%({"id":#{note.id},"body":"beta","base":#{base.to_json},"force":true})))
          end
          notes.find(note.id).not_nil!.body.should eq("alpha")
        end
      end

      it "refuses a base the object store no longer holds" do
        with_tools do |tools, notes, db|
          note = notes.create(nil, "Log", body: "alpha")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          notes.set_body(note.id, "beta")
          # `Database#compact!`, in the two calls that matter here and
          # in its order: retire the roots that pinned the superseded
          # tree, then free what nothing reaches. Every root publish
          # names a checkpoint (ADR-0026), so `#gc!` on its own would
          # find the base still pinned and free nothing.
          notes.merkle.prune_checkpoints!(0, 0, 0)
          release_note_log!(db)
          notes.merkle.gc!

          # A refusal, never a quiet fall back to the unmerged write. A
          # guarantee that holds only usually is worse than none, because
          # callers stop checking -- so the message has to say what to do
          # next, the way the other refusals here do.
          expect_raises(Burl::MCP::Tools::ToolFailure, /burl_note_read/) do
            tools.call("burl_note_set_body",
              args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "gamma"}])},"base":#{base.to_json}})))
          end
          # ...and the write did not happen.
          notes.find(note.id).not_nil!.body.should eq("beta")
        end
      end

      it "refuses a base that is a version of a different note" do
        with_tools do |tools, notes|
          one = notes.create(nil, "One", body: "alpha")
          two = notes.create(nil, "Two", body: "beta")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{one.id}}))))
          other = JSON.parse(tools.call("burl_note_read", args(%({"id":#{two.id}}))))["hash"].as_s

          # Distinct from the refusal above on purpose: this is a caller
          # sending the wrong string, not a read that expired, and
          # "re-read and try again" would be the wrong advice.
          expect_raises(Burl::MCP::Tools::ToolFailure, /different note/) do
            tools.call("burl_note_set_body",
              args(%({"id":#{one.id},"lines":#{lines_arg(read, [{0, "gamma"}])},"base":#{other.to_json}})))
          end
          notes.find(one.id).not_nil!.body.should eq("alpha")
        end
      end

      it "refuses a base that is not shaped like a hash at all" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha")
          # Checked for shape before it is looked up: a truncated or
          # invented string would otherwise miss the store and be
          # reported as a collected version, sending the caller to
          # re-read a note when what it did was mangle the string.
          expect_raises(Burl::MCP::Tools::ToolFailure, /64 lower-case hex/) do
            tools.call("burl_note_set_body",
              args(%({"id":#{note.id},"body":"beta","base":"not-a-hash"})))
          end
        end
      end

      it "reports a hash a caller can hand straight back" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          read["hash"].as_s.should eq(notes.merkle.hash_of(note.id))

          # The round trip the whole protocol rests on, with no
          # concurrent writer at all: the hash a read gave is accepted as
          # a base, and the write it authorises is clean.
          result = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "beta"}])},"base":#{read["hash"].as_s.to_json}}))))
          result["merge"]["diverged"].should be_false
          # ...and the hash the *write* reports is the note as it now is,
          # so a caller can chain writes without reading again.
          result["hash"].as_s.should eq(notes.merkle.hash_of(note.id))
          result["hash"].should_not eq(read["hash"])
        end
      end

      # #554 (plan 280 slice 3, decided 2026-09-26: the remap goes in the
      # MCP tool layer). `merge_body` and `set_body` remapped a richtext
      # note's spans and the `lines` writers did not, and since #548 every
      # base-carrying MCP write of a richtext note goes through a `lines`
      # writer, so an assistant's edit moved a person's bold. The tools
      # now ask `Notes#set_body_lines` and `#merge_body_lines` for the
      # remap (`remap_spans: true`) inside the same write; the editor's
      # calls do not, because it keeps its spans itself
      # (`App#sync_rich_spans!`) and would have them moved twice.
      it "keeps a richtext note's spans in step across the merge too" do
        # #299's obligation is the write path's, not one tool's: routing
        # through `Notes#merge_body` must not be a way back to stranded
        # offsets.
        with_tools do |tools, notes|
          note = notes.create(nil, "Styled", body: "alpha beta", format: "richtext")
          notes.set_rich_spans(note.id, %([{"from":6,"to":10,"bold":true}]))
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          result = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "beta"}])},"base":#{base.to_json}}))))

          notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":0,"to":4,"bold":true}]))
          notes.merkle.consistent?.should be_true
          # One write: the hash it reports already holds the moved span.
          result["hash"].as_s.should eq(notes.merkle.hash_of(note.id))
        end
      end

      it "keeps a richtext note's spans in step through lines with no base, and through set_line" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Styled", body: "alpha beta\nsecond", format: "richtext")
          notes.set_rich_spans(note.id, %([{"from":6,"to":10,"bold":true}]))
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          # A forced write keeps the text a person has (plan 284 slice 1), so
          # the text it can add is a new line, and an empty line. A line
          # added above the run moves it by that line and its newline.
          tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{nil, "top"}, {0, "alpha beta"}, {1, "second"}])},"force":true})))
          notes.find(note.id).not_nil!.body.should eq("top\nalpha beta\nsecond")
          notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":10,"to":14,"bold":true}]))

          # set_line force lands only on an empty line, which takes the text.
          blank = notes.create(nil, "Styled2", body: "\nalpha beta", format: "richtext")
          notes.set_rich_spans(blank.id, %([{"from":7,"to":11,"bold":true}]))
          first = notes.blocks.of(blank.id).first.stable_id
          tools.call("burl_note_set_line",
            args(%({"id":#{blank.id},"stable_id":#{first.to_json},"text":"so","force":true})))
          notes.find(blank.id).not_nil!.body.should eq("so\nalpha beta")
          notes.find(blank.id).not_nil!.rich_spans.should eq(%([{"from":9,"to":13,"bold":true}]))
          notes.merkle.consistent?.should be_true
        end
      end

      # burl-support2's nit on 09bc9cf2: one example per MCP site that asks
      # for the remap and had none. insert_lines and replace_lines go
      # through shared.cr's `#edit_lines`, the task tools through
      # `#merge_task_lines`, and set_line with a base through writes.cr.
      it "keeps a richtext note's spans in step through burl_note_insert_lines with a base" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Styled", body: "alpha beta", format: "richtext")
          notes.set_rich_spans(note.id, %([{"from":6,"to":10,"bold":true}]))
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          tools.call("burl_note_insert_lines",
            args(%({"id":#{note.id},"lines":["zero"],"base":#{read["hash"].as_s.to_json}})))
          notes.find(note.id).not_nil!.body.should eq("zero\nalpha beta") # the fixture fired
          notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":11,"to":15,"bold":true}]))
        end
      end

      it "keeps a richtext note's spans in step through burl_note_insert_lines with force" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Styled", body: "alpha beta", format: "richtext")
          notes.set_rich_spans(note.id, %([{"from":6,"to":10,"bold":true}]))
          tools.call("burl_note_insert_lines", args(%({"id":#{note.id},"lines":["zero"],"force":true})))
          notes.find(note.id).not_nil!.body.should eq("zero\nalpha beta") # the fixture fired
          notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":11,"to":15,"bold":true}]))
        end
      end

      # The task tools' site (`#merge_task_lines`) asks for the remap too,
      # but no task tool reaches a richtext note: they refuse it by format,
      # and only a richtext note carries spans. So no span can move there,
      # and this pins why, rather than a remap that cannot run.
      it "never reaches a richtext note's spans through a task tool: the tool refuses the note" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Styled", body: "task one\ntask two", format: "richtext")
          notes.set_rich_spans(note.id, %([{"from":9,"to":17,"bold":true}]))
          expect_raises(Burl::MCP::Tools::ToolFailure, /has format "richtext", so it holds no tasks/) do
            tools.call("burl_task_delete", args(%({"note_id":#{note.id},"line":0})))
          end
          notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":9,"to":17,"bold":true}]))
        end
      end

      it "keeps a richtext note's spans in step through burl_note_set_line with a base" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Styled", body: "alpha beta", format: "richtext")
          notes.set_rich_spans(note.id, %([{"from":6,"to":10,"bold":true}]))
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          line = read["blocks"].as_a.first.as_s
          tools.call("burl_note_set_line",
            args(%({"id":#{note.id},"stable_id":#{line.to_json},"text":"so alpha beta","base":#{read["hash"].as_s.to_json}})))
          notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":9,"to":13,"bold":true}]))
        end
      end

      # The other half of the decision: the editor's path, which keeps its
      # own spans, gets no remap from these writers, so a flush does not
      # move them a second time.
      it "leaves the spans alone when the editor's merge writes the same lines" do
        with_tools do |_tools, notes|
          note = notes.create(nil, "Styled", body: "alpha beta", format: "richtext")
          notes.set_rich_spans(note.id, %([{"from":6,"to":10,"bold":true}]))
          base = notes.blocks.of(note.id)
          notes.merge_body_lines(note.id, [{base.first.stable_id.as(String?), "beta"}], base, Burl::Blocks::Side::Mine)
          notes.find(note.id).not_nil!.body.should eq("beta") # the fixture fired: the text moved
          notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":6,"to":10,"bold":true}]))
          notes.set_body_lines(note.id, [{notes.blocks.of(note.id).first.stable_id.as(String?), "alpha beta"}])
          notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":6,"to":10,"bold":true}]))
        end
      end

      # #443. `burl_note_read`'s `blocks` field and `burl_note_set_body`'s
      # `lines` argument, tested where the whole ticket lives: an MCP
      # insert that #297/#407's index-mapped `body` path would have
      # mislabelled.
      it "returns each line's own id, and lines survives an insertion by id" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha\nbeta\ngamma")
          # `blocks:"full"` because this example is about the text
          # beside each id; the default since #511 is the ids alone.
          read = JSON.parse(tools.call("burl_note_read",
            args(%({"id":#{note.id},"blocks":"full"}))))
          blocks = read["blocks"].as_a
          blocks.map(&.["text"].as_s).should eq(["alpha", "beta", "gamma"])
          ids = blocks.map(&.["stable_id"].as_s)

          # The defect this ticket is about, avoided rather than fixed
          # in place: an insert at the top through `body` (index-mapped
          # against base) would relabel "beta" and "gamma" onto the
          # wrong ids (see Notes#merge_body). Through `lines`, every
          # survivor names its own id and only the new line has none.
          lines = %([
            {"text":"zero"},
            {"stable_id":#{ids[0].to_json},"text":"alpha"},
            {"stable_id":#{ids[1].to_json},"text":"beta"},
            {"stable_id":#{ids[2].to_json},"text":"gamma"}])
          result = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines},"base":#{read["hash"].as_s.to_json}}))))

          notes.find(note.id).not_nil!.body.should eq("zero\nalpha\nbeta\ngamma")
          after = notes.blocks.of(note.id).map(&.stable_id)
          # The three survivors kept exactly the ids they had; only the
          # new first line minted one.
          after[1..].should eq(ids)
          after[0].should_not eq(ids[0])
          result["merge"]["diverged"].should be_false
        end
      end

      it "writes lines directly with force, no base needed, ids kept the same way" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha\nbeta")
          before = notes.blocks.of(note.id).map(&.stable_id)

          lines = %([
            {"stable_id":#{before[0].to_json},"text":"alpha"},
            {"text":"gamma"},
            {"stable_id":#{before[1].to_json},"text":"beta"}])
          tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines},"force":true})))

          notes.find(note.id).not_nil!.body.should eq("alpha\ngamma\nbeta")
          after = notes.blocks.of(note.id).map(&.stable_id)
          after[0].should eq(before[0])
          after[2].should eq(before[1])
        end
      end

      it "never matches a missing stable_id against existing text, even identical text" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "same\nsame")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          ids = read["blocks"].as_a.map(&.as_s)

          # Both lines read "same". The first is rewritten by id; the
          # second is sent with no id at all. A text-matching rule would
          # be tempted to pair the new line-with-no-id back up against
          # the survivor's leftover twin -- the decided rule (ids
          # end-to-end, never inferred from text) must not.
          lines = %([
            {"stable_id":#{ids[0].to_json},"text":"same"},
            {"text":"same"}])
          tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines},"base":#{read["hash"].as_s.to_json}})))

          after = notes.blocks.of(note.id).map(&.stable_id)
          after.size.should eq(2)
          after[0].should eq(ids[0])
          after[1].should_not eq(ids[1])
        end
      end

      it "refuses a lines stable_id that belongs to a different note" do
        with_tools do |tools, notes|
          one = notes.create(nil, "One", body: "alpha")
          two = notes.create(nil, "Two", body: "beta")
          foreign_id = notes.blocks.of(two.id).first.stable_id
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{one.id}}))))

          # Not `merge_buffer`'s own trust rule (correct for the editor,
          # whose ids only ever come from its own undo snapshot) --
          # this is the narrower one an MCP caller needs, since
          # `blocks.stable_id` is UNIQUE globally and not per note.
          expect_raises(Burl::MCP::Tools::ToolFailure, /does not have/) do
            tools.call("burl_note_set_body",
              args(%({"id":#{one.id},"lines":[{"stable_id":#{foreign_id.to_json},"text":"stolen"}],"base":#{read["hash"].as_s.to_json}})))
          end
          notes.find(one.id).not_nil!.body.should eq("alpha")
          notes.find(two.id).not_nil!.body.should eq("beta")
        end
      end

      it "refuses a lines stable_id from a different note with force too" do
        with_tools do |tools, notes|
          one = notes.create(nil, "One", body: "alpha")
          two = notes.create(nil, "Two", body: "beta")
          foreign_id = notes.blocks.of(two.id).first.stable_id

          expect_raises(Burl::MCP::Tools::ToolFailure, /does not have/) do
            tools.call("burl_note_set_body",
              args(%({"id":#{one.id},"lines":[{"stable_id":#{foreign_id.to_json},"text":"stolen"}],"force":true})))
          end
          notes.find(one.id).not_nil!.body.should eq("alpha")
        end
      end

      it "refuses body and lines together, and refuses neither" do
        with_tools do |tools, notes|
          note = notes.create(nil, "Log", body: "alpha")
          expect_raises(Burl::MCP::Tools::ToolFailure, /exactly one of body or lines/) do
            tools.call("burl_note_set_body",
              args(%({"id":#{note.id},"body":"beta","lines":[{"text":"beta"}],"force":true})))
          end
          expect_raises(Burl::MCP::Tools::ToolFailure, /needs either body.*or lines/) do
            tools.call("burl_note_set_body", args(%({"id":#{note.id},"force":true})))
          end
          notes.find(note.id).not_nil!.body.should eq("alpha")
        end
      end
    end

    # Tickets #355 and #356, and they are one failure wearing two faces:
    # a tool reads, something else writes, and the tool acts on what it
    # read as though nothing had.
    #
    # `PeerBetweenReads` is the seam, and it is deliberately hung on
    # `Notes#find` rather than on anything either fix added -- `#find` is
    # the read every one of these tools already did before the fix, so
    # these examples describe the *bug* rather than the patch, and they
    # fail against the old code instead of failing to compile against it.

    # #412, and it is the writer-side twin of the two examples above.
    #
    # #355 closed the reader's window and `#find_with_hash`'s header
    # names the one that survives: rows commit, then -- in a second
    # transaction -- the hash. It argues the survivor costs nothing,
    # because "a base older than the body makes the next merge treat the
    # intervening lines as a divergence, which keeps them". That half
    # was never measured. These two examples measure it.
    describe "a peer reading between a mutator's rows and its hash" do
      it "412: never reports a hash naming a version older than the body it returns" do
        with_test_db do |db|
          owner = PeerBeforeHash.new(db.db)
          note = owner.create(nil, "Log", body: "alpha\nbeta")

          # The peer is its own `Notes` and its own tool surface -- two
          # processes, not two views -- so nothing here re-enters the
          # instance whose `touch!` is being hooked.
          peer_notes = Burl::Notes.new(db.db)
          peer_tools = Burl::MCP::Tools.new(peer_notes, db)

          read = nil.as(JSON::Any?)
          hash_at_read = ""
          owner.hooked.before_next_touch do
            hash_at_read = owner.merkle.hash_of(note.id).not_nil!
            read = JSON.parse(peer_tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          end
          owner.append_body(note.id, "gamma")

          # The seam fired, and it fired in the right place: before the
          # rehash, which is the boundary this is about. Asserted by the
          # hash *moving* afterwards rather than by anything the peer can
          # see, because after the fix there is nothing for it to see --
          # the rows are inside the window with the hash, so the
          # committed-rows-visible check the first draft used became
          # unreachable, which is the fix working rather than the seam
          # slipping. It is still checked in both directions here.
          owner.hooked.touches.should eq(1)
          hash_at_read.should_not eq(owner.merkle.hash_of(note.id).not_nil!)

          # The invariant, stated exactly as the reader-side example
          # above states it: the hash names a version of the note, and
          # *that* version's text is the text this answer carried.
          answer = read.not_nil!
          blocks = owner.blocks_at(note.id, answer["hash"].as_s).not_nil!
          Burl::Blocks.join(blocks.map(&.text)).should eq(answer["body"].as_s)
        end
      end

      # The chosen cost, stated as an example so it cannot become a
      # surprise.
      #
      # Closing the window does not make the read *current* -- it makes
      # the pair *consistent*. A reader that lands inside a body write
      # now gets the revision before it, under the hash that names that
      # revision, and can write back against it as an ordinary
      # three-way merge. That is the pairing `#merge_buffer` was built
      # for and the safe direction by `#find_with_hash`'s own asymmetry
      # argument: a base older than the body keeps the intervening
      # lines.
      #
      # It is also what the second shape #412 reported becomes. On
      # `6b9c014` this example's peer was shown the owner's *new* line
      # under the *old* hash, refined it, and `Diff3.merge` was handed a
      # base range both sides had moved -- so the collision branch
      # parked the peer's edit in `write_conflicts` and marked the
      # owner's gutter for a disagreement that had not happened. With
      # the pair consistent the peer is never shown a line it cannot
      # write back against, and that shape is not expressible rather
      # than merely not triggered.
      it "412: a read inside the window is one revision behind, consistently" do
        with_test_db do |db|
          owner = PeerBeforeHash.new(db.db)
          note = owner.create(nil, "Log", body: "alpha\nbeta")
          before = owner.find(note.id).not_nil!.body

          peer_notes = Burl::Notes.new(db.db)
          peer_tools = Burl::MCP::Tools.new(peer_notes, db)

          read = nil.as(JSON::Any?)
          owner.hooked.before_next_touch do
            read = JSON.parse(peer_tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          end
          owner.set_body(note.id, "alpha rewritten by the owner\nbeta")

          answer = read.not_nil!
          answer["body"].as_s.should eq(before)
          blocks = owner.blocks_at(note.id, answer["hash"].as_s).not_nil!
          Burl::Blocks.join(blocks.map(&.text)).should eq(answer["body"].as_s)

          # And it is a base a caller can act on: an edit to a line the
          # owner did not touch merges clean, keeping both.
          edited = Burl::Blocks.split(answer["body"].as_s).map_with_index do |text, i|
            {i.as(Int32?), text == "beta" ? "beta, edited by the peer" : text}
          end
          written = JSON.parse(peer_tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(answer, edited)},"base":#{answer["hash"].as_s.to_json}}))))
          written["merge"]["conflicts"].as_i.should eq(0)
          owner.find(note.id).not_nil!.body
            .should eq("alpha rewritten by the owner\nbeta, edited by the peer")
          db.db.scalar("SELECT count(*) FROM write_conflicts WHERE resolved_at IS NULL")
            .should eq(0)
        end
      end

      # And what the mismatched pair costs, which is the half the header
      # said was free. The peer writes back against the hash it was
      # given, editing a line the append never touched -- a merge that
      # collides with nothing.
      it "412: a non-overlapping edit against that hash keeps both contributions once" do
        with_test_db do |db|
          owner = PeerBeforeHash.new(db.db)
          note = owner.create(nil, "Log", body: "alpha\nbeta")

          peer_notes = Burl::Notes.new(db.db)
          peer_tools = Burl::MCP::Tools.new(peer_notes, db)

          read = nil.as(JSON::Any?)
          owner.hooked.before_next_touch do
            read = JSON.parse(peer_tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          end
          owner.append_body(note.id, "gamma")

          answer = read.not_nil!
          edited = Burl::Blocks.split(answer["body"].as_s).map_with_index do |text, i|
            {i.as(Int32?), text == "alpha" ? "alpha edited" : text}
          end
          written = JSON.parse(peer_tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(answer, edited)},"base":#{answer["hash"].as_s.to_json}}))))

          written["merge"]["conflicts"].as_i.should eq(0)
          owner.find(note.id).not_nil!.body.should eq("alpha edited\nbeta\n\ngamma")
          db.db.scalar("SELECT count(*) FROM write_conflicts WHERE resolved_at IS NULL")
            .should eq(0)
        end
      end
    end

    describe "a peer writing inside a tool's own read" do
      it "never reports a hash naming a version newer than the body it returns" do
        with_test_db do |db|
          notes = PeerBetweenReads.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Log", body: "original\nsecond")

          # The owner types, or a second assistant writes, in the gap
          # between the tool's two reads. Complete and durable, as
          # always.
          peer = Burl::Notes.new(db.db)
          notes.peer_after_find { peer.set_body(note.id, "PEER CHANGE\nsecond") }

          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))

          # The invariant, asserted rather than the symptom: the hash
          # names a version of the note, and *that* version's text is the
          # text this answer carried. Before #355 the body came off the
          # note the caller had already fetched and the hash off a fresh
          # `note_hashes` lookup, so these two strings were two
          # revisions.
          blocks = notes.blocks_at(note.id, read["hash"].as_s).not_nil!
          Burl::Blocks.join(blocks.map(&.text)).should eq(read["body"].as_s)
        end
      end

      # The inner window, and the one only the read snapshot closes.
      #
      # Re-reading the note in `#note_snapshot` is already most of #355's
      # fix -- it moves the answer forward to whatever a peer has just
      # written. What it cannot do is stop the same race happening one
      # level down, between the note row and the hash of that row, which
      # is where the original bug actually lived. `nth: 2` puts the peer
      # exactly there, so this example fails against a `#find_with_hash`
      # that does two unwrapped reads and passes against the deferred
      # BEGIN -- which is the difference nothing else here would notice.
      it "keeps body and hash together when the peer lands between the two" do
        with_test_db do |db|
          notes = PeerBetweenReads.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Log", body: "original\nsecond")

          peer = Burl::Notes.new(db.db)
          notes.peer_after_find(nth: 2) { peer.set_body(note.id, "PEER CHANGE\nsecond") }

          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))

          blocks = notes.blocks_at(note.id, read["hash"].as_s).not_nil!
          Burl::Blocks.join(blocks.map(&.text)).should eq(read["body"].as_s)
        end
      end

      it "does not let a same-turn write erase the peer's edit" do
        with_test_db do |db|
          notes = PeerBetweenReads.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Log", body: "original\nsecond")

          peer = Burl::Notes.new(db.db)
          notes.peer_after_find { peer.set_body(note.id, "PEER CHANGE\nsecond") }

          # The whole protocol #297 built, driven exactly as a client is
          # told to drive it: read, edit the body that came back, send it
          # with that read's hash as `base`.
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          lines = Burl::Blocks.split(read["body"].as_s)
          lines[1] = "MY CHANGE"
          tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, lines.map_with_index { |text, i| {i.as(Int32?), text} })},"base":#{read["hash"].as_s.to_json}})))

          # With a hash from the newer revision the merge took the peer's
          # own line as its base, found nothing diverged, and wrote
          # "PEER CHANGE" away with `conflicts: 0` -- no trace, and no
          # signal to either writer.
          notes.find(note.id).not_nil!.body.should eq("PEER CHANGE\nMY CHANGE")
        end
      end

      it "keeps a peer's append when a task is completed on top of it" do
        with_test_db do |db|
          notes = PeerBetweenReads.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Todo", body: "task one\ntask two", format: "todotxt")

          peer = Burl::Notes.new(db.db)
          notes.peer_after_find { peer.set_body(note.id, "task one\ntask two\nPEER APPEND") }

          result = JSON.parse(tools.call("burl_task_complete",
            args(%({"note_id":#{note.id},"line":0}))))

          # #356: the task tools were a read-modify-write with no base at
          # all, so the peer's line was overwritten by a body computed
          # before it existed. The tick lands and the append survives,
          # which is what `burl_note_set_body` has done since #297.
          body = notes.find(note.id).not_nil!.body
          body.should contain("PEER APPEND")
          Burl::Blocks.split(body)[0].should start_with("x ")
          # ...and the caller is told the note moved under it, rather
          # than having to diff its own text against the reply.
          result["merge"]["diverged"].should be_true
          result["merge"]["conflicts"].should eq(0)
        end
      end

      it "keeps a peer's append when a task is created on top of it" do
        with_test_db do |db|
          notes = PeerBetweenReads.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Todo", body: "task one", format: "todotxt")

          peer = Burl::Notes.new(db.db)
          notes.peer_after_find { peer.set_body(note.id, "task one\nPEER APPEND") }

          tools.call("burl_task_create", args(%({"note_id":#{note.id},"text":"task two"})))

          body = notes.find(note.id).not_nil!.body
          body.should contain("PEER APPEND")
          body.should contain("task two")
        end
      end

      it "keeps a peer's append when a task is edited on top of it" do
        with_test_db do |db|
          notes = PeerBetweenReads.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Todo", body: "task one\ntask two", format: "todotxt")

          peer = Burl::Notes.new(db.db)
          notes.peer_after_find { peer.set_body(note.id, "task one\ntask two\nPEER APPEND") }

          tools.call("burl_task_edit",
            args(%({"note_id":#{note.id},"line":1,"text":"task two renamed"})))

          body = notes.find(note.id).not_nil!.body
          body.should contain("PEER APPEND")
          body.should contain("task two renamed")
        end
      end

      # #373, and the reason it is its own ticket rather than a fourth
      # line in #356: this tool does not end in `Notes#merge_body`, and
      # routing it there would undo the identity argument
      # `#task_delete`'s header spends a page on. The fix underneath is
      # `Notes#merge_body_lines` with a `Side` -- a base under the same
      # `#reconcile` this tool always used -- and the example that
      # catches it is the one already written for the other three.
      it "keeps a peer's append when a task is deleted on top of it" do
        with_test_db do |db|
          notes = PeerBetweenReads.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Todo", body: "task one\ntask two", format: "todotxt")

          peer = Burl::Notes.new(db.db)
          notes.peer_after_find { peer.set_body(note.id, "task one\ntask two\nPEER APPEND") }

          result = JSON.parse(tools.call("burl_task_delete",
            args(%({"note_id":#{note.id},"line":0}))))

          # Before #373 the tool built `kept` from a body read before
          # the peer's write and handed it to a baseless `#reconcile`,
          # which deletes the block nothing names -- so one delete
          # removed two lines, and neither writer was told. With a base,
          # a block base never held is a foreign insert and is kept.
          body = notes.find(note.id).not_nil!.body
          body.should contain("PEER APPEND")
          body.should_not contain("task one")
          body.should contain("task two")

          # ...and the reply says the note moved under it, in the same
          # object the other three answer with -- including `lines`,
          # which counts the note rather than the caller's own array.
          result["merge"]["diverged"].should be_true
          result["merge"]["conflicts"].should eq(0)
          result["lines"].as_i.should eq(Burl::Blocks.split(body).size)
        end
      end

      # The survivors keep their identities *and* the peer's line lives:
      # the two halves #373 has to hold at once, since the obvious fix
      # (`#merge_body`) buys the second by giving up the first.
      it "keeps the survivors' block ids while merging a peer's insert" do
        with_test_db do |db|
          notes = PeerBetweenReads.new(db.db)
          tools = Burl::MCP::Tools.new(notes, db)
          note = notes.create(nil, "Todo", body: "task one\ntask two\ntask three",
            format: "todotxt")
          blocks = Burl::Blocks.new(db.db)
          before = blocks.of(note.id).map(&.stable_id)

          peer = Burl::Notes.new(db.db)
          notes.peer_after_find do
            peer.set_body(note.id, "task one\ntask two\ntask three\nPEER APPEND")
          end

          tools.call("burl_task_delete", args(%({"note_id":#{note.id},"line":0})))

          # `task two` and `task three` moved up a slot each and are
          # still the rows they were -- what `#replace_all` would have
          # re-minted, and what a person deleting the line in burl's own
          # editor leaves alone.
          (blocks.of(note.id).map(&.stable_id) & before).should eq(before[1..])
          notes.merkle.consistent?.should be_true
        end
      end
    end

    # Ticket #365's cheaper half. The `merge` object tells the writer
    # that queued a conflict; nothing told the *next* session, whose most
    # likely move is another write to the same note.
    describe "reporting queued write conflicts on a read" do
      it "counts the lines of this note that are waiting on a decision" do
        with_tools do |tools, notes, db|
          note = notes.create(nil, "Line", body: "alpha")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          base = read["hash"].as_s

          # A read of a note nothing has collided over says so with a
          # number rather than by omitting the field: absent and zero
          # would otherwise be the same observation to a client that
          # cannot tell an old server from a quiet note.
          JSON.parse(tools.call("burl_note_read",
            args(%({"id":#{note.id}}))))["write_conflicts"].should eq(0)

          notes.set_body(note.id, "alpha two")
          collided = JSON.parse(tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha one"}])},"base":#{base.to_json}}))))
          collided["merge"]["awaiting_resolution"].should be_true

          # The state the notice described is still there after the
          # session that caused it has ended, and now a later read can
          # see it -- `burl_conflict_list` reads the *drain* queue and
          # answers 0 for this, which is what #365 was filed about.
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
          read["write_conflicts"].should eq(1)
          db.write_conflicts_for_note(note.id).size.should eq(1)
        end
      end

      it "counts a line carrying several incoming versions once" do
        with_tools do |tools, notes, db|
          note = notes.create(nil, "Line", body: "alpha")
          block = notes.blocks.of(note.id).first

          # Queued straight against the block, which is the only way to
          # get two versions onto one line without also moving the line
          # underneath them. Two arrivals, one question: `mine` or either
          # of them, answered once, and the mark leaves the gutter once.
          2.times do |n|
            Burl::WriteConflicts.queue!(db.db, note.stable_id, block.stable_id,
              "alpha", "version #{n}", Burl::WriteConflicts::Origin::Submitted)
          end

          # `WriteConflicts.pending_count`'s rule, which this must not
          # part company with: one mark per line, one unit per mark. A
          # row count would say 2 over a note the owner sees one mark on.
          JSON.parse(tools.call("burl_note_read",
            args(%({"id":#{note.id}}))))["write_conflicts"].should eq(1)
        end
      end

      it "counts only this note's conflicts" do
        with_tools do |tools, notes|
          one = notes.create(nil, "One", body: "alpha")
          two = notes.create(nil, "Two", body: "beta")
          read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{one.id}}))))
          base = read["hash"].as_s

          notes.set_body(one.id, "alpha two")
          tools.call("burl_note_set_body",
            args(%({"id":#{one.id},"lines":#{lines_arg(read, [{0, "alpha one"}])},"base":#{base.to_json}})))

          # A file-wide count would make every note in the database look
          # like it owed somebody an answer, which is the opposite of the
          # question a client asks before writing one note.
          JSON.parse(tools.call("burl_note_read",
            args(%({"id":#{two.id}}))))["write_conflicts"].should eq(0)
        end
      end
    end

    it "places a moved note after a named sibling" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        first = notes.create(parent.id, "First")
        notes.create(parent.id, "Second")
        loose = notes.create(nil, "Loose")

        tools.call("burl_note_move", args(%({"id":#{loose.id},"parent_id":#{parent.id},"after_id":#{first.id}})))
        notes.children(parent.id).map(&.title).should eq(["First", "Loose", "Second"])
      end
    end

    it "appends as the last child when no sibling is named" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        notes.create(parent.id, "First")
        loose = notes.create(nil, "Loose")

        tools.call("burl_note_move", args(%({"id":#{loose.id},"parent_id":#{parent.id}})))
        notes.children(parent.id).map(&.title).should eq(["First", "Loose"])
      end
    end

    it "moves a note to the root when parent_id is omitted" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        child = notes.create(parent.id, "Child")

        tools.call("burl_note_move", args(%({"id":#{child.id}})))
        notes.find(child.id).not_nil!.parent_id.should be_nil
      end
    end

    it "refuses a move that would make a cycle" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root")
        child = notes.create(root.id, "Child")
        # Raised rather than caught, so it reaches the model as an
        # `isError` result -- precisely the case where it can pick a
        # different parent and try again.
        expect_raises(Burl::Notes::CycleError) do
          tools.call("burl_note_move", args(%({"id":#{root.id},"parent_id":#{child.id}})))
        end
      end
    end

    it "refuses an after_id that is not a sibling" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        notes.create(parent.id, "Child")
        stranger = notes.create(nil, "Stranger")
        loose = notes.create(nil, "Loose")

        expect_raises(Burl::MCP::Tools::ToolFailure, /not a child/) do
          tools.call("burl_note_move", args(%({"id":#{loose.id},"parent_id":#{parent.id},"after_id":#{stranger.id}})))
        end
      end
    end

    it "keeps rich-text styling across a format switch" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Styled", body: "hello world", format: "richtext")
        notes.set_rich_spans(note.id, %([{"from":0,"to":5,"bold":true}]))

        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"plain"})))
        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"richtext"})))
        # Spans are offsets over `body` and a format switch rewrites no
        # body text, so the round trip has to be lossless.
        notes.find(note.id).not_nil!.rich_spans.should eq(%([{"from":0,"to":5,"bold":true}]))
      end
    end

    it "refuses a format the schema would reject" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        expect_raises(Burl::MCP::Tools::ToolFailure, /format must be one of/) do
          tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"orgmode"})))
        end
      end
    end

    # --- ticket #160: `code`, and the extension that goes with it -------

    it "offers `code` in both format enums, and accepts it" do
      # A value the database accepts but `tools/list` does not advertise
      # is a value no model will ever send. Read out of the published
      # schema rather than out of `FORMATS`, because the published
      # schema is what a client actually sees.
      #
      # This stays #160's example -- "`code` specifically reached this
      # surface" -- and it names `code` on purpose. The general claim
      # that these enums equal the canonical set moved to
      # `formats_spec.cr` with ticket #170, which is also where the
      # hand-written list that used to sit on the line below went: a
      # spec asserting a set by writing the set out again is the
      # eleventh copy, not the guard.
      with_tools do |tools, notes|
        Burl::MCP::Tools::FORMATS.should contain("code")
        {"burl_note_create", "burl_note_set_format"}.each do |name|
          definition = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == name }.not_nil!
          schema = JSON.parse(definition.input_schema)
          schema["properties"]["format"]["enum"].as_a.map(&.as_s).should contain("code")
          # And the extension reaches the same surface, or a model can
          # make a code note it has no way to say the language of.
          schema["properties"]["extension"]?.should_not be_nil
        end

        note = notes.create(nil, "Note")
        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"code"})))
        notes.find(note.id).not_nil!.format.should eq("code")
      end
    end

    it "creates a code note with its extension in one call" do
      with_tools do |tools, _|
        created = JSON.parse(tools.call("burl_note_create",
          args(%({"title":"main.cr","body":"puts 1","format":"code","extension":".cr"}))))
        created["format"].should eq("code")
        created["extension"].should eq(".cr")
      end
    end

    it "reports extension on every note, null included" do
      # Always present, never omitted. A field that vanished when unset
      # would make "no extension" and "this build does not report one"
      # the same observation -- and `burl_note_restore` reads it back off
      # exactly this shape.
      with_tools do |tools, notes|
        note = notes.create(nil, "Prose")
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        read["extension"].raw.should be_nil
      end
    end

    it "sets, leaves alone and clears the extension through set_format" do
      with_tools do |tools, notes|
        note = notes.create(nil, "main.cr", body: "puts 1")

        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"code","extension":".cr"})))
        notes.find(note.id).not_nil!.extension.should eq(".cr")

        # Omitted leaves it alone: switching a note's format is not a
        # reason to lose the language it was written in, and this is what
        # makes a round trip out of `code` and back lossless.
        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"plain"})))
        notes.find(note.id).not_nil!.extension.should eq(".cr")
        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"code"})))
        notes.find(note.id).not_nil!.extension.should eq(".cr")

        # Explicit null clears it. Distinguishing this from "omitted" is
        # the whole reason `#note_set_format` asks about key *presence*
        # rather than about the value `#arg_s?` hands back.
        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"code","extension":null})))
        notes.find(note.id).not_nil!.extension.should be_nil
      end
    end

    it "never rewrites a body when a note becomes code, or stops being one" do
      # The rule `#set_selected_format!` states on the UI side and this
      # tool has to obey identically: a format is how the same text is
      # *interpreted*. No fence is added on the way in and none is
      # stripped on the way out, so the switch is reversible.
      with_tools do |tools, notes|
        body = "def greet\n  puts \"hi\"\nend"
        note = notes.create(nil, "greet.cr", body: body)

        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"code","extension":".cr"})))
        notes.find(note.id).not_nil!.body.should eq(body)
        tools.call("burl_note_set_format", args(%({"id":#{note.id},"format":"markdown"})))
        notes.find(note.id).not_nil!.body.should eq(body)
      end
    end
  end

  # A payload from an older `burl_note_delete`, which removed the rows
  # (`spec_legacy_delete`): `burl_note_restore` still takes it (ADR-0065).
  describe "restore of an older delete's payload" do
    it "brings a code note's extension back with it" do
      # That payload was the only undo on this side, so
      # every column that says what a note *is* has to survive the round
      # trip. Without this, undoing a delete would hand back a note still
      # calling itself code and having lost the one thing that says which
      # language it is in.
      with_tools do |tools, notes|
        note = notes.create(nil, "main.cr", body: "puts 1", format: "code", extension: ".cr")
        deleted = JSON.parse(tools.spec_legacy_delete(note.id))
        deleted["notes"][0]["extension"].should eq(".cr")

        tools.call("burl_note_restore", JSON.parse(%({"notes":#{deleted["notes"].to_json}})))
        back = notes.all.find { |n| n.title == "main.cr" }.not_nil!
        back.format.should eq("code")
        back.extension.should eq(".cr")
      end
    end

    it "round-trips a whole subtree, links in both directions included" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root", body: "down to [[Leaf]]")
        child = notes.create(root.id, "Child", body: "styled", format: "richtext")
        notes.set_rich_spans(child.id, %([{"from":0,"to":6,"bold":true}]))
        leaf = notes.create(child.id, "Leaf")
        outsider = notes.create(nil, "Outsider", body: "up to [[Root]]")

        deleted = JSON.parse(tools.spec_legacy_delete(root.id))
        deleted["deleted"].should eq(3)
        notes.all.map(&.title).should eq(["Outsider"])

        # The payload straight back in, exactly as it came out -- this is
        # the only undo on this side of the app.
        restore_args = JSON.parse(%({"notes":#{deleted["notes"].to_json}}))
        restored = JSON.parse(tools.call("burl_note_restore", restore_args))
        restored["restored"].should eq(3)

        # Ids, structure, bodies and styling all survive...
        #
        # The body comes back bound: creating `Leaf` wrote its stable id
        # into the link that had been waiting for it (ticket #43), and
        # `#restore` reinserts the note with the *same* stable id, so
        # this is a link that re-resolves exactly rather than by finding
        # something called Leaf again.
        notes.find(root.id).not_nil!.body.should eq("down to [[Leaf::#{leaf.stable_id}]]")
        notes.find(child.id).not_nil!.parent_id.should eq(root.id)
        notes.find(child.id).not_nil!.rich_spans.should eq(%([{"from":0,"to":6,"bold":true}]))
        notes.find(leaf.id).not_nil!.parent_id.should eq(child.id)

        # ...and so do both directions of D7's links, which is the half a
        # captured-rows fix would have missed: the incoming one lives in
        # *another* note's body and was never captured at all.
        notes.links_out(root.id).map(&.title).should eq(["Leaf"])
        notes.backlinks(root.id).map(&.title).should eq(["Outsider"])
      end
    end

    # The caller already holds every body it restored -- it just sent
    # them -- so the answer names the notes and carries none of the text
    # back (RESULTS 2083, writes.cr:758). The rows are gone, as an older
    # delete left them, so this is the payload path and not Deleted's.
    it "answers with the restored notes and none of their bodies" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root", body: "root text")
        notes.create(root.id, "Child", body: "child text")

        deleted = JSON.parse(tools.spec_legacy_delete(root.id))
        restored = JSON.parse(tools.call("burl_note_restore",
          JSON.parse(%({"notes":#{deleted["notes"].to_json}}))))

        restored["notes"].as_a.map { |n| n["title"].as_s }.sort.should eq(["Child", "Root"])
        restored["notes"].as_a.each { |n| n.as_h.has_key?("body").should be_false }
      end
    end

    it "gives the blocks back too, so the notes come back as the same notes" do
      # Ticket #40's half of the same argument `stable_id` already makes
      # above. A note's blocks carry the identities its content hash is
      # built from, so a restore that re-split the body would hand the
      # text back under new line ids -- and every peer would read the undo
      # as every line having been deleted and retyped. The payload is the
      # only undo on this side, so the payload carries them.
      with_tools do |tools, notes|
        note = notes.create(nil, "Doomed", body: "first line\nsecond line\n\nfourth")
        before_ids = notes.blocks.of(note.id).map(&.stable_id)
        before_root = notes.merkle.root_hash

        deleted = JSON.parse(tools.spec_legacy_delete(note.id))
        deleted["blocks"].as_a.size.should eq(4)

        restore_args = JSON.parse(
          %({"notes":#{deleted["notes"].to_json},"blocks":#{deleted["blocks"].to_json}}))
        tools.call("burl_note_restore", restore_args)

        notes.find(note.id).not_nil!.body.should eq("first line\nsecond line\n\nfourth")
        notes.blocks.of(note.id).map(&.stable_id).should eq(before_ids)
        notes.merkle.root_hash.should eq(before_root)
      end
    end

    it "still restores the text when an older client sends no blocks" do
      # The fallback is tolerated for the reason `#note_from`'s field
      # fallbacks are: this is an undo, and a payload missing something
      # should still give the words back. What it cannot give back is the
      # identities, and that is the honest cost rather than a bug.
      with_tools do |tools, notes|
        note = notes.create(nil, "Doomed", body: "one\ntwo")
        before_ids = notes.blocks.of(note.id).map(&.stable_id)

        deleted = JSON.parse(tools.spec_legacy_delete(note.id))
        tools.call("burl_note_restore", JSON.parse(%({"notes":#{deleted["notes"].to_json}})))

        notes.find(note.id).not_nil!.body.should eq("one\ntwo")
        (notes.blocks.of(note.id).map(&.stable_id) & before_ids).should be_empty
      end
    end
  end

  # ADR-0065 (plan 285 DELETEGUARD D3): a delete moves the note into
  # Deleted, an agent restores it, and only a person deletes for good.
  describe "delete into Deleted" do
    it "moves a note and its subtree into Deleted, and answers the undo without bodies" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root", body: "text")
        child = notes.create(root.id, "Child", body: "more")

        deleted = JSON.parse(tools.call("burl_note_delete", args(%({"id":#{root.id}}))))
        deleted["deleted"].should eq(2)
        deleted["restore"].should eq(JSON.parse(%({"id":#{root.id}})))
        deleted["notes"].as_a.map(&.["id"].as_i64).should eq([root.id, child.id])
        deleted["notes"][0].as_h.has_key?("body").should be_false
        deleted.as_h.has_key?("blocks").should be_false

        Burl::Deleted.deleted?(notes, root.id).should be_true
        Burl::Deleted.deleted?(notes, child.id).should be_true
        notes.find(child.id).not_nil!.body.should eq("more")
      end
    end

    it "puts the note back where it was with restore's id, editable" do
      with_tools do |tools, notes|
        parent = notes.create(nil, "Parent")
        note = notes.create(parent.id, "Note", body: "text")
        deleted = JSON.parse(tools.call("burl_note_delete", args(%({"id":#{note.id}}))))

        restored = JSON.parse(tools.call("burl_note_restore", deleted["restore"]))
        restored["restored"].should eq(1)
        restored["parent_id"].should eq(parent.id)
        notes.find(note.id).not_nil!.parent_id.should eq(parent.id)
        notes.find(note.id).not_nil!.archived?.should be_false
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"again"})))
      end
    end

    it "restores from the notes array passed straight back, as the old description said" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note", body: "text")
        deleted = JSON.parse(tools.call("burl_note_delete", args(%({"id":#{note.id}}))))

        tools.call("burl_note_restore", JSON.parse(%({"notes":#{deleted["notes"].to_json}})))
        Burl::Deleted.deleted?(notes, note.id).should be_false
        notes.find(note.id).not_nil!.body.should eq("text")
      end
    end

    it "restores nothing from a body-less payload once Deleted was emptied" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note", body: "text")
        deleted = JSON.parse(tools.call("burl_note_delete", args(%({"id":#{note.id}}))))
        Burl::Deleted.empty!(notes)

        expect_raises(Burl::MCP::Tools::ToolFailure, /Deleted was emptied/) do
          tools.call("burl_note_restore", JSON.parse(%({"notes":#{deleted["notes"].to_json}})))
        end
        notes.find(note.id).should be_nil
      end
    end

    it "refuses to delete a note already in Deleted, saying only a person does" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        tools.call("burl_note_delete", args(%({"id":#{note.id}})))

        expect_raises(Burl::MCP::Tools::ToolFailure, /is in Deleted.*only a person/) do
          tools.call("burl_note_delete", args(%({"id":#{note.id}})))
        end
        notes.find(note.id).should_not be_nil
      end
    end

    it "refuses to delete the Deleted section" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        tools.call("burl_note_delete", args(%({"id":#{note.id}})))
        section = notes.resolve_stable_id(Burl::Deleted::SECTION_STABLE_ID).not_nil!

        expect_raises(Burl::MCP::Tools::ToolFailure, /Only a person empties it/) do
          tools.call("burl_note_delete", args(%({"id":#{section}})))
        end
        notes.find(section).should_not be_nil
        notes.find(note.id).should_not be_nil
      end
    end

    it "refuses to restore a note below the top of Deleted" do
      with_tools do |tools, notes|
        root = notes.create(nil, "Root")
        child = notes.create(root.id, "Child")
        tools.call("burl_note_delete", args(%({"id":#{root.id}})))

        expect_raises(Burl::MCP::Tools::ToolFailure, /not at the top of Deleted/) do
          tools.call("burl_note_restore", args(%({"id":#{child.id}})))
        end
      end
    end
  end

  describe "attachments" do
    it "embeds a small file and lists it back" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Has a file")
        with_file(64, "hello.txt") do |path|
          added = JSON.parse(tools.call("burl_attachment_add",
            args(%({"note_id":#{note.id},"path":#{path.to_json},"mime":"text/plain"}))))

          # Tier 1, because 64 bytes is a long way under the 50 MiB
          # default threshold -- and the result says so rather than
          # leaving the caller to infer it from the size.
          added["kind"].should eq("sqlar")
          added["embedded"].should eq(true)
          added["filename"].should eq("hello.txt")
          added["mime"].should eq("text/plain")
          added["size"].should eq(64)
          added["external_path"].raw.should be_nil

          listed = JSON.parse(tools.call("burl_attachment_list", args(%({"note_id":#{note.id}}))))
          listed["count"].should eq(1)
          listed["attachments"][0]["filename"].should eq("hello.txt")

          # Present, and said so rather than left to be inferred from
          # the field being missing (#333, ADR-0037). `content_hash` is
          # null here for two reasons at once: the bytes are the answer,
          # and `sqlar` has no content hash to give (#60).
          listed["attachments"][0]["presence"].should eq("present")
          listed["attachments"][0]["content_hash"].raw.should be_nil

          # The bytes are really in the file, not merely recorded: the
          # adapter's whole job is that `Attachments` did the storing.
          store = Burl::Attachments.new(db.db)
          String.new(store.open_bytes(store.list(note.id).first)).should eq("x" * 64)
        end
      end
    end

    it "reports an absent attachment as absent, with the hash that names its bytes" do
      # A stripped export read back through the tool surface (#333,
      # ADR-0037). Built by publishing rather than by writing the rows by
      # hand: what is under test is that a real stripped file reads
      # correctly here, and a forged `files` row with no chunks would
      # prove the SQL and nothing about the export.
      with_scratch_path do |source_path|
        with_scratch_path do |light_path|
          source = Burl::Database.create(source_path)
          note = Burl::Notes.new(source.db).create(nil, "Has a file")
          bytes = Bytes.new(64) { 'x'.ord.to_u8 }
          Burl::Attachments.new(source.db).add(note.id, "hello.txt", bytes, "text/plain")
          source.save
          source.publish_stripped_snapshot_to(light_path)
          source.close

          light = Burl::Database.open(light_path)
          begin
            tools = Burl::MCP::Tools.new(Burl::Notes.new(light.db), light)
            listed = JSON.parse(tools.call("burl_attachment_list",
              args(%({"note_id":#{note.id}}))))
            row = listed["attachments"][0]

            # Still an attachment, with its name, mime and real size --
            # light, not damaged. `embedded` stays true because it is a
            # claim about the tier and not about these bytes.
            row["filename"].should eq("hello.txt")
            row["mime"].should eq("text/plain")
            row["size"].should eq(64)
            row["embedded"].should eq(true)
            row["presence"].should eq("absent")
            # The handle: what a re-hydrating client would ask a peer for
            # and what verifies the answer without trusting the peer.
            row["content_hash"].should eq(Digest::SHA256.hexdigest(bytes))
          ensure
            light.close
          end
        end
      end
    end

    it "links a file above the threshold instead of copying it" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Has a big file")
        # One byte over 1 MiB, against the smallest threshold the tool
        # accepts. Deliberately a real oversized file rather than a
        # stubbed size, because "never read at all" is the property this
        # tier exists for and only a real file can demonstrate it.
        with_file(1024 * 1024 + 1, "video.mp4") do |path|
          added = JSON.parse(tools.call("burl_attachment_add",
            args(%({"note_id":#{note.id},"path":#{path.to_json},"link_threshold_mb":1}))))

          added["kind"].should eq("shortcut")
          added["embedded"].should eq(false)
          added["external_path"].should eq(path)
          # Null, not zero: `shortcuts` stores no size and burl does not
          # stat an external path on every list.
          added["size"].raw.should be_nil
        end
      end
    end

    it "refuses a second attachment with a filename the note already has" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        with_file(16, "dup.txt") do |path|
          tools.call("burl_attachment_add", args(%({"note_id":#{note.id},"path":#{path.to_json}})))
          # Caught here rather than left to SQLite's "UNIQUE constraint
          # failed: sqlar.name", which names a table no tool mentions.
          # The check also covers `shortcuts`, which has no such
          # constraint of its own -- and a duplicate there would be the
          # one state `burl_attachment_delete` cannot resolve.
          expect_raises(Burl::MCP::Tools::ToolFailure, /already has an attachment named "dup.txt"/) do
            tools.call("burl_attachment_add", args(%({"note_id":#{note.id},"path":#{path.to_json}})))
          end
        end
      end
    end

    it "says whose filesystem a missing path was looked for on" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Note")
        here = File.dirname(db.path)
        # The model cannot know that the path resolves where the server
        # runs rather than where its conversation came from, so the
        # error is the one place to tell it.
        expect_raises(Burl::MCP::Tools::ToolFailure, /machine running burl-mcp/) do
          tools.call("burl_attachment_add", args(%({"note_id":#{note.id},"path":#{File.join(here, "no-such-file.txt").to_json}})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /is a directory/) do
          tools.call("burl_attachment_add",
            args(%({"note_id":#{note.id},"path":#{here.to_json}})))
        end
      end
    end

    it "refuses a threshold outside the range the settings spinner allows" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        with_file(16) do |path|
          # 65 would authorise reading a file past `sqlar`'s own
          # `CHECK (sz <= 67108864)` into memory to reach a tier the
          # UI's attach flow cannot reach either.
          expect_raises(Burl::MCP::Tools::ToolFailure, /link_threshold_mb must be between 1 and 64/) do
            tools.call("burl_attachment_add",
              args(%({"note_id":#{note.id},"path":#{path.to_json},"link_threshold_mb":65})))
          end
        end
      end
    end

    it "detaches by filename and reports what went" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        with_file(32, "gone.txt") do |path|
          tools.call("burl_attachment_add", args(%({"note_id":#{note.id},"path":#{path.to_json}})))

          removed = JSON.parse(tools.call("burl_attachment_delete",
            args(%({"note_id":#{note.id},"filename":"gone.txt"}))))
          removed["removed"]["filename"].should eq("gone.txt")
          removed["removed"]["kind"].should eq("sqlar")
          removed["remaining"].should eq(0)

          JSON.parse(tools.call("burl_attachment_list",
            args(%({"note_id":#{note.id}}))))["count"].should eq(0)
          # The file on disk is burl's business only through the
          # attachment row -- the source it was copied from is untouched.
          File.exists?(path).should be_true
        end
      end
    end

    it "detaches a chunked attachment through the same resolve" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Note")
        store = Burl::Attachments.new(db.db)
        # Tier 2 forced directly, the way `attachments_spec.cr` reaches
        # it without a 64 MiB fixture. The point is that the tool
        # resolves and removes all three storage shapes, not just the
        # one its own add path produces.
        store.add_chunked(note.id, "big.bin", "payload".to_slice, "application/octet-stream")

        tools.call("burl_attachment_delete", args(%({"note_id":#{note.id},"filename":"big.bin"})))
        store.list(note.id).should be_empty
        # `note_files_gc_delete` took the `files` row and its chunks with
        # it, which is exactly the behaviour a hand-written DELETE here
        # would have raced.
        db.db.scalar("SELECT count(*) FROM files").should eq(0)
      end
    end

    it "names what the note does have when the filename does not match" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        with_file(16, "actual.txt") do |path|
          tools.call("burl_attachment_add", args(%({"note_id":#{note.id},"path":#{path.to_json}})))
          # The recovery is always the same list `burl_attachment_list`
          # would return, so it goes in the failure rather than costing
          # a round trip.
          expect_raises(Burl::MCP::Tools::ToolFailure, /it has: actual\.txt/) do
            tools.call("burl_attachment_delete",
              args(%({"note_id":#{note.id},"filename":"guessed.txt"})))
          end
        end

        empty = notes.create(nil, "Empty")
        expect_raises(Burl::MCP::Tools::ToolFailure, /has no attachments/) do
          tools.call("burl_attachment_delete", args(%({"note_id":#{empty.id},"filename":"any.txt"})))
        end
      end
    end

    it "refuses an ambiguous filename rather than guessing, and takes kind to settle it" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Note")
        store = Burl::Attachments.new(db.db)
        # Planted through `Attachments` directly because
        # `#attachment_add` refuses to create this state -- but burl's
        # own UI can, since `shortcuts` carries no uniqueness
        # constraint, and a `.burl` this server is handed may already
        # hold it.
        store.add_sqlar(note.id, "report.pdf", "embedded".to_slice)
        store.add_shortcut(note.id, "/elsewhere/report.pdf", "report.pdf")

        expect_raises(Burl::MCP::Tools::ToolFailure, /pass kind to say which/) do
          tools.call("burl_attachment_delete", args(%({"note_id":#{note.id},"filename":"report.pdf"})))
        end
        # Nothing was destroyed while it was ambiguous. That is the
        # point of refusing: the delete does not come back.
        store.list(note.id).size.should eq(2)

        tools.call("burl_attachment_delete",
          args(%({"note_id":#{note.id},"filename":"report.pdf","kind":"shortcut"})))
        remaining = store.list(note.id)
        remaining.map(&.kind).should eq([Burl::Attachment::Kind::Sqlar])
      end
    end

    it "rejects a kind the schema has never heard of" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Note")
        expect_raises(Burl::MCP::Tools::ToolFailure, /kind must be one of/) do
          tools.call("burl_attachment_delete",
            args(%({"note_id":#{note.id},"filename":"x","kind":"blob"})))
        end
      end
    end

    it "refuses to attach to a note that is not there" do
      with_tools do |tools|
        with_file(16) do |path|
          expect_raises(Burl::MCP::Tools::ToolFailure, /No note with id 404/) do
            tools.call("burl_attachment_add", args(%({"note_id":404,"path":#{path.to_json}})))
          end
        end
      end
    end

    it "offers no way to read an attachment's bytes back out" do
      # Not an oversight, and asserted so that adding one has to be a
      # decision rather than a convenience. `burl_attachment_add` takes
      # a path on the machine holding the database, so a tool that
      # handed embedded bytes back would compose the two into an
      # arbitrary-file-read for a client holding nothing but burl tools.
      # See `Tools#attachment_delete`'s comment for the rest of the
      # argument, including why the delete returns no undo payload.
      names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
      names.should contain("burl_attachment_list")
      names.should contain("burl_attachment_add")
      names.should contain("burl_attachment_delete")
      # Plan 430 slice 1a's two verbs rename an attachment and move it to
      # another note: they write a name and a note id, and answer with the
      # note row, so neither hands a byte back. Named, so a sixth has to
      # answer for itself here.
      names.select(&.starts_with?("burl_attachment")).sort.should eq([
        "burl_attachment_add", "burl_attachment_delete", "burl_attachment_list",
        "burl_attachment_move", "burl_attachment_rename",
      ])
    end

    it "leaves the .burl self-contained after attaching and after detaching" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Note")
        with_file(128, "saved.txt") do |path|
          tools.call("burl_attachment_add", args(%({"note_id":#{note.id},"path":#{path.to_json}})))

          # The same property the note tools have, and the reason both
          # attachment writers are in `MUTATING`: burl's own UI pokes
          # its tail autosaver on attach and on remove, and a session
          # whose only edit was an attachment would otherwise leave the
          # rows in the `-wal` sidecar.
          reopened = Burl::Database.open(db.path)
          begin
            Burl::Attachments.new(reopened.db).list(note.id).map(&.filename).should eq(["saved.txt"])
          ensure
            reopened.close
          end

          tools.call("burl_attachment_delete", args(%({"note_id":#{note.id},"filename":"saved.txt"})))
          reopened = Burl::Database.open(db.path)
          begin
            Burl::Attachments.new(reopened.db).list(note.id).should be_empty
          ensure
            reopened.close
          end
        end
      end
    end
  end

  describe "tasks" do
    it "reports the line of the note, not the position in the list" do
      with_tasks do |tools, notes, id|
        result = JSON.parse(tools.call("burl_task_list", args(%({"include_done":true}))))
        # #539's arithmetic control, and it is free on every call: the
        # two lists partition the note's tasks, so their counts sum to
        # what the parser found. A split that dropped or doubled a task
        # fails here without anybody having to enumerate which one.
        result["open"]["count"].as_i.should eq(2)
        result["done"]["count"].as_i.should eq(1)

        # The pair of tools' whole contract in one assertion. Element 1
        # of `Todotxt.parse` is line 3 of the body, and a listing that
        # published the first number would send `burl_task_complete` at
        # a blank line -- silently, since a blank line is a legal thing
        # to write `x ` onto and nothing would report a failure.
        Todotxt.parse(TASKS_BODY).size.should eq(3)
        rows = result["open"]["tasks"].as_a + result["done"]["tasks"].as_a
        rows.map(&.["line"].as_i).should eq([0, 3, 5])

        lines = Burl::Blocks.split(TASKS_BODY)
        rows.each do |task|
          task["note_id"].as_i64.should eq(id)
          task["note_title"].as_s.should eq("Chores")
          # `raw` is the line, byte for byte -- what lets a caller check
          # it is about to write over what it thinks it is.
          task["raw"].as_s.should eq(lines[task["line"].as_i])
        end
      end
    end

    it "answers with two lists and withholds the done one until asked (#539)" do
      with_tasks do |tools|
        # The default: open rows, and a done list that reports its size
        # and sends nothing. `count` beside an empty `tasks` is the
        # whole point -- a caller learns there is one completed task
        # here without having been handed it, where a listing that
        # simply filtered them out would leave "none are done" and "I
        # did not ask" indistinguishable.
        default = JSON.parse(tools.call("burl_task_list", args("{}")))
        default["open"]["tasks"].as_a.map(&.["line"].as_i).should eq([0, 3])
        default["done"]["count"].as_i.should eq(1)
        default["done"]["tasks"].as_a.should be_empty
        default["done"]["requested"].as_bool.should be_false
        # `truncated` stays mechanical -- one matched, none sent -- and
        # `requested` beside it is what says the limit was not the
        # reason. Special-casing this to false would make one field mean
        # two things depending on the other.
        default["done"]["truncated"].as_bool.should be_true
        # `open` carries no `requested`: it is served on every call, and
        # a field that is always true is one more thing to keep checking
        # is still always true.
        default["open"].as_h.has_key?("requested").should be_false

        asked = JSON.parse(tools.call("burl_task_list", args(%({"include_done":true}))))
        asked["done"]["tasks"].as_a.map(&.["line"].as_i).should eq([5])
        asked["done"]["requested"].as_bool.should be_true
        asked["done"]["truncated"].as_bool.should be_false
        # And asking for the done list does not take the open one away.
        asked["open"]["tasks"].as_a.map(&.["line"].as_i).should eq([0, 3])
      end
    end

    it "refuses the done filter by name rather than ignoring it (#539)" do
      with_tasks do |tools|
        # The failure this prevents is the quiet one. An argument no
        # tool reads is an argument silently dropped, so `done: true`
        # would come back as the *open* list -- the opposite of what was
        # asked -- with nothing in the payload saying the question had
        # changed. Both spellings refuse, because both are a caller
        # holding the pre-#539 contract.
        [%({"done":true}), %({"done":false})].each do |arguments|
          expect_raises(Burl::MCP::Tools::ToolFailure, /done is no longer a filter/) do
            tools.call("burl_task_list", args(arguments))
          end
        end
        # And the refusal names what to send instead, which is the
        # difference between a wall and a redirection.
        message = begin
          tools.call("burl_task_list", args(%({"done":true})))
          ""
        rescue error : Burl::MCP::Tools::ToolFailure
          error.message.to_s
        end
        message.should contain("include_done")
        message.should contain("done.count")
      end
    end

    it "filters by project and context without folding case" do
      with_tasks do |tools|
        # Line 5 carries `+Home` and is done, so the filter keeps it and
        # the split puts it in the other list. That is why this expects
        # `[3]` where it expected `[3, 5]` before #539: the filter did
        # not change, the envelope did.
        listed(tools, %({"project":"Home"})).map(&.["line"].as_i).should eq([3])
        listed_done(tools, %({"project":"Home","include_done":true}))
          .map(&.["line"].as_i).should eq([5])
        listed(tools, %({"context":"Phone"})).map(&.["line"].as_i).should eq([0])
        # Exact, including case: `Tasks` deliberately does not decide on
        # every caller's behalf that `+home` and `+Home` are one project.
        listed(tools, %({"project":"home"})).should be_empty
        # And a tag is named without its sigil, which is what makes a
        # value read out of a listing usable as a filter unchanged.
        listed(tools, %({"project":"+Home"})).should be_empty
      end
    end

    it "bounds a listing that would otherwise be too large to receive" do
      with_big_task_note do |tools, id|
        # Both numbers are measured, not felt. The uncapped listing is
        # the payload the client refused in #298; the default is a
        # fraction of it, which is the entire fix.
        whole = tools.call("burl_task_list", args(%({"note_id":#{id},"limit":#{BIG_TASKS}})))
        whole.bytesize.should be > 60_000
        JSON.parse(whole)["open"]["truncated"].should be_false
        JSON.parse(whole)["open"]["tasks"].as_a.size.should eq(BIG_TASKS)

        capped = tools.call("burl_task_list", args(%({"note_id":#{id}})))
        # 18_000, and the history of this number is the history of the
        # default. #298 wrote 30_000 for fifty rows; #292's `adopted`
        # and #291's four nesting fields pushed it to 33_354 measured,
        # so the bound became 34_000. #539 halved the default to 25 on a
        # client refusal at 75,214 characters, which halves this too.
        #
        # A bound that moves when a field is added is the bound doing
        # its job. The *ratio* below is the assertion carrying #298's
        # actual claim, and it survives every one of those moves.
        capped.bytesize.should be < 18_000
        capped.bytesize.should be < whole.bytesize // 2

        listing = JSON.parse(capped)["open"]
        # The pair that makes a cut honest rather than silent: `count`
        # is everything the filters matched, `tasks` is what fitted, and
        # `truncated` says the two disagree. A model reading `count: 159`
        # over fifty rows knows to narrow or to ask, where one reading
        # fifty rows and nothing else would believe it had seen the note.
        listing["count"].should eq(BIG_TASKS)
        listing["truncated"].should be_true
        listing["tasks"].as_a.size.should eq(Burl::MCP::Tools::DEFAULT_TASK_LIMIT)
        # Addresses, not a summary: a truncated listing is still usable
        # for the thing the tool is for.
        listing["tasks"].as_a.first["line"].should eq(0)
        listing["tasks"].as_a.last["line"].should eq(Burl::MCP::Tools::DEFAULT_TASK_LIMIT - 1)
      end
    end

    it "counts what the filters matched, not what the page carried" do
      with_big_task_note do |tools, id|
        # One completed line, so the split has something to do here
        # rather than being a no-op over a uniform fixture.
        JSON.parse(tools.call("burl_task_complete", args(%({"note_id":#{id},"line":0}))))["changed"]
          .should be_true

        listing = JSON.parse(tools.call("burl_task_list",
          args(%({"note_id":#{id},"limit":10}))))
        # 158 open, ten of them listed. `count` answering "10" would be
        # a number a caller cannot use for anything -- it is already the
        # length of the array beside it.
        listing["open"]["count"].should eq(BIG_TASKS - 1)
        listing["open"]["tasks"].as_a.size.should eq(10)
        listing["open"]["truncated"].should be_true

        # And a list narrow enough to fit is not reported as cut. The
        # single completed line is that list since #539, where it used
        # to be a `done: true` filter over the same note.
        fits = JSON.parse(tools.call("burl_task_list",
          args(%({"note_id":#{id},"include_done":true}))))["done"]
        fits["count"].should eq(1)
        fits["truncated"].should be_false
        fits["tasks"].as_a.size.should eq(1)
      end
    end

    it "pages a list into a partition -- no task twice, none missing (#539)" do
      with_paged_task_note do |tools, id|
        limit = 50
        # The fixture is the control: both lists are longer than one
        # page, so a tool that ignored `offset` entirely would hand back
        # page one four times and fail on the very first duplicate.
        PAGED_TASKS_OPEN.should be > limit
        PAGED_TASKS_DONE.should be > limit

        {"open" => PAGED_TASKS_OPEN, "done" => PAGED_TASKS_DONE}.each do |list, total|
          walked = [] of Int32
          offset = 0
          # **The bound is not defensive tidiness; it is what converts a
          # hang into a red.** Do not remove it as noise.
          #
          # A tool that ignored `offset` answers page one for ever, so
          # `while page.size > 0` -- which is how this was first written
          # -- cannot terminate against exactly the behaviour #539
          # exists to remove. Measured: the suite stopped dead at 109
          # examples, no failure, no output, no timeout. That is worse
          # than a control that cannot fail, because a red at least
          # prints, and silence is the one signal that reads as "still
          # working".
          #
          # Two pages of slack over what the list needs, so a tool that
          # overruns shows up in the assertions below -- `walked.size`
          # against the list's own total -- rather than in a stall.
          ((total // limit) + 2).times do
            page = page_lines(tools, id, list, offset, limit)
            break if page.empty?
            walked.concat(page)
            offset += limit
          end

          # Partition, both halves of the word asserted: every task
          # exactly once (`uniq` cannot shrink it) and every task at all
          # (the size is the list's own reported total).
          walked.size.should eq(total)
          walked.uniq.size.should eq(total)
          # And in the note's own order across the page boundaries,
          # which is what makes "page 2" mean the next fifty rather than
          # fifty arbitrary ones.
          walked.should eq(walked.sort)
        end
      end
    end

    it "partitions the note's tasks between the two lists, arithmetically (#539)" do
      with_paged_task_note do |tools, id|
        listing = JSON.parse(tools.call("burl_task_list", args(%({"note_id":#{id}}))))
        # The free control the split buys: the two counts against a
        # direct count of the note's task lines, taken here off the
        # fixture's own text rather than off either number being
        # checked. A task counted twice or dropped between the lists
        # cannot survive this, and nobody has to enumerate which one.
        direct = PAGED_TASKS_BODY.lines.count { |line| !line.blank? }
        direct.should eq(PAGED_TASKS)
        (listing["open"]["count"].as_i + listing["done"]["count"].as_i).should eq(direct)
        listing["open"]["count"].as_i.should eq(PAGED_TASKS_OPEN)
        listing["done"]["count"].as_i.should eq(PAGED_TASKS_DONE)
      end
    end

    it "keeps line an address across a page boundary (#539)" do
      with_paged_task_note do |tools, id, notes|
        # The third page, so this is not the un-paged path wearing an
        # `offset` argument: nothing on it is reachable without one.
        page = page_lines(tools, id, "open", 100, 50)
        page.should_not be_empty
        line = page.first

        before = Burl::Blocks.split(notes.find(id).not_nil!.body)
        before[line].should_not start_with("x ")

        JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{id},"line":#{line}}))))["changed"].as_bool.should be_true

        after = Burl::Blocks.split(notes.find(id).not_nil!.body)
        # That line and no other: `offset` moves which rows are sent and
        # must not move what the number on a row means. A `line` that
        # had become a position within the page would land this write
        # 100 lines up the note, on a task nobody asked about, and every
        # other assertion here would still pass.
        after[line].should start_with("x ")
        after.size.should eq(before.size)
        before.each_with_index do |text, index|
          after[index].should eq(text) unless index == line
        end
      end
    end

    it "refuses a negative offset, and answers an offset past the end (#539)" do
      with_paged_task_note do |tools, id|
        # Refused rather than clamped, on `limit`'s reasoning: a caller
        # that asked for -5 has a wrong model of what it is receiving,
        # and page one would leave that model intact.
        expect_raises(Burl::MCP::Tools::ToolFailure, /offset must be 0 or greater/) do
          tools.call("burl_task_list", args(%({"note_id":#{id},"offset":-1})))
        end

        # Past the end is not an error, though: it is a caller that has
        # finished paging, and the honest answer is an empty page beside
        # the count it already knew.
        past = JSON.parse(tools.call("burl_task_list",
          args(%({"note_id":#{id},"offset":#{PAGED_TASKS * 2}}))))["open"]
        past["tasks"].as_a.should be_empty
        past["count"].as_i.should eq(PAGED_TASKS_OPEN)
        # `truncated` is `offset + tasks.size < count`, so it is
        # **false** here -- which is the useful reading rather than a
        # surprising one. It answers "is there a page after this one",
        # and past the end there is not. What tells a caller it
        # overshot is `offset` beside `count`, and it has both.
        past["truncated"].as_bool.should be_false
        past["offset"].as_i.should eq(PAGED_TASKS * 2)
      end
    end

    it "reports a fingerprint that changes when paging stops partitioning (#539)" do
      with_paged_task_note do |tools, id|
        limit = 50
        first = JSON.parse(tools.call("burl_task_list",
          args(%({"note_id":#{id},"limit":#{limit}}))))
        fingerprint = first["fingerprint"].as_s
        fingerprint.size.should eq(64)

        # Identity is the fixture's own `id:` pair and emphatically NOT
        # `line`. A write above the cursor moves every line number below
        # it, so two pages compared by address agree on nothing whether
        # or not a task was repeated -- the comparison would come back
        # empty for the right reason and the wrong one at once, and the
        # positive control below would silently be measuring nothing.
        #
        # It was written by line first, and **it failed safe**: red on a
        # tree where the repeat was genuinely happening, rather than
        # green. Worth recording which way it fell, because the same
        # mistake pointing the other way is a control that passes
        # forever and ships the defect it was built to catch.
        ids = ->(rows : Array(JSON::Any)) { rows.map(&.["pairs"]["id"].as_s) }

        # The negative control, and it has to come first: with nothing
        # written in between, the fingerprint holds and the two pages
        # share no task. Without this, everything below is satisfied by
        # a fingerprint that simply changes on every call.
        second = JSON.parse(tools.call("burl_task_list",
          args(%({"note_id":#{id},"offset":#{limit},"limit":#{limit}}))))
        second["fingerprint"].as_s.should eq(fingerprint)
        page_one = ids.call(first["open"]["tasks"].as_a)
        page_one.size.should eq(limit)
        (page_one & ids.call(second["open"]["tasks"].as_a)).should be_empty

        # Now the positive one: a second writer puts a line in front of
        # everything, between the two pages. `offset` counts positions,
        # so every open task shifts down one and page two hands back a
        # task page one already carried.
        tools.call("burl_task_create",
          args(%({"note_id":#{id},"text":"Something somebody else added","before_line":0})))

        after = JSON.parse(tools.call("burl_task_list",
          args(%({"note_id":#{id},"offset":#{limit},"limit":#{limit}}))))
        # The defect, asserted rather than left unmeasured: this is what
        # `offset` does to a moving population, and it is the whole
        # reason the field below exists. A cursor by identity would not
        # do it; one is not available at this layer, and pretending the
        # problem away is what this example refuses to do.
        (page_one & ids.call(after["open"]["tasks"].as_a)).should_not be_empty

        # And the thing that makes it detectable instead of silent. A
        # caller comparing this against the fingerprint it paged from
        # knows its partition is void and starts again; without it, the
        # repeat above arrives looking exactly like data.
        after["fingerprint"].as_s.should_not eq(fingerprint)
        after["fingerprint"].as_s.size.should eq(64)
      end
    end

    it "fingerprints the population rather than the note, so every listing has one (#539)" do
      with_paged_task_note do |tools, id, notes|
        # A second note, because with one the two listings below have
        # the *same* population and would agree for a reason that has
        # nothing to do with the fingerprint working. The first version
        # of this example did not have it and passed nothing: the
        # digests matched, correctly, and asserted only that the fixture
        # held one note.
        notes.create(nil, "Elsewhere", body: "2026-09-01 A task in another note\n",
          format: Burl::Tasks::FORMAT)

        # The listing over *every* note is the largest one there is and
        # the one most likely to be paged, so it is the last place a
        # guard may be vacuous. A stored note hash has nothing to read
        # here and would have been emitted as null -- and `null == null`
        # reads as "unchanged" to a caller doing exactly the comparison
        # the description asks for.
        every = JSON.parse(tools.call("burl_task_list", args("{}")))["fingerprint"].as_s
        every.size.should eq(64)

        one = JSON.parse(tools.call("burl_task_list",
          args(%({"note_id":#{id}}))))["fingerprint"].as_s
        one.size.should eq(64)
        # Different populations, different fingerprints -- the note's
        # tasks are a subset of every note's, so a digest that ignored
        # its input would collide here.
        one.should_not eq(every)

        # And it is not the stored note hash wearing a new name.
        stored = JSON.parse(tools.call("burl_note_read", args(%({"id":#{id}}))))["hash"].as_s
        one.should_not eq(stored)
      end
    end

    it "does not restart a caller's paging because the note was renamed (#539)" do
      with_paged_task_note do |tools, id|
        before = JSON.parse(tools.call("burl_task_list", args(%({"note_id":#{id}}))))
        was = JSON.parse(tools.call("burl_note_read", args(%({"id":#{id}}))))["hash"].as_s

        # The positive control for choosing a digest of the population
        # over `Merkle#hash_of`, and the only form that argument can
        # take which is able to go red. A rename moves the note hash --
        # `Merkle.serialize_note` carries the title -- and moves no
        # task. Paging on the note hash would send a caller back to page
        # one because somebody retitled the note.
        tools.call("burl_note_rename", args(%({"id":#{id},"title":"Open, renamed"})))

        now = JSON.parse(tools.call("burl_note_read", args(%({"id":#{id}}))))["hash"].as_s
        now.should_not eq(was)

        after = JSON.parse(tools.call("burl_task_list", args(%({"note_id":#{id}}))))
        after["fingerprint"].as_s.should eq(before["fingerprint"].as_s)
        # Not vacuously equal: the rows really did come back, and the
        # order they page in cannot drift under a rename either, since
        # `Tasks#all` is `ORDER BY id` and an id is immutable.
        after["open"]["tasks"].as_a.should_not be_empty
        after["open"]["tasks"].as_a.map(&.["line"].as_i)
          .should eq(before["open"]["tasks"].as_a.map(&.["line"].as_i))

        # The limitation, asserted rather than left to be found: the
        # fingerprint guards the PARTITION and not the CONTENT of rows
        # already held. `note_title` rides on every row, so it changed
        # under an unchanged fingerprint -- which is correct, and reads
        # like a bug to anybody who meets it without this example.
        before["open"]["tasks"].as_a.first["note_title"].as_s.should eq("Open")
        after["open"]["tasks"].as_a.first["note_title"].as_s.should eq("Open, renamed")
      end
    end

    it "moves the fingerprint when the text moves and the counts do not (#539)" do
      with_paged_task_note do |tools, id|
        before = JSON.parse(tools.call("burl_task_list", args(%({"note_id":#{id}}))))
        fingerprint = before["fingerprint"].as_s

        # A rewrite in place: same line, same task, same number of open
        # and done tasks. This is the population change that a guard
        # built on counts -- the cheap alternative -- cannot see at all,
        # and it is not exotic: it is somebody editing a line.
        tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":0,"text":"Rewritten by somebody else"})))

        after = JSON.parse(tools.call("burl_task_list", args(%({"note_id":#{id}}))))
        after["open"]["count"].should eq(before["open"]["count"])
        after["done"]["count"].should eq(before["done"]["count"])
        after["fingerprint"].as_s.should_not eq(fingerprint)
      end
    end

    it "refuses a task limit outside the shared range instead of clamping it" do
      with_tasks do |tools|
        # The same range, the same refusal and the same message as the
        # three tools that had `limit` first (#298): a caller that has
        # read one of these contracts has read all of them.
        expect_raises(Burl::MCP::Tools::ToolFailure, /limit must be between 1 and 2000/) do
          tools.call("burl_task_list", args(%({"limit":0})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /limit must be between 1 and 2000/) do
          tools.call("burl_task_list", args(%({"limit":100000})))
        end
      end
    end

    it "advertises the cap, so a caller can lift it without reading source" do
      # A parameter the schema does not publish is a parameter no client
      # will ever send, which would leave the default as the only answer
      # this tool can give -- the half-fix #298 is most likely to get.
      list = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_task_list" }.not_nil!
      properties = JSON.parse(list.input_schema)["properties"]
      limit = properties["limit"]
      limit["type"].should eq("integer")
      limit["description"].as_s.should contain("#{Burl::MCP::Tools::DEFAULT_TASK_LIMIT}")
      limit["description"].as_s.should contain("#{Burl::MCP::Tools::MAX_CHANGE_LIMIT}")
      list.description.should contain("truncated")
      list.description.should contain("count")

      # #539's two new arguments, on the same reasoning: `limit` without
      # `offset` can only ever answer "the first N", and a done list
      # nothing can ask for is a done list that does not exist.
      properties["offset"]["type"].should eq("integer")
      properties["include_done"]["type"].should eq("boolean")
      # And the argument that is gone is gone from the schema too, so no
      # client is told to send the thing the tool now refuses.
      properties.as_h.has_key?("done").should be_false
    end

    it "tells a caller what paging cannot promise, rather than only how to page (#539)" do
      # `offset` counts positions, so pages partition only while the
      # population holds still. That limitation is a property of the
      # design and not a bug to be fixed later, which means the only
      # honest place for it is the tool's own description -- a caller
      # that reads the schema and not this repo has to learn it there.
      list = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_task_list" }.not_nil!
      list.description.should contain("FOR AS LONG AS fingerprint IS UNCHANGED")
      list.description.should contain("start over if it moved")
      # And what `fingerprint` is, since the obvious guess is wrong and
      # the wrong guess is the dangerous one: a caller that took it for
      # the stored note hash would believe it could compare the two.
      # The full account moved to the "tasks" help topic, which the description
      # names (plan 1689); the wrong guess still has to be answerable from the surface.
      list.description.should contain("burl_help topic \"tasks\"")
      topic = Burl::MCP::Tools::HELP_TOPICS["tasks"]
      topic.should contain("digest of the tasks this call matched")
      topic.should contain("NOT the note hash burl_note_read returns")
    end

    it "frames a capped task listing as one line, addresses and all" do
      with_big_task_note do |tools, id|
        # The transport rule, asked of the payload that was too big to
        # send: one JSON object, one line, whatever the note's text is.
        protocol = Burl::MCP::Protocol.new(tools)
        request = %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":) +
                  %({"name":"burl_task_list","arguments":{"note_id":#{id}}}})
        response = protocol.handle_line(request).not_nil!
        response.should_not contain('\n')
        JSON.parse(response)["result"]["content"][0]["text"].as_s.should_not be_empty
      end
    end

    it "leaves the opinion about what a date is in one place" do
      with_tasks do |tools|
        listed(tools, %({"due_before":"2026-09-02"})).map(&.["line"].as_i).should eq([3])
        # A task with no `due:` is not "due before" anything, which is
        # why this drops two of the three rather than keeping them.
        listed(tools, %({"due_before":"2026-08-01"})).should be_empty

        # A date token that is not a date is refused rather than quietly
        # ignored: a filter that stopped filtering would answer a
        # different question than the one asked, and look like an answer.
        # `2026-13-45` is the interesting one -- it passes the shape and
        # fails the calendar, and `Todotxt.parse_date` is the only thing
        # in the codebase that knows the difference.
        expect_raises(Burl::MCP::Tools::ToolFailure, /due_before must be a YYYY-MM-DD date/) do
          tools.call("burl_task_list", args(%({"due_before":"tomorrow"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /due_before must be a YYYY-MM-DD date/) do
          tools.call("burl_task_list", args(%({"due_before":"2026-13-45"})))
        end
      end
    end

    it "says a note holds no task grammar rather than saying it has no tasks" do
      with_tools do |tools, notes|
        # `Tasks#of` answers an empty array both for a task note with no
        # tasks and for a note no grammar even reads. That is right for
        # a renderer and dangerous for a model, which reads "you are
        # done" about a note whose every line is work -- so for a format
        # outside the pair both tools raise, naming the format the note
        # actually has.
        scratch = notes.create(nil, "Scratch", body: "Call Mom @Phone +Family", format: "plain")
        expect_raises(Burl::MCP::Tools::ToolFailure, /has format "plain"/) do
          tools.call("burl_task_list", args(%({"note_id":#{scratch.id}})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /has format "plain"/) do
          tools.call("burl_task_complete", args(%({"note_id":#{scratch.id},"line":0})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /No note with id 404/) do
          tools.call("burl_task_list", args(%({"note_id":404})))
        end

        # A markdown note is inside the pair since #273, so *its* empty
        # list is honest -- a checkbox is exactly what a markdown task
        # would look like, and this prose has none. Completing still
        # refuses, per line, because no line here is a task.
        prose = notes.create(nil, "Prose", body: "Call Mom @Phone +Family")
        empty = JSON.parse(tools.call("burl_task_list", args(%({"note_id":#{prose.id}}))))
        # Both lists, because an honest empty answer since #539 is two
        # zeroes and not one: a caller that read `open.count: 0` alone
        # could still wonder whether the note's tasks were all done.
        empty["open"]["count"].as_i.should eq(0)
        empty["done"]["count"].as_i.should eq(0)
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 0/) do
          tools.call("burl_task_complete", args(%({"note_id":#{prose.id},"line":0})))
        end
      end
    end

    it "completes one line and leaves every other byte of the note alone" do
      with_tasks do |tools, notes, id|
        result = JSON.parse(tools.call("burl_task_complete", args(%({"note_id":#{id},"line":3}))))
        result["changed"].as_bool.should be_true
        result["before"].as_s.should eq("(A) Pay rent +Home due:2026-09-01")
        result["task"]["completion_date"].as_s.should eq(Time.local.to_s("%Y-%m-%d"))

        expected = Burl::Blocks.split(TASKS_BODY)
        # The completion date sits directly after the `x`, which is the
        # format's rule and not a preference: a reader that finds `(A)`
        # there instead takes the rest of the line as task text and loses
        # the date. `TodoLine#completed` moves the priority behind the
        # dates for exactly this reason -- see its own comment, and the
        # transition examples in `todotxt_spec.cr`.
        expected[3] = "x #{Time.local.to_s("%Y-%m-%d")} #{Time.local.to_s("%Y-%m-%d")} (A) Pay rent +Home due:2026-09-01"
        # Byte for byte, which is what catches a body rebuilt out of
        # parsed tasks: that version is *also* three correct task lines,
        # and it has silently lost all three blank lines between them.
        notes.find(id).not_nil!.body.should eq(Burl::Blocks.join(expected))
        Burl::Blocks.split(notes.find(id).not_nil!.body).size.should eq(6)
      end
    end

    it "is the write burl_note_set_body is, not a second one" do
      with_tasks do |tools, notes, id, db|
        # The same edit, reached the other way, on a twin note in the
        # same database. The claim is that the two are
        # *indistinguishable* afterwards and not merely equal in their
        # text: `set_body` is where D7's link resync, the block rows and
        # the content hash all hang off, so a second write path that only
        # understood tasks would be a second set of those obligations to
        # keep in step -- and the first one to fall behind would fail
        # silently.
        typed_out = Burl::Blocks.split(TASKS_BODY)
        typed_out[3] = "x #{Time.local.to_s("%Y-%m-%d")} #{Time.local.to_s("%Y-%m-%d")} (A) Pay rent +Home due:2026-09-01"
        typed_out = Burl::Blocks.join(typed_out)

        twin = notes.create(nil, "Chores", body: TASKS_BODY, format: Burl::Tasks::FORMAT)
        tools.call("burl_task_complete", args(%({"note_id":#{id},"line":3})))
        # By `base` and `lines`: a forced body no longer replaces a line with
        # text (plan 284 slice 1), and this write is the one a person's
        # editor and an assistant's read-then-write both reach.
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{twin.id}}))))
        edited = Burl::Blocks.split(typed_out).map_with_index { |text, i| {stable_id: read["blocks"][i].as_s, text: text} }
        tools.call("burl_note_set_body",
          args(%({"id":#{twin.id},"lines":#{edited.to_json},"base":#{read["hash"].as_s.to_json}})))

        blocks = Burl::Blocks.new(db.db)
        notes.find(id).not_nil!.body.should eq(notes.find(twin.id).not_nil!.body)
        # Line for line, which is the half of "the same write" that
        # comparing bodies cannot see: `notes.body` is a `group_concat`
        # over these rows, so a path that wrote the body without them
        # would still read back correctly and hash to something else.
        blocks.of(id).map(&.text).should eq(blocks.of(twin.id).map(&.text))
        # And the tree still describes the rows. The content hashes
        # themselves cannot be compared -- a block's `stable_id` is
        # inside its note's hash, so two notes independently carrying the
        # same words are *supposed* to hash differently -- but a write
        # that skipped the rehash leaves this false.
        notes.merkle.consistent?.should be_true
      end
    end

    it "refuses an address that is a blank line or past the end" do
      with_tasks do |tools, notes, id|
        # Line 4 is blank. This is the exact call a caller that indexed
        # into `Todotxt.parse` would make for the third task, and the
        # whole reason the address is a body line: it fails loudly here
        # instead of writing `x ` onto nothing and leaving the task open.
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 4 of note #{id}/) do
          tools.call("burl_task_complete", args(%({"note_id":#{id},"line":4})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 99/) do
          tools.call("burl_task_complete", args(%({"note_id":#{id},"line":99})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: line/) do
          tools.call("burl_task_complete", args(%({"note_id":#{id}})))
        end
        # And none of the three wrote anything.
        notes.find(id).not_nil!.body.should eq(TASKS_BODY)
      end
    end

    it "does not restamp a task that is already done" do
      with_tasks do |tools, notes, id|
        # Line 5 was completed on the 20th. A model retries -- that is
        # what models do -- and the date says when the task was
        # completed, so a retry must not rewrite history to say now.
        result = JSON.parse(tools.call("burl_task_complete", args(%({"note_id":#{id},"line":5}))))
        result["changed"].as_bool.should be_false
        result["task"]["completion_date"].as_s.should eq("2026-08-20")
        notes.find(id).not_nil!.body.should eq(TASKS_BODY)
      end
    end

    it "clears the completion date when it clears the marker" do
      with_tasks do |tools, notes, id|
        result = JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{id},"line":5,"done":false}))))
        result["changed"].as_bool.should be_true
        result["task"]["done"].as_bool.should be_false
        result["task"]["completion_date"].raw.should be_nil

        # Both, together. `to_line` refuses to write a completion date
        # onto an open line for a reason: the format's first date there
        # *is* the creation date, so a date left behind would read back
        # as one and the task would claim to have been created on the day
        # it was reopened.
        reopened = Burl::Blocks.split(notes.find(id).not_nil!.body)[5]
        reopened.should eq("Old thing +Home")
        Todotxt.parse_line(reopened).creation_date.should be_nil
      end
    end

    it "completes every task its own listing addressed" do
      with_tasks do |tools, notes, id|
        # The contract between the two tools exercised rather than
        # described: whatever the list reports is what complete takes,
        # for every row, with nothing in between to adjust it.
        listed(tools, "{}").each do |task|
          tools.call("burl_task_complete",
            args(%({"note_id":#{task["note_id"]},"line":#{task["line"]}})))
        end
        listed(tools, "{}").should be_empty
        listed_done(tools, %({"include_done":true})).size.should eq(3)
        # Still three tasks in a six-line note: nothing was added,
        # removed, joined or reflowed on the way through.
        Burl::Blocks.split(notes.find(id).not_nil!.body).size.should eq(6)
      end
    end

    it "lists markdown checkboxes with the same addressing contract, sourced" do
      with_markdown_tasks do |tools, notes, id|
        result = JSON.parse(tools.call("burl_task_list", args(%({"note_id":#{id},"include_done":true}))))
        # Two of three open, one `[X]` -- the split reads a markdown
        # checkbox exactly as it reads a todotxt marker, which is the
        # claim worth asserting on a grammar that has no `x ` to see.
        result["open"]["count"].as_i.should eq(2)
        result["done"]["count"].as_i.should eq(1)

        # Line 6 -- the fenced `- [ ]` -- is not here, and line 9 is the
        # wrapped item's *checkbox* line: the two facts that make this a
        # parse and not a grep.
        rows = (result["open"]["tasks"].as_a + result["done"]["tasks"].as_a)
          .sort_by(&.["line"].as_i)
        rows.map(&.["line"].as_i).should eq([2, 3, 9])
        # `[X]` reads as done; nothing below ever writes a capital back.
        rows.map(&.["done"].as_bool).should eq([false, true, false])

        lines = Burl::Blocks.split(MD_TASKS_BODY)
        rows.each do |task|
          task["source"].as_s.should eq("markdown")
          task["raw"].as_s.should eq(lines[task["line"].as_i])
          # The todotxt-only fields are present and empty, not absent:
          # one row shape for both grammars. Every line of this fixture
          # is prose with a box on it -- burl has written none of them,
          # which `adopted` says outright so a client is not left to
          # infer it from a null (#292).
          task["adopted"].as_bool.should be_false
          task["priority"].raw.should be_nil
          task["due"].raw.should be_nil
          task["pairs"].as_h.should be_empty
          task["projects"].as_a.should be_empty
          task["contexts"].as_a.should be_empty
        end

        # And the pre-#273 rows now say where they came from too.
        with_tasks do |todo_tools|
          listed_all(todo_tools, "{}").map(&.["source"].as_s).should eq(%w[todotxt todotxt todotxt])
        end
      end
    end

    it "keeps the todotxt filters off markdown lines burl has not written" do
      with_markdown_tasks do |tools|
        # `+NotATag` is right there in a listed task's text, and the
        # filter must not see it: in markdown prose it is a word, and a
        # filter that read it would mint projects out of sentences.
        # Stated in the tool description as a decision, asserted here so
        # it stays one. #292 narrowed the rule from "no markdown task"
        # to "no *unadopted* one" and this fixture is entirely
        # unadopted, so the answers are unchanged.
        listed_all(tools, "{}").map(&.["line"].as_i).should eq([2, 3, 9])
        listed(tools, %({"project":"NotATag"})).should be_empty
        listed(tools, %({"context":"NotATag"})).should be_empty
        listed(tools, %({"due_before":"2100-01-01"})).should be_empty
        # `done` is grammar-neutral and keeps working.
        listed_done(tools, %({"include_done":true})).map(&.["line"].as_i).should eq([3])
      end
    end

    it "reads an adopted markdown item's todotxt fields and filters on them" do
      with_tools do |tools, notes|
        # The same sentence on two lines, one carrying the creation date
        # burl stamps on every task line it writes and one not. #292's
        # ruling is that the date is the whole of the difference, and
        # every field and every filter below separates the pair.
        note = notes.create(nil, "Plan", format: Burl::Tasks::MARKDOWN_FORMAT,
          body: "- [ ] (A) 2026-09-02 Call Mom @phone +Family due:2026-09-10 est:2h\n" \
                "- [ ] Call Dad @phone +Family due:2026-09-10")

        rows = listed(tools, %({"note_id":#{note.id}}))
        rows.map(&.["adopted"].as_bool).should eq([true, false])

        adopted = rows.first
        adopted["priority"].as_s.should eq("A")
        adopted["creation_date"].as_s.should eq("2026-09-02")
        adopted["due"].as_s.should eq("2026-09-10")
        adopted["pairs"].as_h.keys.sort.should eq(["due", "est"])
        adopted["projects"].as_a.map(&.as_s).should eq(["Family"])
        adopted["contexts"].as_a.map(&.as_s).should eq(["phone"])

        prose = rows[1]
        prose["priority"].raw.should be_nil
        prose["due"].raw.should be_nil
        prose["pairs"].as_h.should be_empty
        prose["projects"].as_a.should be_empty

        # And the filters agree with the payload, which is the property
        # that has to hold: a filter must never return a row whose own
        # fields say it carries nothing to have matched.
        listed(tools, %({"note_id":#{note.id},"project":"Family"}))
          .map(&.["line"].as_i).should eq([0])
        listed(tools, %({"note_id":#{note.id},"context":"phone"}))
          .map(&.["line"].as_i).should eq([0])
        listed(tools, %({"note_id":#{note.id},"due_before":"2100-01-01"}))
          .map(&.["line"].as_i).should eq([0])
      end
    end

    it "completes an adopted markdown item on both sides at once" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Plan", format: Burl::Tasks::MARKDOWN_FORMAT,
          body: "- [ ] 2026-09-02 Call Mom +Family")
        today = Time.local.to_s("%Y-%m-%d")

        result = JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{note.id},"line":0}))))
        result["changed"].as_bool.should be_true
        # The completion date *and* the cell, in #584's form: the checked
        # box is the done mark, so no todo.txt `x` goes behind it (Paul,
        # 2026-09-26).
        result["task"]["raw"].as_s.should eq("- [x] #{today} 2026-09-02 Call Mom +Family")
        result["task"]["done"].as_bool.should be_true
        result["task"]["completion_date"].as_s.should eq(today)
        result["task"]["creation_date"].as_s.should eq("2026-09-02")
        notes.find(note.id).not_nil!.body
          .should eq("- [x] #{today} 2026-09-02 Call Mom +Family")

        # A second call changes nothing, so a retry cannot restamp the
        # date -- the markdown reading of the rule the todotxt path has
        # had since #181.
        JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{note.id},"line":0}))))["changed"].as_bool.should be_false

        # And reopening gives back the line that was there, byte for
        # byte: ADR-0031's complete/reopen identity, arrived at through
        # the sentinel.
        JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{note.id},"line":0,"done":false}))))["changed"].as_bool.should be_true
        notes.find(note.id).not_nil!.body.should eq("- [ ] 2026-09-02 Call Mom +Family")
      end
    end

    it "completes a markdown task by flipping one checkbox cell" do
      with_markdown_tasks do |tools, notes, id|
        result = JSON.parse(tools.call("burl_task_complete", args(%({"note_id":#{id},"line":2}))))
        result["changed"].as_bool.should be_true
        result["before"].as_s.should eq("- [ ] first +NotATag")
        result["task"]["source"].as_s.should eq("markdown")
        result["task"]["done"].as_bool.should be_true
        result["task"]["raw"].as_s.should eq("- [x] first +NotATag")

        # Byte for byte, whole body: one character changed, nothing
        # reflowed, the fence and the wrap untouched -- the same
        # assertion the todotxt twin of this spec makes, because it is
        # the same promise ("a body write and nothing else").
        expected = Burl::Blocks.split(MD_TASKS_BODY)
        expected[2] = "- [x] first +NotATag"
        notes.find(id).not_nil!.body.should eq(Burl::Blocks.join(expected))
      end
    end

    it "leaves a shouted [X] alone and reopens it to [ ]" do
      with_markdown_tasks do |tools, notes, id|
        # Already done: no write, and the author's capital survives --
        # the markdown reading of "do not restamp what is already true".
        result = JSON.parse(tools.call("burl_task_complete", args(%({"note_id":#{id},"line":3}))))
        result["changed"].as_bool.should be_false
        notes.find(id).not_nil!.body.should eq(MD_TASKS_BODY)

        # Reopening writes the one cell, and a later complete writes the
        # lowercase x -- the only spelling this side ever produces.
        JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{id},"line":3,"done":false}))))["changed"].as_bool.should be_true
        Burl::Blocks.split(notes.find(id).not_nil!.body)[3].should eq("- [ ] second")
        tools.call("burl_task_complete", args(%({"note_id":#{id},"line":3})))
        Burl::Blocks.split(notes.find(id).not_nil!.body)[3].should eq("- [x] second")
      end
    end

    it "refuses a markdown address that is not a checkbox line" do
      with_markdown_tasks do |tools, notes, id|
        # Line 10 is the wrapped item's continuation -- part of a task's
        # text, but there is no checkbox there to flip. Line 6 is the
        # fenced impostor. Both are the addresses a caller that grepped
        # the body instead of reading the listing would produce.
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 10 of note #{id}/) do
          tools.call("burl_task_complete", args(%({"note_id":#{id},"line":10})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 6 of note #{id}/) do
          tools.call("burl_task_complete", args(%({"note_id":#{id},"line":6})))
        end
        notes.find(id).not_nil!.body.should eq(MD_TASKS_BODY)
      end
    end

    it "saves, because completing a task changes the served database" do
      # In `MUTATING` for the reason every body write is: with WAL
      # auto-checkpointing off, a write that only reached SQLite leaves
      # committed rows in the `-wal` sidecar rather than in the one
      # portable file, and leaves ADR-0011's derived tail stale. Creating
      # and editing a task are body writes the same way — a task is a
      # line of a note, and both end in the same `#set_body` call.
      Burl::MCP::Tools::MUTATING.includes?("burl_task_complete").should be_true
      Burl::MCP::Tools::MUTATING.includes?("burl_task_create").should be_true
      Burl::MCP::Tools::MUTATING.includes?("burl_task_edit").should be_true
      # And deleting one (#295), which is a body write through a
      # different method — `Notes#merge_body_lines` rather than
      # `#merge_body` — and owes the file exactly the same save. That is
      # the way this membership could have been missed.
      Burl::MCP::Tools::MUTATING.includes?("burl_task_delete").should be_true
      # And moving one (#363), which is the same write on the same path
      # -- lines changing slots rather than one line changing text.
      Burl::MCP::Tools::MUTATING.includes?("burl_task_move").should be_true
      Burl::MCP::Tools::MUTATING.includes?("burl_task_list").should be_false
    end

    it "reaches no database but the one the client's config chose" do
      # ADR-0015's boundary is reach, not authorship, and these six are
      # the newest chance to have broken it. The shape that would take is
      # an argument naming a file, so this looks at the published schemas
      # rather than trusting the implementation -- a property added later
      # has to answer for itself here.
      definitions = Burl::MCP::Tools::DEFINITIONS.select(&.name.starts_with?("burl_task_"))
      definitions.map(&.name).sort.should eq([
        "burl_task_complete", "burl_task_create", "burl_task_delete",
        "burl_task_edit", "burl_task_list", "burl_task_move",
        # Plan 430 slice 1b: two notes by rowid and a project name.
        "burl_task_move_to_note",
      ])
      definitions.each do |definition|
        JSON.parse(definition.input_schema)["properties"].as_h.each do |name, schema|
          # Every argument either addresses a note *in this database* by
          # its rowid, or is a filter value. None of them is a path.
          name.should_not match(/path|file|database|url/i)
          ["integer", "string", "boolean"].should contain(schema["type"].as_s)
        end
      end
    end

    it "teaches a client the markdown rules without it reading source" do
      # #273's contract lives in the descriptions as much as in the
      # behaviour: a client that never opens tools.cr has to learn that
      # rows carry a source, that markdown notes hold tasks too, and --
      # the one most likely to read as a bug -- which markdown items the
      # todotxt filters skip.
      #
      # #292 is what changed that last clause from "every markdown task,
      # deliberately" to "every *unadopted* one", and the word the spec
      # asks for moved with it. A client reading `projects: []` beside a
      # row that a `+Family` filter did not return has to be able to
      # find out why without opening this file.
      list = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_task_list" }.not_nil!
      list.description.should contain("source")
      list.description.should contain(Burl::Tasks::MARKDOWN_FORMAT)
      list.description.should contain("adopted")
      list.description.should contain("never an unadopted item")

      complete = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_task_complete" }.not_nil!
      complete.description.should contain(Burl::Tasks::MARKDOWN_FORMAT)
      complete.description.should contain("[x]")
      # And that ticking an *adopted* item is the todotxt edit as well
      # as the cell, which is the half a client cannot guess from the
      # tool's name.
      complete.description.should contain("adopted")
    end

    it "tells a client that indentation is structure, since nothing else can (#300)" do
      # #300's first gap, and the named mistake it prevents: a client
      # stripping or normalising leading whitespace on the way in,
      # because nothing told it the whitespace carries meaning. The
      # capability was already there -- indentation round-trips byte for
      # byte -- and the surface said nothing about it anywhere.
      list = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_task_list" }.not_nil!
      list.description.should contain("INDENTATION IS STRUCTURE")
      list.description.should contain("depth")
      list.description.should contain("parent_line")
      list.description.should contain("open_children")

      create = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_task_create" }.not_nil!
      create.description.should contain("parent_line")
      create.description.should contain("SUBTASK")
      create.description.should contain("LINE NUMBERS SHIFT")

      edit = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_task_edit" }.not_nil!
      edit.description.should contain("leading whitespace is NOT")

      # And the server's own instructions, which are what a client reads
      # before it picks a tool at all -- including the client rewriting
      # a whole body through burl_note_set_body, which no task tool's
      # description would ever reach.
      Burl::MCP::Protocol::INSTRUCTIONS.should contain("subtask")
      Burl::MCP::Protocol::INSTRUCTIONS.should contain("leading whitespace")
    end

    it "surfaces every key:value pair a line carries, and keeps due beside them" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Errands",
          body: "Drop off dry cleaning estimate:3h id:42 due:2026-09-05 http://example.com ref:a:b",
          format: Burl::Tasks::FORMAT)
        task = listed(tools, %({"note_id":#{note.id}})).first

        # The generic pairs and the modelled one, side by side: `due`
        # keeps its own field and is also in `pairs`, because the object
        # is the answer to "what does this line carry" and dropping the
        # one key burl models would send a caller restating the sentence
        # without it.
        task["due"].as_s.should eq("2026-09-05")
        pairs = task["pairs"].as_h
        pairs["estimate"].as_s.should eq("3h")
        pairs["id"].as_s.should eq("42")
        pairs["due"].as_s.should eq("2026-09-05")
        # The shard's rule, reported rather than smoothed over. Neither
        # odd token on that line is a pair: `ref:a:b` never was (#282 --
        # a second colon makes a word), and `http://example.com` stopped
        # being one in #302, where a value beginning `//` became a URI
        # authority rather than metadata. Both are the shard's own
        # answer and this tool is not the place for a second opinion,
        # which is why #302 reached the MCP surface as a spec edit and
        # no code change at all.
        pairs.has_key?("http").should be_false
        pairs.has_key?("ref").should be_false
        pairs.size.should eq(3)
      end
    end

    it "appends kv pairs to the line it completes" do
      with_tasks do |tools, notes, id|
        result = JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{id},"line":3,"kv":"estimate:3h id:42"}))))
        result["changed"].as_bool.should be_true

        # After the completion rewrite, at the end of the sentence --
        # where `#with_pair` puts a pair the line does not carry.
        today = Time.local.to_s("%Y-%m-%d")
        lines = Burl::Blocks.split(notes.find(id).not_nil!.body)
        lines[3].should eq("x #{today} #{today} (A) Pay rent +Home due:2026-09-01 estimate:3h id:42")
        # And the completed task reports the pairs it now carries.
        result["task"]["pairs"]["estimate"].as_s.should eq("3h")
        result["task"]["pairs"]["due"].as_s.should eq("2026-09-01")
      end
    end

    it "refuses a kv pair whose key the line already carries" do
      with_tasks do |tools, notes, id|
        # Line 3 carries due:2026-09-01. Completing is an event, and
        # rewriting somebody's due date as a side effect of ticking the
        # box is a loss dressed as an update -- so the refusal names the
        # pair and the tool that *can* set it.
        expect_raises(Burl::MCP::Tools::ToolFailure, /already carries due:2026-09-01/) do
          tools.call("burl_task_complete",
            args(%({"note_id":#{id},"line":3,"kv":"due:2026-10-01"})))
        end
        # A retried completion cannot double-append either: the second
        # call sees the key the first left and refuses.
        tools.call("burl_task_complete", args(%({"note_id":#{id},"line":0,"kv":"estimate:3h"})))
        expect_raises(Burl::MCP::Tools::ToolFailure, /already carries estimate:3h/) do
          tools.call("burl_task_complete", args(%({"note_id":#{id},"line":0,"kv":"estimate:3h"})))
        end
        notes.find(id).not_nil!.body.should eq(TASKS_BODY.sub("Call Mom @Phone +Family",
          "x #{Time.local.to_s("%Y-%m-%d")} #{Time.local.to_s("%Y-%m-%d")} Call Mom @Phone +Family estimate:3h"))
      end
    end

    it "refuses kv on a markdown task, which has no pair vocabulary" do
      with_markdown_tasks do |tools, notes, id|
        # `estimate:3h` on a checkbox item would be prose the listing
        # could never read back as a pair -- #273 keeps the todotxt
        # vocabulary off markdown, and this is the writing half of that.
        expect_raises(Burl::MCP::Tools::ToolFailure, /carries no key:value pairs/) do
          tools.call("burl_task_complete", args(%({"note_id":#{id},"line":2,"kv":"estimate:3h"})))
        end
        notes.find(id).not_nil!.body.should eq(MD_TASKS_BODY)
        # Without kv the same address still ticks the box.
        JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{id},"line":2}))))["changed"].as_bool.should be_true
      end
    end

    it "refuses kv it could not read back, before touching anything" do
      with_tasks do |tools, notes, id|
        # `estimate` is a word, `due:` and `:3h` pairs with a side
        # missing, `due:a:b` a token the shard's lexer reads as no pair
        # at all (#282), and `id:1 id:2` a contradiction every reader
        # resolves by ignoring the second -- which is why the refusal
        # names the offending token. The grammar is the shard's, not a
        # regex of this tool's: each token has to lex as one pair.
        {"estimate", "due:", ":3h", "due:a:b"}.each do |bad|
          expect_raises(Burl::MCP::Tools::ToolFailure,
            /kv must be whitespace-delimited key:value pairs.*#{Regex.escape(bad.inspect)} is not one/) do
            tools.call("burl_task_complete", args(%({"note_id":#{id},"line":0,"kv":"#{bad}"})))
          end
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /sets "id" twice/) do
          tools.call("burl_task_complete", args(%({"note_id":#{id},"line":0,"kv":"id:1 id:2"})))
        end
        notes.find(id).not_nil!.body.should eq(TASKS_BODY)
      end
    end

    it "creates a task with kv pairs as the note's last line" do
      with_tasks do |tools, notes, id|
        # `Time.local`, spelled out rather than asked of
        # `Burl::TaskDates.today`: a spec that took its expected date
        # from the code under test would pass whatever that code
        # decided, "no date at all" included.
        today = Time.local.to_s("%Y-%m-%d")
        result = JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{id},"text":"Book flights +Travel","kv":"estimate:2h"}))))
        created = result["task"]["line"].as_i
        created.should eq(6)

        # One line added, byte for byte, and nothing else moved -- so
        # every line address the listing has already published survives.
        # The date in front of it is ADR-0031's: burl stamps a creation
        # date on every task it writes, in the format's own slot, and
        # the caller's sentence is still written verbatim after it.
        body = notes.find(id).not_nil!.body
        body.should eq(TASKS_BODY + "\n#{today} Book flights +Travel estimate:2h")
        Burl::Blocks.split(body).size.should eq(7)

        # The pair round-trips: the listing reports the new task at the
        # address creation answered, pairs included, and that address
        # completes it.
        travel = listed(tools, %({"note_id":#{id},"project":"Travel"}))
        travel.size.should eq(1)
        travel.first["line"].as_i.should eq(created)
        travel.first["pairs"]["estimate"].as_s.should eq("2h")
        tools.call("burl_task_complete", args(%({"note_id":#{id},"line":#{created}})))
        listed_done(tools, %({"include_done":true})).map(&.["line"].as_i).should contain(created)
      end
    end

    # #300's second gap: the indent was in `raw` and in nothing else, so
    # a client could only recover the structure by measuring bytes and
    # picking its own rule for tabs. These are burl's rule, on the wire.
    it "reports the nesting a listing used to leave a client to measure" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Trip",
          body: "2026-09-01 Plan the trip\n    2026-09-01 Book flights\n" \
                "        2026-09-01 Check passport\nx 2026-09-01 Buy milk\n",
          format: Burl::Tasks::FORMAT)

        rows = listed_all(tools, %({"note_id":#{note.id}}))
        rows.map(&.["depth"].as_i).should eq([0, 1, 2, 0])
        rows.map(&.["parent_line"].as_i?).should eq([nil, 0, 1, nil])
        rows.map(&.["children"].as_i).should eq([1, 1, 0, 0])
        rows.map(&.["open_children"].as_i).should eq([1, 1, 0, 0])
        # The indent is still in `raw` and still absent from `text`,
        # which is the pair #300 named -- what changed is that a client
        # no longer has to notice.
        rows[1]["raw"].as_s.should start_with("    ")
        rows[1]["text"].as_s.should eq("Book flights")
      end
    end

    it "places a new task under a parent, indented the way the note already is" do
      with_tools do |tools, notes|
        today = Time.local.to_s("%Y-%m-%d")
        note = notes.create(nil, "Trip",
          body: "2026-09-01 Plan the trip\n\t2026-09-01 Book flights\n2026-09-01 Buy milk\n",
          format: Burl::Tasks::FORMAT)

        # After the parent's existing subtree, not merely after the
        # parent -- and with the note's own indent character, a tab
        # here, copied from the child that is already there rather than
        # imposed as four spaces.
        created = JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{note.id},"text":"Renew visa","parent_line":0}))))
        created["task"]["line"].as_i.should eq(2)
        created["task"]["depth"].as_i.should eq(1)
        created["task"]["parent_line"].as_i.should eq(0)
        created["task"]["raw"].as_s.should eq("\t#{today} Renew visa")

        notes.find(note.id).not_nil!.body.should eq(
          "2026-09-01 Plan the trip\n\t2026-09-01 Book flights\n\t#{today} Renew visa\n" \
          "2026-09-01 Buy milk\n")

        # The parent's roll-up moved with it, which is the fact #291
        # says a parent with open children is not startable.
        rows = listed(tools, %({"note_id":#{note.id}}))
        rows.first["children"].as_i.should eq(2)
        rows.first["open_children"].as_i.should eq(2)

        # A note with no indentation anywhere has nothing to copy, so
        # the fallback is four spaces -- where a tab lands, and what the
        # editor's own Tab inserts.
        plain = notes.create(nil, "Flat", body: "2026-09-01 One\n", format: Burl::Tasks::FORMAT)
        JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{plain.id},"text":"Two","parent_line":0}))))["task"]["raw"]
          .as_s.should eq("    #{today} Two")
      end
    end

    it "refuses an indent and a parent in the same call, and a parent that is not a task" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Trip",
          body: "2026-09-01 Plan the trip\n\n2026-09-01 Buy milk\n",
          format: Burl::Tasks::FORMAT)
        before = notes.find(note.id).not_nil!.body

        # Two spellings of one fact in one call: the indent says one
        # thing about where the line goes and parent_line says another,
        # and nothing about the call decides which burl should believe.
        expect_raises(Burl::MCP::Tools::ToolFailure,
          /text begins with whitespace and parent_line is 0/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"text":"    Book flights","parent_line":0})))
        end
        # Line 1 is blank, and a blank line has no task on it -- the
        # same refusal every other line-addressed tool gives.
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 1/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"text":"Book flights","parent_line":1})))
        end
        # And a refused create writes nothing at all.
        notes.find(note.id).not_nil!.body.should eq(before)
      end
    end

    # #363's first half: a note whose *order* means something could be
    # appended to and nested into and never inserted into, so keeping a
    # priority-sorted list sorted meant `burl_note_set_body` -- the one
    # tool with no idea what format the note is in.
    it "inserts a new task in front of another, at that task's own depth" do
      with_tools do |tools, notes|
        today = Time.local.to_s("%Y-%m-%d")
        note = notes.create(nil, "Backlog",
          body: "(A) 2026-09-01 First\n(C) 2026-09-01 Third\n",
          format: Burl::Tasks::FORMAT)

        created = JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{note.id},"text":"(B) Second","before_line":1}))))
        created["task"]["line"].as_i.should eq(1)
        notes.find(note.id).not_nil!.body.should eq(
          "(A) 2026-09-01 First\n(B) #{today} Second\n(C) 2026-09-01 Third\n")

        # The reference task's own indent, so the new line is that
        # task's sibling rather than a child of whatever precedes the
        # slot -- an insert that kept a different indent would land at
        # the asked-for index at a different depth, silently.
        nested = notes.create(nil, "Trip",
          body: "2026-09-01 Plan\n\t2026-09-01 Book flights\n2026-09-01 Buy milk\n",
          format: Burl::Tasks::FORMAT)
        child = JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{nested.id},"text":"Renew visa","before_line":1}))))
        child["task"]["line"].as_i.should eq(1)
        child["task"]["depth"].as_i.should eq(1)
        child["task"]["parent_line"].as_i.should eq(0)
        child["task"]["raw"].as_s.should eq("\t#{today} Renew visa")
        # ...and the task it was placed in front of moved down one,
        # which is the shift the description warns about.
        listed(tools, %({"note_id":#{nested.id}})).map(&.["line"].as_i).should eq([0, 1, 2, 3])
      end
    end

    it "refuses a placement that says two things at once" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Trip",
          body: "2026-09-01 Plan the trip\n\n2026-09-01 Buy milk\n",
          format: Burl::Tasks::FORMAT)
        before = notes.find(note.id).not_nil!.body

        # Under a task and in front of a task are two answers to one
        # question, and nothing about the call decides which burl should
        # believe -- the same shape as the indent-and-parent refusal.
        expect_raises(Burl::MCP::Tools::ToolFailure,
          /parent_line is 0 and before_line is 2/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"text":"Book","parent_line":0,"before_line":2})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure,
          /text begins with whitespace and before_line is 2/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"text":"    Book","before_line":2})))
        end
        # Line 1 is blank, so it names no task -- `#task_at`'s refusal,
        # the same one every other line-addressed tool gives.
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 1/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"text":"Book","before_line":1})))
        end
        notes.find(note.id).not_nil!.body.should eq(before)
      end
    end

    it "refuses to move a task's indent through an edit's text" do
      # An edit replaces the sentence and never the indentation: the
      # line keeps its place in the tree whatever its words become. The
      # whitespace would otherwise land *after* the creation date every
      # line burl writes carries, in the middle of the sentence, where
      # nothing reads it as an indent and nothing says so.
      with_tools do |tools, notes|
        note = notes.create(nil, "Trip",
          body: "2026-09-01 Plan the trip\n    2026-09-01 Book flights\n",
          format: Burl::Tasks::FORMAT)

        expect_raises(Burl::MCP::Tools::ToolFailure, /text begins with whitespace/) do
          tools.call("burl_task_edit",
            args(%({"note_id":#{note.id},"line":1,"text":"        Book flights"})))
        end

        # A legitimate edit keeps the indent, and therefore the parent.
        edited = JSON.parse(tools.call("burl_task_edit",
          args(%({"note_id":#{note.id},"line":1,"text":"Book the flights"}))))
        edited["changed"].as_bool.should be_true
        edited["task"]["raw"].as_s.should eq("    2026-09-01 Book the flights")
        edited["task"]["parent_line"].as_i.should eq(0)
        edited["task"]["depth"].as_i.should eq(1)
      end
    end

    # ADR-0031. The tool's own header calls this the single exception to
    # "invents nothing", so the boundaries of the exception are what
    # these assert -- not that a date appears, which the example above
    # already covers.
    it "keeps a creation date the caller wrote, and adds none it cannot read back" do
      with_tasks do |tools, notes, id|
        today = Time.local.to_s("%Y-%m-%d")
        line = ->(n : Int32) { Burl::Blocks.split(notes.find(id).not_nil!.body)[n] }

        # The caller's date wins over burl's clock: a task keeps the day
        # it was created on, and a line arriving with one has already
        # answered the question.
        created = JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{id},"text":"2026-01-05 Renew the passport"}))))["task"]["line"].as_i
        line.call(created).should eq("2026-01-05 Renew the passport")
        # ...and the reported task agrees with the line, rather than the
        # date being something only the body knows about.
        listed(tools, %({"note_id":#{id}})).find { |t| t["line"].as_i == created }
          .not_nil!["creation_date"].as_s.should eq("2026-01-05")

        # A completed task with no completion date is a shape the format
        # permits, and its first date slot is the completion one -- so a
        # creation date written into it would come back as a completion
        # date and mean something the caller did not say. No stamp
        # rather than a corrupted line.
        marked = JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{id},"text":"x Buy milk"}))))["task"]["line"].as_i
        line.call(marked).should eq("x Buy milk")

        # Nor one finished before today: a creation date after the
        # completion date is nonsense on the face of it, and burl has no
        # way to know the real one. `TaskDates.stamp` refuses.
        old = JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{id},"text":"x 2026-01-09 Post the letter"}))))["task"]["line"].as_i
        line.call(old).should eq("x 2026-01-09 Post the letter")

        # A task completed today does have an unambiguous slot and gets
        # both dates -- ADR-0031's rule 1, the shape a caller recording
        # something it just finished actually writes.
        dated = JSON.parse(tools.call("burl_task_create",
          args(%({"note_id":#{id},"text":"x #{today} Send the invoice"}))))["task"]["line"].as_i
        line.call(dated).should eq("x #{today} #{today} Send the invoice")
      end
    end

    it "refuses to create a task in a note that is not a task list, or text a line cannot hold" do
      with_tools do |tools, notes|
        prose = notes.create(nil, "Prose", body: "Call Mom @Phone +Family")
        # A markdown note holds tasks (#273), but not ones with a
        # priority slot or a due: -- the format is named so the caller
        # can see what it actually addressed.
        expect_raises(Burl::MCP::Tools::ToolFailure, /has format "markdown", not "todotxt"/) do
          tools.call("burl_task_create", args(%({"note_id":#{prose.id},"text":"Call Mom"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /No note with id 404/) do
          tools.call("burl_task_create", args(%({"note_id":404,"text":"Call Mom"})))
        end

        with_tasks do |tools, notes, id|
          # An empty task is indistinguishable from the blank lines the
          # whole address scheme counts; a newline in text would create
          # two lines without the caller choosing what either says.
          expect_raises(Burl::MCP::Tools::ToolFailure, /text is empty/) do
            tools.call("burl_task_create", args(%({"note_id":#{id},"text":""})))
          end
          expect_raises(Burl::MCP::Tools::ToolFailure, /text must be one line/) do
            tools.call("burl_task_create", args(%({"note_id":#{id},"text":"one\\ntwo"})))
          end
          # A pair inside text at all, since #363 -- which subsumes the
          # narrower rule this used to assert (a key named by text *and*
          # by kv in one call). text can carry no key now, so the two
          # arguments can no longer disagree, and the refusal names the
          # argument that does place a pair.
          expect_raises(Burl::MCP::Tools::ToolFailure,
            /text carries the key:value pair due:2026-09-01.*through kv/m) do
            tools.call("burl_task_create",
              args(%({"note_id":#{id},"text":"Fly due:2026-09-01","kv":"due:2026-10-01"})))
          end
          expect_raises(Burl::MCP::Tools::ToolFailure, /key:value pair tkt:363/) do
            tools.call("burl_task_create",
              args(%({"note_id":#{id},"text":"Fix the thing tkt:363 before Friday"})))
          end
          notes.find(id).not_nil!.body.should eq(TASKS_BODY)
        end
      end
    end

    it "edits each field of a line in place" do
      with_tasks do |tools, notes, id|
        line = -> { Burl::Blocks.split(notes.find(id).not_nil!.body)[0] }

        # Priority: set, and upcased -- a lowercase letter is upcased by
        # the same setter the UI's own priority row uses.
        result = JSON.parse(tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":0,"priority":"b"}))))
        result["task"]["priority"].as_s.should eq("B")
        line.call.should eq("(B) Call Mom @Phone +Family")

        # Text replaces the whole sentence. The tags are tokens inside
        # it, so the caller restates the ones it wants to keep -- which
        # is the representation's own honesty, not a missing feature.
        tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":0,"text":"Call Mom @Phone +Family tomorrow"})))
        line.call.should eq("(B) Call Mom @Phone +Family tomorrow")

        # due lands at the end of a sentence that had none...
        tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"due":"2026-09-15"})))
        line.call.should eq("(B) Call Mom @Phone +Family tomorrow due:2026-09-15")
        # ...and an explicit null takes it off again -- absent is the
        # value that leaves the field alone, null is the request to
        # clear it.
        tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"due":null})))
        line.call.should eq("(B) Call Mom @Phone +Family tomorrow")

        # priority null clears the same way.
        tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"priority":null})))
        line.call.should eq("Call Mom @Phone +Family tomorrow")
      end
    end

    it "sets kv pairs in place and leaves the rest alone" do
      with_tasks do |tools, notes, id|
        result = JSON.parse(tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":3,"kv":"due:2026-10-01 estimate:3h"}))))
        # Named keys are set: due is rewritten where the file put it,
        # not moved to the end; estimate is appended.
        result["task"]["pairs"]["due"].as_s.should eq("2026-10-01")
        result["task"]["pairs"]["estimate"].as_s.should eq("3h")
        Burl::Blocks.split(notes.find(id).not_nil!.body)[3]
          .should eq("(A) Pay rent +Home due:2026-10-01 estimate:3h")
        # Pairs the call does not name are untouched -- setting the
        # estimate must not lose the +Home the caller never mentioned.
        result["task"]["projects"].as_a.size.should eq(1)

        # And setting a pair to the value it already has is
        # byte-identical, so a retried edit writes nothing.
        result = JSON.parse(tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":3,"kv":"estimate:3h"}))))
        result["changed"].as_bool.should be_false
        notes.find(id).not_nil!.body.should eq(
          TASKS_BODY.sub("due:2026-09-01", "due:2026-10-01 estimate:3h"))
      end
    end

    it "leaves a written key single on a line the file had it twice on" do
      with_tools do |tools, notes|
        # `#with_pair`'s rule (#282), reached through the tool: the first
        # `id:` is rewritten and the later duplicate taken out, because a
        # line that still said `id:3 ... id:2` would have every reader
        # answering 3 while the file kept a 2 nobody asked for.
        note = notes.create(nil, "Sync", body: "Sync id:1 and id:2 now", format: Burl::Tasks::FORMAT)
        result = JSON.parse(tools.call("burl_task_edit",
          args(%({"note_id":#{note.id},"line":0,"kv":"id:3"}))))
        result["task"]["raw"].as_s.should eq("Sync id:3 and now")
        result["task"]["pairs"]["id"].as_s.should eq("3")
      end
    end

    it "refuses an edit that names due twice" do
      with_tasks do |tools, notes, id|
        expect_raises(Burl::MCP::Tools::ToolFailure, /due is given twice/) do
          tools.call("burl_task_edit",
            args(%({"note_id":#{id},"line":3,"due":"2026-10-01","kv":"due:2026-11-01"})))
        end
        notes.find(id).not_nil!.body.should eq(TASKS_BODY)
      end
    end

    it "completes and reopens through the edit, and refuses the ambiguity" do
      with_tasks do |tools, notes, id|
        today = Time.local.to_s("%Y-%m-%d")
        line = -> { Burl::Blocks.split(notes.find(id).not_nil!.body)[0] }

        # done true is the same completion burl_task_complete performs:
        # marker, today's dates, priority moved behind the dates.
        tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"done":true})))
        line.call.should eq("x #{today} #{today} Call Mom @Phone +Family")
        # reopen true takes both back together.
        tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"reopen":true})))
        line.call.should eq("#{today} Call Mom @Phone +Family")
        ticked = TASKS_BODY.sub("Call Mom @Phone +Family", "#{today} Call Mom @Phone +Family")

        # Reopening an open task is a state no-op -- and an edit whose
        # every field reproduces the line writes nothing at all.
        result = JSON.parse(tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":3,"reopen":true}))))
        result["changed"].as_bool.should be_false
        notes.find(id).not_nil!.body.should eq(ticked)

        # The affirmative-only flags refuse everything else, loudly.
        expect_raises(Burl::MCP::Tools::ToolFailure, /done:false is ambiguous/) do
          tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"done":false})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /reopen:false says nothing/) do
          tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"reopen":false})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /done and reopen are both true/) do
          tools.call("burl_task_edit",
            args(%({"note_id":#{id},"line":0,"done":true,"reopen":true})))
        end
        notes.find(id).not_nil!.body.should eq(ticked)
      end
    end

    it "edits a completed line without disturbing its completion" do
      with_tasks do |tools, notes, id|
        # Line 5 is done, completed on the 20th. An edit is not an
        # un-complete: the text and a new pair land on the finished
        # line, and the date it was completed on stays.
        result = JSON.parse(tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":5,"text":"Old thing +Home","kv":"estimate:1h"}))))
        result["changed"].as_bool.should be_true
        result["task"]["done"].as_bool.should be_true
        result["task"]["completion_date"].as_s.should eq("2026-08-20")
        Burl::Blocks.split(notes.find(id).not_nil!.body)[5]
          .should eq("x 2026-08-20 Old thing +Home estimate:1h")

        # And completing it again stamps nothing new.
        result = JSON.parse(tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":5,"done":true}))))
        result["changed"].as_bool.should be_false
        result["task"]["completion_date"].as_s.should eq("2026-08-20")
      end
    end

    it "refuses to edit a task in a note that is not a task list, and an address that is not one" do
      with_tools do |tools, notes|
        prose = notes.create(nil, "Prose", body: "Call Mom @Phone +Family")
        expect_raises(Burl::MCP::Tools::ToolFailure, /has format "markdown", not "todotxt"/) do
          tools.call("burl_task_edit", args(%({"note_id":#{prose.id},"line":0,"priority":"A"})))
        end

        with_tasks do |tools, notes, id|
          expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 4 of note #{id}/) do
            tools.call("burl_task_edit", args(%({"note_id":#{id},"line":4,"priority":"A"})))
          end
          expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: line/) do
            tools.call("burl_task_edit", args(%({"note_id":#{id},"priority":"A"})))
          end
          # A malformed kv is refused before the address is even looked
          # at, and so is a due the format cannot spell as one token --
          # the shard's rule, named for the argument at fault.
          expect_raises(Burl::MCP::Tools::ToolFailure, /kv must be whitespace-delimited/) do
            tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"kv":"estimate"})))
          end
          expect_raises(Burl::MCP::Tools::ToolFailure, /due "next week" cannot be written/) do
            tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"due":"next week"})))
          end
          # And the shard's *second* refusal (#302, #307): `//x` is one
          # token the format can spell, so the check above lets it
          # through, and it is still not a value `#pairs` reads back off
          # a line. Refused here rather than a layer down in `#with_due`,
          # so the message names `due` and says why, and so the note is
          # never read to refuse it.
          expect_raises(Burl::MCP::Tools::ToolFailure,
            %r{due "//x" cannot be written.*URI authority}) do
            tools.call("burl_task_edit", args(%({"note_id":#{id},"line":0,"due":"//x"})))
          end
          # None of the six wrote anything.
          notes.find(id).not_nil!.body.should eq(TASKS_BODY)
        end
      end
    end

    it "removes one line, hands back the bytes, and renumbers what is under it" do
      with_tasks do |tools, notes, id|
        result = JSON.parse(tools.call("burl_task_delete", args(%({"note_id":#{id},"line":3}))))
        result["before"].as_s.should eq("(A) Pay rent +Home due:2026-09-01")
        result["removed"]["line"].as_i.should eq(3)
        result["removed"]["priority"].as_s.should eq("A")
        result["lines"].as_i.should eq(5)

        # Byte for byte, blank lines included: the note lost line 3 and
        # nothing else moved sideways. A body rebuilt from parsed tasks
        # would also read as two correct task lines and would have
        # dropped all three blanks.
        expected = Burl::Blocks.split(TASKS_BODY)
        expected.delete_at(3)
        notes.find(id).not_nil!.body.should eq(Burl::Blocks.join(expected))

        # The renumbering the description warns about, measured: the
        # last task was addressed at 5 before the call and is at 4 now,
        # and a caller replaying its old listing would tick the blank
        # line -- except that line 4 is blank, which is why the
        # refusal below matters as much as this.
        listed_all(tools, %({"note_id":#{id}})).map { |task| task["line"].as_i }.should eq([0, 4])
      end
    end

    it "keeps the surviving lines' identities, where a body rewrite re-mints them" do
      with_tasks do |tools, notes, id, db|
        # #295's write-path decision, asserted rather than argued. A
        # delete shifts every line below it up one slot, and
        # `Blocks#replace_all` -- what `burl_note_set_body` goes through
        # -- walks the two arrays by index and re-mints `stable_id`
        # wherever the text at a slot changed. That is right for an edit
        # in place and wrong for a removal: it presents one deletion to
        # every peer and to the merkle tree as the whole tail of the
        # note having been deleted and retyped. `#task_delete` goes
        # through `Notes#merge_body_lines` -> `Blocks#reconcile`, which is
        # addressed by identity, so the survivors keep theirs -- exactly
        # as they do when a person deletes the line in burl's own
        # editor, which reaches `#reconcile` too.
        blocks = Burl::Blocks.new(db.db)
        twin = notes.create(nil, "Chores", body: TASKS_BODY, format: Burl::Tasks::FORMAT)
        before = blocks.of(id).map(&.stable_id)
        twin_before = blocks.of(twin.id).map(&.stable_id)

        rewritten = Burl::Blocks.split(TASKS_BODY)
        rewritten.delete_at(0)
        tools.call("burl_task_delete", args(%({"note_id":#{id},"line":0})))
        # `Notes#set_body`, which is `Blocks#replace_all` and what
        # `burl_note_set_body` with `force` used to be. The tool no longer
        # overwrites (plan 284 slice 1), and this example is about the
        # rewrite itself, not about which tool reaches it.
        notes.set_body(twin.id, Burl::Blocks.join(rewritten))

        # Same text both ways -- which is the point: the difference is
        # invisible in the body and lives entirely in the rows.
        notes.find(id).not_nil!.body.should eq(notes.find(twin.id).not_nil!.body)

        # Five survivors, every one of them the row it always was.
        blocks.of(id).map(&.stable_id).should eq(before[1..])
        # The same removal through a body rewrite keeps exactly one, and
        # which one is the tell: slot 1 held a blank line before and
        # holds a blank line after, so `#replace_all` found it unchanged
        # *by index* and left it alone. The four slots whose text moved
        # under them -- including both surviving tasks -- came back as
        # four blocks nobody typed.
        after_twin = blocks.of(twin.id).map(&.stable_id)
        after_twin.size.should eq(5)
        (after_twin & twin_before).should eq([twin_before[1]])
        # Stated once more where it is easiest to read: the last line of
        # the note was not touched by either call, and only one of the
        # two write paths still calls it the same line.
        blocks.of(id).last.stable_id.should eq(before[5])
        blocks.of(twin.id).last.stable_id.should_not eq(twin_before[5])

        # The hash still describes the rows either way -- a write path
        # that skipped the rehash leaves this false.
        notes.merkle.consistent?.should be_true
      end
    end

    it "refuses an address that is not a task, and writes nothing" do
      with_tasks do |tools, notes, id|
        # Line 4 is blank. Deleting it would be a legal thing to do to a
        # file and is not a thing this tool does: the address is a task,
        # and a caller off by one is told so rather than silently losing
        # a blank line and shifting everything again.
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 4 of note #{id}/) do
          tools.call("burl_task_delete", args(%({"note_id":#{id},"line":4})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 99/) do
          tools.call("burl_task_delete", args(%({"note_id":#{id},"line":99})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: line/) do
          tools.call("burl_task_delete", args(%({"note_id":#{id}})))
        end
        notes.find(id).not_nil!.body.should eq(TASKS_BODY)
      end
    end

    it "refuses a markdown note because its item is not one line" do
      with_markdown_tasks do |tools, notes, id|
        # Line 9 is the wrapping item's checkbox line, and line 10 is the
        # rest of that item. Deleting 9 alone would leave "  a second
        # line" behind as prose, so the format is refused rather than
        # half-served -- and for a different reason than
        # `burl_task_create`/`burl_task_edit` refuse it, which is why the
        # message is its own.
        expect_raises(Burl::MCP::Tools::ToolFailure, /is not one line/) do
          tools.call("burl_task_delete", args(%({"note_id":#{id},"line":9})))
        end
        notes.find(id).not_nil!.body.should eq(MD_TASKS_BODY)
      end
      with_tools do |tools, notes|
        # A note in a format no grammar reads gets `#task_note`'s
        # message instead, which is about formats rather than about
        # spans -- and it has to come from there rather than from the
        # refusal above, or "this note holds no tasks" and "this task
        # spans lines I cannot see" would arrive as one sentence that is
        # false about both.
        prose = notes.create(nil, "Prose", body: "Call Mom @Phone +Family", format: "richtext")
        expect_raises(Burl::MCP::Tools::ToolFailure, /holds no tasks/) do
          tools.call("burl_task_delete", args(%({"note_id":#{prose.id},"line":0})))
        end
      end
    end

    it "leaves an emptied note with one empty line, not with no blocks" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Only", body: "Call Mom @Phone +Family",
          format: Burl::Tasks::FORMAT)
        result = JSON.parse(tools.call("burl_task_delete",
          args(%({"note_id":#{note.id},"line":0}))))
        result["lines"].as_i.should eq(1)
        notes.find(note.id).not_nil!.body.should eq("")
        # An empty body is one empty line -- `Blocks.split("")` is `[""]`
        # -- so the note keeps one block, which is what
        # `set_body("")` would have left too. A note with no blocks at
        # all is a shape nothing else here produces.
        Burl::Blocks.new(db.db).of(note.id).map(&.text).should eq([""])
        listed(tools, %({"note_id":#{note.id}})).should be_empty
      end
    end

    it "deletes the line a listing addressed, whichever it is" do
      # `burl_task_complete`'s "completes every task its own listing
      # addressed" in the destructive direction, and it is the property
      # #295 is really about: the pair the listing reports is the pair
      # the tool takes. Re-listed between deletes, deliberately -- that
      # is the recovery the description prescribes for the shift, and a
      # spec that held one listing across three deletes would be
      # asserting the bug.
      with_tasks do |tools, notes, id|
        3.times do
          line = listed_all(tools, %({"note_id":#{id}})).first["line"].as_i
          tools.call("burl_task_delete", args(%({"note_id":#{id},"line":#{line}})))
        end
        listed_all(tools, %({"note_id":#{id}})).should be_empty
        # The blank lines the tasks sat between are still there: this
        # removed three lines, not "everything that was not blank".
        notes.find(id).not_nil!.body.should eq("\n\n")
      end
    end

    # #363's other half, and the one the ticket was actually filed
    # from: `burl_task_edit` could promote a `(C)` to `(A)` and leave it
    # sitting in the `C` block, and nothing in the surface could move it.
    it "moves a task in front of another, rewriting no line" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Backlog",
          body: "(A) 2026-09-01 First\n(B) 2026-09-01 Second\n(C) 2026-09-01 Third\n",
          format: Burl::Tasks::FORMAT)

        result = JSON.parse(tools.call("burl_task_move",
          args(%({"note_id":#{note.id},"line":2,"before_line":0}))))
        result["changed"].as_bool.should be_true
        result["from"].as_i.should eq(2)
        result["moved_lines"].as_i.should eq(1)
        result["task"]["line"].as_i.should eq(0)

        # Byte for byte: a move is a reorder and not a rewrite, so the
        # creation dates, the priorities and the sentences are the ones
        # that were there.
        notes.find(note.id).not_nil!.body.should eq(
          "(C) 2026-09-01 Third\n(A) 2026-09-01 First\n(B) 2026-09-01 Second\n")

        # Moving a task in front of the one already after it is the one
        # no-op this tool has, and it answers honestly rather than
        # rewriting the note to the same bytes.
        again = JSON.parse(tools.call("burl_task_move",
          args(%({"note_id":#{note.id},"line":0,"before_line":1}))))
        again["changed"].as_bool.should be_false
      end
    end

    it "carries the subtasks with the task, and keeps every moved line's block" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Trip",
          body: "2026-09-01 Plan\n    2026-09-01 Book flights\n" \
                "        2026-09-01 Check passport\n2026-09-01 Buy milk\n",
          format: Burl::Tasks::FORMAT)
        blocks = Burl::Blocks.new(db.db)
        before = blocks.of(note.id).map(&.stable_id)

        result = JSON.parse(tools.call("burl_task_move",
          args(%({"note_id":#{note.id},"line":3,"before_line":0}))))
        result["moved_lines"].as_i.should eq(1)

        # `Buy milk` went in front of `Plan`, and `Plan` brought its two
        # levels of subtasks with it rather than shedding them onto
        # whatever ended up above them.
        notes.find(note.id).not_nil!.body.should eq(
          "2026-09-01 Buy milk\n2026-09-01 Plan\n    2026-09-01 Book flights\n" \
          "        2026-09-01 Check passport\n")
        rows = listed(tools, %({"note_id":#{note.id}}))
        rows.map(&.["depth"].as_i).should eq([0, 0, 1, 2])
        rows.map(&.["parent_line"].as_i?).should eq([nil, nil, 1, 2])

        # Every line is the row it always was, in a new order. This is
        # the property `Notes#merge_body` could not give: `#replace_all`
        # re-mints by slot, so a reorder through it reads on the wire as
        # the whole span deleted and retyped.
        blocks.of(note.id).map(&.stable_id).sort.should eq(before.sort)
        blocks.of(note.id).map(&.stable_id).should_not eq(before)
        blocks.of(note.id).first.stable_id.should eq(before[3])
        notes.merkle.consistent?.should be_true
      end
    end

    it "moves a whole subtree when the head has one" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Trip",
          body: "2026-09-01 Plan\n    2026-09-01 Book flights\n2026-09-01 Buy milk\n",
          format: Burl::Tasks::FORMAT)

        result = JSON.parse(tools.call("burl_task_move",
          args(%({"note_id":#{note.id},"line":0,"before_line":2}))))
        # Head plus its one child: the span is contiguous by
        # construction, which is what lets this be a count rather than a
        # traversal the caller has to trust.
        result["moved_lines"].as_i.should eq(2)
        result["task"]["line"].as_i.should eq(0)
        # ...which is where it already was, because `Buy milk` is the
        # line straight after the subtree. Nothing moved, and it says so.
        result["changed"].as_bool.should be_false

        moved = JSON.parse(tools.call("burl_task_move",
          args(%({"note_id":#{note.id},"line":2,"before_line":0}))))
        moved["changed"].as_bool.should be_true
        notes.find(note.id).not_nil!.body.should eq(
          "2026-09-01 Buy milk\n2026-09-01 Plan\n    2026-09-01 Book flights\n")
      end
    end

    it "refuses a move that would re-parent, or land inside its own subtree" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Trip",
          body: "2026-09-01 Plan\n    2026-09-01 Book flights\n2026-09-01 Buy milk\n",
          format: Burl::Tasks::FORMAT)
        before = notes.find(note.id).not_nil!.body

        # Depths differ, so this is a re-parenting: the indent the moved
        # subtree should take is not something burl can derive without
        # restructuring the list, so it refuses rather than guessing.
        # Nothing in this surface re-parents a task, and the message
        # says where a caller who means it goes.
        expect_raises(Burl::MCP::Tools::ToolFailure,
          /nested 1 deep and before_line 2 is at the top level/) do
          tools.call("burl_task_move",
            args(%({"note_id":#{note.id},"line":1,"before_line":2})))
        end
        # In front of its own subtask is in front of itself, one line
        # later.
        expect_raises(Burl::MCP::Tools::ToolFailure,
          /before_line 1 is inside the task on line 0 \(which runs to line 1/) do
          tools.call("burl_task_move",
            args(%({"note_id":#{note.id},"line":0,"before_line":1})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /No task on line 9/) do
          tools.call("burl_task_move",
            args(%({"note_id":#{note.id},"line":0,"before_line":9})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: before_line/) do
          tools.call("burl_task_move", args(%({"note_id":#{note.id},"line":0})))
        end
        notes.find(note.id).not_nil!.body.should eq(before)
      end

      with_markdown_tasks do |tools, notes, id|
        # The refusal `burl_task_delete` gives, for its reason: a
        # markdown item is not one line, so moving the line holding its
        # checkbox would tear the item in half.
        expect_raises(Burl::MCP::Tools::ToolFailure, /is not one line/) do
          tools.call("burl_task_move", args(%({"note_id":#{id},"line":9,"before_line":2})))
        end
        notes.find(id).not_nil!.body.should eq(MD_TASKS_BODY)
      end
    end

    # The two tools composing, which is the whole of #363's third
    # recommendation: the refusal is only useful because it names a way
    # through, and the way through has to actually work.
    it "refuses a priority that would break a sorted level, and takes it after the move" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Backlog",
          body: "(A) 2026-09-01 First\n(B) 2026-09-01 Second\n(C) 2026-09-01 Third\n",
          format: Burl::Tasks::FORMAT)

        expect_raises(Burl::MCP::Tools::ToolFailure,
          /in priority order \(A before B before C\), and setting A on line 2 would break it/) do
          tools.call("burl_task_edit",
            args(%({"note_id":#{note.id},"line":2,"priority":"A"})))
        end
        notes.find(note.id).not_nil!.body.should eq(
          "(A) 2026-09-01 First\n(B) 2026-09-01 Second\n(C) 2026-09-01 Third\n")

        # Move first, then set: the move leaves the level out of order,
        # so the refusal does not fire on the second call, and the level
        # is back in order once it lands. Two calls, in that order, as
        # the message says.
        tools.call("burl_task_move", args(%({"note_id":#{note.id},"line":2,"before_line":0})))
        tools.call("burl_task_edit", args(%({"note_id":#{note.id},"line":0,"priority":"A"})))
        notes.find(note.id).not_nil!.body.should eq(
          "(A) 2026-09-01 Third\n(A) 2026-09-01 First\n(B) 2026-09-01 Second\n")
      end
    end

    it "argues with no level that was not already in order" do
      with_tools do |tools, notes|
        # Out of order to begin with: burl declines to be the thing that
        # breaks an order, and never imposes one.
        messy = notes.create(nil, "Messy",
          body: "(C) 2026-09-01 One\n(A) 2026-09-01 Two\n", format: Burl::Tasks::FORMAT)
        tools.call("burl_task_edit", args(%({"note_id":#{messy.id},"line":1,"priority":"D"})))
        notes.find(messy.id).not_nil!.body.should eq(
          "(C) 2026-09-01 One\n(D) 2026-09-01 Two\n")

        # One lettered task is sorted the way a one-element list is
        # sorted: trivially, and as evidence of nothing. Without the
        # floor, the first priority anybody sets would make the level
        # "ordered" and the second would be refused on a note whose
        # author never sorted anything.
        thin = notes.create(nil, "Thin",
          body: "2026-09-01 One\n(B) 2026-09-01 Two\n", format: Burl::Tasks::FORMAT)
        tools.call("burl_task_edit", args(%({"note_id":#{thin.id},"line":0,"priority":"C"})))
        notes.find(thin.id).not_nil!.body.should eq(
          "(C) 2026-09-01 One\n(B) 2026-09-01 Two\n")

        # And the levels are read separately: a subtask's priority is
        # compared with its siblings', never with its parent's.
        nested = notes.create(nil, "Nested",
          body: "(A) 2026-09-01 Parent\n    (B) 2026-09-01 Kid\n(B) 2026-09-01 Other\n",
          format: Burl::Tasks::FORMAT)
        tools.call("burl_task_edit", args(%({"note_id":#{nested.id},"line":1,"priority":"Z"})))
        notes.find(nested.id).not_nil!.body.should eq(
          "(A) 2026-09-01 Parent\n    (Z) 2026-09-01 Kid\n(B) 2026-09-01 Other\n")
      end
    end

    # #390: the hole #363 left. The rule was given to `burl_task_edit`
    # and only to it, so the tool next door could write the identical
    # wrong note in one call -- and a caller that met the edit's
    # refusal, followed it, and then created a task the same session was
    # told nothing at all.
    it "refuses to create a task out of a level's priority order, and names before_line" do
      # Stated in the description rather than left to be discovered,
      # `parent_line`'s answer included: a refusal a client only meets
      # by tripping it is a refusal it works around.
      create = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_task_create" }.not_nil!
      create.description.should contain("PRIORITY ORDER THAT IS ALREADY THERE")
      create.description.should contain("all three placements, parent_line included")

      with_tools do |tools, notes|
        today = Time.local.to_s("%Y-%m-%d")
        sorted = "(A) 2026-09-01 First\n(B) 2026-09-01 Second\n(C) 2026-09-01 Third\n"
        note = notes.create(nil, "Backlog", body: sorted, format: Burl::Tasks::FORMAT)

        # The ticket's own reproduction: appended, it lands under the C.
        # The message names `before_line` rather than `burl_task_move`,
        # because the line does not exist yet -- the fix is placing it
        # right in this call, not repairing it in a second one.
        expect_raises(Burl::MCP::Tools::ToolFailure,
          /in priority order \(A before B before C\), and the new task would land at line 3 carrying A/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"text":"(A) Something urgent"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /Pass before_line naming the task/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"text":"(A) Something urgent"})))
        end
        # Refused at the point of the write, so the note is untouched --
        # not a report about a line that already landed (#205).
        notes.find(note.id).not_nil!.body.should eq(sorted)

        # `before_line` naming the wrong slot is refused for the same
        # reason: in front of the C is still behind the B.
        expect_raises(Burl::MCP::Tools::ToolFailure, /would land at line 2 carrying A/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"before_line":2,"text":"(A) Something urgent"})))
        end
        notes.find(note.id).not_nil!.body.should eq(sorted)

        # And the way out actually works, which is the only thing that
        # makes the refusal better than the gap: one call, and the level
        # is still in order.
        tools.call("burl_task_create",
          args(%({"note_id":#{note.id},"before_line":0,"text":"(A) Something urgent"})))
        notes.find(note.id).not_nil!.body.should eq(
          "(A) #{today} Something urgent\n#{sorted}")
      end
    end

    it "argues with no append that keeps a level's order, or that has none to keep" do
      with_tools do |tools, notes|
        today = Time.local.to_s("%Y-%m-%d")

        # A priority that belongs at the end is exactly what appending
        # is for.
        tail = notes.create(nil, "Tail",
          body: "(A) 2026-09-01 First\n(B) 2026-09-01 Second\n", format: Burl::Tasks::FORMAT)
        tools.call("burl_task_create", args(%({"note_id":#{tail.id},"text":"(D) Later"})))
        notes.find(tail.id).not_nil!.body.should eq(
          "(A) 2026-09-01 First\n(B) 2026-09-01 Second\n(D) #{today} Later")

        # The two-task floor, carried through from the edit's rule: one
        # lettered task is sorted the way a one-element list is sorted,
        # and appending an (A) beside a (B) on a note nobody sorted must
        # stay legal.
        thin = notes.create(nil, "Thin",
          body: "2026-09-01 One\n(B) 2026-09-01 Two\n", format: Burl::Tasks::FORMAT)
        tools.call("burl_task_create", args(%({"note_id":#{thin.id},"text":"(A) Three"})))
        notes.find(thin.id).not_nil!.body.should eq(
          "2026-09-01 One\n(B) 2026-09-01 Two\n(A) #{today} Three")

        # An (A) after an (A) keeps the order it found.
        flat = notes.create(nil, "Flat",
          body: "(A) 2026-09-01 One\n(A) 2026-09-01 Two\n", format: Burl::Tasks::FORMAT)
        tools.call("burl_task_create", args(%({"note_id":#{flat.id},"text":"(A) Three"})))
        notes.find(flat.id).not_nil!.body.should eq(
          "(A) 2026-09-01 One\n(A) 2026-09-01 Two\n(A) #{today} Three")

        # A level that was never sorted is never argued with, here as
        # there: burl declines to break an order and never imposes one.
        messy = notes.create(nil, "Messy",
          body: "(C) 2026-09-01 One\n(A) 2026-09-01 Two\n", format: Burl::Tasks::FORMAT)
        tools.call("burl_task_create", args(%({"note_id":#{messy.id},"text":"(B) Three"})))
        notes.find(messy.id).not_nil!.body.should eq(
          "(C) 2026-09-01 One\n(A) 2026-09-01 Two\n(B) #{today} Three")

        # And a task with no priority cannot break a priority order, so
        # the sorted note the first example refused is appended to
        # without a word.
        plain = notes.create(nil, "Plain",
          body: "(A) 2026-09-01 First\n(B) 2026-09-01 Second\n", format: Burl::Tasks::FORMAT)
        tools.call("burl_task_create", args(%({"note_id":#{plain.id},"text":"Something urgent"})))
        notes.find(plain.id).not_nil!.body.should eq(
          "(A) 2026-09-01 First\n(B) 2026-09-01 Second\n#{today} Something urgent")
      end
    end

    # #390 asked for the append form and `before_line` and exempted
    # `parent_line`, on the grounds that its placement is already
    # determined. So is the append form's -- that is what the ticket is
    # about. `parent_line` appends to the end of the parent's subtree,
    # which lands an (A) under a (C) exactly as the append form does,
    # and `burl_task_edit` refuses that same level. Exempting it would
    # rebuild #390 inside the fix for #390.
    it "holds a subtask to its own siblings' order, and lets before_line place it there" do
      with_tools do |tools, notes|
        today = Time.local.to_s("%Y-%m-%d")
        sorted = "Parent\n  (A) 2026-09-01 Kid one\n  (B) 2026-09-01 Kid two\n" \
                 "  (C) 2026-09-01 Kid three\n"
        note = notes.create(nil, "Nested", body: sorted, format: Burl::Tasks::FORMAT)

        expect_raises(Burl::MCP::Tools::ToolFailure,
          /in priority order \(A before B before C\), and the new task would land at line 4 carrying A/) do
          tools.call("burl_task_create",
            args(%({"note_id":#{note.id},"parent_line":0,"text":"(A) Urgent kid"})))
        end
        notes.find(note.id).not_nil!.body.should eq(sorted)

        # The way out reaches the same level: `before_line` takes its
        # reference's own indent, so naming a sibling places a child
        # under the same parent, in order, in one call.
        tools.call("burl_task_create",
          args(%({"note_id":#{note.id},"before_line":1,"text":"(A) Urgent kid"})))
        notes.find(note.id).not_nil!.body.should eq(
          "Parent\n  (A) #{today} Urgent kid\n  (A) 2026-09-01 Kid one\n" \
          "  (B) 2026-09-01 Kid two\n  (C) 2026-09-01 Kid three\n")

        # The compared tasks are the new line's own siblings, never its
        # parent's: the top level here runs (C) and then (A), and a
        # child appended under the (C) is nobody's business but its
        # siblings'.
        other = notes.create(nil, "Other",
          body: "(C) 2026-09-01 Root one\n(A) 2026-09-01 Root two\n", format: Burl::Tasks::FORMAT)
        tools.call("burl_task_create",
          args(%({"note_id":#{other.id},"parent_line":0,"text":"(B) Kid"})))
        notes.find(other.id).not_nil!.body.should eq(
          "(C) 2026-09-01 Root one\n    (B) #{today} Kid\n(A) 2026-09-01 Root two\n")
      end
    end

    it "keeps a key:value pair out of a sentence and points at kv" do
      # #363's fourth recommendation, and the mistake it was filed
      # from: `tkt:363` embedded mid-sentence parses as a pair, reads
      # back as one, and sits where nobody looking at the note sees
      # metadata. `kv` already puts a pair where the format wants it.
      with_tasks do |tools, notes, id|
        expect_raises(Burl::MCP::Tools::ToolFailure,
          /text carries the key:value pair tkt:363/) do
          tools.call("burl_task_edit",
            args(%({"note_id":#{id},"line":0,"text":"Call Mom tkt:363 about it"})))
        end
        # The false positive the message names rather than hides: the
        # format's own rule makes a bare "12:30" a pair, and nothing
        # here could know it is a time.
        expect_raises(Burl::MCP::Tools::ToolFailure, /like a 12:30/) do
          tools.call("burl_task_edit",
            args(%({"note_id":#{id},"line":0,"text":"Call Mom at 12:30"})))
        end
        # A URL is not one, though, since #302 -- a value opening with
        # the // of a URI authority is prose, and this check is the
        # shard's reader rather than a second copy of the rule.
        tools.call("burl_task_edit",
          args(%({"note_id":#{id},"line":0,"text":"Read https://example.com","kv":"tkt:363"})))
        Burl::Blocks.split(notes.find(id).not_nil!.body)[0]
          .should eq("Read https://example.com tkt:363")
      end
    end
  end

  describe "reintegration, read-only" do
    it "reports what a drain would do, and does none of it" do
      with_diverged_copy do |tools, notes, db, copy_path, copy_id|
        before_root = db.merkle.root_hash
        before_bodies = notes.all.map { |note| {note.title, note.body} }.sort_by(&.[0])

        report = JSON.parse(tools.call("burl_merge_report", args(%({"path":#{copy_path.to_json}}))))

        report["copy_id"].should eq(copy_id)
        # #430: how the base was arrived at, not only what it hashes to.
        # An assistant reading this over a file it did not watch being
        # written has the hash and nothing else, and a base chosen
        # wrongly and one chosen rightly are the same 64 characters.
        report["base_root"].as_s.should_not be_empty
        base_name = report["base_name"].as_s
        Burl::Merkle.merge_base_pin?(base_name).should be_false
        hash_hex(db.db.scalar("SELECT hash FROM merkle_roots WHERE name = :n", base_name).as(Bytes))
          .should eq(report["base_root"].as_s)
        report["base_kind"].as_s.should eq(
          db.db.scalar("SELECT kind FROM merkle_roots WHERE name = :n", base_name))
        report["base_created_at"].as_s.should_not be_empty
        report["nothing_to_do"].should be_false
        report["empty"].should be_false
        report["applied"].should be_false
        # The copy created a note and rewrote a line of another, so both
        # listings have something in them and the counts are the full
        # sizes rather than the listed ones.
        report["note_count"].as_i.should be > 0
        report["notes"].as_a.size.should eq(report["note_count"].as_i)
        report["truncated"].should be_false
        report["notes"].as_a.map { |change| change["title"].as_s }
          .should contain("Written on the road")

        # And the half that matters more than any field above: the
        # served database is byte-for-byte where it was. A preview that
        # quietly half-applied a merge would still produce a
        # plausible-looking report.
        db.merkle.root_hash.should eq(before_root)
        notes.all.map { |note| {note.title, note.body} }.sort_by(&.[0]).should eq(before_bodies)
        db.pending_conflict_count.should eq(0)
      end
    end

    it "calls an unmoved copy a non-event rather than an empty merge" do
      with_tools do |tools, notes, db|
        with_scratch_path do |copy_path|
          notes.create(nil, "Alpha", body: "one")
          db.save
          db.publish_copy_to(copy_path)

          report = JSON.parse(tools.call("burl_merge_report", args(%({"path":#{copy_path.to_json}}))))
          # Two different answers that a listing alone would flatten into
          # one: "this copy has not changed" and "this copy's changes
          # amount to nothing".
          report["nothing_to_do"].should be_true
          report["empty"].should be_true
          report["notes"].as_a.should be_empty
        end
      end
    end

    it "refuses a .burl this database never published" do
      with_tools do |tools|
        with_scratch_path do |stranger_path|
          # A perfectly valid `.burl` that simply shares no lineage with
          # the served one. This is the gate that keeps a path argument
          # from being a way to read any database on the host: the
          # engine's fork pin, not a promise in a comment.
          Burl::Database.create(stranger_path).close

          # The wording is the engine's, forwarded verbatim rather than
          # re-phrased here — it names *which* precondition failed, and a
          # model can act on that where it could not act on "refused".
          expect_raises(Burl::MCP::Tools::ToolFailure,
            /not a published copy|not published from this database|no common root|fork pin/) do
            tools.call("burl_merge_report", args(%({"path":#{stranger_path.to_json}})))
          end
        end
      end
    end

    it "refuses the served database itself, and a path that does not exist" do
      with_tools do |tools, _, db|
        expect_raises(Burl::MCP::Tools::ToolFailure, /this database, not a copy/) do
          tools.call("burl_merge_report", args(%({"path":#{db.path.to_json}})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /does not exist/) do
          tools.call("burl_merge_report", args(%({"path":#{File.join(File.dirname(db.path), "nowhere.burl").to_json}})))
        end
      end
    end

    it "refuses a relative path rather than resolving it somewhere invisible" do
      with_tools do |tools|
        # `burl_database_create`'s rule, for its reason: the client
        # launched this process and cannot see its working directory. A
        # relative path here would surface as a lineage refusal about a
        # file nobody looked at, which reads exactly like a real one.
        in_scratch_cwd do |cwd|
          expect_raises(Burl::MCP::Tools::ToolFailure, /must be absolute/) do
            tools.call("burl_merge_report", args(%({"path":"travel.burl"})))
          end
          expect_raises(Burl::MCP::Tools::ToolFailure, /must be absolute/) do
            tools.call("burl_merge_report", args(%({"path":"~/travel.burl"})))
          end
          Dir.children(cwd).should be_empty
        end
      end
    end

    it "reads a queued conflict's three sides back out" do
      with_queued_conflict_tools do |tools, _, _|
        listing = JSON.parse(tools.call("burl_conflict_list", args("{}")))

        listing["count"].should eq(1)
        listing["truncated"].should be_false
        listing["resolvable_here"].should be_false
        row = listing["conflicts"][0]
        # base is the *forked* state and not either side's current text —
        # which is the whole reason the queue stores hashes rather than
        # copies, and the only thing that makes a conflict still honest
        # after a second drain.
        row["base"].should eq("one")
        row["mine"].should eq("MINE at the desk")
        row["theirs"].should eq("THEIRS on the train")
        row["scalar"].should be_false
        row["note_title"].should eq("Alpha")
        row["id"].as_i64.should be > 0
      end
    end

    # Plan 1009, TABLE-RESOLVE: a table row the copies changed in
    # different cells is listed by cell in the report, and the cell they
    # both changed is one conflict naming its column and row.
    it "reports a table row by cell, and lists the one cell that collided" do
      with_tools do |tools, notes, db|
        with_scratch_path do |copy_path|
          note = notes.create(nil, "Releases",
            body: "| Version | Status | Owner |\n| --- | --- | --- |\n| v1.69.0 | open | burl-fb |")
          db.save
          db.publish_copy_to(copy_path)
          row = Burl::Blocks.new(db.db).of(note.id)[2].stable_id
          copy = Burl::Database.open(copy_path)
          begin
            Burl::Blocks.new(copy.db).set_text(row, "| v1.69.0 | shipped | lane-tbl |")
          ensure
            copy.save
            copy.close
          end
          Burl::Blocks.new(db.db).set_text(row, "| v1.69.0 | open | Paul |")
          db.save

          report = JSON.parse(tools.call("burl_merge_report", args(%({"path":#{copy_path.to_json}}))))
          report["blocks"].as_a.map { |b| {b["kind"].as_s, b["preview"].as_s, b["cell"]?.try(&.as_i)} }.should eq([
            {"merged", "row v1.69.0: Status", 1},
            {"conflict", "row v1.69.0: Owner", 2},
          ])

          db.import_from!(copy_path).conflict_count.should eq(1)
          listed = JSON.parse(tools.call("burl_conflict_list", args("{}")))["conflicts"][0]
          {listed["cell"], listed["column"], listed["row"]}.should eq({2, "Owner", "v1.69.0"})
          {listed["base"], listed["mine"], listed["theirs"]}.should eq({"burl-fb", "Paul", "lane-tbl"})
        end
      end
    end

    it "leaves the queue exactly as it found it" do
      with_queued_conflict_tools do |tools, _, db|
        before = db.pending_conflicts.map(&.id)
        tools.call("burl_conflict_list", args("{}"))
        tools.call("burl_conflict_list", args("{}"))
        # Listing is not resolving. Said as an assertion because the two
        # verbs sit one method apart on `Database` and the wrong one is
        # a one-word edit away.
        db.pending_conflicts.map(&.id).should eq(before)
        db.pending_conflict_count.should eq(1)
      end
    end

    it "says how much it cut rather than cutting silently" do
      with_queued_conflict_tools do |tools, _, _|
        listing = JSON.parse(tools.call("burl_conflict_list", args(%({"limit":1}))))
        listing["count"].should eq(1)
        listing["conflicts"].as_a.size.should eq(1)
        listing["truncated"].should be_false
      end
    end

    it "refuses a limit outside the range instead of clamping it" do
      with_tools do |tools|
        # Clamping would hand back 2000 rows to a caller who asked for
        # 100000 and leave it believing it had seen everything.
        expect_raises(Burl::MCP::Tools::ToolFailure, /limit must be between 1 and 2000/) do
          tools.call("burl_conflict_list", args(%({"limit":100000})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /limit must be between 1 and 2000/) do
          tools.call("burl_conflict_list", args(%({"limit":0})))
        end
      end
    end

    it "frames a conflict listing as one line, however the text reads" do
      with_queued_conflict_tools do |tools, _, _|
        # The transport rule, asked of a payload made of somebody's note
        # titles and body text — exactly the material a raw newline
        # arrives in. The general loop near the top covers every
        # *method*; this covers this payload.
        protocol = Burl::MCP::Protocol.new(tools)
        request = %({"jsonrpc":"2.0","id":1,"method":"tools/call",) +
                  %("params":{"name":"burl_conflict_list","arguments":{}}})
        response = protocol.handle_line(request).not_nil!
        response.should_not contain('\n')
        JSON.parse(response)["jsonrpc"].should eq("2.0")
      end
    end

    it "frames a merge report as one line, previews and all" do
      with_diverged_copy do |tools, _, _, copy_path, _|
        protocol = Burl::MCP::Protocol.new(tools)
        request = %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":) +
                  %({"name":"burl_merge_report","arguments":{"path":#{copy_path.to_json}}}})
        response = protocol.handle_line(request).not_nil!
        response.should_not contain('\n')
        JSON.parse(response)["result"]["content"][0]["text"].as_s.should_not be_empty
      end
    end

    it "neither tool is in MUTATING, because neither changes the database" do
      Burl::MCP::Tools::MUTATING.includes?("burl_merge_report").should be_false
      Burl::MCP::Tools::MUTATING.includes?("burl_conflict_list").should be_false
    end

    it "offers no way to drain a copy or resolve a conflict" do
      # #149 makes this piece read-only, and the rule is asserted rather
      # than merely written down: `Import.apply!` and
      # `Conflicts.resolve!` are both one method call from
      # `#merge_report`, so adding a tool over either has to be
      # somebody's decision here rather than a drift.
      #
      # Both answers to a conflict discard something a person wrote, and
      # a drain rewrites bodies across the whole tree. Neither is a thing
      # a model should be able to do while nobody is looking.
      #
      # **What the pattern's subject is, now that a writer has landed
      # beside it (#540).** `burl_view_create` writes a note without a
      # person at the screen and does not match this regex, which is
      # correct rather than a gap: #149's subject is **decisions that
      # discard somebody's text**. A drain rewrites bodies; either
      # answer to a conflict throws one version away. Keeping a search
      # adds a row and destroys nothing, and its own boundary is a
      # different kind -- a reason, asserted as a sentence rather than
      # enforced by a name. Read this regex as "no tool decides what to
      # throw away", not as "no tool writes".
      names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
      names.should contain("burl_merge_report")
      names.should contain("burl_conflict_list")
      names.select(&.starts_with?("burl_merge")).size.should eq(1)
      names.select(&.starts_with?("burl_conflict")).size.should eq(1)
      names.each { |name| name.should_not match(/resolve|import|drain|reintegrat/i) }
    end

    it "takes a path only where the engine's lineage gate is behind it" do
      # ADR-0015's boundary is reach, not authorship, and `path` is the
      # shape that could break it. Exactly one of these two tools names a
      # file at all, and what bounds it is not this schema but
      # `Burl::Import`'s refusal to report on anything that is not a copy
      # this database published — asserted by the "never published"
      # example above.
      definitions = Burl::MCP::Tools::DEFINITIONS.select do |definition|
        definition.name.in?("burl_merge_report", "burl_conflict_list")
      end
      definitions.size.should eq(2)
      paths = definitions.flat_map do |definition|
        JSON.parse(definition.input_schema)["properties"].as_h.keys.select { |key| key == "path" }
      end
      paths.should eq(["path"])
    end
  end

  # Ticket #365. There are two queues called a conflict and burl-mcp
  # could only read one of them, which is not a shortfall a caller can
  # see: `burl_conflict_list` answers `count: 0` perfectly correctly
  # while the file holds lines somebody has to answer, because those
  # rows are in a table it does not read.
  #
  # That was found live, by a session that caused one. The only notice
  # this side gets of a write conflict is a field on the response to the
  # `burl_note_set_body` that caused it, and it goes with the session
  # that received it -- so the *next* session sees a note with no mark
  # on it anywhere in the tool surface, and writes over lines a person
  # has not answered yet.
  #
  # These examples drive the tool rather than `Burl::WriteConflicts`,
  # which `backend/spec/write_conflicts_spec.cr` owns. What is asserted
  # here is the surface: that a row a real merge queued comes back, that
  # a line's versions stay one decision on the wire, that the framing
  # survives text a conflict can actually contain, and that nothing here
  # can answer one.
  describe "the write-conflict queue, read-only" do
    it "lists the row a colliding write queued, with all three sides" do
      with_tools do |tools, notes|
        note = notes.create(nil, "Line", body: "alpha")
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        base = read["hash"].as_s
        # The owner saves their own version of that line...
        notes.set_body(note.id, "alpha two")
        # ...and this side writes against the version it read.
        queued = JSON.parse(tools.call("burl_note_set_body",
          args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha one"}])},"base":#{base.to_json}}))))
        queued["merge"]["awaiting_resolution"].should be_true

        listing = JSON.parse(tools.call("burl_write_conflict_list", args("{}")))

        listing["count"].should eq(1)
        # One row, one line. The two numbers agree here and stop
        # agreeing two examples down, which is why both are reported.
        listing["lines"].should eq(1)
        listing["truncated"].should be_false

        row = listing["conflicts"][0]
        # The three sides as text, not as hashes to chase. `mine` is
        # what the note holds now; `theirs` is the version that was
        # never applied, and this queue is its only copy in the file.
        row["base"].should eq("alpha")
        row["mine"].should eq("alpha two")
        row["theirs"].should eq("alpha one")
        # The anchor, and the rowid beside it: every other tool in this
        # table takes an integer id, so a listing without one would name
        # a note nothing here could be pointed at.
        row["note_id"].should eq(note.id)
        row["note_stable_id"].should eq(note.stable_id)
        row["note_title"].should eq("Line")
        row["block_stable_id"].as_s.should_not be_empty
        row["number"].should eq(1)
        row["of_line"].should eq(1)
        # Attribution, which #338 records rather than lets anybody infer
        # from which side kept the block's id. This version arrived on
        # the write being merged.
        row["origin"].should eq("submitted")
        row["created_at"].as_s.should_not be_empty
      end
    end

    it "is the answer burl_conflict_list cannot give, which is the ticket" do
      # #365's sighting, in one example. The drain queue is genuinely
      # empty -- so the old tool was never wrong, it was answering a
      # different question, and before this one existed its answer was
      # the only one available.
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Line", body: "alpha")
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        base = read["hash"].as_s
        notes.set_body(note.id, "alpha two")
        tools.call("burl_note_set_body",
          args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha one"}])},"base":#{base.to_json}})))

        JSON.parse(tools.call("burl_conflict_list", args("{}")))["count"].should eq(0)
        db.pending_conflict_count.should eq(0)

        JSON.parse(tools.call("burl_write_conflict_list", args("{}")))["count"].should eq(1)
        db.write_conflict_count.should eq(1)
      end
    end

    it "keeps a line's versions one decision and several rows" do
      # The N-way case. Two writers and the owner is three versions of
      # one line, and a client reporting "2" to a person looking at a
      # single mark in their gutter would be describing bookkeeping
      # rather than work -- so `lines` is the number burl's own footer
      # shows and `count` is the size of the array beside it.
      #
      # Both sides add something different after a common prefix, which
      # is the shape that actually collides: two edits in *different*
      # parts of one line are a merge Diff3 composes, not a conflict.
      # `write_conflicts_spec.cr` records three specs that were written
      # the other way and read as the queue being broken.
      with_tools do |tools, notes|
        note = notes.create(nil, "Line", body: "shared")
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        first = read["hash"].as_s
        notes.set_body(note.id, "shared and the owner's")
        tools.call("burl_note_set_body",
          args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "shared and mine"}])},"base":#{first.to_json}})))

        # A second writer collides with the line as it now stands.
        second_read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        second = second_read["hash"].as_s
        notes.set_body(note.id, "shared and the owner's, again")
        tools.call("burl_note_set_body",
          args(%({"id":#{note.id},"lines":#{lines_arg(second_read, [{0, "shared and the owner's, differently"}])},"base":#{second.to_json}})))

        listing = JSON.parse(tools.call("burl_write_conflict_list", args("{}")))
        listing["count"].should eq(2)
        listing["lines"].should eq(1)
        rows = listing["conflicts"].as_a
        # Numbered oldest first, and every row says how many the line
        # carries, so a reader can render "2 of 2" without grouping.
        rows.map { |row| row["number"].as_i }.should eq([1, 2])
        rows.map { |row| row["of_line"].as_i }.should eq([2, 2])
        rows.map { |row| row["block_stable_id"].as_s }.uniq.size.should eq(1)
        rows.map { |row| row["theirs"].as_s }
          .should eq(["shared and mine", "shared and the owner's, differently"])
        # Mine is read live, so both rows describe the line as it stands
        # rather than as it stood when each was queued.
        rows.map { |row| row["mine"].as_s }.uniq
          .should eq(["shared and the owner's, again"])
      end
    end

    it "says nothing is owed on a file where nothing collided" do
      with_tools do |tools, notes|
        notes.create(nil, "Quiet", body: "alpha")
        listing = JSON.parse(tools.call("burl_write_conflict_list", args("{}")))
        listing["count"].should eq(0)
        listing["lines"].should eq(0)
        listing["truncated"].should be_false
        listing["conflicts"].as_a.should be_empty
        # Present and false rather than absent, so that "nothing is
        # queued" and "this build cannot say" never look the same.
        listing["resolvable_here"].should be_false
      end
    end

    it "caps the listing with the same limit every other listing takes" do
      with_tools do |tools, notes|
        2.times do |index|
          note = notes.create(nil, "Note #{index}", body: "alpha")
          read = JSON.parse(tools.call("burl_note_read",
            args(%({"id":#{note.id}}))))
          base = read["hash"].as_s
          notes.set_body(note.id, "alpha two")
          tools.call("burl_note_set_body",
            args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha one"}])},"base":#{base.to_json}})))
        end

        listing = JSON.parse(tools.call("burl_write_conflict_list", args(%({"limit":1}))))
        # The counts stay the full totals and the array is the cut one:
        # a caller handed `count: 1` beside a truncated array would size
        # its next move against a number that is not the work.
        listing["count"].should eq(2)
        listing["lines"].should eq(2)
        listing["truncated"].should be_true
        listing["conflicts"].as_a.size.should eq(1)

        # Refused rather than clamped -- `#change_limit`'s shared rule,
        # reached through this tool to prove it is the shared one.
        expect_raises(Burl::MCP::Tools::ToolFailure, /between 1 and/) do
          tools.call("burl_write_conflict_list", args(%({"limit":100000})))
        end
      end
    end

    it "survives conflict text that would break the stdio framing" do
      # The transport rule is one JSON object per line, and a raw
      # newline in a response hangs the client with no error on either
      # side. Every other field in this listing is burl's own; these
      # three are a person's text, and one of them is the only copy of
      # itself in the file, so nothing upstream has ever had a reason to
      # normalise it. Queued directly, because the merge that produces
      # rows splits a body into lines first and so could not
      # demonstrate this.
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Line", body: "alpha")
        block = notes.blocks.of(note.id)[0]
        Burl::WriteConflicts.queue!(db.db, note.stable_id, block.stable_id,
          "base\nwith a break",
          "theirs\twith a tab, a \"quote\", a \\ and\na break",
          Burl::WriteConflicts::Origin::Submitted)

        protocol = Burl::MCP::Protocol.new(tools)
        request = %({"jsonrpc":"2.0","id":1,"method":"tools/call","params":) +
                  %({"name":"burl_write_conflict_list","arguments":{}}})
        response = protocol.handle_line(request).not_nil!
        response.should_not contain('\n')

        # ...and the text arrives intact rather than mangled into safety.
        text = JSON.parse(response)["result"]["content"][0]["text"].as_s
        row = JSON.parse(text)["conflicts"][0]
        row["theirs"].should eq("theirs\twith a tab, a \"quote\", a \\ and\na break")
        row["base"].should eq("base\nwith a break")
      end
    end

    it "reads without writing: the served database is where it was" do
      with_tools do |tools, notes, db|
        note = notes.create(nil, "Line", body: "alpha")
        read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id}}))))
        base = read["hash"].as_s
        notes.set_body(note.id, "alpha two")
        tools.call("burl_note_set_body",
          args(%({"id":#{note.id},"lines":#{lines_arg(read, [{0, "alpha one"}])},"base":#{base.to_json}})))

        before_root = db.merkle.root_hash
        before_bodies = notes.all.map { |n| {n.title, n.body} }.sort_by(&.[0])

        3.times { tools.call("burl_write_conflict_list", args("{}")) }

        # Listing a conflict must not retire it, and asking twice must
        # give the same answer -- the failure a "mark as seen"
        # convenience would introduce, quietly, on a queue whose whole
        # point is outliving the session that looked at it.
        db.merkle.root_hash.should eq(before_root)
        notes.all.map { |n| {n.title, n.body} }.sort_by(&.[0]).should eq(before_bodies)
        db.write_conflict_count.should eq(1)
        JSON.parse(tools.call("burl_write_conflict_list", args("{}")))["count"].should eq(1)
      end
    end

    it "is not in MUTATING, because it changes nothing" do
      Burl::MCP::Tools::MUTATING.includes?("burl_write_conflict_list").should be_false
    end

    it "offers no way to answer a write conflict" do
      # #149's rule, extended to the queue #338 added, and asserted
      # rather than merely written down: `Database#resolve_write_conflict!`
      # is one method call from `#write_conflict_list`, and every answer
      # it takes discards a version somebody wrote. That is why burl's
      # own resolver binds neither to Enter, and why a tool over it has
      # to be somebody's decision here rather than a drift.
      names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
      names.should contain("burl_write_conflict_list")
      # One listing rather than a family. The regex below would catch a
      # `burl_write_conflict_resolve`; it would not catch a
      # `burl_write_conflict_take`, and this count would.
      names.select(&.starts_with?("burl_write_conflict")).size.should eq(1)
      names.each { |name| name.should_not match(/resolve|import|drain|reintegrat/i) }

      # And the tool says so itself, to the one reader that matters: a
      # model deciding what to do next holds the response, not this file.
      with_tools do |tools|
        listing = JSON.parse(tools.call("burl_write_conflict_list", args("{}")))
        listing["resolvable_here"].should be_false
        listing["note"].as_s.should contain("Read-only")
      end
    end

    it "names the other queue in its description, because the two are confusable" do
      # The whole shape of #365 is a caller reaching for the wrong one
      # and being answered correctly. A model choosing between two tools
      # has their descriptions and nothing else.
      definition = Burl::MCP::Tools::DEFINITIONS
        .find { |d| d.name == "burl_write_conflict_list" }.not_nil!
      definition.description.should contain("burl_conflict_list")
      definition.description.should contain("awaiting_resolution")
      definition.description.should contain("READ-ONLY")
      # It takes no path. This queue is about the file this server is
      # already serving, and there is nowhere else to point it.
      JSON.parse(definition.input_schema)["properties"].as_h.keys.should eq(["limit"])
    end
  end

  describe "creating a database" do
    it "writes a complete, empty .burl at an absolute path" do
      with_tools do |tools|
        with_scratch_path do |path|
          created = JSON.parse(tools.call("burl_database_create", args(%({"path":#{path.to_json}}))))

          created["path"].should eq(path)
          # Zero *notes*, in a file that is already a whole database --
          # the schema version is read back off the file rather than
          # restated from `Migrate::CURRENT_VERSION`, so this asserts the
          # schema landed and not merely that a constant exists.
          created["notes"].should eq(0)
          created["schema_version"].should eq(Burl::Migrate::CURRENT_VERSION)
          created["size"].as_i.should be > 0

          File.exists?(path).should be_true
          # Reopened rather than trusted: `Database.open` runs `Migrate`
          # and would rewrite anything half-applied, and `Merkle`'s root
          # is pinned by `.create` precisely so `#consistent?` has an
          # answer from the first instant instead of "not yet hashed".
          reopened = Burl::Database.open(path)
          begin
            Burl::Notes.new(reopened.db).all.should be_empty
            reopened.merkle.consistent?.should be_true
          ensure
            reopened.close
          end
        end
      end
    end

    it "creates without opening: every other tool still serves the original" do
      # The whole reason this tool is allowed to exist beside ADR-0015.
      # 0015 forbids a tool that changes *which* database an assistant can
      # reach; this one makes a file and leaves the binding alone, and
      # that has to be a property a spec fails on rather than a sentence
      # in a comment.
      with_tools do |tools, notes, db|
        notes.create(nil, "Original")
        with_scratch_path do |path|
          result = JSON.parse(tools.call("burl_database_create", args(%({"path":#{path.to_json}}))))
          # The result says so itself, because a model that just made a
          # database has every reason to write into it next.
          result["serving"].should eq(db.path)

          tools.call("burl_note_create", args(%({"title":"Written after"})))

          # The note landed in the served database...
          JSON.parse(tools.call("burl_tree", args("{}")))["notes"]
            .as_a.map { |n| n["title"] }.should eq(["Original", "Written after"])

          # ...and not in the new one, which is still untouched.
          reopened = Burl::Database.open(path)
          begin
            Burl::Notes.new(reopened.db).all.should be_empty
          ensure
            reopened.close
          end
        end
      end
    end

    it "refuses to overwrite a file that is already there" do
      with_tools do |tools|
        with_scratch_path do |path|
          tools.call("burl_database_create", args(%({"path":#{path.to_json}})))
          before = File.info(path).modification_time

          # A refusal rather than a soft "already exists, 0 notes": the
          # softer answer is indistinguishable from success, so a caller
          # told the file is empty when it holds somebody's notes would
          # be actively misled. The path is in the message because the
          # caller may have assembled it from parts.
          expect_raises(Burl::MCP::Tools::ToolFailure, /already exists/) do
            tools.call("burl_database_create", args(%({"path":#{path.to_json}})))
          end
          File.info(path).modification_time.should eq(before)
        end
      end
    end

    it "refuses a relative path rather than resolving it somewhere invisible" do
      with_tools do |tools|
        # The client launched this process and cannot see its working
        # directory, so a relative path resolves somewhere neither party
        # can predict -- and the tool would report success against it.
        in_scratch_cwd do |cwd|
          expect_raises(Burl::MCP::Tools::ToolFailure, /must be absolute/) do
            tools.call("burl_database_create", args(%({"path":"notes.burl"})))
          end
          Dir.children(cwd).should be_empty
        end
      end
    end

    it "refuses a ~ path instead of guessing whose home is meant" do
      with_tools do |tools|
        in_scratch_cwd do |cwd|
          expect_raises(Burl::MCP::Tools::ToolFailure, /must be absolute/) do
            tools.call("burl_database_create", args(%({"path":"~/notes.burl"})))
          end
          Dir.children(cwd).should be_empty
        end
      end
    end

    it "refuses a missing parent directory rather than creating one" do
      with_tools do |tools|
        with_scratch_path("") do |directory|
          path = File.join(directory, "deeper", "notes.burl")
          # `mkdir -p` semantics would turn one typo into a tree of empty
          # directories somewhere nobody named. The refusal names the
          # directory, which is the whole recovery.
          expect_raises(Burl::MCP::Tools::ToolFailure, /No directory at/) do
            tools.call("burl_database_create", args(%({"path":#{path.to_json}})))
          end
          File.exists?(directory).should be_false
        end
      end
    end

    it "offers no way to open, attach or otherwise reach the file it made" do
      # Asserted so that adding one has to be a decision. ADR-0015's
      # boundary is that the client's config picks the database; this tool
      # is only compatible with that while nothing here can turn a created
      # path into a served one.
      names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
      names.should contain("burl_database_create")
      names.select(&.starts_with?("burl_database")).size.should eq(1)
    end

    it "is not in MUTATING, because the served database did not change" do
      # Deliberately absent from `MUTATING`: that list means "the served
      # database changed", and this tool never touches it. `.create`
      # saves the file it made, on its own.
      Burl::MCP::Tools::MUTATING.includes?("burl_database_create").should be_false
    end
  end

  describe "shaders" do
    it "creates on a new name and replaces on an existing one" do
      with_tools do |tools|
        created = JSON.parse(tools.call("burl_shader_set",
          args(%({"name":"diamond","source":#{SPINNING_DIAMOND.to_json}}))))
        created["created"].should be_true

        # Create-or-update rather than a refusal, because iterating on a
        # shader *is* writing the same name repeatedly, and the only
        # alternative spelling -- delete then create -- is two writes,
        # two saves, two trust-digest changes and a window with no
        # shader in the file at all.
        again = JSON.parse(tools.call("burl_shader_set",
          args(%({"name":"diamond","source":"#version 330\\nvoid main() {}"}))))
        again["created"].should be_false
        again["content_hash"].should_not eq(created["content_hash"])
      end
    end

    it "stores GLSL exactly as given, validating nothing" do
      with_tools do |tools, notes, db|
        # There is no GL context in this process and there never will be,
        # so the only judge of a shader is a real compile on a real
        # driver -- whose verdict depends on that driver. A source this
        # machine would reject still has to round-trip untouched for the
        # machine that wrote it (shader.cr, schema.sql).
        tools.call("burl_shader_set", args(%({"name":"nonsense","source":"not glsl at all"})))
        Burl::Shaders.new(db.db).find("nonsense").not_nil!.source.should eq("not glsl at all")
      end
    end

    it "leaves sources out of a listing and puts them in a named read" do
      with_tools do |tools, notes, db|
        Burl::Shaders.new(db.db).create("diamond", SPINNING_DIAMOND)
        Burl::Shaders.new(db.db).create("bullet", "#version 330\nvoid main() {}")

        listed = JSON.parse(tools.call("burl_shader_list", args("{}")))
        listed["count"].should eq(2)
        # Orientation, not programs: `burl_tree`'s argument one level
        # over, and sharper -- a shader is a whole GLSL program and a
        # file's entire library as one tool result is the wrong
        # granularity for "what is in here".
        listed["shaders"].as_a.each { |s| s.as_h.has_key?("source").should be_false }
        listed["shaders"].as_a.map { |s| s["name"] }.should eq(["bullet", "diamond"])

        one = JSON.parse(tools.call("burl_shader_list", args(%({"name":"diamond"}))))
        one["shaders"].as_a.size.should eq(1)
        one["shaders"][0]["source"].should eq(SPINNING_DIAMOND)
      end
    end

    it "counts the notes wearing a shader" do
      with_tools do |tools, notes, db|
        Burl::Shaders.new(db.db).create("diamond", SPINNING_DIAMOND)
        wearing = notes.create(nil, "Wearing one")
        notes.create(nil, "Wearing none")
        notes.set_icon(wearing.id, "shader:diamond")

        listed = JSON.parse(tools.call("burl_shader_list", args("{}")))
        listed["shaders"][0]["used_by"].should eq(1)
      end
    end

    it "deletes without touching a single note, and hands back the undo" do
      with_tools do |tools, notes, db|
        Burl::Shaders.new(db.db).create("diamond", SPINNING_DIAMOND)
        wearing = notes.create(nil, "Wearing one")
        notes.set_icon(wearing.id, "shader:diamond")
        before_root = notes.merkle.root_hash

        deleted = JSON.parse(tools.call("burl_shader_delete", args(%({"name":"diamond"}))))
        deleted["used_by"].should eq(1)
        deleted["source"].should eq(SPINNING_DIAMOND)
        Burl::Shaders.new(db.db).find("diamond").should be_nil

        # The whole reason `notes.icon` carries no foreign key: the icon
        # is left exactly as it was, so not one note is rewritten and not
        # one note's hash moves. A cascade would surface on the next sync
        # as an edit nobody made.
        notes.find(wearing.id).not_nil!.icon.should eq("shader:diamond")
        notes.merkle.root_hash.should eq(before_root)

        # And the payload is the undo, which here restores the icons too:
        # putting the source back under the same name is all it takes.
        tools.call("burl_shader_set", args(%({"name":"diamond","source":#{deleted["source"].to_json}})))
        Burl::Shaders.new(db.db).find("diamond").not_nil!.source.should eq(SPINNING_DIAMOND)
      end
    end

    it "refuses to read or delete a shader that is not here" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /No shader named/) do
          tools.call("burl_shader_list", args(%({"name":"absent"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /No shader named/) do
          tools.call("burl_shader_delete", args(%({"name":"absent"})))
        end
      end
    end

    it "saves the file after writing a shader" do
      with_tools do |tools, notes, db|
        # The shader tools are in `MUTATING` for the same reason every
        # note write is: with WAL auto-checkpointing off (ADR-0015), a
        # write that only reached SQLite leaves the committed rows in the
        # `-wal` sidecar rather than in the one portable file ADR-0010
        # promises -- and a shader that is not in the `.burl` is a shader
        # that does not travel with it, which is the whole of ADR-0023 §1.
        tools.call("burl_shader_set", args(%({"name":"diamond","source":#{SPINNING_DIAMOND.to_json}})))
        reopened = Burl::Database.open(db.path)
        begin
          Burl::Shaders.new(reopened.db).find("diamond").not_nil!.source.should eq(SPINNING_DIAMOND)
        ensure
          reopened.close
        end
      end
    end
  end

  describe "bindings" do
    it "binds a region and replaces the binding on a second call" do
      with_tools do |tools|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        tools.call("burl_shader_set", args(%({"name":"ink","source":"// ink"})))

        created = JSON.parse(tools.call("burl_binding_set",
          args(%({"region":"divider","shader":"grain"}))))
        created["created"].should be_true
        created["region"].should eq("divider")
        created["shader"].should eq("grain")
        created["shader_missing"].should be_false

        # A region wears one shader, so rebinding is the only sensible
        # answer to "bind this region to that one" -- and a refusal
        # would make the only spelling delete-then-set, which leaves the
        # region unbound in between while burl may be drawing it.
        again = JSON.parse(tools.call("burl_binding_set",
          args(%({"region":"divider","shader":"ink"}))))
        again["created"].should be_false
        again["shader"].should eq("ink")

        listed = JSON.parse(tools.call("burl_binding_list", args("{}")))
        listed["count"].should eq(1)
        listed["bindings"][0]["shader"].should eq("ink")
      end
    end

    it "stores a region name burl does not draw, because it cannot check one" do
      # ADR-0024 §1: "An unknown target id is ignored and draws the
      # default." `backend/` holds no list of region names and §1 rules
      # out giving it one, so this is the tool's one blind spot and its
      # description says so in capitals. Asserted rather than left to
      # the prose, because a later "improvement" that started refusing
      # unknown names would break every `.burl` decorated by a newer
      # burl -- which is the failure §1 exists to prevent.
      with_tools do |tools|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        stored = JSON.parse(tools.call("burl_binding_set",
          args(%({"region":"not.a.region.any.burl.draws","shader":"grain"}))))
        stored["created"].should be_true
        stored["region"].should eq("not.a.region.any.burl.draws")
      end
    end

    it "refuses a shader that is not in this file, and names the ones that are" do
      # The half the backend *can* check, and the reason it is worth
      # checking: a typo in the region name is silent by design, so a
      # typo in the shader name being silent too would leave a caller
      # with no signal at all.
      with_tools do |tools|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        expect_raises(Burl::MCP::Tools::ToolFailure, /No shader named "grian".*It carries: grain/) do
          tools.call("burl_binding_set", args(%({"region":"divider","shader":"grian"})))
        end
        # And the empty-file wording is a different sentence, because
        # "it carries: " with nothing after it is the message a reader
        # has to guess at.
        with_tools do |empty|
          expect_raises(Burl::MCP::Tools::ToolFailure, /carries no shaders at all/) do
            empty.call("burl_binding_set", args(%({"region":"divider","shader":"grain"})))
          end
        end
      end
    end

    it "names the argument it is missing" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: region/) do
          tools.call("burl_binding_set", args(%({"shader":"grain"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: shader/) do
          tools.call("burl_binding_set", args(%({"region":"divider"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: region/) do
          tools.call("burl_binding_delete", args("{}"))
        end
      end
    end

    it "refuses to unbind a region that is not bound" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /Nothing is bound to region "divider"/) do
          tools.call("burl_binding_delete", args(%({"region":"divider"})))
        end
      end
    end

    it "hands back the shader it unbound, which is the undo" do
      with_tools do |tools|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        tools.call("burl_binding_set", args(%({"region":"divider","shader":"grain"})))

        deleted = JSON.parse(tools.call("burl_binding_delete", args(%({"region":"divider"}))))
        deleted["deleted"].should be_true
        deleted["shader"].should eq("grain")
        JSON.parse(tools.call("burl_binding_list", args("{}")))["count"].should eq(0)

        # The shader itself is untouched -- unbinding is AC 5's "return
        # that region to exactly its undecorated pixels" and nothing
        # more -- so the payload really is the whole undo.
        JSON.parse(tools.call("burl_shader_list", args("{}")))["count"].should eq(1)
        restored = JSON.parse(tools.call("burl_binding_set",
          args(%({"region":"divider","shader":#{deleted["shader"].to_json}}))))
        restored["created"].should be_true
        restored["shader"].should eq("grain")
      end
    end

    it "says when a binding names a shader the file no longer has" do
      # A dangling binding is legal (schema.sql argues for it beside the
      # table) and draws undecorated, and it is identical to a working
      # decoration in every other field -- so without this a caller
      # would stare at an undecorated region with a correct-looking
      # binding in front of them.
      with_tools do |tools|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        tools.call("burl_binding_set", args(%({"region":"divider","shader":"grain"})))
        tools.call("burl_shader_delete", args(%({"name":"grain"})))

        listed = JSON.parse(tools.call("burl_binding_list", args("{}")))
        listed["count"].should eq(1)
        listed["bindings"][0]["shader"].should eq("grain")
        listed["bindings"][0]["shader_missing"].should be_true
      end
    end

    it "lists one region, or every binding in region order" do
      with_tools do |tools|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        tools.call("burl_binding_set", args(%({"region":"footer.rule","shader":"grain"})))
        tools.call("burl_binding_set", args(%({"region":"divider","shader":"grain"})))

        all = JSON.parse(tools.call("burl_binding_list", args("{}")))
        all["bindings"].as_a.map { |b| b["region"] }.should eq(["divider", "footer.rule"])

        one = JSON.parse(tools.call("burl_binding_list", args(%({"region":"divider"}))))
        one["count"].should eq(1)
        one["bindings"][0]["region"].should eq("divider")

        # An unbound region is an empty listing rather than a refusal:
        # "is this region decorated" is a question worth asking about a
        # region that is not, and every region starts out that way.
        none = JSON.parse(tools.call("burl_binding_list", args(%({"region":"body"}))))
        none["count"].should eq(0)
        none["bindings"].as_a.should be_empty
      end
    end

    it "saves the file after binding a region" do
      # #250's AC 3, through the tool surface rather than through
      # `Burl::Bindings`: with WAL auto-checkpointing off (ADR-0015) a
      # write that only reached SQLite leaves the committed rows in the
      # `-wal` sidecar, and a decoration that is not in the `.burl` is a
      # decoration that does not travel with it -- which is the whole of
      # ADR-0024 §10 D1.
      with_tools do |tools, _, db|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        tools.call("burl_binding_set", args(%({"region":"divider","shader":"grain"})))
        reopened = Burl::Database.open(db.path)
        begin
          Burl::Bindings.new(reopened.db).find("divider").not_nil!.shader.should eq("grain")
        ensure
          reopened.close
        end
      end
    end

    it "keeps both writers in MUTATING, and both out of the archived-note rule" do
      # `archived_target` raises for a `MUTATING` name it has no arm
      # for, so this is not decoration: a write tool added without an
      # arm is a write tool the archived refusal cannot see, and the
      # red arrives here rather than in somebody's notebook.
      Burl::MCP::Tools::MUTATING.includes?("burl_binding_set").should be_true
      Burl::MCP::Tools::MUTATING.includes?("burl_binding_delete").should be_true

      # A decoration is a property of the file and not of any note
      # (ADR-0024 §10 D1), so neither tool resolves to one -- and
      # binding a region in a file whose every note is archived is
      # still an ordinary write.
      with_tools do |tools, notes|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        note = notes.create(nil, "Done with this")
        tools.call("burl_note_archive", args(%({"id":#{note.id}})))
        bound = JSON.parse(tools.call("burl_binding_set",
          args(%({"region":"divider","shader":"grain"}))))
        bound["created"].should be_true
      end
    end

    it "names the regions a shader delete stops painting" do
      # `used_by` counts notes and has never counted anything else, so
      # before this table "is anything wearing this shader" and "how
      # many notes wear it" were one question. A shader that paints the
      # divider and no note at all answers `used_by: 0`, and deleting
      # it on that reading takes the decoration with it.
      #
      # The bindings are NOT removed, so afterwards `burl_binding_list`
      # still shows a correct-looking row -- which is why the delete's
      # own result is the only place that can say what went dark.
      with_tools do |tools, notes|
        tools.call("burl_shader_set", args(%({"name":"grain","source":"// grain"})))
        tools.call("burl_binding_set", args(%({"region":"footer.rule","shader":"grain"})))
        tools.call("burl_binding_set", args(%({"region":"divider","shader":"grain"})))

        listed = JSON.parse(tools.call("burl_shader_list", args("{}")))
        listed["shaders"][0]["used_by"].should eq(0)
        listed["shaders"][0]["bound_regions"].as_a.map(&.as_s)
          .should eq(["divider", "footer.rule"])

        deleted = JSON.parse(tools.call("burl_shader_delete", args(%({"name":"grain"}))))
        deleted["used_by"].should eq(0)
        deleted["bound_regions"].as_a.map(&.as_s).should eq(["divider", "footer.rule"])

        # And the bindings survived it, which is the half that makes
        # the list necessary rather than merely informative.
        after = JSON.parse(tools.call("burl_binding_list", args("{}")))
        after["count"].should eq(2)
        after["bindings"].as_a.all? { |b| b["shader_missing"].as_bool }.should be_true

        # The negative control, in the same example: an undecorated
        # shader answers with an empty list rather than with nothing,
        # so "no regions" and "this build does not report regions" are
        # distinguishable.
        tools.call("burl_shader_set", args(%({"name":"ink","source":"// ink"})))
        note = notes.create(nil, "Wearing it")
        notes.set_icon(note.id, "shader:ink")
        plain = JSON.parse(tools.call("burl_shader_delete", args(%({"name":"ink"}))))
        plain["used_by"].should eq(1)
        plain["bound_regions"].as_a.should be_empty
      end
    end
  end

  describe "arguments" do
    it "names the argument it is missing" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /Missing required argument: title/) do
          tools.call("burl_note_create", args("{}"))
        end
      end
    end

    it "rejects an argument of the wrong type" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::ToolFailure, /id must be an integer/) do
          tools.call("burl_note_read", args(%({"id":"twelve"})))
        end
      end
    end

    it "treats an explicit null as absent" do
      with_tools do |tools|
        # A client that spells "no parent" as `"parent_id": null` means
        # the same thing as one that omits the key, and a root note is
        # the correct answer to both.
        created = JSON.parse(tools.call("burl_note_create", args(%({"title":"Root","parent_id":null}))))
        created["parent_id"].raw.should be_nil
      end
    end

    it "refuses an unknown tool name" do
      with_tools do |tools|
        expect_raises(Burl::MCP::Tools::UnknownTool) { tools.call("burl_nope", args("{}")) }
      end
    end
  end

  # Ticket #540. `burl_search` answers over titles and bodies; these two
  # answer over the *filters* -- which words this file's tasks carry, and
  # which tasks and notes a structured query finds.
  #
  # Everything here runs against `SEARCH_BODY`, whose shape is the whole
  # point: a pair on one task and not on the one beside it, a done task
  # that still carries the vocabulary, a blank line so a line index is
  # not a list position, and a second note with no tasks at all so a
  # title-only hit has somewhere to come from.
  describe "structured search" do
    it "returns the task carrying a pair and not the one without it" do
      with_search_notes do |tools|
        # AC 1, and it is two assertions rather than one on purpose: a
        # filter that returned nothing would satisfy "does not return
        # the task without the pair" perfectly.
        lines = search_task_lines(tools, %({"pair":["due:2026-09-20"]}))
        lines.should eq([0])

        # The control: the same query with no pair reaches the task the
        # filter dropped, so the population it was filtering was not
        # empty.
        search_task_lines_all(tools, %({"tag":["+burl"]})).should eq([0, 1, 2])
      end
    end

    it "counts every word in the file, and the counts partition the tasks" do
      with_search_notes do |tools|
        result = JSON.parse(tools.call("burl_search_vocabulary", args("{}")))
        counts = {} of String => Int32
        result["terms"].as_a.each { |term| counts[term["label"].as_s] = term["count"].as_i }

        # AC 2, the free arithmetic control: these numbers are counted
        # here off the fixture text rather than copied out of the
        # answer, so the two ways of counting have to agree.
        burl_tasks = SEARCH_TASK_LINES.count { |line| line.includes?("+burl") }
        counts["+burl"].should eq(burl_tasks)
        counts["+burl"].should eq(3)
        counts["@home"].should eq(SEARCH_TASK_LINES.count { |line| line.includes?("@home") })
        counts["due:"].should eq(SEARCH_TASK_LINES.count { |line| line.includes?("due:") })
        # Every priority in the file, each on one task, which is what
        # makes the three of them add up to the lettered tasks.
        {"(A)", "(B)", "(C)"}.each { |label| counts[label].should eq(1) }
        # The words this file uses and no others: four tasks produce
        # exactly these ten, so an eleventh appearing is a count
        # landing in the wrong family rather than a harmless extra row.
        #
        # The last two are #519's pair values, and they are the reason
        # this line is worth keeping exhaustive rather than relaxing to
        # a subset: the change that added them is exactly the kind that
        # an `includes?` assertion would have waved through.
        counts.keys.sort.should eq(["(A)", "(B)", "(C)", "+burl", "+chores", "@desk", "@home",
                                    "due:", "due:2026-08-01", "due:2026-09-20"].sort)

        # And a second free arithmetic control, of the same kind as the
        # `+burl` one above: a task carries at most one value per key,
        # so a key's count is the sum of its values' counts. Counted
        # two ways off one answer, which is what catches a value
        # counted per *occurrence* rather than per task.
        value_total = result["terms"].as_a
          .select { |term| term["family"].as_s == "pair_value" }
          .select { |term| term["name"].as_s.starts_with?("due:") }
          .sum { |term| term["count"].as_i }
        value_total.should eq(counts["due:"])
        value_total.should eq(2)
      end
    end

    it "counts done tasks too, because a finished tag is still a word this file uses" do
      with_search_notes do |tools|
        result = JSON.parse(tools.call("burl_search_vocabulary", args("{}")))
        entry = result["terms"].as_a.find { |term| term["label"].as_s == "(B)" }.not_nil!
        # `(B)` is only ever on the completed task. A vocabulary that
        # filtered the population would not list it at all, so this is
        # the one assertion that can tell "counts done tasks" from
        # "happens to agree on the open ones".
        entry["count"].as_i.should eq(1)
        SEARCH_TASK_LINES.select(&.includes?("(B)")).all?(&.starts_with?("x ")).should be_true
      end
    end

    it "offers a filter token for every family, a wildcard for a bare key" do
      with_search_notes do |tools|
        result = JSON.parse(tools.call("burl_search_vocabulary", args("{}")))
        by_label = {} of String => JSON::Any
        result["terms"].as_a.each { |term| by_label[term["label"].as_s] = term }

        # This example is what #519 moved rather than what it added:
        # it asserted `due:` came back with a **null** filter, on the
        # reasoning that a key is half a pair and values were not
        # enumerated. Both halves of that are what the ticket changed,
        # so the assertion inverts. `filter` is still the field to
        # read rather than `label` -- the two now agree for every
        # entry this tool builds, and the field stays nilable because
        # `Entry#term` still refuses a malformed pair value.
        by_label["+burl"]["filter"].as_s.should eq("+burl")
        by_label["@home"]["filter"].as_s.should eq("@home")
        by_label["(A)"]["filter"].as_s.should eq("(A)")
        by_label["due:"]["filter"].as_s.should eq("due:")
        by_label["due:"]["family"].as_s.should eq("pair_key")

        # And `name` is the bare word under every spelling except a
        # pair value, where the value alone names no filter and the
        # name is the whole pair.
        by_label["+burl"]["name"].as_s.should eq("burl")
        by_label["due:"]["name"].as_s.should eq("due")

        # The value family, which did not exist before #519. Found by
        # family rather than by a label this spec's fixture has to
        # know, so the example says "there is one" and then reads it.
        value = result["terms"].as_a.find { |t| t["family"].as_s == "pair_value" }.not_nil!
        value["name"].as_s.should eq(value["label"].as_s)
        value["filter"].as_s.should eq(value["label"].as_s)
        value["label"].as_s.should contain(':')
        value["label"].as_s.split(':').last.should_not be_empty
      end
    end

    it "narrows the vocabulary to one family, and refuses a family it does not have" do
      with_search_notes do |tools|
        result = JSON.parse(tools.call("burl_search_vocabulary", args(%({"family":"project"}))))
        result["terms"].as_a.map(&.["label"].as_s).should eq(["+burl", "+chores"])
        result["count"].as_i.should eq(2)

        expect_raises(Burl::MCP::Tools::ToolFailure, /family must be one of/) do
          tools.call("burl_search_vocabulary", args(%({"family":"pairkey"})))
        end
      end
    end

    it "caps the vocabulary listing and still reports the full count" do
      with_search_notes do |tools|
        whole = JSON.parse(tools.call("burl_search_vocabulary", args("{}")))
        capped = JSON.parse(tools.call("burl_search_vocabulary", args(%({"limit":2}))))
        # The pair every capped listing here reports: `count` is the
        # total matched, not the size of the array beside it.
        capped["count"].should eq(whole["count"])
        capped["terms"].as_a.size.should eq(2)
        capped["truncated"].as_bool.should be_true
        whole["truncated"].as_bool.should be_false
      end
    end

    it "answers in two lists, and a note whose task matched is in both" do
      with_search_notes do |tools, _, task_id, prose_id|
        result = JSON.parse(tools.call("burl_search_query", args(%({"tag":["+chores"]}))))

        result["notes"]["notes"].as_a.map(&.["id"].as_i64).should eq([task_id])
        result["notes"]["count"].as_i.should eq(1)
        result["open"]["tasks"].as_a.map(&.["line"].as_i).should eq([4])
        result["open"]["count"].as_i.should eq(1)

        # A note that matched by its *title* is a note hit with no task
        # row -- there is no line to address. Both lists are answers to
        # the query and neither is a subset of the other.
        title = JSON.parse(tools.call("burl_search_query", args(%({"find":"Shipping"}))))
        title["notes"]["notes"].as_a.map(&.["id"].as_i64).should eq([prose_id])
        title["open"]["tasks"].as_a.should be_empty
      end
    end

    it "puts a line in tasks only when it matched as a task" do
      with_search_notes do |tools, _, task_id|
        # The default kinds include `tasks`, so a word on a task line is
        # a task row and a note row at once.
        both = JSON.parse(tools.call("burl_search_query", args(%({"find":"Ship"}))))
        both["notes"]["notes"].as_a.map(&.["id"].as_i64).should contain(task_id)
        # Line 2 is a completed task, so the matched set is read across
        # both lists: the question here is which lines matched AS tasks,
        # and which list they land in is a different one.
        search_task_lines_all(tools, %({"find":"Ship"})).should eq([0, 1, 2])

        # Narrowed to `body`, the *same lines* match and none of them is
        # a task row: the caller asked about lines, not about tasks. It
        # is the one query that can tell the reason filter from a filter
        # that never fires, because every other query here matches as a
        # task anyway.
        lines_only = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","kind":["body"]}))))
        lines_only["notes"]["notes"].as_a.map(&.["id"].as_i64).should contain(task_id)
        lines_only["open"]["tasks"].as_a.should be_empty
        lines_only["open"]["count"].as_i.should eq(0)
      end
    end

    it "re-resolves a hit whose line moved between the scan and the row" do
      with_test_db do |db|
        notes = PeerAfterScan.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        note = notes.create(nil, "Errands", body: SEARCH_BODY, format: Burl::Tasks::FORMAT)
        notes.peer_after_scan { notes.set_body(note.id, "Unpack the boxes\n#{SEARCH_BODY}") }

        rows = JSON.parse(tools.call("burl_search_query",
          args(%({"prio":["(A)"]}))))["open"]["tasks"].as_a
        rows.size.should eq(1)
        # The engine matched line 0; by the time the row is built that
        # task is line 1 and line 0 is somebody else's sentence -- which
        # is a task too, because every non-blank line of a todotxt note
        # is one. Trusting the number returns a row whose text the
        # search never matched, and nothing anywhere would say so.
        rows[0]["line"].as_i.should eq(1)
        rows[0]["text"].as_s.should contain("Ship the drawer")
      end
    end

    it "drops a hit whose line is gone rather than addressing the text now there" do
      with_test_db do |db|
        notes = PeerAfterScan.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        note = notes.create(nil, "Errands", body: SEARCH_BODY, format: Burl::Tasks::FORMAT)
        # The matched task is deleted outright, so there is no line to
        # re-resolve to.
        notes.peer_after_scan do
          notes.set_body(note.id, SEARCH_BODY.lines.reject(&.includes?("(A)")).join("\n"))
        end

        result = JSON.parse(tools.call("burl_search_query", args(%({"prio":["(A)"]}))))
        result["open"]["tasks"].as_a.should be_empty
        # And the note is still named, so the answer is "this matched,
        # the line moved" rather than a silent nothing.
        result["notes"]["notes"].as_a.map(&.["id"].as_i64).should eq([note.id])
      end
    end

    it "hands back rows the task tools can address" do
      with_search_notes do |tools, notes, task_id|
        rows = JSON.parse(tools.call("burl_search_query", args(%({"prio":["(A)"]}))))["open"]["tasks"].as_a
        rows.size.should eq(1)
        row = rows[0]
        row["note_id"].as_i64.should eq(task_id)
        row["source"].as_s.should eq(Burl::Tasks::FORMAT)

        # `burl_task_list`'s row shape means the addressing contract as
        # well as the fields: `line` is an index into the note's own
        # lines, blank ones counted, so the body's line 0 is the task
        # and not the list's position 0 of some filtered listing.
        body = notes.find(task_id).not_nil!.body
        Burl::Blocks.split(body)[row["line"].as_i].should eq(row["raw"].as_s)

        # And the tool that takes that address accepts it, which is the
        # only thing that makes "same row shape" a claim rather than a
        # resemblance.
        completed = JSON.parse(tools.call("burl_task_complete",
          args(%({"note_id":#{task_id},"line":#{row["line"].as_i}}))))
        completed["changed"].as_bool.should be_true
      end
    end

    # #511's hit-lines projection. `Search.run` already builds these --
    # every matching line plus `effective_context_lines` either side --
    # and this tool used to discard all of it and answer `{id, title}`.
    it "511: reports how many lines matched, and sends none of them unless asked" do
      with_search_notes do |tools|
        default = JSON.parse(tools.call("burl_search_query", args(%({"find":"Ship"}))))

        # The count is the cheap half and is always on: a caller learns
        # the lines exist without paying for them. `done`'s rule from
        # #539, deliberately the same shape.
        default["lines"]["count"].as_i.should be > 0
        default["lines"]["lines"].as_a.should be_empty
        default["lines"]["requested"].as_bool.should be_false
        default["lines"]["offset"].as_i.should eq(0)

        asked = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","include_lines":true}))))
        asked["lines"]["requested"].as_bool.should be_true
        asked["lines"]["lines"].as_a.size.should eq(asked["lines"]["count"].as_i)

        row = asked["lines"]["lines"].as_a.first
        # The address is the one every task tool already takes, so this
        # needs no new vocabulary: `{note_id, line}` into
        # `Blocks.split(body)`.
        row["note_id"].as_i64.should be > 0
        row["line"].as_i.should be >= 0
        row["text"].as_s.should contain("Ship")
        row["reasons"].as_a.should_not be_empty
      end
    end

    it "511: labels a line with the markdown heading it sits under, from cmark" do
      with_tools do |tools, notes|
        # A `#` inside a fence is a comment and not a heading, and only
        # the parser knows which -- so the fixture carries one, and the
        # hit below sits under the *second* heading rather than under it.
        notes.create(nil, "Guide", format: "markdown", body: <<-MD)
          # Overview

          nothing here

          ```crystal
          # Merging is not a heading here
          ```

          ## Merging

          drain the copy before the pins are checked
          MD

        answer = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"drain","include_lines":true}))))
        row = answer["lines"]["lines"].as_a.first
        row["heading"].as_s.should eq("Merging")
        row["heading_level"].as_i.should eq(2)
      end
    end

    it "511: heading is null rather than absent when there is none to name" do
      with_search_notes do |tools|
        # `Errands` is a todotxt note: no headings, and a key that came
        # and went would make "this note has none" and "this build
        # cannot label them" one observation.
        answer = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","include_lines":true}))))
        row = answer["lines"]["lines"].as_a.find { |r| r["text"].as_s.includes?("drawer") }.not_nil!
        row.as_h.has_key?("heading").should be_true
        row["heading"].raw.should be_nil
        row["heading_level"].raw.should be_nil
      end
    end

    it "511: carries the context lines the engine already computed, marked as such" do
      with_search_notes do |tools|
        # `lines` is the drawer's own control, clamped 0-2, and it is
        # deliberately reused rather than given an MCP twin: inventing a
        # second context knob would be two opinions about one number.
        answer = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Sweep","lines":1,"include_lines":true}))))
        rows = answer["lines"]["lines"].as_a

        # More rows than hits, and the extra ones carry no reasons --
        # which is what says a row is here for its neighbour rather than
        # for itself.
        rows.size.should be > 1
        rows.count { |r| r["reasons"].as_a.empty? }.should be > 0
        rows.count { |r| !r["reasons"].as_a.empty? }.should eq(1)
      end
    end

    it "511: is one flat list across notes, not a list per note" do
      with_search_notes do |tools|
        answer = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","include_lines":true}))))
        rows = answer["lines"]["lines"].as_a

        # Two notes' lines in one array, each naming its own note.
        # Nesting was refused: it would be pagination inside
        # pagination, and a caller cannot hold two offsets at once.
        rows.map(&.["note_id"].as_i64).uniq.size.should eq(2)
        answer["lines"].as_h.keys.sort
          .should eq(["count", "done_count", "lines", "offset", "requested", "truncated"])
      end
    end

    it "511: pages on the same offset and limit as every other list here" do
      with_search_notes do |tools|
        whole = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","include_lines":true}))))["lines"]
        total = whole["count"].as_i
        total.should be > 1

        first = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","include_lines":true,"limit":1}))))["lines"]
        first["lines"].as_a.size.should eq(1)
        first["count"].as_i.should eq(total)
        first["truncated"].as_bool.should be_true

        second = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","include_lines":true,"limit":1,"offset":1}))))["lines"]
        second["offset"].as_i.should eq(1)
        (first["lines"].as_a.map(&.["line"]) & second["lines"].as_a.map(&.["line"]))
          .should be_empty
      end
    end

    it "511: a saved view answers with the same list, because the three must not diverge" do
      with_search_notes do |tools, notes|
        view = notes.create(nil, "Shipping work", body: "find:Ship",
          format: Burl::Note::VIEW_FORMAT)

        ran = JSON.parse(tools.call("burl_view_run",
          args(%({"id":#{view.id},"include_lines":true}))))
        direct = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","include_lines":true}))))
        ran["lines"].should eq(direct["lines"])
      end
    end

    it "splits the tasks listing the way burl_task_list does (#539)" do
      with_search_notes do |tools|
        # Done is not a `Search` clause -- the grammar has none, so a
        # saved view could not carry one. It is a property of the
        # *listing*, which is why it is a split of the answer here
        # exactly as it is there, rather than a filter on the query.
        search_task_lines(tools, %({"tag":["+burl"]})).should eq([0, 1])
        search_task_lines(tools, %({"tag":["+burl"],"include_done":true}), "done")
          .should eq([2])
        search_task_lines_all(tools, %({"tag":["+burl"]})).should eq([0, 1, 2])

        # The count is reported whether or not the rows were asked for,
        # which is the half that makes the default honest rather than
        # merely smaller.
        default = JSON.parse(tools.call("burl_search_query", args(%({"tag":["+burl"]}))))
        default["done"]["count"].as_i.should eq(1)
        default["done"]["tasks"].as_a.should be_empty
        default["done"]["requested"].as_bool.should be_false

        # And the old filter is refused by name here too, for the same
        # reason: ignored, it would hand back the open list under a
        # question nobody asked.
        expect_raises(Burl::MCP::Tools::ToolFailure, /done is no longer a filter/) do
          tools.call("burl_search_query", args(%({"tag":["+burl"],"done":true})))
        end
      end
    end

    it "keeps the notes half and the tasks half of one answer consistent (#539)" do
      with_search_notes do |tools, _, task_id|
        # The defect this pins, which the two-list default would
        # otherwise have created: `+burl` matches three task lines and
        # one of them is done, so by default the note appears in `notes`
        # while `open` carries rows that do not account for it. That is
        # only honest because `done.count` is beside it -- and `notes`
        # is deliberately NOT narrowed, because the drawer running this
        # query shows the note too, and a tool that disagreed with the
        # app about which notes match would be the worse contradiction.
        answer = JSON.parse(tools.call("burl_search_query", args(%({"prio":["(B)"]}))))
        answer["notes"]["notes"].as_a.map(&.["id"].as_i64).should eq([task_id])
        answer["notes"]["count"].as_i.should eq(1)
        # Every matching line is done, so the open list is empty and the
        # note is in `notes` with nothing to show for it.
        answer["open"]["count"].as_i.should eq(0)
        answer["open"]["tasks"].as_a.should be_empty
        # This is the field that stops that being a mystery.
        answer["done"]["count"].as_i.should eq(1)

        asked = JSON.parse(tools.call("burl_search_query",
          args(%({"prio":["(B)"],"include_done":true}))))
        asked["done"]["tasks"].as_a.map(&.["line"].as_i).should eq([2])
        # And the notes half did not move when the task half did: it is
        # the query's answer either way.
        asked["notes"]["count"].as_i.should eq(1)
      end
    end

    it "combines loose terms the way a saved view does, exclusions included" do
      with_search_notes do |tools|
        # Same-kind OR'd, kinds AND'd: `+burl` and not-`@home` keeps the
        # two +burl tasks that are not at home.
        search_task_lines_all(tools, %({"tag":["+burl","-@home"]})).should eq([0, 2])
        # And the explicit grouping reaches the same rows by saying it
        # out loud, which is the property that makes `group` an
        # alternative spelling rather than a second engine.
        search_task_lines_all(tools,
          %({"group":[{"join":"all","terms":["+burl","-@home"]}]})).should eq([0, 2])
      end
    end

    it "echoes the query back as the clause lines a saved view carries" do
      with_search_notes do |tools|
        result = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","tag":["+burl"],"prio":["(A)"],"lines":0}))))
        clauses = result["query"].as_a.map(&.as_s)
        clauses.should eq(["find:Ship", "tag:+burl", "prio:(A)", "lines:0"])

        # The property that makes saving one of these free: the echo is
        # a view body, and parsing it back gives the query that ran.
        # One grammar, one parser -- a token this tool stops accepting
        # stops being accepted in a `.burl` at the same moment.
        parsed = Burl::SmartView.parse(clauses.join("\n"))
        parsed.refused.should be_empty
        Burl::SmartView.serialize(parsed.query).should eq(clauses)
        # Not only the same body: the same *query*, so the round trip is
        # through the value type rather than through the text.
        parsed.query.should eq(Burl::SmartView.parse(clauses.join("\n")).query)
        parsed.query.terms.map { |term| Burl::SmartView.term_token(term) }
          .should eq(["+burl", "(A)"])
      end
    end

    it "reports the run, not only the hits" do
      with_search_notes do |tools|
        result = JSON.parse(tools.call("burl_search_query", args(%({"find":"Ship"}))))
        result["searched"].as_i.should eq(2)
        result["total"].as_i.should eq(2)
        result["skipped"].as_a.should be_empty

        # A scope entry naming a note that is not here is reported, not
        # raised: the search ran on what was left, and `searched: 0` is
        # what says how little that was.
        missing = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","in":["+nosuchstableid"]}))))
        missing["searched"].as_i.should eq(0)
        missing["total"].as_i.should eq(2)
        skip = missing["skipped"].as_a[0]
        skip["stable_id"].as_s.should eq("nosuchstableid")
        skip["exclude"].as_bool.should be_false
        skip["reason"].as_s.should eq("missing")
      end
    end

    it "searches a subtree by stable id" do
      with_search_notes do |tools, notes, task_id, prose_id|
        stable = notes.find(prose_id).not_nil!.stable_id
        inside = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","in":["+#{stable}"]}))))
        inside["notes"]["notes"].as_a.map(&.["id"].as_i64).should eq([prose_id])
        # The control: unscoped, the same text reaches the other note
        # too -- so the scope narrowed something rather than the text
        # only ever matching one note.
        JSON.parse(tools.call("burl_search_query", args(%({"find":"Ship"}))))["notes"]["notes"]
          .as_a.map(&.["id"].as_i64).sort.should eq([task_id, prose_id].sort)
      end
    end

    it "offers a widening only when it was run and found something" do
      with_search_notes do |tools|
        # `Ship` is in a body and in a title and in no *task* vocabulary,
        # so a tags-only search finds nothing and the all-kinds widening
        # is the way out. The count beside it is measured by running it.
        narrow = JSON.parse(tools.call("burl_search_query",
          args(%({"find":"Ship","kind":["tags"]}))))
        narrow["notes"]["count"].as_i.should eq(0)
        widening = narrow["widenings"].as_a.find { |w| w["kind"].as_s == "all_kinds" }.not_nil!
        widening["hit_count"].as_i.should be > 0

        # And the negative control, because a widening list that is
        # never empty says nothing: a word in no note at all has no
        # widening to offer, since none of them would find anything
        # either.
        JSON.parse(tools.call("burl_search_query",
          args(%({"find":"zzzznotarealword"}))))["widenings"].as_a.should be_empty
      end
    end

    it "caps the two listings independently and reports both full totals" do
      with_search_notes do |tools|
        capped = JSON.parse(tools.call("burl_search_query",
          args(%({"tag":["+burl"],"limit":1}))))
        # Two of the three `+burl` lines are open and one is done, so
        # the cap is doing its job on a list of two rather than three:
        # the split happens first and `limit` pages what it produced.
        capped["open"]["count"].as_i.should eq(2)
        capped["open"]["tasks"].as_a.size.should eq(1)
        capped["open"]["truncated"].as_bool.should be_true
        capped["done"]["count"].as_i.should eq(1)
        capped["notes"]["count"].as_i.should eq(1)
        capped["notes"]["notes"].as_a.size.should eq(1)
        capped["notes"]["truncated"].as_bool.should be_false

        expect_raises(Burl::MCP::Tools::ToolFailure, /limit must be between/) do
          tools.call("burl_search_query", args(%({"find":"Ship","limit":0})))
        end
      end
    end

    it "writes nothing" do
      with_search_notes do |tools, notes|
        before = notes.all.map(&.id)
        tools.call("burl_search_query", args(%({"tag":["+burl"],"prio":["(A)"]})))
        tools.call("burl_search_vocabulary", args("{}"))
        # AC 4: an ad hoc query leaves no row behind. "Executed, never
        # stored" is Paul's rule for this tool, and the only way to see
        # it is to count the table it would have written to.
        notes.all.map(&.id).should eq(before)
        Burl::MCP::Tools::MUTATING.includes?("burl_search_query").should be_false
        Burl::MCP::Tools::MUTATING.includes?("burl_search_vocabulary").should be_false
      end
    end

    it "refuses a query that asks nothing rather than answering it with zero" do
      with_search_notes do |tools|
        # The failure this is here for: `Search.run` answers an empty
        # query with an empty document, which is right for a drawer
        # nobody has typed into and reads to a model as "your filters
        # matched nothing". Same argument `#task_list` makes for not
        # going through `Tasks#of`.
        expect_raises(Burl::MCP::Tools::ToolFailure, /needs something to look for/) do
          tools.call("burl_search_query", args(%({"kind":["tasks"]})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /needs something to look for/) do
          tools.call("burl_search_query", args("{}"))
        end
        # The control: one term is enough, and the same call with one
        # answers rather than refusing.
        JSON.parse(tools.call("burl_search_query",
          args(%({"kind":["tasks"],"tag":["+burl"]}))))["open"]["count"].as_i.should eq(2)
      end
    end

    it "refuses a token of the wrong member rather than reading it as another" do
      with_search_notes do |tools|
        # ADR-0039's "refuse, do not guess", at token level and in the
        # same shape `SmartView.parse` applies it: the key says which
        # member the token must be.
        expect_raises(Burl::MCP::Tools::ToolFailure, /prio entries look like/) do
          tools.call("burl_search_query", args(%({"prio":["+burl"]})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /tag entries look like/) do
          tools.call("burl_search_query", args(%({"tag":["(A)"]})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /pair entries look like/) do
          tools.call("burl_search_query", args(%({"pair":["+burl"]})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /in entries are/) do
          tools.call("burl_search_query", args(%({"find":"Ship","in":["abc"]})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /group join must be/) do
          tools.call("burl_search_query", args(%({"group":[{"join":"either","terms":["+burl"]}]})))
        end
      end
    end

    it "refuses out-of-range and empty arguments instead of quietly changing the search" do
      with_search_notes do |tools|
        # `Query` clamps `context_lines` because a slider cannot leave
        # its range; an argument out of range is a caller asking for
        # something this cannot do, and a clamp would answer a different
        # question than the one asked.
        expect_raises(Burl::MCP::Tools::ToolFailure, /lines must be between 0 and 2/) do
          tools.call("burl_search_query", args(%({"find":"Ship","lines":5})))
        end
        # An empty `kind` array reaches `Query` as "no kinds", which is
        # a state the drawer's toggles can reach and an argument cannot
        # have meant.
        expect_raises(Burl::MCP::Tools::ToolFailure, /at least one kind/) do
          tools.call("burl_search_query", args(%({"find":"Ship","kind":[]})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /kind must be one of/) do
          tools.call("burl_search_query", args(%({"find":"Ship","kind":["bodies"]})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /not a valid regular expression/) do
          tools.call("burl_search_query", args(%({"find":"[","match":"regex"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /match must be/) do
          tools.call("burl_search_query", args(%({"find":"Ship","match":"glob"})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /case must be/) do
          tools.call("burl_search_query", args(%({"find":"Ship","case":"folded"})))
        end
      end
    end

    it "publishes the engine's own words rather than a second copy of them" do
      # #170's rule, one surface further on: a schema here is a JSON
      # string literal no compiler reaches into, so the `enum` a client
      # validates against is read back out and compared to the tables it
      # was built from. A fifth kind, a third join or a fifth vocabulary
      # family added to the engine and not to a heredoc would be a value
      # this server accepts and its own advertised schema calls invalid.
      query = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_search_query" }.not_nil!
      schema = JSON.parse(query.input_schema)["properties"]
      schema["kind"]["items"]["enum"].as_a.map(&.as_s).should eq(
        Burl::Search::Query::ALL_KINDS.map { |kind| Burl::SmartView.kind_word(kind) })
      schema["group"]["items"]["properties"]["join"]["enum"].as_a.map(&.as_s).should eq(
        Burl::Search::Join.values.map { |join| Burl::SmartView.join_word(join) })
      schema["case"]["enum"].as_a.map(&.as_s).should eq(
        [Burl::SmartView::CASE_SENSITIVE, Burl::SmartView::CASE_INSENSITIVE])
      schema["match"]["enum"].as_a.map(&.as_s).should contain(Burl::SmartView::MATCH_REGEX)

      vocabulary = Burl::MCP::Tools::DEFINITIONS
        .find { |d| d.name == "burl_search_vocabulary" }.not_nil!
      JSON.parse(vocabulary.input_schema)["properties"]["family"]["enum"].as_a
        .map(&.as_s).should eq(Burl::Search::Vocabulary::Family.values
        .map { |family| Burl::MCP::Tools.vocabulary_family_word(family) })
    end

    it "teaches a client the two rules it cannot guess from the tool names" do
      query = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_search_query" }.not_nil!
      # Paul's rule for this tool, in the place a client reads: a slice
      # a model wants for one answer is this call, and nothing here
      # keeps it.
      query.description.should contain("EXECUTED, NEVER STORED")
      # And the one that decides whether a filter value is even
      # spellable: the tokens are the saved view's own, so a query run
      # here can be kept unchanged.
      query.description.should contain("+project")
      query.description.should contain("key:value")

      vocabulary = Burl::MCP::Tools::DEFINITIONS
        .find { |d| d.name == "burl_search_vocabulary" }.not_nil!
      # This asserted the description contained `"#519"`, because it
      # named that ticket while explaining why a pair key came back
      # with a null filter. **An assertion pinned to a ticket number
      # expires when the ticket closes**, and this one had to move
      # with the behaviour rather than merely lose a string.
      #
      # What replaces it is the fact a client actually acts on, and it
      # can fail: a bare key is a **wildcard** and not half a filter,
      # which is the one thing a model could get wrong in a way that
      # silently returns the wrong tasks. `pair_value` is the family
      # that did not exist before, so a description written against
      # the old four fails here too.
      vocabulary.description.should contain("filter")
      vocabulary.description.should contain("WILDCARD")
      vocabulary.description.should contain("pair_value")
    end
  end

  # Ticket #540's third tool. A view is a note whose body is clauses, so
  # this is `SmartView.parse` and then the same search -- and the half
  # that is new is **the lines this build could not read**, which is the
  # reporting ADR-0039 asks for and #530 is the data loss that followed
  # from not having.
  describe "running a saved view" do
    it "answers in the same shape the ad hoc query does" do
      with_search_notes do |tools, notes, task_id|
        view = notes.create(nil, "Open burl work", body: "tag:+burl\nprio:(A)",
          format: Burl::Note::VIEW_FORMAT)
        ran = JSON.parse(tools.call("burl_view_run", args(%({"id":#{view.id}}))))

        ran["note_id"].as_i64.should eq(view.id)
        ran["title"].as_s.should eq("Open burl work")
        ran["runnable"].as_bool.should be_true
        ran["unsupported"].as_a.should be_empty

        # Field for field what `burl_search_query` returns for the same
        # query, which is the claim the description makes to a client --
        # "everything that tool says about these fields is true here".
        # Asserted against the other tool rather than against a literal,
        # so the two cannot drift into two shapes.
        direct = JSON.parse(tools.call("burl_search_query",
          args(%({"tag":["+burl"],"prio":["(A)"]}))))
        {"query", "notes", "open", "done", "fingerprint",
         "searched", "total", "skipped", "widenings"}.each do |field|
          ran[field].should eq(direct[field])
        end
        ran["notes"]["notes"].as_a.map(&.["id"].as_i64).should eq([task_id])
      end
    end

    it "reports the lines it could not read, and applies the ones it could" do
      with_search_notes do |tools, notes|
        # Three clauses this build reads and two it does not, in one
        # body, with a gap between them so a reported line number cannot
        # be a position in the filtered list and pass by coincidence.
        view = notes.create(nil, "Mixed",
          body: "tag:+burl\ncolour:red\nprio:(A)\nkind:everything\n",
          format: Burl::Note::VIEW_FORMAT)
        ran = JSON.parse(tools.call("burl_view_run", args(%({"id":#{view.id}}))))

        unsupported = ran["unsupported"].as_a
        unsupported.map(&.["line"].as_i).should eq([1, 3])
        unsupported.map(&.["source"].as_s).should eq(["colour:red", "kind:everything"])
        # An unknown key and a known key whose value will not parse are
        # different failures and the client is told which: one may be a
        # clause a newer burl understands, the other is a typo.
        unsupported.map(&.["reason"].as_s).should eq(["unknown_key", "unreadable_value"])

        # And the readable clauses still ran. The positive control is
        # the same query without the two bad lines: identical rows, so
        # "reported" means reported and not "quietly dropped the note".
        clean = JSON.parse(tools.call("burl_search_query",
          args(%({"tag":["+burl"],"prio":["(A)"]}))))
        ran["query"].should eq(clean["query"])
        ran["open"].should eq(clean["open"])
        ran["done"].should eq(clean["done"])
      end
    end

    it "says a view asks nothing rather than answering it with zero" do
      with_search_notes do |tools, notes|
        # `kind:` narrows a search and is not one, so this parses
        # perfectly and still asks no question. The counts are all zero
        # and `runnable` is the only thing that separates that from
        # "nothing matched".
        empty = notes.create(nil, "Unfinished", body: "kind:titles",
          format: Burl::Note::VIEW_FORMAT)
        ran = JSON.parse(tools.call("burl_view_run", args(%({"id":#{empty.id}}))))
        ran["runnable"].as_bool.should be_false
        ran["unsupported"].as_a.should be_empty
        ran["notes"]["count"].as_i.should eq(0)
        ran["searched"].as_i.should eq(0)

        # And it is emitted BEFORE the counts, which is a claim about
        # the bytes and not about the parsed object -- so it is asserted
        # against the text. A reader that met `notes.count: 0` first
        # would have read this as "nothing matched" and stopped; the
        # ordering is the whole reason the field earns its place rather
        # than living at the end with the other metadata.
        text = tools.call("burl_view_run", args(%({"id":#{empty.id}})))
        text.index("\"runnable\"").not_nil!.should be < text.index("\"notes\"").not_nil!

        # The other way to arrive at the same zero, and the reason both
        # fields are needed: here the view DID ask something and this
        # build could not read it. `runnable` false plus a non-empty
        # `unsupported` is a different story from `runnable` false
        # alone, and a client that only had one of them could not tell.
        broken = notes.create(nil, "Typo", body: "tag:burl",
          format: Burl::Note::VIEW_FORMAT)
        second = JSON.parse(tools.call("burl_view_run", args(%({"id":#{broken.id}}))))
        second["runnable"].as_bool.should be_false
        second["unsupported"].as_a.map(&.["source"].as_s).should eq(["tag:burl"])

        # The control that makes both of those mean something: the
        # sigil the typo is missing, and the view runs.
        fixed = notes.create(nil, "Fixed", body: "tag:+burl",
          format: Burl::Note::VIEW_FORMAT)
        third = JSON.parse(tools.call("burl_view_run", args(%({"id":#{fixed.id}}))))
        third["runnable"].as_bool.should be_true
        # Three +burl lines, two open and one done, which is where they
        # land since #539.
        third["open"]["count"].as_i.should eq(2)
        third["done"]["count"].as_i.should eq(1)
      end
    end

    it "never finds a view, its own or any other" do
      with_search_notes do |tools, notes, task_id|
        notes.create(nil, "Open burl work", body: "find:burl",
          format: Burl::Note::VIEW_FORMAT)
        view = notes.create(nil, "Second view", body: "find:burl",
          format: Burl::Note::VIEW_FORMAT)
        # Both view bodies spell `burl`, and neither is a note a person
        # can select -- `Notes#all`'s `NOT_A_VIEW` is what the engine
        # scans, so this is a property of the search rather than a
        # filter in the tool.
        ran = JSON.parse(tools.call("burl_view_run", args(%({"id":#{view.id}}))))
        ran["notes"]["notes"].as_a.map(&.["id"].as_i64).should eq([task_id])
        # And the ad hoc tool agrees, which is what says the rule is the
        # engine's and not this tool's.
        JSON.parse(tools.call("burl_search_query", args(%({"find":"burl"}))))["notes"]["notes"]
          .as_a.map(&.["id"].as_i64).should_not contain(view.id)
      end
    end

    it "refuses a note that is not a view, and says why the obvious fix is closed" do
      with_search_notes do |tools, _, task_id|
        message = expect_raises(Burl::MCP::Tools::ToolFailure, /not a saved view/) do
          tools.call("burl_view_run", args(%({"id":#{task_id}})))
        end.message.not_nil!

        # Naming the alternative is what makes it a refusal rather than
        # a wall; naming why the *instinctive* next move is shut is what
        # stops a second refusal. `burl_note_set_format` publishes
        # `Note::FORMATS` and `VIEW_FORMAT` is deliberately outside it,
        # so reaching for the enum fails a check rather than a
        # convention.
        message.should contain("burl_search_query")
        message.should contain("burl_note_set_format")
        message.should contain(Burl::Note::VIEW_FORMAT)

        expect_raises(Burl::MCP::Tools::ToolFailure, /No note with id/) do
          tools.call("burl_view_run", args(%({"id":404})))
        end
      end
    end

    it "splits and pages the tasks listing, like every listing here (#539)" do
      with_search_notes do |tools, notes|
        view = notes.create(nil, "All burl", body: "tag:+burl",
          format: Burl::Note::VIEW_FORMAT)
        rows = ->(list : String, extra : String) do
          JSON.parse(tools.call("burl_view_run",
            args(%({"id":#{view.id}#{extra}}))))[list]["tasks"].as_a.map(&.["line"].as_i)
        end
        # A view is a saved query and nothing about the listing it
        # answers with is its own: the default withholds the done row
        # and reports it, exactly as the ad hoc tool and the task
        # listing do.
        rows.call("open", "").should eq([0, 1])
        rows.call("done", "").should be_empty
        rows.call("done", %(,"include_done":true)).should eq([2])

        default = JSON.parse(tools.call("burl_view_run", args(%({"id":#{view.id}}))))
        default["done"]["count"].as_i.should eq(1)
        default["done"]["requested"].as_bool.should be_false

        expect_raises(Burl::MCP::Tools::ToolFailure, /done is no longer a filter/) do
          tools.call("burl_view_run", args(%({"id":#{view.id},"done":true})))
        end

        capped = JSON.parse(tools.call("burl_view_run",
          args(%({"id":#{view.id},"limit":1}))))
        capped["open"]["count"].as_i.should eq(2)
        capped["open"]["tasks"].as_a.size.should eq(1)
        capped["open"]["truncated"].as_bool.should be_true

        # And the second page is the other one, which is the only thing
        # that says `offset` reached this tool rather than being read
        # off the schema and ignored.
        rows.call("open", %(,"limit":1,"offset":1)).should eq([1])
      end
    end

    it "reads and writes nothing" do
      with_search_notes do |tools, notes|
        view = notes.create(nil, "All burl", body: "tag:+burl\ncolour:red",
          format: Burl::Note::VIEW_FORMAT)
        before = notes.all(including_views: true).map { |note| {note.id, note.body} }
        tools.call("burl_view_run", args(%({"id":#{view.id}})))
        # The unreadable line is KEPT. A tool that "cleaned up" a view
        # it could not fully read would be #530 again, and the only way
        # to see that it does not is to read the body back.
        notes.all(including_views: true).map { |note| {note.id, note.body} }.should eq(before)
        notes.find(view.id).not_nil!.body.should contain("colour:red")
        Burl::MCP::Tools::MUTATING.includes?("burl_view_run").should be_false
      end
    end

    it "tells a client to read the unsupported list before trusting the result" do
      run = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_view_run" }.not_nil!
      # The one rule a client cannot infer from the field's name: those
      # lines were NOT applied, so a non-empty list means the search
      # that ran is not the search the view asks for.
      run.description.should contain("READ unsupported BEFORE TRUSTING THE RESULT")
      run.description.should contain("NOT applied")
      # And the rule that protects the person's text from a helpful
      # client: ADR-0039 keeps an unreadable line because a newer burl
      # may understand it.
      run.description.should contain("Never rewrite the view")
      run.description.should contain("runnable false")
    end
  end

  # Ticket #540's fourth tool, and the only one that writes. Two things
  # are being asserted here and they are different in kind: that a view
  # kept over this surface is **the same note** burl's own drawer makes,
  # which is structural; and that the only-when-asked rule is still
  # written where a client reads it, which is a sentence and can only
  # ever be asserted as one.
  describe "keeping a search as a view" do
    it "makes the note burl's own drawer makes" do
      with_search_notes do |tools, notes|
        result = JSON.parse(tools.call("burl_view_create",
          args(%({"tag":["+burl"],"prio":["(A)"]}))))

        view = notes.find(result["id"].as_i64).not_nil!
        view.format.should eq(Burl::Note::VIEW_FORMAT)
        # Root, and it is not a choice the schema even offers: there is
        # no parent_id property to pass.
        view.parent_id.should be_nil
        JSON.parse(Burl::MCP::Tools::DEFINITIONS
          .find { |d| d.name == "burl_view_create" }.not_nil!.input_schema)["properties"]
          .as_h.keys.should_not contain("parent_id")

        # The same three values `app_search.cr`'s `#keep_search!` writes,
        # taken from the one function both call rather than from a copy
        # of what it does -- which is what makes "the same note" a fact
        # about the code and not a coincidence this example noticed.
        query = Burl::Search::Query.new(
          tags: [
            Burl::Search::Tag.new(kind: Burl::Search::TagKind::Project, name: "burl"),
            Burl::Search::Priority.new(letter: 'A'),
          ] of Burl::Search::Term)
        view.body.should eq(Burl::SmartView.body(query))
        view.title.should eq(Burl::SmartView.default_title(query))
        view.title.should eq("SEARCH +burl (A)")

        # And it runs: the note this made is a note the runner accepts,
        # which is the round trip the two tools are for.
        ran = JSON.parse(tools.call("burl_view_run", args(%({"id":#{view.id}}))))
        ran["runnable"].as_bool.should be_true
        ran["unsupported"].as_a.should be_empty
        ran["open"]["tasks"].as_a.map(&.["line"].as_i).should eq([0])
      end
    end

    it "takes the person's name for it, and refuses a blank one" do
      with_search_notes do |tools, notes|
        named = JSON.parse(tools.call("burl_view_create",
          args(%({"find":"Ship","title":"Shipping work"}))))
        notes.find(named["id"].as_i64).not_nil!.title.should eq("Shipping work")

        # Omitted is how you ask for the default. An explicit empty
        # string is a caller asking for an untitled row in a tree that
        # lists notes by name, and the refusal says which of the two
        # they meant.
        expect_raises(Burl::MCP::Tools::ToolFailure, /omit it entirely/) do
          tools.call("burl_view_create", args(%({"find":"Ship","title":""})))
        end
        expect_raises(Burl::MCP::Tools::ToolFailure, /omit it entirely/) do
          tools.call("burl_view_create", args(%({"find":"Ship","title":"   "})))
        end
      end
    end

    it "refuses to store a view that would answer nothing forever" do
      with_search_notes do |tools, notes|
        before = notes.all(including_views: true).size
        expect_raises(Burl::MCP::Tools::ToolFailure, /needs something to look for/) do
          tools.call("burl_view_create", args(%({"kind":["tasks"],"lines":0})))
        end
        # Refused means nothing written, which is the half a message
        # cannot tell you.
        notes.all(including_views: true).size.should eq(before)

        # The control: one term is enough, and the same call with one
        # stores a view rather than refusing.
        tools.call("burl_view_create", args(%({"kind":["tasks"],"tag":["+burl"]})))
        notes.all(including_views: true).size.should eq(before + 1)
      end
    end

    it "keeps the clauses it can write, and says which those were" do
      with_search_notes do |tools, notes|
        # A group with no terms is a row nobody filled. It does not
        # survive a save -- `SmartView.serialize` decided that, and the
        # answer reports what was written rather than echoing what was
        # asked for.
        result = JSON.parse(tools.call("burl_view_create",
          args(%({"find":"Ship","group":[{"join":"any"}]}))))
        result["query"].as_a.map(&.as_s).should eq(["find:Ship"])
        notes.find(result["id"].as_i64).not_nil!.body.should eq("find:Ship")

        # Parsed back, it is the query that will run -- so the clauses
        # reported are the clauses the view means, not a rendering of
        # them.
        parsed = Burl::SmartView.parse(notes.find(result["id"].as_i64).not_nil!.body)
        parsed.refused.should be_empty
        parsed.gaps.should be_empty
        parsed.query.text.should eq("Ship")
      end
    end

    it "adds a row the open app's own change detector cannot see" do
      with_search_notes do |tools, notes|
        before = notes.all.sort_by(&.id)
        tools.call("burl_view_create", args(%({"tag":["+burl"]})))

        # **This is the whole of it, and it is why the assertion is
        # here rather than in `ui/`.** `App#reload_from_disk!` opens
        # with `fresh = @notes.all` and returns false when
        # `fresh.sort_by(&.id) == @tree.items.sort_by(&.id)`. Both
        # sides of that comparison are view-free by construction --
        # `Notes#all` filters `NOT_A_VIEW` and the tree cannot hold one
        # -- so a write that adds only a view is, to that guard,
        # indistinguishable from no write at all.
        notes.all.sort_by(&.id).should eq(before)
        # And the row is really there, which is what stops the line
        # above being read as "nothing was written".
        notes.all(including_views: true).size.should eq(before.size + 1)

        # The precedent is in the same method, one concern over:
        # `#detect_external_change!` hoists
        # `refresh_shader_trust_if_changed!` OUT of `#reload_from_disk!`
        # with a comment saying why -- "the write may have been to
        # `shaders` rather than to `notes`, and `#reload_from_disk!`
        # compares notes, so it would answer 'nothing differed'" (#129).
        # A view is a row of the same kind: one `@notes.all` cannot see.
        # `#seed_smart_views!` sits *inside* that method, past the guard,
        # marked unconditional against the inner `@references` gate that
        # is not the one that stops it.
        #
        # Reported rather than fixed here: the fix is `ui/`'s and is the
        # same hoist #129 made. Filed as #543, which also carries the
        # wider blast radius -- a view arriving by drain, or written by
        # a second burl, meets the identical guard.
      end
    end

    it "is a write, so the file owes a save" do
      # A row in `notes` is a change to the `.burl` exactly as any other
      # write is, which `#keep_search!` says from the other side when it
      # tells the tail autosaver. A tool that wrote the row and skipped
      # the save would leave committed pages in the `-wal` sidecar and
      # the derived tail stale.
      Burl::MCP::Tools::MUTATING.includes?("burl_view_create").should be_true
      # And its two neighbours are not, which is what says this
      # membership is about writing rather than about the family.
      Burl::MCP::Tools::MUTATING.includes?("burl_view_run").should be_false
      Burl::MCP::Tools::MUTATING.includes?("burl_search_query").should be_false
    end

    it "cannot mint a view through the format enum, and says so where it matters" do
      # The boundary that IS a mechanism, asserted next to the one that
      # is not. `burl_note_set_format` publishes `Note::FORMATS`;
      # `VIEW_FORMAT` is deliberately outside it, and `formats_spec.cr`
      # fails if the published enum stops equalling that list. So there
      # is exactly one way to make a view and it is the tool above.
      set_format = Burl::MCP::Tools::DEFINITIONS
        .find { |d| d.name == "burl_note_set_format" }.not_nil!
      JSON.parse(set_format.input_schema)["properties"]["format"]["enum"]
        .as_a.map(&.as_s)
        .should_not contain(Burl::Note::VIEW_FORMAT)

      with_search_notes do |tools, _, task_id|
        expect_raises(Burl::MCP::Tools::ToolFailure, /format must be one of/) do
          tools.call("burl_note_set_format",
            args(%({"id":#{task_id},"format":"#{Burl::Note::VIEW_FORMAT}"})))
        end
      end
    end

    it "carries the only-when-asked rule in both places the ticket asks for" do
      create = Burl::MCP::Tools::DEFINITIONS
        .find { |d| d.name == "burl_view_create" }.not_nil!
      # Paul's rule, and the reason it can only be asserted as a
      # sentence: the arguments of a view somebody asked for and a view
      # an assistant invented are identical, so nothing in a tool
      # surface can tell them apart. This is weaker than a mechanism and
      # it is the strongest thing available -- which is exactly why it
      # is asserted rather than merely written.
      create.description.should contain("ONLY WHEN A PERSON HAS ASKED FOR A SLICE TO BE KEPT")
      # And the tool it is the exception to, named in the same breath,
      # because a rule that says "not this one" without saying "that one
      # instead" is a rule a model routes around.
      create.description.should contain("burl_search_query")

      # The server's own instructions say it too (#540 asks for both).
      # A client that reads the instructions and never opens a schema
      # still meets the rule.
      Burl::MCP::Protocol::INSTRUCTIONS.should contain("burl_view_create")
      Burl::MCP::Protocol::INSTRUCTIONS.should contain("person has asked")
      Burl::MCP::Protocol::INSTRUCTIONS.should contain("burl_search_query")
    end
  end

  it "leaves the .burl complete and self-contained after every mutating call" do
    with_tools do |tools, notes, db|
      tools.call("burl_note_create", args(%({"title":"Written"})))
      # The property the per-call save buys: the moment a tool returns,
      # the file on disk is the whole database, not a database plus a
      # `-wal` sidecar holding rows it does not have. ADR-0010's single
      # portable file, and ADR-0011's derived tail, both restated as one
      # assertion.
      #
      # *Empty*, not absent: `wal_checkpoint(TRUNCATE)` truncates the WAL
      # to nothing but SQLite keeps the file itself around until the last
      # connection closes, and `#save` runs on a database that is still
      # open. Zero bytes is the real claim -- no committed row lives
      # outside the `.burl`.
      wal = "#{db.path}-wal"
      File.size(wal).should eq(0) if File.exists?(wal)
      reopened = Burl::Database.open(db.path)
      begin
        Burl::Notes.new(reopened.db).all.map(&.title).should eq(["Written"])
      ensure
        reopened.close
      end
    end
  end

  # #538: an archived note is read-only through this surface, and the
  # tool table says so by what it does and does not contain.
  describe "an archived note" do
    it "has a tool that archives it and none that un-archives it" do
      names = Burl::MCP::Tools::DEFINITIONS.map(&.name)
      names.should contain("burl_note_archive")
      # #149's shape, one rule over: the absent name is the assertion.
      # "An assistant archives, only a person un-archives" is a property
      # of the tool *surface*, so a handler that refused would not be
      # the same guarantee -- the tool would still be offered, and a
      # model would still try.
      names.each { |name| name.should_not match(/unarchive|un_archive|restore_archive/i) }
      # One archiver rather than a family, for the reason #149's
      # `burl_write_conflict` count gives: a regex catches the name
      # somebody would write, a count catches the one they would
      # invent instead.
      names.select { |name| name.includes?("archive") }.size.should eq(1)
    end

    # **The population comes from `MUTATING`, not from a list written
    # here.** A write tool added without an arm below fails this example
    # rather than shipping as the one tool an archived note is editable
    # through -- the shape `import_spec`'s walk over `SCALAR_FIELDS`
    # uses, and the reason that walk caught a real hole in #538's own
    # lane.
    #
    # `burl_shader_set`, `burl_shader_delete`, `burl_view_create`,
    # `burl_binding_set` and `burl_binding_delete` write no note, and
    # `burl_note_archive` is the transition itself; all six are named
    # rather than defaulted, so "this one is exempt" stays a decision
    # somebody took. The two decoration writers are exempt for the
    # sharpest version of that reason: a decoration is a property of
    # the FILE (ADR-0024 SS10 D1), so there is no note whose archived
    # state could have a say, and `archived_target` answers nil for
    # both.
    it "refuses every mutating tool that names it" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        parent = notes.create(nil, "Parent")
        target = notes.create(parent.id, "Archived", body: "one\ntwo", format: "todotxt")
        other = notes.create(nil, "Live")
        # Written before the archive, which refuses a new remark.
        remark = notes.annotate(target.id, notes.blocks.of(target.id)[0].stable_id, "a remark")
        Burl::Archive.archive!(notes, target.id)
        notes.find(target.id).not_nil!.archived?.should be_true
        doomed = notes.create(nil, "Doomed")
        deleted = JSON.parse(tools.spec_legacy_delete(doomed.id))

        id = target.id
        refused = [] of String
        exempt = [] of String

        Burl::MCP::Tools::MUTATING.each do |name|
          call = case name
                 when "burl_note_create"
                   %({"parent_id":#{id},"title":"nope"})
                 when "burl_note_restore"
                   # Refused inside the write window by
                   # `Notes#restore_subtree`, not before dispatch: a
                   # payload carries each row's parent inside `notes`
                   # (plan 280). A real delete's payload, its row put
                   # under the archived note.
                   row = deleted["notes"][0].as_h.merge({"parent_id" => JSON::Any.new(id)})
                   payload = {"notes" => [row], "blocks" => deleted["blocks"]}.to_json
                   message = expect_raises(Burl::ReadOnly::Refused) { tools.call(name, args(payload)) }.message
                   message.not_nil!.should contain("restored inside the Archive")
                   refused << name
                   nil
                 when "burl_note_move"
                   %({"id":#{id},"parent_id":#{other.id}})
                 when "burl_note_set_body"
                   %({"id":#{id},"body":"rewritten"})
                 when "burl_note_set_line"
                   %({"id":#{id},"line":0,"text":"rewritten"})
                 when "burl_note_insert_lines"
                   %({"id":#{id},"lines":["inserted"],"force":true})
                 when "burl_note_replace_lines"
                   %({"id":#{id},"from":"a","to":"a","lines":[],"force":true})
                 when "burl_note_append"
                   %({"id":#{id},"text":"appended"})
                 when "burl_note_rename"
                   %({"id":#{id},"title":"renamed"})
                 when "burl_note_set_format"
                   %({"id":#{id},"format":"plain"})
                 when "burl_guidance_write"
                   %({"id":#{id},"lines":["never do this"]})
                 when "burl_note_delete"
                   %({"id":#{id}})
                 when "burl_attachment_add"
                   %({"note_id":#{id},"path":"/nonexistent","filename":"a.txt"})
                 when "burl_attachment_delete"
                   %({"note_id":#{id},"filename":"a.txt"})
                 when "burl_task_complete", "burl_task_delete"
                   %({"note_id":#{id},"line":0})
                 when "burl_task_create"
                   %({"note_id":#{id},"text":"a task"})
                 when "burl_task_edit"
                   %({"note_id":#{id},"line":0,"text":"edited"})
                 when "burl_task_move"
                   %({"note_id":#{id},"line":0,"before_line":1})
                   # Plan 430 slice 1: each verb's guarded note
                   # (`Verbs::Spec#guards`) is the archived one.
                 when "burl_task_move_to_note"
                   %({"project":"p","from":#{id},"to":#{id}})
                 when "burl_attachment_rename"
                   %({"file":"a.txt","note":#{id},"name":"b.txt"})
                 when "burl_attachment_move"
                   %({"file":"a.txt","note":#{id},"to":#{id}})
                 when "burl_note_from_template"
                   %({"title":"T","parent":#{id},"template":#{id}})
                 when "burl_question_ask"
                   %({"note_id":#{id},"title":"Q","kind":"single","options":["A","B"]})
                 when "burl_question_stale"
                   %({"note_id":#{id},"stable_id":"s"})
                 when "burl_table_set_cell"
                   %({"note_id":#{id},"row":"r","column":"a","text":"x","force":true})
                 when "burl_table_add_row"
                   %({"note_id":#{id},"table":0,"cells":["x"],"force":true})
                 when "burl_board_move"
                   %({"note_id":#{id},"card":"c","column":"Done","force":true})
                 when "burl_annotation_add"
                   # Refused before dispatch, so the line need not exist.
                   %({"id":#{id},"line_stable_id":"a","text":"a remark"})
                 when "burl_annotation_remove", "burl_annotation_restore"
                   # Names the remark; the guard finds its note.
                   %({"stable_id":#{remark.stable_id.to_json}})
                 when "burl_shader_set", "burl_shader_delete", "burl_view_create",
                      "burl_note_archive", "burl_binding_set", "burl_binding_delete"
                   exempt << name
                   nil
                 else
                   raise "MUTATING grew #{name.inspect} -- teach this example how to " \
                         "point it at an archived note, or name it exempt and say why"
                 end
          next if call.nil?

          message = expect_raises(Burl::MCP::Tools::ToolFailure) { tools.call(name, args(call)) }.message
          message.not_nil!.should contain("is archived")
          refused << name
        end

        # The counts are asserted so a `case` arm that silently stopped
        # matching cannot leave this example passing over an empty walk
        # -- "every tool refused" is satisfied by no tools at all.
        refused.size.should eq(Burl::MCP::Tools::MUTATING.size - exempt.size)
        refused.size.should be > 10

        # And the note is untouched: a refusal that had already written
        # something would make the message a lie.
        after = notes.find(id).not_nil!
        after.title.should eq("Archived")
        after.body.should eq("one\ntwo")
        after.archived?.should be_true
      end
    end

    # The negative half: the same tools, the same call shapes, against a
    # note that is NOT archived. Without it the example above passes on
    # a build that refuses every write for some other reason entirely.

    # **The guard takes no read through `Notes`, asserted rather than
    # promised, and what this buys is a DIAGNOSIS rather than a
    # detection.** Routing it through `#find` is the obvious way to
    # write it, and it breaks two `PeerBetweenReads` examples: those
    # fire a peer write *after the first find* to prove a tool merges
    # rather than overwrites, so the peer fires at the guard's read
    # instead of the tool's and `merge.diverged` comes back false. The
    # tools are still correct; those examples have stopped asking about
    # them.
    #
    # **They go red, loudly** -- that is how the narrowing was found in
    # the first place. What they do not do is say why. A reader meeting
    # two red merge examples opens `diverged`, the peer-write ordering
    # and the base hash, and the cause is an extra read in a
    # precondition check two layers away. This one goes red beside them
    # and names it.
    #
    # A guard is an observation, and an observation inserted into a race
    # changes which side wins. This counts the reads so the narrowing
    # cannot come undone without saying so.
    it "reads the flag off the row, adding no read to the mutating path" do
      with_test_db do |db|
        notes = CountingNotes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        target = notes.create(nil, "Archived")
        Burl::Archive.archive!(notes, target.id)

        before = notes.finds
        expect_raises(Burl::MCP::Tools::ToolFailure, /is archived/) do
          tools.call("burl_note_rename", args(%({"id":#{target.id},"title":"nope"})))
        end
        # Zero, not "few": the refusal happens before dispatch, so the
        # handler's own `fetch` never runs either. A non-zero count here
        # means the guard is reading through `Notes` again.
        (notes.finds - before).should eq(0)
      end
    end
    it "does not refuse the same tools against a live note" do
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        tools = Burl::MCP::Tools.new(notes, db)
        live = notes.create(nil, "Live", body: "one\ntwo")

        message = expect_raises(Burl::MCP::Tools::ToolFailure) do
          tools.call("burl_note_set_line", args(%({"id":#{live.id},"line":99,"text":"x"})))
        end.message
        # It fails for its own reason -- a line that is not there -- and
        # not for this guard's.
        message.not_nil!.should_not contain("is archived")

        tools.call("burl_note_append", args(%({"id":#{live.id},"text":"appended"})))
        notes.find(live.id).not_nil!.body.should contain("appended")
      end
    end
  end
end

# #563: the whole tool surface, against a file written by a NEWER burl.
#
# **This exists instead of a list of "safe reads", and that is the
# point.** The obvious way to implement read-only-on-a-newer-file is to
# decide per tool which reads are allowed. That list is hand-kept, it is
# not compared to anything, and this repo has been bitten by exactly
# that shape more than once. So the gates went at the chokepoints --
# `WriteTransaction` for every write, `Merkle.refuse_tag` for every
# parse -- and this walks `tools/list` and holds all of them to one
# rule. A tool added next year is covered without anybody remembering.
describe "the MCP surface on a file from the future" do
  it "answers every tool without crashing, without writing, and without calling it damage" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Alpha", body: "one")

      future = "burl-note-v#{Burl::Merkle.note_tags.max_of { |t| Burl::Merkle.split_tag(t).not_nil![1] } + 1}"
      db.db.query_all("SELECT hex(hash), body FROM objects WHERE kind = 'note'",
        as: {String, String}).each do |(hex, body)|
        ahead = "#{future.bytesize}:#{future}," + body.byte_slice(body.index(',').not_nil! + 1)
        hash = Burl::Merkle.digest(ahead)
        db.db.exec "INSERT OR IGNORE INTO objects (hash, kind, size, body) VALUES (?, 'note', ?, ?)",
          Burl::Merkle.bin(hash), ahead.bytesize, ahead
        db.db.exec "UPDATE note_hashes SET hash = ? WHERE hex(hash) = ?", Burl::Merkle.bin(hash), hex
      end
      # What `Database.open` does after a migration; done by hand here
      # because the winding-forward happened after this file was opened.
      Burl::SchemaKnowledge.remember!(db.db)
      Burl::SchemaKnowledge.from_the_future?(db.db).should be_true

      protocol = Burl::MCP::Protocol.new(Burl::MCP::Tools.new(notes, db))
      listed = JSON.parse(protocol.handle_line(
        %({"jsonrpc":"2.0","id":1,"method":"tools/list"})).not_nil!)
      names = listed["result"]["tools"].as_a.map { |t| t["name"].as_s }
      names.size.should be > 20

      counts = -> do
        %w[notes blocks objects note_hashes merkle_roots].map do |table|
          db.db.scalar("SELECT COUNT(*) FROM #{table}").as(Int64)
        end
      end
      before = counts.call

      names.each do |name|
        line = protocol.handle_line(
          %({"jsonrpc":"2.0","id":9,"method":"tools/call","params":{"name":"#{name}","arguments":{"id":1}}}))
        # ADR-0015's rule, and it has to hold on this path too: one
        # compact line per request, or a client hangs with no error on
        # either side.
        line.should_not be_nil
        text = line.not_nil!
        text.count('\n').should eq(0)

        # The rule every tool is held to. A raw tag refusal reads as
        # "your file is corrupt" and sends somebody looking for a
        # backup; on this file that is false, and `Merkle::FromTheFuture`
        # is what says so.
        if text.includes?("is not a #{Burl::Merkle::NOTE_TAG} object")
          text.should contain("NEWER burl")
        end
      end

      # **Nothing wrote.** Every tool that reaches `WriteTransaction`
      # refused, and this is the assertion that says so without naming
      # which tools those are.
      counts.call.should eq(before)
    end
  end
end

# Plan 409 slice 3 (Paul, 2026-10-14): find the spot by grep or by heading,
# then write only the new lines. Each example names the AC line it holds.
describe "Burl::MCP::Tools, finding lines (plan 409 slice 3)" do
  # A 1,000-line plan. Its Context section carries a fenced `## Slices`
  # -- a comment in a code block, which only the parser knows is not a
  # heading; a section index built from `#`s would find two and refuse.
  plan = String.build do |s|
    s << "# Plan\n\n## Context\n\n"
    s << "```sh\n## Slices\n```\n"
    300.times { |i| s << "context #{i}\n" }
    s << "\n## Slices\n\n"
    150.times { |i| s << "slice one #{i}\n" }
    s << "\n### Slice 2\n\n"
    150.times { |i| s << "slice two #{i}\n" }
    s << "\n## Questions\n\n"
    400.times { |i| s << "question #{i}\n" }
  end.chomp

  read_of = ->(tools : Burl::MCP::Tools, id : Int64) { JSON.parse(tools.call("burl_note_read", args(%({"id":#{id}})))) }
  grep = ->(tools : Burl::MCP::Tools, json : String) { JSON.parse(tools.call("burl_note_grep", args(json))) }

  it "adds a new slice under ## Slices of a 1,000-line plan in one call carrying only the new lines (AC 1)" do
    with_tools do |tools, notes|
      note = notes.create(nil, "Plan", body: plan)
      plan.split('\n').size.should be >= 1000
      read = read_of.call(tools, note.id)
      read["next"].raw.should_not be_nil # the premise: too long for one page, so under is the way in
      before = notes.blocks.of(note.id).map(&.stable_id)
      new_lines = ["", "### Slice 3", "", "the third slice"]

      call = %({"id":#{note.id},"under":"## Slices","lines":#{new_lines.to_json},"base":#{read["hash"].as_s.to_json}})
      result = JSON.parse(tools.call("burl_note_insert_lines", args(call)))

      # At the END of the section -- after Slice 2, which is inside it --
      # and before the blank line that separates ## Questions.
      want = plan.sub("slice two 149\n\n## Questions", "slice two 149\n#{new_lines.join("\n")}\n\n## Questions")
      want.should_not eq(plan) # the premise: the anchor text is where this says
      notes.find(note.id).not_nil!.body.should eq(want)
      result["merge"]["diverged"].should be_false
      after = notes.blocks.of(note.id).map(&.stable_id)
      (after - before).size.should eq(4)
      (before - after).should be_empty
      call.bytesize.should be < 400
    end
  end

  it "reads one section by its heading: its lines and ids only, and where it ends (section:)" do
    with_tools do |tools, notes|
      note = notes.create(nil, "Plan", body: plan)
      ids = notes.blocks.of(note.id).map(&.stable_id)
      read = JSON.parse(tools.call("burl_note_read", args(%({"id":#{note.id},"section":"Slices"}))))
      lines = read["body"].as_s.split('\n')
      lines.first.should eq("## Slices")
      # Slice 2 is a ### inside it, and the section runs to the line before
      # the next ## -- the blank that separates it, by the definition.
      lines[-2..].should eq(["slice two 149", ""])
      lines.size.should eq(read["blocks"].as_a.size)
      first = read["section"]["first"].as_i
      read["from"].as_i.should eq(first)
      read["blocks"].as_a.map(&.as_s).should eq(ids[first..read["section"]["last"].as_i])
      read["section"]["level"].should eq(2)
      read["next"].raw.should be_nil
      read["line_count"].should eq(ids.size) # still the whole note's
    end
  end

  it "refuses a missing heading and an ambiguous one by name, changing nothing, and takes the id out of the ambiguity (AC 3)" do
    with_tools do |tools, notes|
      body = "# Doc\n\n## Notes\n\none\n\n## Notes\n\ntwo"
      note = notes.create(nil, "Doc", body: body)
      read = read_of.call(tools, note.id)
      base = read["hash"].as_s.to_json

      message = expect_raises(Burl::MCP::Tools::ToolFailure, /not a heading of note/) do
        tools.call("burl_note_insert_lines", args(%({"id":#{note.id},"under":"## Slices","lines":["x"],"base":#{base}})))
      end.message.not_nil!
      message.should contain("\"## Slices\"")
      message.should contain("## Notes") # and lists what is there

      ids = read["blocks"].as_a.map(&.as_s)
      message = expect_raises(Burl::MCP::Tools::ToolFailure, /names 2 headings/) do
        tools.call("burl_note_insert_lines", args(%({"id":#{note.id},"under":"Notes","lines":["x"],"base":#{base}})))
      end.message.not_nil!
      message.should contain(ids[2])
      message.should contain(ids[6])
      expect_raises(Burl::MCP::Tools::ToolFailure, /names 2 headings/) do
        tools.call("burl_note_read", args(%({"id":#{note.id},"section":"## Notes"})))
      end
      notes.find(note.id).not_nil!.body.should eq(body)

      tools.call("burl_note_insert_lines", args(%({"id":#{note.id},"under":#{ids[6].to_json},"lines":["x"],"base":#{base}})))
      notes.find(note.id).not_nil!.body.should eq("#{body}\nx")
    end
  end

  it "refuses under on a note that is not markdown, and after with under" do
    with_tools do |tools, notes|
      todo = notes.create(nil, "Todo", body: "(A) one", format: "todotxt")
      expect_raises(Burl::MCP::Tools::ToolFailure, /is todotxt, which has none/) do
        tools.call("burl_note_insert_lines", args(%({"id":#{todo.id},"under":"x","lines":["y"],"force":true})))
      end
      doc = notes.create(nil, "Doc", body: "## A\n\none")
      id = read_of.call(tools, doc.id)["blocks"].as_a[0].as_s
      expect_raises(Burl::MCP::Tools::ToolFailure, /after or under, not both/) do
        tools.call("burl_note_insert_lines", args(%({"id":#{doc.id},"after":#{id.to_json},"under":"A","lines":["y"],"force":true})))
      end
      notes.find(todo.id).not_nil!.body.should eq("(A) one")
      notes.find(doc.id).not_nil!.body.should eq("## A\n\none")
    end
  end

  it "merges an under write against base: a concurrent edit elsewhere survives, and a section end deleted since is refused (AC 5)" do
    with_tools do |tools, notes|
      body = "## A\n\na1\na2\n\n## B\n\nb1"
      note = notes.create(nil, "Doc", body: body)
      read = read_of.call(tools, note.id)
      base = read["hash"].as_s.to_json
      notes.set_body_lines(note.id, notes.blocks.of(note.id).map { |b| {b.stable_id.as(String?), b.text == "b1" ? "b1 typed" : b.text} })

      result = JSON.parse(tools.call("burl_note_insert_lines", args(%({"id":#{note.id},"under":"A","lines":["a3"],"base":#{base}}))))
      notes.find(note.id).not_nil!.body.should eq("## A\n\na1\na2\na3\n\n## B\n\nb1 typed")
      result["merge"]["diverged"].should be_true

      # The section's last line, deleted by the owner after a fresh read:
      # the anchor `under` found in that read is gone, so nothing is written.
      read = read_of.call(tools, note.id)
      gone = notes.blocks.of(note.id).reject { |b| b.text == "a3" }.map { |b| {b.stable_id.as(String?), b.text} }
      notes.set_body_lines(note.id, gone)
      expect_raises(Burl::MCP::Tools::ToolFailure, /not in this note now/) do
        tools.call("burl_note_insert_lines", args(%({"id":#{note.id},"under":"A","lines":["a4"],"base":#{read["hash"].as_s.to_json}})))
      end
      notes.find(note.id).not_nil!.body.should eq("## A\n\na1\na2\n\n## B\n\nb1 typed")
    end
  end

  it "greps +burl in a long todo.txt note with two lines of context and ids, then inserts after the last match (AC 2)" do
    with_tools do |tools, notes|
      tasks = (0...300).map { |i| i % 50 == 7 ? "(B) task #{i} +burl" : "(C) task #{i} +home" }
      note = notes.create(nil, "Todo", body: tasks.join("\n"), format: "todotxt")

      found = grep.call(tools, %({"id":#{note.id},"pattern":"+burl","context":2}))
      hunks = found["hunks"].as_a
      found["match_count"].should eq(6)
      hunks.size.should eq(6)
      found["next"].raw.should be_nil
      hunks[1].as_a.map(&.["line"].as_i).should eq((55..59).to_a) # two either side of line 57
      hunks[1].as_a[2]["text"].should eq("(B) task 57 +burl")
      ids = notes.blocks.of(note.id).map(&.stable_id)
      hunks[1].as_a.each { |line| line["stable_id"].should eq(ids[line["line"].as_i]) }

      last = hunks.last.as_a.find { |line| line["text"].as_s.includes?("+burl") }.not_nil!
      tools.call("burl_note_insert_lines", args(
        %({"id":#{note.id},"after":#{last["stable_id"].as_s.to_json},"lines":["(A) new +burl"],"base":#{found["hash"].as_s.to_json}})))
      rows = notes.find(note.id).not_nil!.body.split('\n')
      rows[last["line"].as_i + 1].should eq("(A) new +burl")
      rows.size.should eq(301)
    end
  end

  it "answers no match with an empty hunks list, not an error (AC 4)" do
    with_tools do |tools, notes|
      note = notes.create(nil, "Doc", body: "alpha\nbeta")
      found = grep.call(tools, %({"id":#{note.id},"pattern":"gamma"}))
      found["hunks"].as_a.should be_empty
      found["match_count"].should eq(0)
      found["next"].raw.should be_nil
      found["hash"].as_s.should_not be_empty
      found["archived"].should eq(false)
    end
  end

  it "joins matches whose context touches into one hunk, and keeps apart those it does not" do
    with_tools do |tools, notes|
      rows = (0...30).map { |i| [10, 15, 21].includes?(i) ? "hit #{i}" : "row #{i}" }
      note = notes.create(nil, "Doc", body: rows.join("\n"))
      hunks = grep.call(tools, %({"id":#{note.id},"pattern":"hit","context":2}))["hunks"].as_a
      # 8..12 and 13..17 touch, so one hunk; 19..23 starts past 17 + 1.
      hunks.map(&.as_a.map(&.["line"].as_i)).should eq([(8..17).to_a, (19..23).to_a])
    end
  end

  # `case` is burl_search's string, with its default (burl-fb): insensitive
  # for text, sensitive for a regex.
  it "takes the pattern as text unless regex is true, refuses a regex that does not compile, and defaults case as burl_search does" do
    with_tools do |tools, notes|
      note = notes.create(nil, "Doc", body: "a+b\naab\nA+B")
      lines = ->(json : String) { grep.call(tools, json)["hunks"].as_a.flat_map(&.as_a.map(&.["line"].as_i)) }
      lines.call(%({"id":#{note.id},"pattern":"a+b","context":0})).should eq([0, 2])
      lines.call(%({"id":#{note.id},"pattern":"a+b","context":0,"case":"sensitive"})).should eq([0])
      lines.call(%({"id":#{note.id},"pattern":"a+b","context":0,"regex":true})).should eq([1])
      lines.call(%({"id":#{note.id},"pattern":"A+B","context":0,"regex":true,"case":"insensitive"})).should eq([1])
      # The old boolean is refused, never read as one of the two words.
      expect_raises(Burl::MCP::Tools::ToolFailure, /case must be a string/) do
        tools.call("burl_note_grep", args(%({"id":#{note.id},"pattern":"a","case":false})))
      end
      expect_raises(Burl::MCP::Tools::ToolFailure, /case must be "sensitive" or "insensitive"/) do
        tools.call("burl_note_grep", args(%({"id":#{note.id},"pattern":"a","case":"exact"})))
      end
      expect_raises(Burl::MCP::Tools::ToolFailure, /not a valid regex/) do
        tools.call("burl_note_grep", args(%<{"id":#{note.id},"pattern":"(","regex":true}>))
      end
      expect_raises(Burl::MCP::Tools::ToolFailure, /context must be 0-50/) do
        tools.call("burl_note_grep", args(%({"id":#{note.id},"pattern":"a","context":51})))
      end
    end
  end

  # burl-ff: `String#downcase` and the regex engine folded final sigma
  # differently, so plain text and a regex found different lines. Plain
  # text that ignores case now goes through the same engine.
  it "ignores case the same way for plain text and a regex" do
    with_tools do |tools, notes|
      note = notes.create(nil, "Greek", body: "σίσυφος ς\nΣΙΣΥΦΟΣ\nσ\nnothing")
      lines = ->(json : String) { grep.call(tools, json)["hunks"].as_a.flat_map(&.as_a.map(&.["line"].as_i)) }
      %w(ς Σ σ).each do |letter|
        plain = lines.call(%({"id":#{note.id},"pattern":#{letter.to_json},"context":0}))
        regex = lines.call(%({"id":#{note.id},"pattern":#{letter.to_json},"context":0,"regex":true,"case":"insensitive"}))
        plain.should eq(regex)
      end
      lines.call(%({"id":#{note.id},"pattern":"ς","context":0})).should contain(1) # the case that differed
    end
  end

  # burl-ff measured 500 lines of this at 36 s, the server blocked
  # throughout: PCRE2's match limit bounds one line, not a grep. Refused
  # within `LineGrep::BUDGET` (2 s) plus at most one line -- measured
  # 2,035 ms, one line being ~110 ms at load 6. The message is the witness
  # that the budget fired, through the tool. Not timed (plan 281
  # LOADBOUNDS-3; LOADBOUNDS-2 had it under 18 s, to catch one firing far
  # too late): that the budget is checked on every line is the next
  # example's, which needs no clock.
  it "refuses a regex that costs more than the budget across lines, and one that hits the engine's limit on a line" do
    with_tools do |tools, notes|
      note = notes.create(nil, "Hostile", body: Array.new(500, "#{"a" * 22}!").join("\n"))
      expect_raises(Burl::MCP::Tools::ToolFailure, /pattern too expensive.*ran past 2s with \d+ of 500 lines still to search/) do
        tools.call("burl_note_grep", args(%({"id":#{note.id},"pattern":"(a+)+$","regex":true})))
      end

      one = notes.create(nil, "One", body: "#{"a" * 40}!")
      expect_raises(Burl::MCP::Tools::ToolFailure, /pattern too expensive.*line 0 hit the regex engine's limit/) do
        tools.call("burl_note_grep", args(%({"id":#{one.id},"pattern":"(a+)+$","regex":true})))
      end
    end
  end

  # The budget is checked before every line, so a grep stops at most one
  # line past it. With no budget at all the deadline has already passed,
  # so at most one line is matched (none, when time moved before the first
  # check). Load only moves time on, so it can only make that fewer. A
  # check every N lines matches N.
  it "checks the grep budget before every line" do
    blocks = Array.new(500) { |i| Burl::Blocks::Block.new(i.to_i64, 1_i64, "a#{i}", "line #{i}", nil, "s#{i}") }
    called = 0
    matcher = ->(_text : String) {
      called += 1
      sleep 1.millisecond
      false
    }
    refusal = expect_raises(Burl::LineGrep::TooExpensive, /ran past 0s with \d+ of 500 lines still to search/) do
      Burl::LineGrep.matching(blocks, 0, matcher, Time::Span.zero)
    end
    called.should be <= 1
    refusal.message.not_nil!.should match(/with (500|499) of 500/)
  end

  it "pages a large result, cutting a hunk only just before a match, and resuming after next sends every line once" do
    with_tools do |tools, notes|
      long = "x" * 200
      note = notes.create(nil, "Doc", body: (0...600).map { |i| "#{i} #{long}" }.join("\n"))
      seen = [] of Int32
      cursor = nil.as(String?)
      pages = 0
      loop do
        resume = cursor ? %(,"after":#{cursor.to_json}) : ""
        found = grep.call(tools, %({"id":#{note.id},"pattern":"x","context":1#{resume}}))
        pages += 1
        seen.concat(found["hunks"].as_a.flat_map(&.as_a.map(&.["line"].as_i)))
        cursor = found["next"].as_s?
        break unless cursor
      end
      pages.should be > 1 # the premise: it did page
      seen.should eq((0...600).to_a)
    end
  end
end

# The notebook is replaced on disk between a tool's commit and the
# `#save` that follows it (burl-ff's pre-pass of plan 285 A1). `#wrote`
# runs exactly there, so the rename goes in it.
private class RenamingAnnouncer < Burl::MCP::Announcer
  def initialize(notes : Burl::Notes, db : Burl::Database, @replacement : String)
    super(notes, db)
  end

  def wrote : Nil
    super
    File.rename(@replacement, @db.path)
  end
end

describe "a notebook replaced on disk, seen by a tool call" do
  it "says the write was committed and must not be retried, not that nothing changed" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      replacement = "#{db.path}.y"
      Burl::Database.create(replacement).close
      tools = Burl::MCP::Tools.new(notes, db, RenamingAnnouncer.new(notes, db, replacement))

      failure = expect_raises(Burl::MCP::Tools::ToolFailure) do
        tools.call("burl_note_create", args(%({"title":"Committed"})))
      end
      failure.message.should eq(Burl::MCP::Tools::REPLACED_ADVICE)
      db.replaced?.should be_true
      db.db.scalar("SELECT count(*) FROM notes WHERE title = 'Committed'").should eq(1)
    end
  end

  # Replaced before the call: WriteTransaction.open refuses ahead of any
  # commit, so the advice says nothing was written (burl-ff, read off
  # savelockino's mcp_spec; burl-fb's ruling).
  it "says nothing was written and not to retry when the notebook was replaced before the call" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      note = notes.create(nil, "Kept", body: "one")
      replacement = "#{db.path}.y"
      Burl::Database.create(replacement).close
      File.rename(replacement, db.path)
      tools = Burl::MCP::Tools.new(notes, db)

      failure = expect_raises(Burl::MCP::Tools::ToolFailure) do
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
      end
      failure.message.should eq(Burl::MCP::Tools::REPLACED_BEFORE_WRITE_ADVICE)
      notes.find(note.id).not_nil!.body.should eq("one")
    end
  end
end

# A replaced notebook's refusal can now come from a READ: the pool
# refuses a connection on the replacement, so once the server's own
# connection is gone every read is refused too (BUG note 666's backlog,
# burl-ff's pass, F2). The advice depends on what had happened when the
# refusal came, read off the commits the database let through, not off
# which tool it was.
class Burl::MCP::Tools
  class_property after_append_for_spec : Proc(Nil)? = nil

  private def note_append(args : JSON::Any) : String
    text = previous_def
    Burl::MCP::Tools.after_append_for_spec.try &.call
    text
  end
end

# Replaces the notebook on disk and drops the pool's connection, so the
# next connection would open the replacement and is refused.
private def replace_and_drop_the_connection(db : Burl::Database) : Nil
  replacement = "#{db.path}.replacement.burl"
  File.copy(db.path, replacement)
  File.rename(replacement, db.path)
  db.db.close
end

describe "Burl::MCP::Tools on a notebook replaced on disk" do
  it "tells a read tool the notebook was replaced, not that nothing was written" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "Log", body: "one")
      db.save
      replace_and_drop_the_connection(db)
      expect_raises(Burl::MCP::Tools::ToolFailure, Burl::MCP::Tools::REPLACED_READ_ADVICE) do
        tools.call("burl_note_read", args(%({"id":#{note.id}})))
      end
    end
  end

  it "tells a write tool refused before it wrote that nothing was written" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "Log", body: "one")
      db.save
      replace_and_drop_the_connection(db)
      expect_raises(Burl::MCP::Tools::ToolFailure, Burl::MCP::Tools::REPLACED_BEFORE_WRITE_ADVICE) do
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
      end
    end
  end

  # The append commits, then a read inside the same tool call is refused:
  # the write happened, so "nothing was written" would invite a second one.
  it "tells a write tool refused after its commit that the write was committed" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "Log", body: "one")
      db.save
      reached = false
      ran = false
      Burl::MCP::Tools.after_append_for_spec = -> do
        replace_and_drop_the_connection(db)
        reached = true
        db.db.scalar("SELECT 1") # the read after the commit
        ran = true
        nil
      end
      begin
        expect_raises(Burl::MCP::Tools::ToolFailure, Burl::MCP::Tools::REPLACED_ADVICE) do
          tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
        end
        reached.should be_true # the append committed and the hook ran
        ran.should be_false    # the read raised, inside the tool
      ensure
        Burl::MCP::Tools.after_append_for_spec = nil
      end
    end
  end
end

# The save after a mutating tool is refused, but the tool changed
# nothing -- completing a task already done writes nothing -- so "the
# write was committed" would be false (burl-ff's re-pass).
describe "Burl::MCP::Tools on a notebook replaced on disk, after a tool that wrote nothing" do
  it "says nothing was written when the save is refused" do
    with_tools do |tools, notes, db|
      note = notes.create(nil, "Tasks", "x 2026-10-17 already done", format: "todotxt")
      db.save
      replacement = "#{db.path}.replacement.burl"
      File.copy(db.path, replacement)
      File.rename(replacement, db.path)
      commits = db.commits
      expect_raises(Burl::MCP::Tools::ToolFailure, Burl::MCP::Tools::REPLACED_BEFORE_WRITE_ADVICE) do
        tools.call("burl_task_complete", args(%({"note_id":#{note.id},"line":0})))
      end
      db.commits.should eq(commits) # the tool committed nothing
    end
  end
end

# F4 on BUG note 666: the notebook moved away rather than replaced. Its
# pool's next connection finds nothing at the path (`PathEmptyRefused`)
# and creates nothing there. Unlike a replacement it is over once the file
# is back, so the advice says when to retry, and never after a commit.
private def with_tools_moved_away(&)
  with_tools do |tools, notes, db|
    note = notes.create(nil, "Log", body: "one")
    db.save
    away = "#{db.path}.away"
    File.rename(db.path, away)
    begin
      yield tools, notes, db, note, away
    ensure
      File.rename(away, db.path) if File.exists?(away)
    end
  end
end

describe "Burl::MCP::Tools on a notebook not at its path" do
  it "tells a read tool to retry once the file is back, and creates no file" do
    with_tools_moved_away do |tools, _notes, db, note, _away|
      db.db.close
      expect_raises(Burl::MCP::Tools::ToolFailure, Burl::MCP::Tools::PATH_EMPTY_READ_ADVICE) do
        tools.call("burl_note_read", args(%({"id":#{note.id}})))
      end
      File.exists?(db.path).should be_false
    end
  end

  it "tells a write tool refused before it wrote that nothing was written" do
    with_tools_moved_away do |tools, _notes, db, note, away|
      db.db.close
      commits = db.commits
      expect_raises(Burl::MCP::Tools::ToolFailure, Burl::MCP::Tools::PATH_EMPTY_BEFORE_WRITE_ADVICE) do
        tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
      end
      db.commits.should eq(commits)
      File.exists?(db.path).should be_false
      File.rename(away, db.path)
      Burl::Notes.new(db.db).find(note.id).not_nil!.body.should eq("one")
    end
  end

  # The append commits, then a read inside the same call finds nothing at
  # the path: the write happened, so "retry" would make a second one.
  it "tells a write tool refused after its commit not to retry" do
    with_tools_moved_away do |tools, _notes, db, note, away|
      File.rename(away, db.path) # back for the append itself
      reached = false
      ran = false
      Burl::MCP::Tools.after_append_for_spec = -> do
        File.rename(db.path, away)
        db.db.close
        reached = true
        db.db.scalar("SELECT 1") # the read after the commit
        ran = true
        nil
      end
      begin
        failure = expect_raises(Burl::MCP::Tools::ToolFailure, Burl::MCP::Tools::PATH_EMPTY_ADVICE) do
          tools.call("burl_note_append", args(%({"id":#{note.id},"text":"two"})))
        end
        failure.message.to_s.should_not contain("Retry")
        reached.should be_true # the append committed and the hook ran
        ran.should be_false    # the read raised, inside the tool
        File.exists?(db.path).should be_false
      ensure
        Burl::MCP::Tools.after_append_for_spec = nil
      end
    end
  end
end

describe "burl_task_move's refusal for a task without subtasks" do
  it "does not speak of a span of subtasks" do
    with_tools do |tools, notes|
      note = notes.create(nil, "Chores", body: "One\nTwo\n", format: Burl::Tasks::FORMAT)
      refused = expect_raises(Burl::MCP::Tools::ToolFailure, /before_line 0 is inside the task on line 0/) do
        tools.call("burl_task_move", args(%({"note_id":#{note.id},"line":0,"before_line":0})))
      end
      refused.message.not_nil!.should_not contain("with its subtasks")
    end
  end
end
