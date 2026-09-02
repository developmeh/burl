require "./spec_helper"
require "../src/burl_ui/task_list"

# The top-level task list's model (#180): the grouping, the derived tag
# vocabulary, and the token-is-a-tag test the panel both colours and
# filters with.
#
# Specced rather than only photographed for the reason `find_spec.cr`
# gives: a golden proves rows appeared, and cannot say *why* a chip is
# in the row or that `C++` is not a project. Both of those are the
# feature.
private def task(note_id : Int64, note_title : String, line : Int32, text : String)
  Burl::Tasks::Task.new(
    note_id: note_id, note_title: note_title, line: line,
    todo: Todotxt.parse_line(text))
end

describe Burl::UI::TaskList do
  describe ".tags" do
    it "derives projects then contexts, each sorted, with no duplicates" do
      tasks = [
        task(1, "One", 0, "Call Mom @phone +family"),
        task(1, "One", 1, "Pay rent +family @errands"),
        task(2, "Two", 0, "Ship it +burl"),
      ]
      Burl::UI::TaskList.tags(tasks).map(&.label)
        .should eq(["+burl", "+family", "@errands", "@phone"])
    end

    it "keeps case, because the filter underneath matches exactly" do
      # `Burl::Tasks#all` refuses to fold case on every caller's behalf,
      # and this is the caller that could have made that decision for
      # itself. It declines: two chips is the honest picture of a file
      # containing both tags, and merging them would answer a question
      # about the file with a claim about the UI.
      tasks = [task(1, "One", 0, "a +Home"), task(1, "One", 1, "b +home")]
      Burl::UI::TaskList.tags(tasks).map(&.label).should eq(["+Home", "+home"])
    end

    it "is empty for tasks with no tags at all" do
      Burl::UI::TaskList.tags([task(1, "One", 0, "just a line")]).should be_empty
    end
  end

  describe ".build" do
    it "opens a group per note and puts the tasks under it" do
      tasks = [
        task(1, "One", 0, "first"),
        task(1, "One", 2, "second"),
        task(2, "Two", 5, "third"),
      ]
      rows = Burl::UI::TaskList.build(tasks)
      rows.map(&.text).should eq(["One", "first", "second", "Two", "third"])
      # A header carries the note but no task index -- it is a label
      # about the list, not an item in it, which is what keeps it out of
      # the manifest's row array and out of the selection.
      rows.map(&.task_index).should eq([nil, 0, 1, nil, 2])
      rows.map(&.note_id).should eq([1, 1, 1, 2, 2])
    end

    it "indexes the array it was given, so the selection means one thing" do
      # `task_index` is an index into the *filtered* tasks the rows were
      # built from, which is also what `@tasks_selected` indexes -- the
      # arrow keys and the draw loop have to agree about that number.
      rows = Burl::UI::TaskList.build([task(9, "N", 3, "only")])
      rows.last.task_index.should eq(0)
    end

    it "has no rows for no tasks" do
      Burl::UI::TaskList.build([] of Burl::Tasks::Task).should be_empty
    end
  end

  describe ".tag_of_token" do
    it "answers for a token the parser called a tag" do
      todo = Todotxt.parse_line("Call Mom @phone +family")
      Burl::UI::TaskList.tag_of_token(todo, "+family").try(&.label).should eq("+family")
      Burl::UI::TaskList.tag_of_token(todo, "@phone").try(&.label).should eq("@phone")
    end

    it "refuses a token that merely looks like one" do
      # Membership, not a leading sigil. This is what keeps `C++` out of
      # the project set and an email address out of the context set --
      # the parser already decided, and asking it again here is what
      # stops a second, worse answer existing.
      todo = Todotxt.parse_line("Learn C++ and mail a@b.com +real")
      todo.projects.should eq(["real"])
      Burl::UI::TaskList.tag_of_token(todo, "C++").should be_nil
      Burl::UI::TaskList.tag_of_token(todo, "a@b.com").should be_nil
      Burl::UI::TaskList.tag_of_token(todo, "+real").try(&.label).should eq("+real")
    end

    it "refuses a bare sigil and ordinary words" do
      todo = Todotxt.parse_line("nothing tagged here")
      Burl::UI::TaskList.tag_of_token(todo, "+").should be_nil
      Burl::UI::TaskList.tag_of_token(todo, "").should be_nil
      Burl::UI::TaskList.tag_of_token(todo, "nothing").should be_nil
    end

    it "keeps a trailing comma, because the token in the file has one" do
      # `@desk,` is a legal context: todo.txt's token is `\S+` and
      # matching is exact. The demo fixture contains exactly this, and a
      # UI that trimmed it would filter on a tag no task carries.
      todo = Todotxt.parse_line("Write it @desk, then rest")
      Burl::UI::TaskList.tag_of_token(todo, "@desk,").try(&.label).should eq("@desk,")
      Burl::UI::TaskList.tag_of_token(todo, "@desk").should be_nil
    end
  end

  describe ".step_filter" do
    it "cycles all -> each tag -> all, in both directions" do
      tags = Burl::UI::TaskList.tags([task(1, "One", 0, "x +a @b")])
      first = Burl::UI::TaskList.step_filter(nil, tags, 1)
      first.try(&.label).should eq("+a")
      second = Burl::UI::TaskList.step_filter(first, tags, 1)
      second.try(&.label).should eq("@b")
      # ...and wraps, because a cycling chip has no ends -- unlike the
      # list selection, which clamps.
      Burl::UI::TaskList.step_filter(second, tags, 1).should be_nil
      Burl::UI::TaskList.step_filter(nil, tags, -1).try(&.label).should eq("@b")
    end

    it "stays on `all` for a file with no tags" do
      empty = [] of Burl::UI::TaskList::Tag
      Burl::UI::TaskList.step_filter(nil, empty, 1).should be_nil
    end
  end

  describe ".surviving_filter" do
    it "drops a filter naming a tag the file no longer has" do
      # A note can be edited underneath an open panel -- by the user, or
      # by `burl-mcp` under ADR-0015 -- and a chip lit over an empty list
      # with nothing explaining why is the failure this prevents.
      tags = Burl::UI::TaskList.tags([task(1, "One", 0, "x +kept")])
      gone = Burl::UI::TaskList::Tag.new(Burl::UI::TaskList::Kind::Project, "gone")
      Burl::UI::TaskList.surviving_filter(gone, tags).should be_nil
      Burl::UI::TaskList.surviving_filter(tags.first, tags).should eq(tags.first)
      Burl::UI::TaskList.surviving_filter(nil, tags).should be_nil
    end
  end

  describe ".header and .empty_text" do
    it "counts what the list is showing" do
      Burl::UI::TaskList.header(0).should eq("TASKS - 0")
      Burl::UI::TaskList.header(12).should eq("TASKS - 12")
    end

    it "says which of the two empty situations this is" do
      # A file with no todo.txt notes has nothing to aggregate; a filter
      # that matches nothing is an answer about a tag that does exist.
      # Collapsing them would leave someone who pressed Tab once
      # concluding the panel was broken.
      Burl::UI::TaskList.empty_text(nil).should eq("no tasks")
      tag = Burl::UI::TaskList::Tag.new(Burl::UI::TaskList::Kind::Context, "errands")
      Burl::UI::TaskList.empty_text(tag).should eq("no tasks tagged @errands")
    end
  end

  describe ".context_header and .context_counts" do
    # #293's two strings, and the pair of decisions in them that a
    # render golden can photograph and cannot state.
    it "writes the CONTEXT column's heading with the column's own (n)" do
      # Not `#header`'s ` - `. That one titles a panel; this one sits
      # under `BACKLINKS (2)` and `ATTACHMENTS (2)`, which is the whole
      # reason there are two methods rather than one.
      Burl::UI::TaskList.context_header(7).should eq("TASKS (7)")
      Burl::UI::TaskList.header(7).should eq("TASKS - 7")
    end

    it "writes both counts, including a zero half" do
      Burl::UI::TaskList.context_counts(3, 4).should eq("3 open - 4 done")
      # The two ends of a checklist's life. Dropping the zero half would
      # make each of these a differently shaped row, for no gain in a
      # column with room for both numbers.
      Burl::UI::TaskList.context_counts(0, 4).should eq("0 open - 4 done")
      Burl::UI::TaskList.context_counts(4, 0).should eq("4 open - 0 done")
    end

    it "stays ASCII" do
      Burl::UI::TaskList.context_header(12).each_char { |c| c.ascii?.should be_true }
      Burl::UI::TaskList.context_counts(3, 4).each_char { |c| c.ascii?.should be_true }
    end
  end

  describe ".filter_label" do
    # #296's button, and the one decision in it a golden cannot state:
    # which of the two words goes on which state. The button is drawn
    # from this method, so getting the pair backwards would produce a
    # perfectly legible frame in which every label lied.
    it "names the verb, not the state" do
      # Showing them now, so the button offers to hide them.
      Burl::UI::TaskList.filter_label(false).should eq("Hide done")
      # Hiding them now, so the button offers them back.
      Burl::UI::TaskList.filter_label(true).should eq("Show done")
    end

    it "says done, the same word the count row two rows up says" do
      # Not "completed". The row above reads `3 open - 1 done`, and one
      # set of tasks with two names two rows apart is a column that
      # reads as being about two things.
      Burl::UI::TaskList.context_counts(3, 1).should contain("done")
      Burl::UI::TaskList.filter_label(false).should contain("done")
    end

    it "stays ASCII" do
      Burl::UI::TaskList.filter_label(true).each_char { |c| c.ascii?.should be_true }
      Burl::UI::TaskList.filter_label(false).each_char { |c| c.ascii?.should be_true }
    end
  end

  describe "ASCII only" do
    it "spells the separator without a middle dot" do
      # Still ASCII as a matter of style: `Fonts::CODEPOINTS` now bakes
      # a real `·`, so the constraint is narrower than the atlas --
      # structural-view separators stay ASCII even though the face
      # could draw the character (see the comment `footer.cr` and
      # `find.cr` both carry).
      Burl::UI::TaskList::SEPARATOR.each_char { |c| c.ascii?.should be_true }
      Burl::UI::TaskList::HINT.each_char { |c| c.ascii?.should be_true }
    end
  end
end
