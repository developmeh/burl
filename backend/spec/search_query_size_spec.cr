require "./spec_helper"
require "../src/burl/mcp"

# #540's last criterion: "a default query against a copy of the real
# burl.burl comes back under the client cap" (Paul, 2026-09-25).
#
# **Synthetic, sized once** (Paul, 2026-09-26, via the coordinator) --
# not a copy. burl.burl is untracked and 116 MB, so a spec over a copy
# could never run inside `nix flake check`, whose sandbox sees only
# tracked files; and copying it was refused besides. So this builds a
# notebook shaped on what has been MEASURED about the real one, the way
# mcp_spec's BIG_TASKS and PAGED_TASKS are shaped on note 39 and note 61,
# and every figure below says where it came from.
#
# ## What decides the size of the answer
#
# `burl_search_query` pages BOTH of its lists at `limit` -- the notes
# (reads.cr's `sections[offset, limit]`) and the tasks -- and its default
# is `DEFAULT_TASK_LIMIT`. So the default answer is at most that many
# `{id, title, archived}` plus that many task rows plus counts, whatever
# the notebook holds. What a notebook has to supply for the example to
# mean anything is (a) more matches than a page, in both lists, so the
# page is what is doing the work, and (b) rows that weigh what the real
# rows weigh, because the cap is in characters.
#
# Body *volume* never reaches the answer: 4.2 MB of line text (plan 247)
# changes how long the search takes, not what it returns. So the prose
# notes here are small, and the example says so rather than paying for
# 93,281 lines it cannot observe.
module RealNotebookShape
  # plan 247 ("notebook size"), burl.burl measured 2026-09-26: 222 notes.
  NOTES = 222

  # UNMEASURED, stated as a worst case: nobody has measured the real
  # titles. This repo's handoff titles run 100-160 characters, so every
  # title here is 160. Asked of Paul through the coordinator, 2026-09-26.
  TITLE_CHARS = 160

  # shared.cr, `DEFAULT_TASK_LIMIT`'s comment: note 61 (*Open*) measured
  # on 2026-09-13 at 349 tasks, mean line 433 characters. The one note
  # whose rows are the fattest this file has, which is the direction
  # the error has to go.
  OPEN_TASKS      = 349
  OPEN_LINE_CHARS = 433
end

# The cap, and why it is this number. Two client thresholds have been
# captured against this server, both quoted in shared.cr (the comment on
# `DEFAULT_TASK_LIMIT`), both on 2026-09-13:
#
# - **Refused, 75,214 characters.** `burl_note_read` on note 94 came
#   back as "result (75,214 characters across 1 line) exceeds maximum
#   allowed tokens". An answer that size is destroyed.
# - **Degraded, about 57.6 KB.** A 25-row task listing was reported as
#   `57.6KB` -- bytes, rounded to one decimal, by a different reporter --
#   and was delivered as a preview plus a file path rather than inline.
#
# The coordinator ruled the STRICTER one (2026-09-26): "arrives without
# degrading" is the claim a reader wants. 57.6 KB is read as 57,600
# bytes, the lower of its two readings (57.6 KiB would be 58,982). The
# fixture is ASCII, so characters and bytes agree here. The inline
# threshold itself was never captured, and neither figure is the line:
# the cap is in tokens and both were reported in other units, so this is
# a margin under a measured point, not a fit to one.
DEGRADED_AT_BYTES = 57_600

# Every note carries the word, so a default query matches all 222 and
# every task line: the worst case for both lists.
QUERY_WORD = "burl"

private def shaped_title(i : Int32) : String
  head = "2026-09-26 -- lane-#{i}: #{QUERY_WORD} note #{i}, "
  head + ("x" * (RealNotebookShape::TITLE_CHARS - head.size))
end

private def open_line(i : Int32) : String
  head = "(B) 2026-09-26 #{QUERY_WORD} task #{i} -- "
  tail = " +bug owner:none from:paul"
  head + ("y" * (RealNotebookShape::OPEN_LINE_CHARS - head.size - tail.size)) + tail
end

private def with_real_shaped_notebook(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    (RealNotebookShape::NOTES - 1).times do |i|
      notes.create(nil, shaped_title(i), body: "A note about #{QUERY_WORD}.\nAnd a second line.")
    end
    body = (0...RealNotebookShape::OPEN_TASKS).map { |i| open_line(i) }.join("\n")
    notes.create(nil, shaped_title(RealNotebookShape::NOTES - 1), body: body, format: Burl::Tasks::FORMAT)
    yield Burl::MCP::Tools.new(notes, db)
  end
end

private def default_answer(tools : Burl::MCP::Tools) : String
  tools.call("burl_search_query", JSON.parse(%({"find":"#{QUERY_WORD}"})))
end

describe "burl_search_query over a notebook shaped on burl.burl (#540)" do
  # The fixture fired: every note and every task matched and both lists
  # are cut, so it is the page -- not a query that matched little --
  # that keeps the next example's answer small. Its own example, so a
  # change that breaks paging is named by the example about size too,
  # rather than stopping here first.
  it "matches past a page in both lists, so the page is what bounds the answer" do
    with_real_shaped_notebook do |tools|
      parsed = JSON.parse(default_answer(tools))
      parsed["notes"]["count"].as_i.should eq(RealNotebookShape::NOTES)
      parsed["notes"]["truncated"].as_bool.should be_true
      parsed["open"]["count"].as_i.should eq(RealNotebookShape::OPEN_TASKS)
      parsed["open"]["truncated"].as_bool.should be_true
    end
  end

  # 38,631 bytes at 25 a page when this was written. With paging broken
  # (`DEFAULT_TASK_LIMIT` at 2000) the same query answered 508,607.
  it "answers a default query small enough to arrive without degrading" do
    with_real_shaped_notebook do |tools|
      default_answer(tools).bytesize.should be < DEGRADED_AT_BYTES
    end
  end
end
