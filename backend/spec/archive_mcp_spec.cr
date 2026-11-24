require "./spec_helper"
require "../src/burl/mcp"

# #558 and #559: the MCP's read side says which notes are archived, and
# `burl_search` can say there was more.

private def with_pair(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    live = notes.create(nil, "Live one", body: "pemmican")
    stale = notes.create(nil, "Settled one", body: "pemmican")
    Burl::Archive.archive!(notes, stale.id)
    notes.find(stale.id).not_nil!.archived?.should be_true
    notes.find(live.id).not_nil!.archived?.should be_false
    yield db, notes, Burl::MCP::Tools.new(notes, db), live, stale
  end
end

private def call_json(tools : Burl::MCP::Tools, name : String, args : String) : JSON::Any
  JSON.parse(tools.call(name, JSON.parse(args)))
end

describe "#558: every note row the MCP returns says whether it is archived" do
  it "reports both states through burl_note_read" do
    with_pair do |_, _, tools, live, stale|
      call_json(tools, "burl_note_read", %({"id":#{stale.id}}))["archived"].as_bool
        .should be_true
      # Both arms. A field always present and always the same value
      # passes half of this and tells a caller nothing.
      call_json(tools, "burl_note_read", %({"id":#{live.id}}))["archived"].as_bool
        .should be_false
    end
  end

  # **The behaviour the ticket is actually about, stated as something
  # that can fail.** `Section#archived`'s own justification is that its
  # value to an assistant is knowing a write will be refused *before* it
  # tries -- so the test is that the distinction is available from a
  # read, with no write attempted anywhere in this example.
  it "lets a caller tell archived from live without attempting a write" do
    with_pair do |_, notes, tools, live, stale|
      before = notes.find(stale.id).not_nil!

      read_stale = call_json(tools, "burl_note_read", %({"id":#{stale.id}}))
      read_live = call_json(tools, "burl_note_read", %({"id":#{live.id}}))
      read_stale["archived"].as_bool.should_not eq(read_live["archived"].as_bool)

      # Nothing was written: the archived note is byte-identical,
      # including the timestamp a write would have moved. Without this
      # the example would pass just as well on a build where the only
      # way to learn the state was to try.
      after = notes.find(stale.id).not_nil!
      after.body.should eq(before.body)
      after.title.should eq(before.title)
      after.updated_at.should eq(before.updated_at)
      after.archived?.should be_true
    end
  end

  # **Enumerated from the registry, not from a list.** A read tool
  # added without an arm here fails rather than quietly joining the set
  # that does not label -- the shape `import_spec`'s walk over
  # `SCALAR_FIELDS` uses, and the one that caught a real hole in #538.
  #
  # The population is `DEFINITIONS` minus `MUTATING`, both of which are
  # the registry itself rather than a copy of it.
  it "labels every read tool that returns a note row" do
    with_pair do |_, notes, tools, live, stale|
      parent = notes.create(nil, "Parent")
      child = notes.create(parent.id, "Child", body: "[[Live one]]")
      notes.sync_links!(child.id, child.body)
      # A remark, so `burl_annotation_list` has a row to label: an empty
      # listing would pass the `"archived"` probe below for no reason.
      notes.annotate(live.id, notes.blocks.of(live.id)[0].stable_id, "x", "archive-mcp-spec")

      labelled = [] of String
      exempt = [] of String

      read_tools = Burl::MCP::Tools::DEFINITIONS.map(&.name) -
                   Burl::MCP::Tools::MUTATING.to_a
      read_tools.each do |name|
        call = case name
               when "burl_note_read"       then %({"id":#{stale.id}})
               when "burl_note_grep"       then %({"id":#{stale.id},"pattern":"x"})
               when "burl_tree"            then %({"depth":3})
               when "burl_backlinks"       then %({"id":#{live.id}})
               when "burl_links_out"       then %({"id":#{child.id}})
               when "burl_ancestors"       then %({"id":#{child.id}})
               when "burl_annotation_list" then %({"id":#{live.id}})
               when "burl_search", "burl_search_vocabulary", "burl_search_query",
                    "burl_view_run", "burl_links_graph", "burl_attachment_list",
                    "burl_task_list", "burl_merge_report", "burl_conflict_list",
                    "burl_write_conflict_list", "burl_shader_list", "burl_binding_list",
                    "burl_url",
                    "burl_database_create", "burl_guidance_read",
                    "burl_question_answers", "burl_table_read", "burl_board_read",
                    "burl_verb_search", "burl_recipe_lint", "burl_help"
                 # Named rather than defaulted. These answer with
                 # something that is not a note row -- a hit, a word, a
                 # queue entry, an edge, a filename, a task line -- and
                 # the two search tools carry their own `archived` field
                 # on their own row shape, asserted below.
                 #
                 # `burl_database_create` is here because the guard
                 # above caught it: it is a WRITE deliberately kept out
                 # of `MUTATING` (it writes a file that is not the
                 # served one), so "definitions minus mutating" is not
                 # quite "the read tools". Named rather than quietly
                 # widening the subtraction, so the exception stays a
                 # decision somebody took.
                 #
                 # `burl_guidance_read` (#525) answers with guidance TEXT
                 # and the titles of the notes it came from -- a cascade,
                 # not a note row. Whether one of those ancestors is
                 # archived does not change what it instructs, and adding
                 # `archived` would invite reading the reply as a note
                 # listing, which it is not.
                 #
                 # `burl_question_answers` (plan 308) answers with the
                 # note's questions -- headings and boxes read out of
                 # one body -- not with note rows. `burl_table_read`
                 # (plan 1009) is the same: table rows out of one body.
                 # So is `burl_board_read`: cards out of one body.
                 #
                 # `burl_verb_search` (plan 430, slice 0) answers with
                 # burl's verbs and their docs, which are code, not notes.
                 # `burl_recipe_lint` (slice 2) answers with lint marks
                 # on one body's lines, not with note rows.
                 #
                 # `burl_help` (plan 1689) answers with the usage text of a
                 # topic, which is prose and not note rows.
                 exempt << name
                 nil
               else
                 raise "the tool table grew #{name.inspect} -- decide whether its rows " \
                       "carry `archived` and say so here, or name it exempt and why"
               end
        next if call.nil?

        body = tools.call(name, JSON.parse(call))
        body.should contain(%("archived"))
        labelled << name
      end

      # Asserted so a `case` arm that stopped matching cannot leave
      # this passing over an empty walk: "every tool labels" is
      # satisfied by no tools at all.
      labelled.sort!.should eq(["burl_ancestors", "burl_annotation_list", "burl_backlinks",
                                "burl_links_out", "burl_note_grep", "burl_note_read", "burl_tree"])
      exempt.size.should eq(read_tools.size - labelled.size)
    end
  end

  # The negative half: the field is not a constant `true` that happens
  # to look right on a fixture with one archived note in it.
  it "reports false for a tree with nothing archived in it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Alpha")
      notes.create(nil, "Beta")
      tools = Burl::MCP::Tools.new(notes, db)
      rows = call_json(tools, "burl_tree", %({"depth":3}))["notes"].as_a
      rows.size.should eq(2)
      rows.map(&.["archived"].as_bool).should eq([false, false])
    end
  end
end

describe "#559: burl_search says how much it matched, not how much it returned" do
  # **The arm that returned silently.** More live matches than the
  # limit, plus an archived one, on a query that explicitly opted in:
  # `ORDER BY archived` spends the limit on live rows, so the caller
  # asked for archived notes and got none.
  it "tells an opted-in caller that archived matches exist beyond the page" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      # Titles share the word, because `mode: "titles"` matches titles
      # alone -- a fixture whose word is only in the body makes this
      # example return nothing and pass its truncation assertions for
      # the wrong reason.
      5.times { |i| notes.create(nil, "Rations live #{i}", body: "pemmican") }
      stale = notes.create(nil, "Rations settled", body: "pemmican")
      Burl::Archive.archive!(notes, stale.id)
      tools = Burl::MCP::Tools.new(notes, db)

      answer = call_json(tools, "burl_search",
        %({"query":"Rations","mode":"titles","limit":3,"archived":true}))
      # The page is live rows only -- that part is unchanged and is
      # what "live results lead" means.
      answer["results"].as_a.size.should eq(3)
      answer["results"].as_a.map(&.["archived"].as_bool).should eq([false, false, false])

      # ...and this is what the caller can now learn. Before #559 the
      # count was the page size and there was no `truncated` at all.
      answer["count"].as_i.should eq(6)
      answer["truncated"].as_bool.should be_true
      answer["live_count"].as_i.should eq(5)
      answer["archived_count"].as_i.should eq(1)
    end
  end

  # Not truncated, and the counts still describe the whole answer --
  # so a caller cannot read `truncated` off a count mismatch that only
  # appears when something was cut.
  it "reports the same counts when nothing was cut" do
    with_pair do |_, _, tools, _, _|
      answer = call_json(tools, "burl_search",
        %({"query":"pemmican","limit":20,"archived":true}))
      answer["count"].as_i.should eq(2)
      answer["truncated"].as_bool.should be_false
      answer["live_count"].as_i.should eq(1)
      answer["archived_count"].as_i.should eq(1)
    end
  end

  # The default still excludes, and the counts say so in the same
  # vocabulary: `archived_count` is 0 because the query asked it to be,
  # which is the clause's meaning rather than a claim about the file.
  it "counts only what the query asked for" do
    with_pair do |_, _, tools, _, _|
      answer = call_json(tools, "burl_search", %({"query":"pemmican"}))
      answer["count"].as_i.should eq(1)
      answer["live_count"].as_i.should eq(1)
      answer["archived_count"].as_i.should eq(0)
      answer["truncated"].as_bool.should be_false
    end
  end

  # Every mode counts, not the one that was driven. The three take
  # different SQL and a total wired into one says nothing about the
  # others.
  it "counts in all three modes" do
    with_pair do |_, _, tools, _, _|
      {"text" => "pemmican", "titles" => "one", "regexp" => "pemm.can"}.each do |mode, q|
        answer = call_json(tools, "burl_search",
          %({"query":#{q.to_json},"mode":#{mode.to_json},"archived":true}))
        answer["count"].as_i.should eq(2)
        answer["live_count"].as_i.should eq(1)
        answer["archived_count"].as_i.should eq(1)
      end
    end
  end
end
