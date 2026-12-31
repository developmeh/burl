require "./spec_helper"
require "../src/burl_ui/reflow"

private alias Reflow = Burl::UI::Reflow

# The ticket's own words: "the whole risk of this feature is in this
# list". Every construct it names has a pair of examples here -- one per
# direction -- because the two transforms fail differently: unwrap
# destroys by *joining* things that were separate, fill destroys by
# *splitting* things that were whole.
describe Burl::UI::Reflow do
  describe ".unwrap" do
    it "joins a hard-wrapped paragraph into one logical line" do
      source = <<-MD
      Markdown source in the wild is hard-wrapped, and this
      repo's own prose sits at about seventy-two columns,
      which burl had no way to change.
      MD
      Reflow.unwrap(source).should eq(
        "Markdown source in the wild is hard-wrapped, and this repo's own " \
        "prose sits at about seventy-two columns, which burl had no way to change.")
    end

    it "leaves a paragraph that is already one line exactly as it was" do
      source = "One long line that nobody ever wrapped."
      Reflow.unwrap(source).should eq(source)
    end

    it "keeps blank lines, and never joins across one" do
      source = "first para\nsecond line\n\nsecond para\nits second line"
      Reflow.unwrap(source).should eq("first para second line\n\nsecond para its second line")
    end

    it "keeps a paragraph's own indent on the joined line" do
      Reflow.unwrap("  indented\n  continuation").should eq("  indented continuation")
    end

    it "does not collapse the double space after a sentence" do
      Reflow.unwrap("One sentence.  Another one\nfollows it.")
        .should eq("One sentence.  Another one follows it.")
    end
  end

  describe ".fill" do
    it "wraps at whitespace, never past the column" do
      source = "Markdown source in the wild is hard-wrapped, and this repo's own prose sits at about seventy-two columns."
      lines_out = Reflow.fill(source, 40)
      lines_out.lines.each { |line| line.size.should be <= 40 }
      lines_out.should eq(<<-MD)
      Markdown source in the wild is
      hard-wrapped, and this repo's own prose
      sits at about seventy-two columns.
      MD
    end

    it "re-fills an already-wrapped paragraph, which is unwrap then fill" do
      source = "one two three four five six seven eight nine ten"
      wide = Reflow.fill(source, 20)
      Reflow.fill(wide, 20).should eq(wide)
      Reflow.unwrap(wide).should eq(source)
    end

    it "puts a word longer than the budget on a line of its own rather than breaking it" do
      lines_out = Reflow.fill("see https://example.com/a/very/long/path/indeed now", 20)
      lines_out.should eq("see\nhttps://example.com/a/very/long/path/indeed\nnow")
    end

    it "is a no-op on a paragraph that already fits" do
      Reflow.fill("short enough", 40).should eq("short enough")
    end
  end

  # --- fenced code ----------------------------------------------------
  #
  # "Never touched, in either direction. Whitespace is content."
  describe "fenced code" do
    it "leaves a fenced block alone in both directions" do
      source = <<-MD
      before the fence

      ```crystal
      def wide(a, b)
        a + b
      end
      ```

      after it
      MD
      # 40 columns, which the two prose lines already fit inside -- so
      # anything that moves here moved because the fence was reflowed.
      Reflow.unwrap(source).should eq(source)
      Reflow.fill(source, 40).should eq(source)
    end

    it "leaves a tilde fence and its info string alone" do
      source = "~~~ruby\na very long line that would certainly be wrapped\n~~~"
      Reflow.fill(source, 12).should eq(source)
    end

    it "treats an unclosed fence as content all the way down" do
      source = "```\nnot closed\nstill code"
      Reflow.fill(source, 5).should eq(source)
      Reflow.unwrap(source).should eq(source)
    end

    it "does not read an inline code span as a fence" do
      Reflow.unwrap("call `foo` here\nand here").should eq("call `foo` here and here")
    end

    it "does not join the prose either side of a fence into it" do
      source = "prose\n```\ncode\n```\nmore prose"
      Reflow.unwrap(source).should eq(source)
    end
  end

  # --- indented code ---------------------------------------------------
  describe "indented code" do
    it "leaves a four-space indented block alone" do
      source = "prose\n\n    indented code line one\n    indented code line two\n\nmore"
      Reflow.fill(source, 10).should eq(source)
      Reflow.unwrap(source).should eq(source)
    end
  end

  # --- tables ----------------------------------------------------------
  #
  # "GFM tables are line-per-row; joining one is destruction."
  describe "GFM tables" do
    it "never joins a table" do
      source = <<-MD
      | Layer | Catches |
      |---|---|
      | Manifest | wrong content |
      | Goldens | anything nobody wrote a rule for |
      MD
      Reflow.unwrap(source).should eq(source)
      Reflow.fill(source, 20).should eq(source)
    end

    it "recognises a table whose rows carry no leading pipe" do
      source = "Layer | Catches\n--- | ---\nManifest | wrong content"
      Reflow.unwrap(source).should eq(source)
    end

    it "recognises an alignment row" do
      source = "| a | b | c |\n|:--|:-:|--:|\n| 1 | 2 | 3 |"
      Reflow.unwrap(source).should eq(source)
    end

    it "does not mistake a paragraph mentioning a pipe for a table" do
      Reflow.unwrap("shell pipes like a | b are\njust prose here")
        .should eq("shell pipes like a | b are just prose here")
    end
  end

  # --- setext headings -------------------------------------------------
  #
  # "`---`/`===` under a paragraph is an underline, not a rule."
  describe "setext headings" do
    it "never joins the line above an underline into it" do
      source = "A heading\n=========\n\nbody text\nmore body"
      Reflow.unwrap(source).should eq("A heading\n=========\n\nbody text more body")
    end

    it "leaves a dashed underline alone, which is the ambiguous one" do
      source = "A heading\n---------"
      Reflow.unwrap(source).should eq(source)
      Reflow.fill(source, 5).should eq(source)
    end

    it "leaves a multi-line setext heading verbatim rather than filling it" do
      source = "two line\nheading\n==="
      Reflow.unwrap(source).should eq(source)
      Reflow.fill(source, 80).should eq(source)
    end

    it "still treats a thematic break after a blank line as a break" do
      source = "para\n\n---\n\nnext"
      Reflow.unwrap(source).should eq(source)
    end
  end

  # --- GFM hard breaks -------------------------------------------------
  #
  # "These mean 'break here'; unwrapping must preserve them, not eat
  # them as trailing whitespace."
  describe "GFM hard breaks" do
    it "does not join across two trailing spaces, and keeps them" do
      source = "first line  \nsecond line\nthird line"
      Reflow.unwrap(source).should eq("first line  \nsecond line third line")
    end

    it "does not join across a trailing backslash, and keeps it" do
      source = "first line\\\nsecond line\nthird line"
      Reflow.unwrap(source).should eq("first line\\\nsecond line third line")
    end

    it "keeps the marker at the end of the filled segment" do
      lines_out = Reflow.fill("one two three four  \nfive six", 10)
      lines_out.should eq("one two\nthree four  \nfive six")
    end

    it "reads an escaped backslash as content, not as a break" do
      # `foo\\` renders as `foo\` and says nothing about line breaks.
      Reflow.unwrap("foo\\\\\nbar").should eq("foo\\\\ bar")
    end

    it "keeps a hard break inside a list item" do
      Reflow.unwrap("- one  \n  two\n  three").should eq("- one  \n  two three")
    end
  end

  # --- list items ------------------------------------------------------
  #
  # "Continuation lines join into their item; two items never merge. A
  # filled item keeps its marker and its hanging indent."
  describe "list items" do
    it "joins an item's continuation lines into the item" do
      source = "- an item whose text was\n  hard-wrapped once\n- a second item"
      Reflow.unwrap(source).should eq("- an item whose text was hard-wrapped once\n- a second item")
    end

    it "never merges two items" do
      Reflow.unwrap("- one\n- two\n- three").should eq("- one\n- two\n- three")
    end

    it "keeps the marker and hangs the rest at the marker's width" do
      lines_out = Reflow.fill("- one two three four five six seven", 16)
      lines_out.should eq("- one two three\n  four five six\n  seven")
    end

    it "hangs an ordered item at its own wider marker" do
      lines_out = Reflow.fill("10. one two three four five", 14)
      lines_out.should eq("10. one two\n    three four\n    five")
    end

    it "handles every bullet character" do
      Reflow.unwrap("* one\n  more\n+ two\n  more").should eq("* one more\n+ two more")
    end

    it "does not read emphasis at the start of a line as a bullet" do
      Reflow.unwrap("*emphasis* starts this\nline here").should eq("*emphasis* starts this line here")
    end

    it "leaves an indented code sample under an item lines_out of the item" do
      source = "- an item\n      code under it\n- next"
      Reflow.unwrap(source).should eq(source)
    end
  end

  # --- block quotes ----------------------------------------------------
  #
  # "The `>` prefix is re-applied per output line."
  describe "block quotes" do
    it "joins inside a quote and re-applies the prefix" do
      Reflow.unwrap("> quoted text that was\n> hard wrapped").should eq("> quoted text that was hard wrapped")
    end

    it "re-applies the prefix to every filled line" do
      lines_out = Reflow.fill("> one two three four five six", 12)
      lines_out.should eq("> one two\n> three four\n> five six")
    end

    it "keeps the quote's own spelling rather than normalising it" do
      Reflow.unwrap(">tight quote\n>second line").should eq(">tight quote second line")
    end

    it "reflows a list inside a quote through the same code" do
      Reflow.unwrap("> - an item that was\n>   wrapped\n> - another")
        .should eq("> - an item that was wrapped\n> - another")
    end

    it "leaves a fence inside a quote alone" do
      source = "> ```\n> code  here\n> ```"
      Reflow.fill(source, 6).should eq(source)
    end

    it "keeps a blank quote line as a bare marker" do
      Reflow.unwrap("> one\n>\n> two").should eq("> one\n>\n> two")
    end
  end

  # --- boundaries ------------------------------------------------------
  describe "headings, breaks and blanks" do
    it "never joins an ATX heading with the paragraph under it" do
      source = "## A heading\nbody text\nmore body"
      Reflow.unwrap(source).should eq("## A heading\nbody text more body")
    end

    it "never fills an ATX heading" do
      Reflow.fill("### a fairly long heading indeed", 10)
        .should eq("### a fairly long heading indeed")
    end

    # Four spaces in, `#` starts no heading; inside a paragraph the line is
    # a continuation, as cmark reads it (RESULTS 2083, reflow.cr:593).
    it "joins a # line indented four spaces into the paragraph above it" do
      Reflow.unwrap("first line\n    # not a heading").should eq("first line # not a heading")
    end

    it "does not read a hashtag as a heading" do
      Reflow.unwrap("#nothashtag is prose\nand joins").should eq("#nothashtag is prose and joins")
    end

    it "treats a thematic break as a boundary in every spelling" do
      ["---", "***", "___", "* * *"].each do |rule|
        Reflow.unwrap("above\n\n#{rule}\n\nbelow").should eq("above\n\n#{rule}\n\nbelow")
      end
    end

    it "preserves a trailing newline as the empty line it is" do
      Reflow.unwrap("para\n").should eq("para\n")
    end

    it "round-trips the empty document" do
      Reflow.unwrap("").should eq("")
      Reflow.fill("", 80).should eq("")
    end
  end

  # --- unbreakable units -----------------------------------------------
  #
  # This is the half with a *silent* failure. `Burl::WikiLinks`' scanner
  # is per-line by construction (its own header: "a link never spans a
  # newline"), so a fill that split one would sever it and nothing would
  # report anything -- the note simply stops appearing in the target's
  # backlinks.
  describe "links and code spans are unbreakable" do
    it "never breaks inside a wikilink" do
      lines_out = Reflow.fill("see [[Storage engine]] now", 12)
      lines_out.should eq("see\n[[Storage engine]]\nnow")
      Burl::WikiLinks.extract(lines_out).size.should eq(1)
    end

    it "never breaks inside a bound wikilink, id and all" do
      id = "0123456789abcdef0123456789abcdef"
      source = "text before [[Getting started::#{id}]] text after"
      lines_out = Reflow.fill(source, 20)
      # The link survives as one ref on one line -- the property that
      # would fail silently if a break landed inside it.
      refs = Burl::WikiLinks.extract(lines_out)
      refs.size.should eq(1)
      refs[0].id.should eq(id)
      lines_out.lines.count { |l| l.includes?("[[") }.should eq(1)
    end

    it "never breaks inside a labelled wikilink" do
      lines_out = Reflow.fill("a [[Storage engine|the notes]] b", 8)
      Burl::WikiLinks.extract(lines_out).size.should eq(1)
      lines_out.should contain("[[Storage engine|the notes]]")
    end

    it "never breaks inside an inline code span" do
      lines_out = Reflow.fill("run `git send-email --dry-run` now", 12)
      lines_out.should contain("`git send-email --dry-run`")
    end

    it "never breaks inside a doubled-backtick span containing a backtick" do
      lines_out = Reflow.fill("use `` a ` b `` here", 6)
      lines_out.should contain("`` a ` b ``")
    end

    it "never breaks inside an inline markdown link" do
      lines_out = Reflow.fill("see [the docs page](https://example.com/a b) now", 10)
      lines_out.should contain("[the docs page](https://example.com/a b)")
    end

    it "keeps an image's bang attached to its link" do
      lines_out = Reflow.fill("x ![some alt text](img.png) y", 8)
      lines_out.should contain("![some alt text](img.png)")
    end

    it "leaves an unclosed bracket as ordinary breakable prose" do
      # Not a link, so nothing to protect -- and protecting to the end of
      # the line would make one stray `[` freeze a whole paragraph.
      lines_out = Reflow.fill("a [ b c d e f g h", 6)
      lines_out.lines.size.should be > 1
    end

    # One width getting it right is luck; the break lands in a different
    # place at every column, so this is the assertion that the *unit*
    # is atomic rather than that one boundary happened to miss it.
    it "keeps a wikilink whole at every width from 4 to 60" do
      source = "prefix words here [[Storage engine::0123456789abcdef0123456789abcdef|the notes]] suffix words"
      (4..60).each do |columns|
        filled = Reflow.fill(source, columns)
        refs = Burl::WikiLinks.extract(filled)
        refs.size.should eq(1)
        refs[0].target.should eq("Storage engine")
        refs[0].id.should eq("0123456789abcdef0123456789abcdef")
      end
    end

    it "heals a wikilink an earlier tool had already split" do
      Reflow.unwrap("see [[Storage\nengine]] now").should eq("see [[Storage engine]] now")
    end
  end

  # --- the caret scope -------------------------------------------------
  describe ".paragraph_range" do
    it "is the run of non-blank lines around the row" do
      lines = ["one", "two", "", "three", "four", "five", ""]
      Reflow.paragraph_range(lines, 4).should eq(3..5)
      Reflow.paragraph_range(lines, 0).should eq(0..1)
    end

    it "is the row itself on a blank line" do
      Reflow.paragraph_range(["a", "", "b"], 1).should eq(1..1)
    end

    it "never expands into or lines_out of a fence" do
      lines = ["prose", "```", "code one", "code two", "```", "after"]
      # Inside the fence: the row alone, so nothing can be joined.
      Reflow.paragraph_range(lines, 2).should eq(2..2)
      # Above it: stops at the opener rather than swallowing the code.
      Reflow.paragraph_range(lines, 0).should eq(0..0)
      # Below it: stops at the closer.
      Reflow.paragraph_range(lines, 5).should eq(5..5)
    end

    it "clamps a row past the end" do
      Reflow.paragraph_range(["a"], 99).should eq(0..0)
    end

    it "survives an empty document" do
      Reflow.paragraph_range([] of String, 0).should eq(0..0)
    end
  end

  # A selection is the one way in whose boundaries the *user* chose, so
  # it is the only one that can start halfway down a fenced block --
  # where `.transform` would see code with no opener above it, parse it
  # as prose and join it. That is data loss rather than a formatting
  # change, which is what makes this a widening and not a nicety.
  describe ".snap_to_fences" do
    it "leaves a range holding no fence exactly where it was" do
      lines = ["one", "two", "three", "four"]
      Reflow.snap_to_fences(lines, 1, 2).should eq(1..2)
    end

    it "widens a range that starts inside a fence back to its opener" do
      lines = ["prose", "```", "code one", "code two", "```", "after"]
      Reflow.snap_to_fences(lines, 2, 3).should eq(1..4)
    end

    it "widens forward when the range stops on the opener" do
      lines = ["prose", "```", "code", "```", "after"]
      Reflow.snap_to_fences(lines, 0, 1).should eq(0..3)
    end

    it "runs to the end of the document for an unclosed fence" do
      lines = ["prose", "```", "code", "more code"]
      Reflow.snap_to_fences(lines, 2, 2).should eq(1..3)
    end

    it "keeps the code verbatim once the range has been widened" do
      lines = ["prose", "```", "code  one", "code  two", "```", "after"]
      span = Reflow.snap_to_fences(lines, 2, 3)
      slice = lines[span].join('\n')
      Reflow.unwrap(slice).should eq(slice)
      Reflow.fill(slice, 6).should eq(slice)
    end

    it "clamps a backwards or out-of-range pair" do
      Reflow.snap_to_fences(["a", "b"], 5, 0).should eq(1..1)
      Reflow.snap_to_fences([] of String, 0, 0).should eq(0..0)
    end
  end

  describe ".paragraph_range clamping" do
    it "clamps a row past the end" do
      Reflow.paragraph_range(["a"], 99).should eq(0..0)
    end

    it "survives an empty document" do
      Reflow.paragraph_range([] of String, 0).should eq(0..0)
    end
  end

  # --- the composite case ----------------------------------------------
  #
  # One document with every construct in it, reflowed at a width narrow
  # enough that anything unprotected would visibly move. What this adds
  # over the cases above is that the *block scan* keeps its place: a
  # construct detector that is right in isolation can still be wrong
  # about where the previous block ended.
  it "leaves a document of nothing but constructs completely alone" do
    source = <<-MD
    # Heading

    ```
    fenced code with  spaces
    ```

    | a | b |
    |---|---|
    | 1 | 2 |

    Setext
    ======

    ---

        indented code

    > quoted
    > lines
    MD
    Reflow.fill(source, 8).should eq(source)
  end

  # The two properties that make these transforms each other's inverse
  # in the sense the ticket means: applying either one twice changes
  # nothing, and filling is filling the unwrapped form.
  it "is idempotent in both directions, over every construct at once" do
    source = <<-MD
    # Heading

    Some prose that was hard wrapped
    at an inconvenient width once
    already.

    - a list item that also
      wrapped
    - another one

    > and a quote that
    > wrapped too

    ```
    code  stays  put
    ```
    MD
    unwrapped = Reflow.unwrap(source)
    Reflow.unwrap(unwrapped).should eq(unwrapped)
    filled = Reflow.fill(source, 30)
    Reflow.fill(filled, 30).should eq(filled)
    Reflow.fill(unwrapped, 30).should eq(filled)
  end

  it "reflows only the prose in a mixed document" do
    source = <<-MD
    intro line one
    intro line two

    ```
    code stays
    ```

    - item one
      continued
    MD
    Reflow.unwrap(source).should eq(<<-MD)
    intro line one intro line two

    ```
    code stays
    ```

    - item one continued
    MD
  end
end

describe "Burl::UI::Reflow, a heading with no blank line above it" do
  it "is not joined onto the paragraph above" do
    source = "body text\n## A heading"
    Burl::UI::Reflow.unwrap(source).should eq(source)
  end

  it "is not joined onto the list item above" do
    source = "- item\n## A heading"
    Burl::UI::Reflow.unwrap(source).should eq(source)
  end
end
