require "./spec_helper"

# Epic RECIPES 2, slice 2: `Add text ... to`, `before` and `after` (SPEC 4,
# *The steps that write into a note*). The text is a quote on the step's
# line, or the text block or code fence under it. The run finds a place and
# hands the verb a Spot, so these examples make one from the note's lines.

private def ta_verb(name : String) : Burl::Verbs::VerbForward
  Burl::Verbs.find(name).not_nil!
end

private def ta_note(notes : Burl::Notes, body : String, format : String = "markdown") : Int64
  notes.create(nil, "Plan", format: format, body: body).id
end

private def ta_body(notes : Burl::Notes, id : Int64) : String
  notes.find(id).not_nil!.body
end

private def ta_ids(notes : Burl::Notes, id : Int64) : Array(String)
  notes.blocks.of(id).map(&.stable_id)
end

# A place whose lines are `lines` of the note, counted from 0, and whose
# inside is `inside`.
private def ta_spot(notes : Burl::Notes, id : Int64, kind : BurlRecipe::Kind, lines : Range(Int32, Int32),
                    inside : Range(Int32, Int32)? = nil) : JSON::Any
  ids = ta_ids(notes, id)
  BurlRecipe::Run::Spot.new(id, kind, ids[lines.begin], ids[lines], inside ? ids[inside] : [] of String).to_json_any
end

private def ta_args(text : String, **more) : Burl::Verbs::Args
  raw = {"t" => JSON::Any.new(text)} of String => JSON::Any
  more.each { |key, value| raw[key.to_s] = value.is_a?(JSON::Any) ? value : JSON::Any.new(value) }
  Burl::Verbs::Args.new(JSON::Any.new(raw))
end

private def ta_fence(inner : String, whole : String, **more) : Burl::Verbs::Args
  raw = ta_args(inner, **more).raw.as_h.dup
  raw["t.fence"] = JSON::Any.new(whole)
  Burl::Verbs::Args.new(JSON::Any.new(raw))
end

# `body` after verb `name` adds `text` to the end of it.
private def ta_end(name : String, body : String, text : String, format : String = "markdown") : String
  result = ""
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    id = ta_note(notes, body, format)
    ta_verb(name).run(notes, ta_args(text, n: id))
    result = ta_body(notes, id)
  end
  result
end

private def ta_recipe(notes : Burl::Notes, steps : String) : Burl::Recipe::Run
  body = "Recipe: R\n#{steps}"
  recipe = notes.create(nil, "R", body: body, format: "recipe")
  vocabulary = Burl::Recipe::Vocabulary.of(notes)
  plan = Burl::Recipe::Run.plan(body, "recipe", vocabulary, recipe.id).as(Array(Burl::Recipe::Run::Step))
  Burl::Recipe::Run.new(notes, plan, vocabulary, Time.utc(2026, 12, 21))
end

describe "text.add, to the end of a note" do
  it "adds a quote as one more line, every time" do
    ta_end("text.add_note", "a", "b").should eq "a\nb"
    ta_end("text.add_note", "a\nb", "b").should eq "a\nb\nb"
  end

  it "fills an empty note, and the empty last line of one that ends in a newline" do
    ta_end("text.add_note", "", "b").should eq "b"
    ta_end("text.add_note", "a\n", "b").should eq "a\nb"
  end

  it "puts a blank line before a block in a markdown note that does not end in one" do
    ta_end("text.add_note_below", "a", "## T\n| x |").should eq "a\n\n## T\n| x |"
    ta_end("text.add_note_below", "a\n\n", "b").should eq "a\n\nb"
  end

  it "keeps a sentence out of the table above it, and adds a row to it" do
    table = "| A |\n| --- |\n| 1 |"
    ta_end("text.add_note", table, "words").should eq "#{table}\n\nwords"
    ta_end("text.add_note", table, "| 2 |").should eq "#{table}\n| 2 |"
  end

  it "adds a task for each line of a block to a todo.txt note" do
    ta_end("text.add_note_below", "one", "two\nthree", "todotxt").should eq "one\ntwo\nthree"
  end

  it "adds a fence with its fence lines, and to a code note without them" do
    {"markdown" => "a\n\n```sh\nls\n```", "code" => "a\nls"}.each do |format, after|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        id = ta_note(notes, "a", format)
        ta_verb("text.add_note_below").run(notes, ta_fence("ls", "```sh\nls\n```", n: id))
        ta_body(notes, id).should eq after
      end
    end
  end

  it "previews the body it would leave, writes nothing, and undoes under the same line ids" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "a\nb\n")
      ids = ta_ids(notes, id)
      args = ta_args("c", n: id)
      ta_verb("text.add_note").preview(notes, args).changes.map { |c| {c.note_id, c.field, c.runs} }
        .should eq [{id, "body", [BurlRecipe::LineRun.new(2, [""], ["c"])]}]
      ta_body(notes, id).should eq "a\nb\n"
      done = ta_verb("text.add_note").run(notes, args)
      ta_ids(notes, id).first(2).should eq ids.first(2)
      ta_verb("text.add_note").undo(notes, done.undo)
      {ta_body(notes, id), ta_ids(notes, id)}.should eq({"a\nb\n", ids})
    end
  end

  it "writes nothing for an empty text" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "a")
      preview = ta_verb("text.add_note").preview(notes, ta_args("", n: id))
      {preview.changes.size, preview.kept}.should eq({0, ["Plan: there is no text to add"]})
      done = ta_verb("text.add_note").run(notes, ta_args("", n: id))
      done.undo["wrote"].as_h.should be_empty
      ta_body(notes, id).should eq "a"
    end
  end

  it "refuses an archived note, one in Deleted, and a format it does not write" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      old = ta_note(notes, "a")
      Burl::Verbs.find("note.archive").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"id":#{old}}))))
      expect_raises(Burl::Verbs::Refused, "Plan is archived, so it is read-only") do
        ta_verb("text.add_note").run(notes, ta_args("b", n: old))
      end
      {"richtext" => "rich text", "recipe" => "recipe"}.each do |format, word|
        id = ta_note(notes, "a", format)
        expect_raises(Burl::Verbs::Refused, "Plan is a #{word} note; text goes into a markdown, todo.txt, plain or code note") do
          ta_verb("text.add_note").preview(notes, ta_args("b", n: id))
        end
        ta_body(notes, id).should eq "a"
      end
    end
  end
end

private TA_PLAN = "# Plan\n## Log\nold\n### More\nlast\n\n## Next\nend"

describe "text.add, to, before and after a place" do
  # Log is lines 1 to 4, its subheading included. The blank line above Next
  # is not part of it.
  it "adds to the end of a heading's section, above the blank line that ends it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, TA_PLAN)
      ids = ta_ids(notes, id)
      spot = ta_spot(notes, id, BurlRecipe::Kind::Heading, 1..4, 2..4)
      done = ta_verb("text.add_place").run(notes, ta_args("new", p: spot))
      ta_body(notes, id).should eq "# Plan\n## Log\nold\n### More\nlast\nnew\n\n## Next\nend"
      (ta_ids(notes, id) & ids).should eq ids
      ta_verb("text.add_place").undo(notes, done.undo)
      ta_body(notes, id).should eq TA_PLAN
    end
  end

  it "adds under a heading that has nothing under it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "## Log\n## Next")
      ta_verb("text.add_place").run(notes, ta_args("new", p: ta_spot(notes, id, BurlRecipe::Kind::Heading, 0..0)))
      ta_body(notes, id).should eq "## Log\nnew\n## Next"
    end
  end

  it "takes before and after a heading as beside its own line" do
    {"text.add_before" => "# Plan\nnew\n## Log\nold", "text.add_after" => "# Plan\n## Log\nnew\nold"}.each do |name, after|
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        id = ta_note(notes, "# Plan\n## Log\nold")
        ta_verb(name).run(notes, ta_args("new", p: ta_spot(notes, id, BurlRecipe::Kind::Heading, 1..2, 2..2)))
        ta_body(notes, id).should eq after
      end
    end
  end

  it "puts a block directly under a heading, and a blank line between it and what follows" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "## Log\nold")
      ta_verb("text.add_after_below").run(notes, ta_args("a\nb", p: ta_spot(notes, id, BurlRecipe::Kind::Heading, 0..1, 1..1)))
      ta_body(notes, id).should eq "## Log\na\nb\n\nold"
    end
  end

  it "adds beside a line, and after the whole of a code block" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "a\n```sh\nls\n```\nb")
      ta_verb("text.add_before").run(notes, ta_args("top", p: ta_spot(notes, id, BurlRecipe::Kind::Line, 0..0)))
      ta_body(notes, id).should eq "top\na\n```sh\nls\n```\nb"
      ta_verb("text.add_after").run(notes, ta_args("low", p: ta_spot(notes, id, BurlRecipe::Kind::Code, 2..4, 3..3)))
      ta_body(notes, id).should eq "top\na\n```sh\nls\n```\nlow\nb"
    end
  end

  it "adds after a task and the lines indented under it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "one\n  sub\ntwo", "todotxt")
      ta_verb("text.add_after").run(notes, ta_args("new", p: ta_spot(notes, id, BurlRecipe::Kind::Task, 0..0, 0..0)))
      ta_body(notes, id).should eq "one\n  sub\nnew\ntwo"
    end
  end

  it "adds inside a code block, a fence without its fence lines" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "```sh\nls\n```")
      spot = ta_spot(notes, id, BurlRecipe::Kind::Code, 0..2, 1..1)
      ta_verb("text.add_place_below").run(notes, ta_fence("pwd", "```sh\npwd\n```", p: spot))
      ta_body(notes, id).should eq "```sh\nls\npwd\n```"
    end
  end

  it "refuses to a line, a task or a table, which have no end to add to" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "a")
      {BurlRecipe::Kind::Line => "a line", BurlRecipe::Kind::Task => "a task", BurlRecipe::Kind::Rows => "a table"}.each do |kind, word|
        expect_raises(Burl::Verbs::Refused, "Text goes to the end of a note, a heading or a code block. For #{word}, say before or after") do
          ta_verb("text.add_place").preview(notes, ta_args("b", p: ta_spot(notes, id, kind, 0..0)))
        end
      end
    end
  end

  it "refuses a place whose line has gone since the run found it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "a\nb")
      spot = ta_spot(notes, id, BurlRecipe::Kind::Line, 1..1)
      notes.set_body_lines(id, [{ta_ids(notes, id)[0].as(String?), "a"}])
      expect_raises(Burl::Verbs::Refused, "Plan changed while the run was going, so the place to write is gone") do
        ta_verb("text.add_after").run(notes, ta_args("c", p: spot))
      end
    end
  end

  it "refuses a place in an archived note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "a")
      spot = ta_spot(notes, id, BurlRecipe::Kind::Line, 0..0)
      Burl::Verbs.find("note.archive").not_nil!.run(notes, Burl::Verbs::Args.new(JSON.parse(%({"id":#{id}}))))
      expect_raises(Burl::Verbs::Refused, "Plan is archived, so it is read-only") do
        ta_verb("text.add_after").run(notes, ta_args("b", p: spot))
      end
    end
  end
end

describe "Add text in a recipe" do
  it "fills a quote and a block, leaves a literal and a fence as typed, and one undo takes all of it" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "start")
      run = ta_recipe(notes, <<-TEXT)
          Add text "day {today}" to [[Plan]]
          Add text "{today}" to [[Plan]] with literal
          Add text to [[Plan]]:
            """
            on {today}
            """
          Add text to [[Plan]] with literal:
            """
            as {typed}
            """
          Add text to [[Plan]]:
            ```sh
            echo {typed}
            ```
        TEXT
      run.run!
      run.records.compact_map(&.reason).should be_empty
      ta_body(notes, id).should eq "start\nday 2026-12-21\n{today}\n\non 2026-12-21\n\nas {typed}\n\n```sh\necho {typed}\n```"
      run.undo!
      ta_body(notes, id).should eq "start"
    end
  end

  # A value is only ever text: a title that holds {today} is not filled
  # again, and a heading mark in it is written as it is.
  it "writes a value as it is, never read again" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      id = ta_note(notes, "start")
      box = notes.create(nil, "Box", format: "markdown", body: "")
      notes.create(box.id, "# {today}", format: "markdown", body: "")
      run = ta_recipe(notes, "  Notes of [[Box]] as kids\n  Decompose kids as kid and rest\n  Add text \"{kid}\" to [[Plan]]")
      run.run!
      ta_body(notes, id).should eq "start\n# {today}"
    end
  end

  it "adds to a note an earlier step made, by its name" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      box = notes.create(nil, "Box", format: "markdown", body: "")
      run = ta_recipe(notes, "  Make markdown note \"New\" under [[Box]] as new\n  Add text \"hello\" to new")
      run.run!
      notes.children(box.id).map(&.body).should eq ["hello"]
    end
  end
end

describe "the step list's Add text row" do
  it "offers the forms of Add text as one row, whose Doc names them" do
    with_test_db do |db|
      offers = Burl::Recipe::Complete.steps("Add text", Burl::Recipe::Vocabulary.of(Burl::Notes.new(db.db)))
        .select(&.signature.name.starts_with?("text.add_"))
      offers.map(&.signature.name).should eq ["text.add_note"]
      doc = offers[0].doc[0][1]
      {"to", "before", "after", "with literal", "under"}.each { |word| doc.should contain word }
    end
  end
end

describe "Add text to a note not made yet, previewed" do
  # Predicted (REVIEW 2859, frame textblock-04): the lines are known, so the
  # preview has them with the note's title and the line that makes it. The
  # step still waits, and a text that reads a waiting name shows nothing.
  it "says the lines it will add" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Box", format: "markdown", body: "")
      run = ta_recipe(notes, <<-TEXT)
          Make markdown note "New {today}" under [[Box]] as new
          Add text to new:
            """
            | Note | Date |
            | {today} | x |
            """
          Add text to new:
            ```sh
            ls {x}
            ```
          Add text "in {new}" to new
        TEXT
      sights = run.preview
      sights[1].reason.should eq "known once line 2 has run"
      sights[1].adds.should eq BurlRecipe::Run::Adds.new(["| Note | Date |", "| 2026-12-21 | x |"], "New 2026-12-21", 2)
      sights[2].adds.try(&.added).should eq ["```sh", "ls {x}", "```"]
      sights[3].adds.should be_nil
    end
  end

  # Predicted: a code note gets what is in the fence, without its two lines.
  it "leaves the fence out for a code note" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Box", format: "markdown", body: "")
      run = ta_recipe(notes, "  Make code note \"New\" under [[Box]] as new\n  Add text to new:\n    ```sh\n    ls\n    ```")
      run.preview[1].adds.try(&.added).should eq ["ls"]
    end
  end
end
