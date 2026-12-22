require "./spec_helper"

# Lines a real file might contain, and the property is that every one of
# them survives `parse_line` -> `to_line` unchanged.
#
# Deliberately *not* hand-picked to pass. Most of it is other people's
# todo.txt: the format's own README examples (including the ones written
# to show what is *not* a priority or a done marker), `todo.sh` output,
# the key/value pairs topydo/simpletask/sleek write, and the whitespace
# that accumulates in a file a human has been editing in a text editor
# for two years. If burl ever reformats one of these on an unrelated
# edit, this is where it is meant to be caught.
TODOTXT_CORPUS = [
  # -- github.com/todotxt/todo.txt's own examples ---------------------
  "(A) Call Mom",
  "(A) Call Mom +Family +PeaceLoveAndHappiness @iphone @phone",
  "Really gotta call Mom (A) @phone @someday",
  "(b) Get back to the boss",
  "(B)->Submit TPS report",
  "2011-03-02 Document +TodoTxt task format",
  "(A) 2011-03-02 Call Mom",
  "(A) Call Mom 2011-03-02",
  "x 2011-03-03 Call Mom",
  "xylophone lesson",
  "X 2012-01-01 Make resolutions",
  "(A) x Find ticket prices",
  "x 2011-03-02 2011-03-01 Review Tim's pull request +TodoTxtTouch @github",
  "Learn how to add 2+2",
  "Email SoAndSo at soandso@example.com",

  # -- key/value extensions, only one of which burl models ------------
  "Turn off the oven due:2026-09-01",
  "x 2026-08-20 2026-08-01 Pay rent due:2026-08-01 +Home @errands",
  "Water the plants rec:1w due:2026-08-24",
  "Renew passport t:2026-09-01 due:2026-10-01 +Admin",
  "(C) 2026-08-01 Refactor +burl due:2026-08-30 t:2026-08-25 id:42 p:17",
  "Book flights due:tomorrow",
  "due:2026-09-01",
  "Read the spec overdue:not-a-key @reading",
  "Ship the release aWeirdKeyNobodyHasHeardOf:7 due:2026-08-30",

  # -- a completed priority, in both of the places tools put it -------
  "x 2026-08-22 (A) Email the list +burl",
  "x (A) 2026-08-22 Email the list +burl",
  "x 2026-08-22 2026-08-01 (B) Deep clean @home",
  "x 2026-08-22 2026-08-01 (B) Deep clean due:2026-08-21 @home",
  "x 2026-08-22 pri:A Email the list +burl",
  "x 2026-08-10 (a) lowercase is not a priority",

  # -- whitespace, which is not canonical in the wild ----------------
  "  an indented task",
  "\tanother indented task",
  "a task with a trailing space ",
  "a task with trailing whitespace   \t ",
  "  (A) 2026-08-01 indented and prioritised  ",
  "x\t2026-08-10\tTabs between the fields",
  "(A)  2026-08-01  Double  spaces  everywhere",
  "x   2026-08-10   2026-08-01   Wide   gaps",
  "",
  " ",
  "   \t  ",

  # -- degenerate, but a file can contain them ------------------------
  "x",
  "x ",
  "(A)",
  "(A) ",
  "x 2026-08-10",
  "x 2026-08-10 ",
  "2026-08-01",
  "2026-08-01 ",
  "x2026-08-10 no space after the marker",
  "(A)Call Mom",
  "(AB) Two letters is not a priority",
  "2026-8-1 not a real date shape",
  "2026-13-45 a date token that is not a date",
  "x 2026-08-10 2026-08-01 2026-07-30 was the original deadline",

  # -- the sentence is not ASCII and burl does not assume it is -------
  "Réserver le café @paris +voyage",
  "Buy 牛乳 @store",
  "Fix a C++ template bug +compiler @work",
  "Read https://todo.sr.ht/~ninjapanzer/burl/175 @reading",
  "+onlyaproject",
  "@onlyacontext",
  "Mixed +proj@ctx token",
  "Emoji in the body 🎉 +party",
]

describe Todotxt do
  it "parses a plain line as an open, unprioritised, untagged task" do
    line = Todotxt.parse_line("Buy milk")
    line.done.should be_false
    line.priority.should be_nil
    line.text.should eq("Buy milk")
    line.projects.should be_empty
    line.contexts.should be_empty
    line.completion_date.should be_nil
    line.creation_date.should be_nil
    line.due.should be_nil
  end

  it "parses a done line, keeping the completion and creation dates" do
    line = Todotxt.parse_line("x 2026-08-10 2026-08-01 Renew passport")
    line.done.should be_true
    line.text.should eq("Renew passport")
    line.completion_date.should eq("2026-08-10")
    line.creation_date.should eq("2026-08-01")
  end

  it "reads a done line's single date as the completion date" do
    line = Todotxt.parse_line("x 2026-08-10 Renew passport")
    line.completion_date.should eq("2026-08-10")
    line.creation_date.should be_nil
  end

  it "reads an open line's single date as the creation date" do
    line = Todotxt.parse_line("2026-08-01 Renew passport")
    line.completion_date.should be_nil
    line.creation_date.should eq("2026-08-01")
  end

  it "stops at two dates, leaving a third in the text" do
    line = Todotxt.parse_line("x 2026-08-10 2026-08-01 2026-07-30 was the deadline")
    line.completion_date.should eq("2026-08-10")
    line.creation_date.should eq("2026-08-01")
    line.text.should eq("2026-07-30 was the deadline")
  end

  it "only treats a leading 'x' followed by whitespace as the done marker" do
    Todotxt.parse_line("xylophone lesson").done.should be_false
    Todotxt.parse_line("xylophone lesson").text.should eq("xylophone lesson")
    # A bare "x" with nothing after it is a task named "x", not a task
    # marked done with no text.
    Todotxt.parse_line("x").done.should be_false
    Todotxt.parse_line("x").text.should eq("x")
    # ...and "x" mid-line is just a word.
    Todotxt.parse_line("Draw an x here").done.should be_false
  end

  it "parses a priority, and only an uppercase one" do
    line = Todotxt.parse_line("(A) Call Mom")
    line.priority.should eq('A')
    line.text.should eq("Call Mom")

    Todotxt.parse_line("(Z) Later").priority.should eq('Z')

    # Lowercase is not a priority per the format; eating it would silently
    # delete a real word from the task.
    lower = Todotxt.parse_line("(a) Call Mom")
    lower.priority.should be_nil
    lower.text.should eq("(a) Call Mom")
  end

  it "keeps the priority that precedes a creation date" do
    line = Todotxt.parse_line("(B) 2026-08-01 Water the plants")
    line.priority.should eq('B')
    line.done.should be_false
    line.creation_date.should eq("2026-08-01")
    line.text.should eq("Water the plants")
  end

  it "collects multiple projects and contexts, keeping them in the text" do
    line = Todotxt.parse_line(
      "x 2026-08-10 (A) Email +burl release notes to @paul and @list about +docs")
    line.done.should be_true
    line.priority.should eq('A')
    line.projects.should eq(["burl", "docs"])
    line.contexts.should eq(["paul", "list"])
    # Tokens stay in place: `text` is the sentence, `projects`/`contexts`
    # are an index into it, not a partition of it.
    line.text.should eq("Email +burl release notes to @paul and @list about +docs")
  end

  it "accepts a completed line's priority before the completion date too" do
    line = Todotxt.parse_line("x (A) 2026-08-10 Email release notes")
    line.done.should be_true
    line.priority.should eq('A')
    line.completion_date.should eq("2026-08-10")
    line.text.should eq("Email release notes")
  end

  it "deduplicates repeated tags, in first-appearance order" do
    line = Todotxt.parse_line("Tidy +home again +home @weekend @weekend")
    line.projects.should eq(["home"])
    line.contexts.should eq(["weekend"])
  end

  it "does not mistake an infix + or @ for a tag" do
    line = Todotxt.parse_line("Mail alice@example.com about C++")
    line.projects.should be_empty
    line.contexts.should be_empty
    line.text.should eq("Mail alice@example.com about C++")
  end

  it "handles empty and whitespace-only lines without raising" do
    blank = Todotxt.parse_line("")
    blank.done.should be_false
    blank.priority.should be_nil
    blank.text.should eq("")
    blank.projects.should be_empty
    blank.contexts.should be_empty

    spaces = Todotxt.parse_line("   \t  ")
    spaces.text.should eq("")
    spaces.done.should be_false
  end

  it "parses a whole body, dropping blank lines" do
    lines = Todotxt.parse(<<-TODO)
      (A) Ship the format column +burl

      x 2026-08-10 Read the todo.txt spec @research
      TODO
    lines.size.should eq(2)
    lines[0].priority.should eq('A')
    lines[0].projects.should eq(["burl"])
    lines[1].done.should be_true
    lines[1].contexts.should eq(["research"])
  end

  describe "due:" do
    it "reads the one key/value pair with a field of its own" do
      line = Todotxt.parse_line("Turn off the oven due:2026-09-01")
      line.due.should eq("2026-09-01")
      # An index into `text`, like the tags: the token stays where the
      # file put it.
      line.text.should eq("Turn off the oven due:2026-09-01")
    end

    it "takes the value verbatim rather than requiring a date" do
      Todotxt.parse_line("Book flights due:tomorrow").due.should eq("tomorrow")
    end

    it "needs a word boundary, so a word ending in 'due:' is not one" do
      Todotxt.parse_line("Read the spec overdue:soon").due.should be_nil
    end

    it "leaves every other key/value pair where the file put it" do
      line = Todotxt.parse_line("Water the plants rec:1w t:2026-08-20 due:2026-08-24")
      line.due.should eq("2026-08-24")
      line.text.should eq("Water the plants rec:1w t:2026-08-20 due:2026-08-24")
    end

    it "takes the first of a repeated key" do
      Todotxt.parse_line("Thing due:2026-01-01 due:2027-01-01").due.should eq("2026-01-01")
    end
  end

  describe ".parse_date" do
    it "turns a date field into a Time" do
      Todotxt.parse_date("2026-08-22").should eq(Time.utc(2026, 8, 22))
    end

    it "is nil for a value that is shaped like a date but is not one" do
      Todotxt.parse_date("2026-13-45").should be_nil
      Todotxt.parse_date("2026-02-30").should be_nil
    end

    it "is nil for a value that is not a date at all, and for nil" do
      Todotxt.parse_date("tomorrow").should be_nil
      Todotxt.parse_date("2026-8-1").should be_nil
      Todotxt.parse_date(nil).should be_nil
    end
  end

  describe "#to_line" do
    # The whole reason this module has a writer at all. See the corpus
    # above for what "real-world" is standing in for.
    it "round-trips every line of the corpus byte-identically" do
      TODOTXT_CORPUS.each do |source|
        Todotxt.parse_line(source).to_line.should eq(source)
      end
    end

    it "round-trips the corpus a second time, so the writer is a fixpoint" do
      TODOTXT_CORPUS.each do |source|
        once = Todotxt.parse_line(source).to_line
        Todotxt.parse_line(once).to_line.should eq(once)
      end
    end

    it "puts a completed line's priority back where the file had it" do
      # The two spellings mean the same task and must not converge: a
      # writer that normalised them would rewrite half of anyone's file
      # the first time burl touched the other half.
      Todotxt.parse_line("x 2026-08-22 (A) Email the list").to_line
        .should eq("x 2026-08-22 (A) Email the list")
      Todotxt.parse_line("x (A) 2026-08-22 Email the list").to_line
        .should eq("x (A) 2026-08-22 Email the list")
    end

    it "writes a hand-built line in the format's canonical spelling" do
      line = Todotxt::TodoLine.new(
        done: false,
        priority: 'A',
        completion_date: nil,
        creation_date: "2026-08-01",
        due: nil,
        text: "Call Mom +Family",
        projects: ["Family"],
        contexts: [] of String,
      )
      line.to_line.should eq("(A) 2026-08-01 Call Mom +Family")
    end

    it "does not trail a space when there is no text to separate" do
      line = Todotxt::TodoLine.new(
        done: true,
        priority: nil,
        completion_date: "2026-08-22",
        creation_date: nil,
        due: nil,
        text: "",
        projects: [] of String,
        contexts: [] of String,
      )
      line.to_line.should eq("x 2026-08-22")
    end

    it "puts a completed line's priority wherever the record says" do
      # Both spellings are writable, which is the whole point of
      # `Layout#priority_at` -- #176's `#toggled` picks between
      # them (see the `describe` below) and this is the writer underneath
      # it, asked for each in turn.
      open = Todotxt.parse_line("(A) 2026-08-01 Call Mom +Family")
      open.copy_with(done: true, completion_date: "2026-08-23").to_line
        .should eq("x (A) 2026-08-23 2026-08-01 Call Mom +Family")
      open.copy_with(done: true, completion_date: "2026-08-23",
        layout: open.layout.copy_with(priority_at: Todotxt::Placement::AfterDates)).to_line
        .should eq("x 2026-08-23 2026-08-01 (A) Call Mom +Family")
    end

    it "refuses to write a completion date onto a line that is not done" do
      # Un-completing clears both; a stray completion date on an open
      # line would read back as that line's *creation* date, which is a
      # silent corruption rather than a formatting difference.
      line = Todotxt.parse_line("x 2026-08-22 2026-08-01 Call Mom")
      line.copy_with(done: false).to_line.should eq("2026-08-01 Call Mom")
    end

    it "separates a prefix token from text an edit gave it" do
      # Found by running the corpus through #178's edit path, not by
      # reading `#to_line`: `"x 2026-08-10"` parses with an *empty*
      # `after_creation_date` (LEADING_DATE's `\z` arm), so giving it a
      # body glued the two together and `"x 2026-08-10due:2026-09-01"`
      # read back as a task about a word.
      Todotxt.parse_line("x 2026-08-10").with_due("2026-09-01").to_line
        .should eq("x 2026-08-10 due:2026-09-01")
      Todotxt.parse_line("2026-08-01").with_project("burl").to_line
        .should eq("2026-08-01 +burl")
      # And still no trailing space when the edit leaves no text at all.
      Todotxt.parse_line("x 2026-08-10 due:2026-09-01").with_due(nil).to_line
        .should eq("x 2026-08-10")
    end

    it "preserves the whitespace a file happened to have" do
      Todotxt.parse_line("  (A)\t2026-08-01   Wide  gaps  ").to_line
        .should eq("  (A)\t2026-08-01   Wide  gaps  ")
    end
  end

  # Ticket #178's half of the writer: the four setters the CONTEXT
  # column's TODO section drives, and the one property that makes them
  # safe to point at somebody's file.
  describe "the edit path" do
    describe "#with_priority" do
      it "sets, replaces and clears" do
        line = Todotxt.parse_line("Call Mom @phone")
        line.with_priority('A').to_line.should eq("(A) Call Mom @phone")
        line.with_priority('A').with_priority('B').to_line.should eq("(B) Call Mom @phone")
        line.with_priority('A').with_priority(nil).to_line.should eq("Call Mom @phone")
      end

      it "upcases, because the format says '(a)' is not a priority" do
        # Writing it through unchanged would produce a line that reads
        # back with no priority and "(a)" glued to the front of its text.
        line = Todotxt.parse_line("Call Mom").with_priority('a')
        line.to_line.should eq("(A) Call Mom")
        Todotxt.parse_line(line.to_line).priority.should eq('A')
      end

      it "keeps a completed line's priority where the file had it" do
        Todotxt.parse_line("x 2026-08-22 (A) Email the list")
          .with_priority('C').to_line.should eq("x 2026-08-22 (C) Email the list")
      end
    end

    describe "#with_due" do
      it "appends at the end of the sentence when there is none" do
        Todotxt.parse_line("(A) Call Mom @phone +family")
          .with_due("2026-09-01").to_line
          .should eq("(A) Call Mom @phone +family due:2026-09-01")
      end

      it "replaces in place, leaving the tokens around it where they were" do
        # The whole reason `due` is an index into `text` rather than a
        # lifted-out field: a writer that re-emitted it would have to
        # decide where, and here the file already decided -- between
        # `rec:` and `t:`.
        Todotxt.parse_line("Water rec:1w due:2026-08-24 t:2026-08-20")
          .with_due("2026-09-09").to_line
          .should eq("Water rec:1w due:2026-09-09 t:2026-08-20")
      end

      it "removes the token and its separator, never leaving a double space" do
        Todotxt.parse_line("Water rec:1w due:2026-08-24 t:2026-08-20")
          .with_due(nil).to_line
          .should eq("Water rec:1w t:2026-08-20")
      end

      it "removes a token that opened the line without orphaning its space" do
        Todotxt.parse_line("due:tomorrow Call Mom")
          .with_due(nil).to_line.should eq("Call Mom")
      end

      it "writes the value verbatim rather than requiring a date" do
        # `due:tomorrow` is in files people keep, and the reader already
        # reads it; a setter that took only a Time could not say it.
        line = Todotxt.parse_line("Book flights").with_due("tomorrow")
        line.due.should eq("tomorrow")
        line.to_line.should eq("Book flights due:tomorrow")
      end

      it "lands before the whitespace the line ended with" do
        Todotxt.parse_line("  x 2026-08-01\t2026-07-01 Buy milk  ")
          .with_due("2026-12-25").to_line
          .should eq("  x 2026-08-01\t2026-07-01 Buy milk due:2026-12-25  ")
      end
    end

    describe "#with_project / #with_context" do
      it "replaces the first tag in place" do
        line = Todotxt.parse_line("(A) Call Mom @phone +family")
        line.with_project("burl").to_line.should eq("(A) Call Mom @phone +burl")
        line.with_context("desk").to_line.should eq("(A) Call Mom @desk +family")
      end

      it "appends when the line has none" do
        Todotxt.parse_line("Call Mom").with_project("family").to_line
          .should eq("Call Mom +family")
        Todotxt.parse_line("").with_project("family").to_line
          .should eq("+family")
      end

      it "removes with nil" do
        line = Todotxt.parse_line("(A) Call Mom @phone +family")
        line.with_project(nil).to_line.should eq("(A) Call Mom @phone")
        line.with_context(nil).to_line.should eq("(A) Call Mom +family")
      end

      it "leaves a second tag of the same kind alone" do
        # The control behind this names one tag; a setter that dropped
        # the others would be losing text the user can see.
        Todotxt.parse_line("Ship it +burl +docs")
          .with_project("ui").to_line.should eq("Ship it +ui +docs")
        Todotxt.parse_line("Ship it +burl +docs")
          .with_project(nil).to_line.should eq("Ship it +docs")
      end
    end

    # Ticket #183: the set edits, which act on a *named* tag wherever it
    # sits rather than on whichever token of a kind comes first.
    describe "#with_project_added / #with_project_removed" do
      it "adds at the end of the sentence, leaving every existing tag put" do
        Todotxt.parse_line("(A) Call Mom @phone +family")
          .with_project_added("urgent").to_line
          .should eq("(A) Call Mom @phone +family +urgent")
        Todotxt.parse_line("(A) Call Mom @phone +family")
          .with_context_added("home").to_line
          .should eq("(A) Call Mom @phone +family @home")
      end

      it "adds to a line that has no tags at all, and to one with no text" do
        Todotxt.parse_line("Call Mom").with_project_added("family")
          .to_line.should eq("Call Mom +family")
        Todotxt.parse_line("").with_project_added("family")
          .to_line.should eq("+family")
      end

      it "is a no-op for a tag the line already carries" do
        # Load-bearing rather than tidy: the control reads its own state
        # back every frame, and an add that rewrote the line
        # unconditionally would retype the user's task at frame rate.
        line = Todotxt.parse_line("Ship it +burl +docs")
        line.with_project_added("burl").should eq(line)
        line.with_project_added("burl").to_line.should eq("Ship it +burl +docs")
      end

      it "is a no-op for a blank name" do
        line = Todotxt.parse_line("Ship it +burl")
        line.with_project_added("").should eq(line)
        line.with_context_added("  ").should eq(line)
      end

      it "removes the tag it was pointed at, not the first one" do
        # The whole difference from `#with_project(nil)`, which takes
        # whichever project comes first regardless of which chip the user
        # clicked.
        line = Todotxt.parse_line("Ship it +burl +docs")
        line.with_project_removed("docs").to_line.should eq("Ship it +burl")
        line.with_project(nil).to_line.should eq("Ship it +docs")
      end

      it "takes the separator with the token, from either end" do
        # `.rewrite_token`'s rule, which is why this does not go through
        # `#with_text` at the call site: a line left with a double space
        # is burl reformatting somebody's file.
        Todotxt.parse_line("Call +family Mom").with_project_removed("family")
          .to_line.should eq("Call Mom")
        Todotxt.parse_line("+family Call Mom").with_project_removed("family")
          .to_line.should eq("Call Mom")
        Todotxt.parse_line("Call Mom +family").with_project_removed("family")
          .to_line.should eq("Call Mom")
      end

      it "removes every occurrence, because the readers deduplicate" do
        # `Todotxt.tags` returns one `burl` for this line, so every reader
        # in burl believes it carries two projects. A removal that took
        # one token out would redraw the chip the user just clicked and
        # would have silently eaten a word of the sentence.
        line = Todotxt.parse_line("Ship it +burl +docs +burl")
        line.projects.should eq(["burl", "docs"])
        line.with_project_removed("burl").to_line.should eq("Ship it +docs")
      end

      it "is a no-op for a tag the line does not carry" do
        line = Todotxt.parse_line("Ship it +burl")
        line.with_project_removed("docs").should eq(line)
        line.with_context_removed("burl").should eq(line)
      end

      it "keeps text and its indices in step across a set edit" do
        line = Todotxt.parse_line("(A) Call Mom @phone +family")
          .with_project_added("urgent").with_context_added("home")
          .with_project_removed("family")
        reparsed = Todotxt.parse_line(line.to_line)
        line.projects.should eq(reparsed.projects)
        line.contexts.should eq(reparsed.contexts)
        line.projects.should eq(["urgent"])
        line.contexts.should eq(["phone", "home"])
      end

      it "leaves the rest of the line alone -- prefix, dates and due:" do
        # The tags are indices into the sentence, so the risk is the
        # sentence, not the record. A completed, dated, prioritised line
        # with a `due:` in the middle of it is where a set edit could do
        # the most damage and must do none.
        source = "x 2026-08-10 2026-08-01 (A) Ship it due:2026-09-01 +burl"
        line = Todotxt.parse_line(source)
        added = line.with_project_added("docs")
        added.to_line.should eq(
          "x 2026-08-10 2026-08-01 (A) Ship it due:2026-09-01 +burl +docs")
        added.due.should eq("2026-09-01")
        added.completion_date.should eq("2026-08-10")
        added.creation_date.should eq("2026-08-01")
        added.priority.should eq('A')
        added.with_project_removed("docs").to_line.should eq(source)
      end

      it "leaves every line of the corpus round-tripping after a no-op set edit" do
        # The same contract `#with_priority` and the rest are held to one
        # example up, extended to the pair that can touch any token on the
        # line rather than only the first.
        TODOTXT_CORPUS.each do |source|
          line = Todotxt.parse_line(source)
          line.projects.each do |tag|
            line.with_project_added(tag).to_line.should eq(source)
          end
          line.contexts.each do |tag|
            line.with_context_added(tag).to_line.should eq(source)
          end
          line.with_project_removed("no-such-project").to_line.should eq(source)
          line.with_context_removed("no-such-context").to_line.should eq(source)
        end
      end

      it "leaves every corpus line unchanged by an add and its own removal" do
        # Add a tag nothing in the corpus carries, then take it off again:
        # the line has to come back byte-identical, which is the property
        # a chip that can be clicked twice depends on.
        TODOTXT_CORPUS.each do |source|
          line = Todotxt.parse_line(source)
          line.with_project_added("scratch").with_project_removed("scratch")
            .to_line.should eq(source)
          line.with_context_added("scratch").with_context_removed("scratch")
            .to_line.should eq(source)
        end
      end
    end

    it "keeps text and its three indices in step" do
      # The property the whole edit path rests on: a record whose `text`
      # said one thing and whose `projects` said another would make every
      # reader downstream wrong, and there is no parse step between an
      # edit and the next draw.
      line = Todotxt.parse_line("(A) Call Mom @phone +family")
        .with_due("2026-09-01").with_project("burl").with_context("desk")
      reparsed = Todotxt.parse_line(line.to_line)
      line.due.should eq(reparsed.due)
      line.projects.should eq(reparsed.projects)
      line.contexts.should eq(reparsed.contexts)
      line.projects.should eq(["burl"])
      line.contexts.should eq(["desk"])
      line.due.should eq("2026-09-01")
    end

    it "leaves every line of the corpus round-tripping after a no-op edit" do
      # A setter handed the value the line already has must not reformat
      # it -- that is `#to_line`'s contract reaching one level up, and it
      # is what makes the CONTEXT column safe to leave open on somebody
      # else's file.
      TODOTXT_CORPUS.each do |source|
        line = Todotxt.parse_line(source)
        line.with_priority(line.priority).to_line.should eq(source)
        line.with_due(line.due).to_line.should eq(source)
        line.with_project(line.projects.first?).to_line.should eq(source)
        line.with_context(line.contexts.first?).to_line.should eq(source)
      end
    end
  end
end

# The open -> done transition, which is not the same operation as the
# round trip and had a real bug (found driving `burl_task_complete`
# against a live database while verifying #181).
#
# `#to_line` writes the priority before the dates when
# `layout.priority_at` is `Leading`, and that is the *correct*
# recorded layout for an open `(A) Call Mom` -- the priority really did
# come first. Flip `done` with `copy_with` alone and the writer
# faithfully emits `x (A) 2026-08-23 Call Mom`, which the format does
# not allow: the completion date has to sit directly after the `x`.
#
# It is invisible from inside burl, which is the whole reason these
# examples are here. `.parse_line` accepts a done line's priority in
# either position, so burl reads its own malformed output back
# perfectly and every round-trip example still passes.
describe "Todotxt::TodoLine#completed / #reopened" do
  it "puts the completion date directly after the marker, not after the priority" do
    line = Todotxt.parse_line("(A) Call Mom @Phone +Family")
    done = line.completed("2026-08-23")

    done.to_line.should eq("x 2026-08-23 (A) Call Mom @Phone +Family")
    # The bug this pins. Left alone, `copy_with` produces this instead.
    done.to_line.should_not eq("x (A) 2026-08-23 Call Mom @Phone +Family")
  end

  it "is what another tool reads back as a completed task" do
    # The failure was never that burl could not read it -- it can. It is
    # that a reader looking for a date directly after the `x` finds
    # `(A)`, takes the rest as task text, and loses the date in silence.
    # So this asserts the shape a *stricter* reader sees.
    done = Todotxt.parse_line("(A) Call Mom").completed("2026-08-23")
    done.to_line.should start_with("x 2026-08-23 ")
  end

  it "leaves a line with no priority alone beyond the marker and date" do
    done = Todotxt.parse_line("Buy milk @Shop").completed("2026-08-23")
    done.to_line.should eq("x 2026-08-23 Buy milk @Shop")
  end

  it "keeps a creation date in its slot behind the completion date" do
    done = Todotxt.parse_line("(B) 2026-08-01 Ship burl").completed("2026-08-23")
    done.to_line.should eq("x 2026-08-23 2026-08-01 (B) Ship burl")
  end

  it "does not restamp a task that is already done" do
    done = Todotxt.parse_line("x 2026-08-01 Buy milk")
    done.completed("2026-08-23").should eq(done)
  end

  it "returns the original line when a completion is reopened" do
    original = "(A) Call Mom @Phone +Family"
    Todotxt.parse_line(original).completed("2026-08-23").reopened
      .to_line.should eq(original)
  end

  it "clears the marker and the completion date together" do
    # Separately would be a silent corruption rather than a formatting
    # difference: the format is positional, so a completion date left on
    # a line with no `x ` reads back as the line's *creation* date.
    reopened = Todotxt.parse_line("x 2026-08-23 (A) Call Mom").reopened
    reopened.done.should be_false
    reopened.completion_date.should be_nil
    Todotxt.parse_line(reopened.to_line).creation_date.should be_nil
  end

  it "does not touch a line that is already open" do
    open = Todotxt.parse_line("(A) Call Mom")
    open.reopened.should eq(open)
  end

  it "still round-trips a non-conforming done line somebody else wrote" do
    # The other half of the split, and the reason this could not be
    # fixed by reordering inside `#to_line`. A file that genuinely
    # contains the malformed shape must come back byte-identical --
    # preserving input is not the same obligation as emitting output.
    original = "x (A) 2026-08-23 Call Mom"
    Todotxt.parse_line(original).to_line.should eq(original)
  end

  # --- the same failure, pointed the other way (#176) -----------------
  #
  # `#reopened` had the mirror of the bug above, and it survived for the
  # mirror of the reason. Read the examples as a pair with the ones over
  # this comment: both are a transition emitting a line burl can read
  # back and nobody else can use, and both are invisible to a
  # `to_line == original` check.

  it "keeps a priority when reopening a line that also has a creation date" do
    # The bug this pins. The placement was reset to leading only when
    # there was no creation date left, on the reasoning that a priority
    # with a date to follow could stay where it was. There is no such
    # slot on an open line: the writer emitted
    # `2026-08-01 (B) Deep clean`, and `.parse_line` reads that back as a
    # task with **no priority** whose text begins "(B)".
    reopened = Todotxt.parse_line("x 2026-08-22 2026-08-01 (B) Deep clean @home").reopened
    reopened.to_line.should eq("(B) 2026-08-01 Deep clean @home")

    # The assertion that actually catches it. `#to_line` of the reparsed
    # record equalled the string either way -- because the record
    # genuinely *had* become a task called "(B) Deep clean" -- so only a
    # question about the field can tell the two apart.
    back = Todotxt.parse_line(reopened.to_line)
    back.priority.should eq('B')
    back.text.should eq("Deep clean @home")
    back.creation_date.should eq("2026-08-01")
  end

  it "returns every open line in the corpus byte-identically" do
    # The property #176's checkbox leans on, and the one that says
    # clearing the flag unconditionally gives nothing up: ticking a box
    # and un-ticking it leaves the line exactly as it was, whitespace,
    # priority position and unknown key/value pairs included.
    open = TODOTXT_CORPUS.reject { |line| Todotxt.parse_line(line).done }
    open.size.should be > 20
    open.each do |line|
      done = Todotxt.parse_line(line).completed("2026-08-23")
      Todotxt.parse_line(done.to_line).reopened.to_line.should eq(line)
    end
  end

  it "keeps every field of every done line in the corpus across a reopen" do
    # The trip from the other end. A *field* property rather than a byte
    # one, because the completion date is deliberately forgotten -- and
    # because asserting bytes here is what would have hidden the
    # priority loss above.
    done = TODOTXT_CORPUS.select { |line| Todotxt.parse_line(line).done }
    done.size.should be > 5
    done.each do |line|
      was = Todotxt.parse_line(line)
      back = Todotxt.parse_line(was.reopened.to_line)
      back.done.should be_false
      back.priority.should eq(was.priority)
      back.creation_date.should eq(was.creation_date)
      # `text` survives intact except for a `pri:` token, which
      # `#reopened` takes out on purpose (#281): the priority moves
      # back to the leading slot the format keeps for an open task, and
      # leaving the pair behind would put it on the line twice. The
      # condition is on the recorded placement rather than on "does the
      # text contain `pri:`", because a line can carry a `pri:` pair
      # that is not where its priority lives.
      expected = if was.layout.priority_at.key_value?
                   Todotxt.remove_matching(was.text, Todotxt::PRI_KEY)
                 else
                   was.text
                 end
      back.text.should eq(expected)
    end
  end

  it "writes lines that read back as the records that wrote them" do
    # `#to_line` promises a round trip for a *parsed* line; a transitioned
    # one is constructed, so the promise is re-checked rather than
    # inherited, over the whole corpus and in both directions.
    TODOTXT_CORPUS.each do |line|
      parsed = Todotxt.parse_line(line)
      {parsed.completed("2026-08-23").to_line, parsed.reopened.to_line}.each do |written|
        Todotxt.parse_line(written).to_line.should eq(written)
      end
    end
  end

  it "keeps a removed token's whitespace on the record, but a file cannot" do
    # Recorded rather than left to be discovered, because the two halves
    # disagree and `App#toggle_todo!` takes the second path.
    #
    # `Layout` stores each gap against the token it *followed*, and
    # `#reopened` clears fields rather than layout, so the record still
    # knows the marker was followed by a tab and re-completing the same
    # record puts it back.
    line = Todotxt.parse_line("x\t2026-08-10\tTabs between the fields")
    reopened = line.reopened
    reopened.to_line.should eq("Tabs between the fields")
    reopened.completed("2026-08-23").to_line
      .should eq("x\t2026-08-23\tTabs between the fields")

    # Through a *file* it cannot: the intermediate line has neither
    # token, so there is nothing for those gaps to follow. `#toggle_todo!`
    # re-parses the buffer each time, so a task ticked, un-ticked and
    # ticked again comes back canonically spelled -- which is the right
    # trade, since the promise that matters is about a line burl did not
    # change, and that one is untouched.
    Todotxt.parse_line(reopened.to_line).completed("2026-08-23").to_line
      .should eq("x 2026-08-23 Tabs between the fields")
  end
end

# The specification's `key:value` pairs, read as a set rather than as
# one key with a name (ticket #281).
#
# Before this the module modelled `due:` alone and left `t:`, `rec:`,
# `id:` and `pri:` as opaque text. That is defensible for an
# application and wrong for a library that calls itself a todo.txt
# parser: "Additional File Format Definitions" is a section of the
# format, not an extension to it.
describe "Todotxt::TodoLine#pairs" do
  it "reads every pair on the line, in first-appearance order" do
    line = Todotxt.parse_line(
      "(C) 2026-08-01 Refactor +burl due:2026-08-30 t:2026-08-25 id:42 p:17")
    line.pairs.keys.should eq(["due", "t", "id", "p"])
    line.pairs.values.should eq(["2026-08-30", "2026-08-25", "42", "17"])
  end

  it "reports one value per key, the first, as the tag index reports one project" do
    # The spec says nothing about a repeated key, so this is the
    # library's choice rather than conformance: one value per key, the
    # way `+home +home` is one project. The first, because `due` is the
    # first `due:` and `#with_pair` rewrites the first, so reading and
    # writing see the same token. The line keeps both; only the index
    # collapses them.
    line = Todotxt.parse_line("Sync +home +home id:1 id:2")
    line.projects.should eq(["home"])
    line.pairs.should eq({"id" => "1"})
    line.pairs["nope"]?.should be_nil
    line.to_line.should eq("Sync +home +home id:1 id:2")
  end

  it "requires exactly one colon, as the format does" do
    # `due:a:b` is not a pair with a colon in its value; it is not a
    # pair. The old `(\S+)` lexer read it as a due date of "a:b", which
    # is a value no other tool would agree the line contained.
    line = Todotxt.parse_line("Ship it due:a:b")
    line.due.should be_nil
    line.pairs.should be_empty
    # And the sentence is untouched either way -- a pair is an index
    # into `text`, so a token this does not recognise is still text.
    line.to_line.should eq("Ship it due:a:b")
  end

  it "does not read a pair out of the middle of a word" do
    # Same word-start anchor the tags use. `overdue:soon` is a pair with
    # the key `overdue`, and emphatically not a `due` of `soon`.
    line = Todotxt.parse_line("Read the spec overdue:soon @reading")
    line.due.should be_nil
    line.pairs.keys.should eq(["overdue"])
  end

  it "sets, replaces and removes a pair without moving anybody's token" do
    line = Todotxt.parse_line("Pay rent due:2026-08-01 +Home @errands")
    # In place, because the file already decided where the token goes.
    line.with_pair("due", "2026-09-01").to_line
      .should eq("Pay rent due:2026-09-01 +Home @errands")
    # Appended when the line has no such key, which is where the format
    # says pairs go.
    line.with_pair("rec", "1m").to_line
      .should eq("Pay rent due:2026-08-01 +Home @errands rec:1m")
    # Removed with its separator, never leaving a double space behind.
    line.with_pair("due", nil).to_line.should eq("Pay rent +Home @errands")
  end

  it "removes every pair with a key, and leaves a key it writes single" do
    line = Todotxt.parse_line("Sync id:1 and id:2 now")
    line.with_pair("id", nil).to_line.should eq("Sync and now")
    # Idempotent, so a control that reads its own state back every frame
    # cannot retype the user's task.
    line.with_pair("nope", nil).should eq(line)
    # A write replaces the first in place and takes the later one out,
    # so the line says what the index reads back from it.
    written = line.with_pair("id", "3")
    written.to_line.should eq("Sync id:3 and now")
    written.pairs.should eq({"id" => "3"})
  end

  it "refuses a key or value the format cannot express" do
    # Rather than writing a token `.parse_line` would not read back,
    # which would leave the record reporting a pair its own line does
    # not contain.
    line = Todotxt.parse_line("Ship it")
    expect_raises(ArgumentError, /no whitespace and no colon/) do
      line.with_pair("due", "a:b")
    end
    expect_raises(ArgumentError, /no whitespace and no colon/) do
      line.with_pair("a key", "1")
    end
    expect_raises(ArgumentError, /non-empty/) do
      line.with_pair("", "1")
    end
  end
end

# `pri:A`, which `todo.sh` -- the reference implementation -- writes
# when it completes a prioritised task (ticket #281).
#
# The line was in the corpus and round-tripped perfectly the whole time,
# because nothing read it: `priority` was nil and the task's text began
# "pri:A". A file burl could not sort, filter or display correctly, and
# no test could see it, because every test asked about bytes.
describe "Todotxt::Placement::KeyValue" do
  it "reads todo.sh's completed priority as a priority" do
    line = Todotxt.parse_line("x 2026-08-22 pri:A Email the list +burl")
    line.priority.should eq('A')
    line.layout.priority_at.should eq(Todotxt::Placement::KeyValue)
    # The token stays in the sentence, which is what makes the round
    # trip survive: `#to_line` writes no `(A)` for this placement.
    line.text.should eq("pri:A Email the list +burl")
    line.to_line.should eq("x 2026-08-22 pri:A Email the list +burl")
  end

  it "does not mistake a pri: pair that is not a priority" do
    # One uppercase letter is what a priority *is*; `pri:urgent` is an
    # ordinary pair and stays one.
    line = Todotxt.parse_line("x 2026-08-22 pri:urgent Email the list")
    line.priority.should be_nil
    line.pairs["pri"]?.should eq("urgent")
  end

  it "reads pri: only on a done line" do
    # `todo.sh` writes it on completion and nowhere else, and an open
    # task's priority has a slot of its own. Reading it here would be
    # this parser inventing a spelling no tool produces.
    line = Todotxt.parse_line("pri:A Email the list")
    line.priority.should be_nil
    line.layout.priority_at.should eq(Todotxt::Placement::Leading)
  end

  it "writes todo.sh's spelling when a caller asks for it" do
    line = Todotxt.parse_line("(A) Call Mom @Phone")
    line.completed("2026-08-23", Todotxt::Placement::KeyValue).to_line
      .should eq("x 2026-08-23 Call Mom @Phone pri:A")
    # And the default is unchanged, so #281 widens rather than switches.
    line.completed("2026-08-23").to_line
      .should eq("x 2026-08-23 (A) Call Mom @Phone")
  end

  it "refuses to write a leading priority onto a completed line" do
    # The format has no slot there once a completion date exists, and a
    # reader looking for a date directly after the `x` would swallow
    # `(A) 2026-08-23` as task text.
    line = Todotxt.parse_line("(A) Call Mom")
    expect_raises(ArgumentError, /no leading priority slot/) do
      line.completed("2026-08-23", Todotxt::Placement::Leading)
    end
  end

  it "moves the priority back to the leading slot on reopen" do
    # The mirror of the write above: an open task's priority belongs in
    # front, so the pair comes out rather than staying as a second copy.
    reopened = Todotxt.parse_line("x 2026-08-22 pri:A Email the list +burl").reopened
    reopened.priority.should eq('A')
    reopened.to_line.should eq("(A) Email the list +burl")
    # And it reads back as the same task, which is the assertion that
    # would have caught the loss this whole placement exists to stop.
    Todotxt.parse_line(reopened.to_line).priority.should eq('A')
  end

  it "keeps the record and its text agreeing when the priority changes" do
    # Setting the field alone would not appear in the line at all, since
    # `#to_line` writes no `(A)` for this placement.
    line = Todotxt.parse_line("x 2026-08-22 pri:A Email the list")
    line.with_priority('B').to_line.should eq("x 2026-08-22 pri:B Email the list")
    line.with_priority('B').priority.should eq('B')
  end

  it "steps down to a writable placement if the pri: token is taken out" do
    # A `KeyValue` placement is a claim that `text` carries the token.
    # An edit that removes it must not leave a record whose `priority`
    # is 'A' and whose `#to_line` writes no priority anywhere.
    line = Todotxt.parse_line("x 2026-08-22 pri:A Email the list")
    stripped = line.with_pair("pri", nil)
    stripped.priority.should eq('A')
    stripped.layout.priority_at.should eq(Todotxt::Placement::AfterDates)
    stripped.to_line.should eq("x 2026-08-22 (A) Email the list")
  end

  it "round-trips a completion written in either spelling" do
    # `#to_line` promises a round trip for a parsed line; both
    # transitions produce constructed ones, so the promise is rechecked
    # over the corpus rather than inherited.
    TODOTXT_CORPUS.each do |source|
      parsed = Todotxt.parse_line(source)
      next if parsed.done
      [Todotxt::Placement::AfterDates, Todotxt::Placement::KeyValue].each do |at|
        written = parsed.completed("2026-08-23", at).to_line
        Todotxt.parse_line(written).to_line.should eq(written)
        Todotxt.parse_line(written).priority.should eq(parsed.priority)
      end
    end
  end
end

# A URI is not a `key:value` pair (ticket #302).
#
# By the letter of the format it is one: `https://example.com` is
# `https` and `//example.com`, both halves non-empty, neither carrying a
# colon or whitespace, exactly one colon between. Nobody writing a URL
# in the middle of a task means it as metadata, so the default reading
# does not report it and `Todotxt::Reading.strict` is how a caller asks
# for the letter.
#
# The bytes never move, which is what makes this a safe place to
# deviate: every example below asserts the round trip alongside the
# index, because a reader that disagrees with this rule still sees the
# identical line.
describe "Todotxt::Reading" do
  it "does not read a URI's authority as a pair" do
    # Scheme-agnostic on purpose: the rule is the `//` that opens a URI
    # authority, not a list of schemes this shard would then have to
    # maintain an opinion about. `file:///` -- three slashes, an empty
    # authority -- is the case that prompted the ticket.
    [
      "Open file:///var/log/syslog now",
      "Open file:///",
      "Open file://host/share/x",
      "Weird https:///triple",
      "Bare scheme http:// alone",
      "Ship it ftp://files.example.com/a",
      "Read https://example.com about it",
    ].each do |source|
      line = Todotxt.parse_line(source)
      line.pairs.should be_empty
      line.due.should be_nil
      # The token is still in the sentence; only the index stopped
      # claiming it was metadata.
      line.to_line.should eq(source)
    end
  end

  it "keeps a scheme with no authority as an ordinary pair" do
    # `mailto:` and `tel:` are deliberate rather than an oversight: they
    # carry no `//`, and the rule is about the authority component and
    # not about "things that look like links". A single slash is not the
    # marker either.
    Todotxt.parse_line("Mail mailto:paul@example.com").pairs
      .should eq({"mailto" => "paul@example.com"})
    Todotxt.parse_line("Call tel:+15551234").pairs
      .should eq({"tel" => "+15551234"})
    Todotxt.parse_line("Fix path key:/single/slash").pairs
      .should eq({"key" => "/single/slash"})
    # And the keys with semantics are untouched, which is the blast
    # radius this rule is claiming for itself: one token shape.
    line = Todotxt.parse_line("Due soon due:2026-09-01 rec:1m id:7")
    line.due.should eq("2026-09-01")
    line.pairs.keys.should eq(["due", "rec", "id"])
    # `a//b` has no colon and was never a pair under any reading.
    Todotxt.parse_line("Not a url a//b").pairs.should be_empty
  end

  it "is not the first value of a key it drops" do
    # A dropped token is not that key's value at all, so the next one is
    # the first -- rather than the URI winning the "first value per key"
    # race and then being thrown away.
    Todotxt.parse_line("Mirror due://a due:2026-09-01").due
      .should eq("2026-09-01")
  end

  it "reads a URI as a pair when a caller asks for the format's letter" do
    # The opt-out is an argument at the call site, never a setting that
    # travels with a file: a line must not mean one thing on the machine
    # that wrote it and another on the machine that read it.
    strict = Todotxt::Reading.strict
    Todotxt.parse_line("Read https://example.com about it", strict).pairs
      .should eq({"https" => "//example.com"})
    Todotxt.parse_line("Open file:///", strict).pairs
      .should eq({"file" => "///"})
    Todotxt.parse_line("Bare scheme http:// alone", strict).pairs
      .should eq({"http" => "//"})
    # `3://4` is the honest false positive, recorded in CONFORMANCE.md:
    # the default drops a token that is scheme-shaped by RFC 3986 and
    # that nobody writes.
    Todotxt.parse_line("Odd 3://4").pairs.should be_empty
    Todotxt.parse_line("Odd 3://4", strict).pairs.should eq({"3" => "//4"})
    # `Todotxt.parse` takes it too, so a caller reading a whole file
    # does not have to open one line at a time to get the letter.
    Todotxt.parse("Read https://example.com\n", strict).first.pairs
      .should eq({"https" => "//example.com"})
  end

  it "refuses to write a value its own reading would not read back" do
    # `.check_pair_token`'s job, one question further on: a writer must
    # not put a token on a line that its own reader ignores, or the
    # record and the sentence disagree about the same bytes.
    line = Todotxt.parse_line("Open the log")
    expect_raises(ArgumentError, /URI authority/) do
      line.with_pair("file", "//host/x")
    end
    expect_raises(ArgumentError, /URI authority/) do
      line.with_due("//x")
    end
    # And the caller that means the letter can write it, because the
    # reading rides on the record rather than on the library.
    written = Todotxt.parse_line("Open the log", Todotxt::Reading.strict)
      .with_pair("file", "//host/x")
    written.to_line.should eq("Open the log file://host/x")
    written.pairs.should eq({"file" => "//host/x"})
  end

  it "leaves a URI in the sentence when its scheme is removed as a key" do
    # The other half of the same invariant. `#with_pair(key, nil)`
    # removes the pairs the index reports; a URI is not one, so this
    # must not cut a URL out of somebody's prose in the name of a pair
    # the record never claimed the line had.
    line = Todotxt.parse_line("Open file://host/x now")
    line.with_pair("file", nil).to_line.should eq("Open file://host/x now")
    # Writing that key appends rather than overwriting the URL, for the
    # same reason: there is no `file:` pair on this line to replace.
    line.with_pair("file", "x").to_line.should eq("Open file://host/x now file:x")
    # Under the strict reading the token *is* the pair, and both arms
    # act on it.
    strict = Todotxt.parse_line("Open file://host/x now", Todotxt::Reading.strict)
    strict.with_pair("file", nil).to_line.should eq("Open now")
    strict.with_pair("file", "y").to_line.should eq("Open file:y now")
  end

  it "carries the reading through an edit" do
    # `#with_text` rebuilds the indices out of the new sentence, and it
    # has to rebuild them the way the record was read -- otherwise an
    # edit is the thing that changes what the line means, which is the
    # failure this whole design is avoiding.
    strict = Todotxt.parse_line("placeholder", Todotxt::Reading.strict)
    strict.with_text("Read https://x.test").pairs
      .should eq({"https" => "//x.test"})
    Todotxt.parse_line("placeholder").with_text("Read https://x.test").pairs
      .should be_empty
  end
end

describe "Todotxt.date_shaped?" do
  it "is the shape .parse_date reads, for a day that exists and one that does not" do
    {"2026-08-01", "2026-13-45", "2026-02-30"}.each { |value| Todotxt.date_shaped?(value).should be_true }
    {"tomorrow", "30m", "2026-2-3", "2026-08-01x", ""}.each do |value|
      Todotxt.date_shaped?(value).should be_false
      Todotxt.parse_date(value).should be_nil
    end
  end
end
