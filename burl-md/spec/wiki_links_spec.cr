require "./spec_helper"

# Two well-formed stable ids for the `[[Text::id]]` specs below: 32
# lowercase hex characters, the one rendering ADR-0016 part 1 allows.
ID    = "0191f3c4d5e647a8b9c0d1e2f3a4b5c6"
OTHER = "00112233445566778899aabbccddeeff"

describe BurlMd::WikiLinks do
  describe ".extract" do
    it "finds a plain link and reports where it is" do
      refs = BurlMd::WikiLinks.extract("see [[Storage engine]] for why")
      refs.size.should eq(1)
      refs[0].target.should eq("Storage engine")
      refs[0].label.should be_nil
      refs[0].display.should eq("Storage engine")
      # start is the first `[`, size covers both bracket pairs.
      refs[0].start.should eq(4)
      refs[0].size.should eq("[[Storage engine]]".size)
      refs[0].end_index.should eq(22)
    end

    it "splits a labelled link on the first pipe" do
      ref = BurlMd::WikiLinks.extract("[[Storage engine|the notes on it]]")[0]
      ref.target.should eq("Storage engine")
      ref.label.should eq("the notes on it")
      ref.display.should eq("the notes on it")
    end

    it "trims whitespace around both halves" do
      ref = BurlMd::WikiLinks.extract("[[  Storage engine  |  label  ]]")[0]
      ref.target.should eq("Storage engine")
      ref.label.should eq("label")
    end

    it "keeps every occurrence, including repeats" do
      refs = BurlMd::WikiLinks.extract("[[A]] then [[B]] then [[A]] again")
      refs.map(&.target).should eq(["A", "B", "A"])
      refs.map(&.start).should eq([0, 11, 22])
    end

    it "ignores a link with nothing to point at" do
      BurlMd::WikiLinks.extract("[[]] [[   ]] [[|just a label]]").should be_empty
    end

    it "never lets an unclosed link run past the end of its line" do
      # The case this rule exists for: someone has typed the opening
      # brackets and is still going. Without the newline stop, the
      # "target" would be three paragraphs long and the UI would light
      # all of it up as a link.
      body = "a [[unfinished\nsecond line\nthird [[Real]] line"
      refs = BurlMd::WikiLinks.extract(body)
      refs.map(&.target).should eq(["Real"])
    end

    it "does not re-enter a link it has already consumed" do
      # `[[a]]]]` -- the trailing `]]` must not be read as the start of
      # anything, and the inner text is taken exactly once.
      BurlMd::WikiLinks.extract("[[a]]]]").map(&.target).should eq(["a"])
    end

    it "counts characters, not bytes" do
      # `é` is two bytes and one character; a byte-based offset here
      # would put every following link one column to the right of where
      # it is drawn.
      ref = BurlMd::WikiLinks.extract("café [[Target]]")[0]
      ref.start.should eq(5)
    end

    it "finds nothing in text that has none" do
      BurlMd::WikiLinks.extract("no links here [ or [x] or ]] alone").should be_empty
      BurlMd::WikiLinks.extract("").should be_empty
    end

    # --- ticket #61: two openers on one line ---------------------------

    it "pairs a closer with the last unclosed opener before it" do
      refs = BurlMd::WikiLinks.extract("[[a [[b]]")
      refs.size.should eq(1)
      refs[0].target.should eq("b")
      refs[0].start.should eq(4)
      refs[0].size.should eq("[[b]]".size)
    end

    it "keeps two finished links on one line separate" do
      # The far commoner shape, and the one the rule must not disturb:
      # the first `]]` belongs to the first `[[`, because nothing opened
      # in between.
      refs = BurlMd::WikiLinks.extract("[[a]] [[b]]")
      refs.map(&.target).should eq(["a", "b"])
      refs.map(&.start).should eq([0, 6])
    end

    it "leaves the abandoned opener and the trailing text as prose" do
      # `[[a ` and ` c]]` are text either side. Nothing tries to close
      # the first opener with the second `]]`: the openers before the
      # one that won are gone, not queued.
      BurlMd::WikiLinks.extract("[[a [[b]] c]]").map(&.target).should eq(["b"])
    end

    it "reads doubled brackets as the innermost opener" do
      refs = BurlMd::WikiLinks.extract("[[[[a]]")
      refs.map(&.target).should eq(["a"])
      refs.map(&.start).should eq([2])
    end

    it "still finds nothing when nothing closes" do
      BurlMd::WikiLinks.extract("[[a [[b").should be_empty
      BurlMd::WikiLinks.extract("[[a").should be_empty
    end

    it "does not let a later line's closer reach an earlier line's opener" do
      # The takeover is line-local like everything else here. The `]]`
      # on line two closes the opener on line two, and the two openers
      # above it close nothing at all.
      refs = BurlMd::WikiLinks.extract("[[a [[b\nand [[c]] here")
      refs.map(&.target).should eq(["c"])
      refs.map(&.start).should eq([12])
    end

    it "reads the line the picker produces as the link the picker offered" do
      # Exactly the state #61 was found in: `[[no and [[Sec`, then a
      # candidate accepted. The id half was right all along -- it was
      # the readable half that came out as `no and [[Second root note`,
      # which is the half a text export and stock `sqlite3` show.
      body = "[[no and [[Second root note::#{ID}]]"
      ref = BurlMd::WikiLinks.extract(body)[0]
      ref.target.should eq("Second root note")
      ref.id.should eq(ID)
      ref.literal(body).should eq("[[Second root note]]")
    end

    it "binds the link the last opener starts, not the first" do
      # `.bind` and `#literal` both do arithmetic from `start`/`id_at`,
      # so a takeover the offsets disagreed with would insert an id into
      # the middle of somebody's prose.
      bound, insertions = BurlMd::WikiLinks.bind("x [[a [[b]]") { ID }
      bound.should eq("x [[a [[b::#{ID}]]")
      insertions.should eq([{9, 34}])
    end
  end

  describe ".distinct" do
    it "is each link once, in first-appearance order" do
      BurlMd::WikiLinks.distinct("[[B]] [[A]] [[B]] [[C]]")
        .map(&.target).should eq(["B", "A", "C"])
    end

    it "keeps the first occurrence, so offsets point at real text" do
      body = "[[B]] [[A]] [[B]]"
      refs = BurlMd::WikiLinks.distinct(body)
      refs.map(&.start).should eq([0, 6])
      refs.each { |ref| body[ref.start, ref.size].should eq("[[#{ref.target}]]") }
    end

    # --- ticket #58: the text half alone is not the link ---------------

    it "keeps two links that read the same but name different notes" do
      # The count the text half gets wrong in one direction: one title,
      # two notes, and a reconciler that saw one of them would drop an
      # edge that exists.
      refs = BurlMd::WikiLinks.distinct("[[Storage engine::#{ID}]] and [[Storage engine::#{OTHER}]]")
      refs.map(&.id).should eq([ID, OTHER])
    end

    it "collapses two links that read differently but name one note" do
      # And the other direction, which is the one the ticket was filed
      # about: a spelling from before a rename beside one from after.
      # Same id, so it is one link named twice, and the first occurrence
      # is the one kept.
      refs = BurlMd::WikiLinks.distinct("[[Old name::#{ID}]] and [[New name::#{ID}]]")
      refs.size.should eq(1)
      refs[0].target.should eq("Old name")
      refs[0].start.should eq(0)
    end

    it "is the id that decides, not the label either" do
      BurlMd::WikiLinks.distinct("[[A::#{ID}|one]] [[B::#{ID}|two]]").size.should eq(1)
    end

    it "does not confuse an unbound link that reads like an id with a bound one" do
      # `Ref#identity` is a pair rather than one string exactly so that a
      # note titled with 32 hex characters cannot collide with the note
      # whose stable id those characters are.
      BurlMd::WikiLinks.distinct("[[#{ID}]] and [[Anything::#{ID}]]").size.should eq(2)
    end

    it "tells a bound link apart from an unbound one that reads the same" do
      # Not resolved here -- this module resolves nothing -- and the two
      # callers want them apart: the unbound one dangles until something
      # binds it, the bound one never did.
      refs = BurlMd::WikiLinks.distinct("[[Ideas::#{ID}]] and [[Ideas]]")
      refs.map(&.id).should eq([ID, nil])
    end

    it "keeps an embed apart from a plain link carrying the same id" do
      # Plan note 188, slice 2: under `![[` the id is a line, under `[[`
      # a note. The plain one first is the order that used to lose the
      # embed, and with it the embed's `ref` row.
      refs = BurlMd::WikiLinks.distinct("[[X::#{ID}]] then\n![[X::#{ID}]]")
      refs.map(&.transclude).should eq([false, true])
      BurlMd::WikiLinks.distinct("![[X::#{ID}]] and ![[Y::#{ID}|again]]").size.should eq(1)
    end

    it "ignores the label when deciding what is the same link" do
      # The label is presentation on presentation; two links to one note
      # are one link whatever they are dressed as.
      BurlMd::WikiLinks.distinct("[[Ideas|first]] and [[Ideas|second]]").size.should eq(1)
    end
  end

  describe ".at" do
    it "answers which link a caret is inside" do
      body = "see [[Storage engine]] here"
      BurlMd::WikiLinks.at(body, 0).should be_nil
      BurlMd::WikiLinks.at(body, 4).not_nil!.target.should eq("Storage engine")
      BurlMd::WikiLinks.at(body, 10).not_nil!.target.should eq("Storage engine")
      # Immediately after the closing bracket still counts -- the same
      # latitude a caret at the end of a word gets.
      BurlMd::WikiLinks.at(body, 22).not_nil!.target.should eq("Storage engine")
      BurlMd::WikiLinks.at(body, 23).should be_nil
    end
  end

  describe ".on" do
    it "answers which link a click landed on, excluding the offset past its end" do
      body = "see [[Storage engine]] here"
      BurlMd::WikiLinks.on(body, 3).should be_nil
      BurlMd::WikiLinks.on(body, 4).not_nil!.target.should eq("Storage engine")
      BurlMd::WikiLinks.on(body, 21).not_nil!.target.should eq("Storage engine")
      # The one offset the two methods disagree about, and the whole
      # reason both exist: a caret there is still on the link
      # (`.at` says so), a click there landed on the space after it.
      BurlMd::WikiLinks.at(body, 22).should_not be_nil
      BurlMd::WikiLinks.on(body, 22).should be_nil
    end
  end

  # --- ticket #43: `[[Text::id]]` -------------------------------------

  describe "the bound form" do
    it "splits an id off the right of the target" do
      ref = BurlMd::WikiLinks.extract("see [[Storage engine::#{ID}]] here")[0]
      ref.target.should eq("Storage engine")
      ref.id.should eq(ID)
      ref.bound?.should be_true
      ref.label.should be_nil
      # `#display` is what a reader sees, and it has never been the id.
      ref.display.should eq("Storage engine")
    end

    it "keeps a label, split off before the id is looked for" do
      ref = BurlMd::WikiLinks.extract("[[Storage engine::#{ID}|the notes]]")[0]
      ref.target.should eq("Storage engine")
      ref.id.should eq(ID)
      ref.label.should eq("the notes")
      ref.display.should eq("the notes")
    end

    it "leaves a title containing :: alone" do
      # The whole reason the parse runs right to left. Each of these has
      # a `::` in it and none of them has a 32-hex tail, so the `::` is
      # part of the title and the link is unbound.
      {
        "[[C++::the basics]]"          => "C++::the basics",
        "[[Rust::iterators|see also]]" => "Rust::iterators",
        "[[Thing::deadbeef]]"          => "Thing::deadbeef",
        "[[Thing::#{ID}0]]"            => "Thing::#{ID}0",
        "[[Thing::#{ID[0, 31]}]]"      => "Thing::#{ID[0, 31]}",
        "[[Thing::#{ID.upcase}]]"      => "Thing::#{ID.upcase}",
        "[[Thing::#{"g" * 32}]]"       => "Thing::#{"g" * 32}",
        "[[Thing:#{ID}]]"              => "Thing:#{ID}",
      }.each do |body, target|
        ref = BurlMd::WikiLinks.extract(body)[0]
        ref.target.should eq(target)
        ref.id.should be_nil
      end
    end

    it "reads a title that itself contains :: and then an id" do
      ref = BurlMd::WikiLinks.extract("[[C++::the basics::#{ID}]]")[0]
      ref.target.should eq("C++::the basics")
      ref.id.should eq(ID)
    end

    it "is not a link with no text half at all" do
      # ADR-0011's recovery ladder is the reason: a bare `[[::id]]` in a
      # `.burl` read with stock `sqlite3` would be a meaningless
      # identifier where prose should be, so it degrades to literal text
      # rather than becoming a link only burl can follow.
      BurlMd::WikiLinks.extract("[[::#{ID}]]").should be_empty
      BurlMd::WikiLinks.extract("[[  ::#{ID}]]").should be_empty
    end

    it "tolerates whitespace around the id the same way it does the target" do
      ref = BurlMd::WikiLinks.extract("[[ Storage engine::#{ID} ]]")[0]
      ref.target.should eq("Storage engine")
      ref.id.should eq(ID)
    end

    it "reports where the id sits, so a renderer can skip it" do
      body = "see [[Storage engine::#{ID}]] here"
      ref = BurlMd::WikiLinks.extract(body)[0]
      body[ref.id_at, ref.id_size].should eq("::#{ID}")
      ref.id_end.should eq(ref.end_index - BurlMd::WikiLinks::CLOSE.size)
      ref.literal(body).should eq("[[Storage engine]]")
    end

    it "reports where an id would go for an unbound link" do
      # The same field, answering the binder's question rather than the
      # renderer's -- which is why there is one field and not two.
      body = "see [[Storage engine ]] here"
      ref = BurlMd::WikiLinks.extract(body)[0]
      ref.id_size.should eq(0)
      ref.literal(body).should eq("[[Storage engine ]]")
      body.insert(ref.id_at, "::#{ID}").should eq("see [[Storage engine::#{ID} ]] here")
    end
  end

  describe "the embed form, ![[Text::line id]] (plan note 188, slice 1)" do
    it "marks a bound link with a ! before it, and widens it over the !" do
      body = "cite ![[A nested note::#{ID}|Depth 2]] here"
      ref = BurlMd::WikiLinks.extract(body)[0]
      ref.transclude.should be_true
      ref.id.should eq(ID)
      ref.target.should eq("A nested note")
      ref.label.should eq("Depth 2")
      ref.start.should eq(5)
      body[ref.start, ref.size].should eq("![[A nested note::#{ID}|Depth 2]]")
      # The id did not move, so the hidden run is still exactly the id.
      body[ref.id_at, ref.id_size].should eq("::#{ID}")
      ref.literal(body).should eq("![[A nested note|Depth 2]]")
    end

    it "is an embed at the very start of the body" do
      ref = BurlMd::WikiLinks.extract("![[A::#{ID}]]")[0]
      ref.transclude.should be_true
      ref.start.should eq(0)
    end

    it "is not an embed without the ! immediately before the brackets" do
      {
        "[[A::#{ID}]]",
        "! [[A::#{ID}]]",
        "x[[A::#{ID}]]",
      }.each do |body|
        ref = BurlMd::WikiLinks.extract(body)[0]
        ref.transclude.should be_false
        body[ref.start, 2].should eq("[[")
      end
    end

    it "leaves an unbound ![[Title]] as a ! of prose beside an ordinary link" do
      # A whole-note embed by title is the plan's decision E, a later
      # slice; until then an id is what makes an embed.
      body = "![[A nested note]]"
      ref = BurlMd::WikiLinks.extract(body)[0]
      ref.transclude.should be_false
      ref.start.should eq(1)
      ref.literal(body).should eq("[[A nested note]]")
    end

    it "takes only the ! touching the last opener" do
      body = "!![[a ![[B::#{ID}]]"
      ref = BurlMd::WikiLinks.extract(body)[0]
      ref.transclude.should be_true
      body[ref.start, ref.size].should eq("![[B::#{ID}]]")
    end

    it "answers .on across the whole embed, the ! included" do
      body = "x ![[A::#{ID}]] y"
      BurlMd::WikiLinks.on(body, 2).try(&.transclude).should be_true
      BurlMd::WikiLinks.on(body, 1).should be_nil
    end

    it "is not an embed when the ! is escaped, and is when the backslash is" do
      # CommonMark's escape: an odd run of backslashes escapes the `!`,
      # an even run is escaped backslashes (the coordinator's ruling).
      {"\\![[A::#{ID}]]" => false, "\\\\![[A::#{ID}]]" => true,
       "\\\\\\![[A::#{ID}]]" => false}.each do |body, embed|
        ref = BurlMd::WikiLinks.extract(body)[0]
        ref.transclude.should eq(embed)
        ref.bound?.should be_true
      end
    end
  end

  describe ".bind" do
    it "adds the invisible half and changes no visible character" do
      body = "A [[ Ideas ]], a [[Plans|the plan]] and a [[Nope]].\n"
      bound, insertions = BurlMd::WikiLinks.bind(body) do |ref|
        case ref.target
        when "Ideas" then ID
        when "Plans" then OTHER
        end
      end
      bound.should eq(
        "A [[ Ideas::#{ID} ]], a [[Plans::#{OTHER}|the plan]] and a [[Nope]].\n")
      # Everything a reader sees is still there, in order, spacing
      # included -- which is the whole argument that this does not break
      # `Notes#rename`'s promise not to rewrite prose.
      bound.gsub("::#{ID}", "").gsub("::#{OTHER}", "").should eq(body)
      insertions.should eq([{10, 34}, {24, 34}])
    end

    it "never touches a link that is already bound" do
      body = "[[Ideas::#{ID}]] and [[Ideas]]"
      bound, insertions = BurlMd::WikiLinks.bind(body) { OTHER }
      bound.should eq("[[Ideas::#{ID}]] and [[Ideas::#{OTHER}]]")
      insertions.should eq([{55, 34}])
    end

    it "is a no-op when nothing resolves, down to the returned string" do
      body = "[[Ideas]] and [[Plans::#{ID}]]"
      bound, insertions = BurlMd::WikiLinks.bind(body) { nil }
      insertions.should be_empty
      bound.should eq(body)
    end

    it "never binds an embed's ![[Title]], and binds an escaped \\![[Title]] (#575)" do
      # The block answers with a NOTE id; under `![[` an id names a LINE,
      # so binding it made an embed of a line no note has. The escaped
      # form in the same body is the control: an ordinary link, bound as
      # one, so this is the `!` deciding and not the block going quiet.
      body = "![[Ideas]] and \\![[Ideas]]"
      bound, insertions = BurlMd::WikiLinks.bind(body) { ID }
      bound.should eq("![[Ideas]] and \\![[Ideas::#{ID}]]")
      insertions.should eq([{24, 34}])
      BurlMd::WikiLinks.extract(bound).map(&.transclude).should eq([false, false])
    end

    it "is idempotent" do
      body = "[[Ideas]] twice, [[Ideas]]"
      once, _ = BurlMd::WikiLinks.bind(body) { ID }
      twice, insertions = BurlMd::WikiLinks.bind(once) { ID }
      twice.should eq(once)
      insertions.should be_empty
    end

    it "counts insertion offsets in characters, not bytes" do
      # Same trap as `.extract`'s own: a byte-based offset here would
      # shift `rich_spans` by the wrong amount for any note with an
      # accent in it, silently.
      body = "café [[Ideas]]"
      bound, insertions = BurlMd::WikiLinks.bind(body) { ID }
      bound.should eq("café [[Ideas::#{ID}]]")
      insertions.should eq([{12, 34}])
    end
  end

  # Plan 188 backlog: in a GFM table cell an unescaped `|` ends the cell,
  # even inside a link or a code span, so a labelled link there has to be
  # written `[[Target\|label]]`. The backslash belongs to that escape,
  # not to the target: read as part of it, the id was never found and the
  # link was an unbound, dangling title ending in `\`.
  describe "a label separator escaped for a table cell" do
    it "reads `\\|` as the separator, keeping the target, id and label" do
      ref = BurlMd::WikiLinks.extract("| [[Ideas::#{ID}\\|Label]] |").first
      ref.target.should eq("Ideas")
      ref.id.should eq(ID)
      ref.label.should eq("Label")
    end

    it "reads an unbound one the same way" do
      ref = BurlMd::WikiLinks.extract("| [[Ideas\\|Label]] |").first
      ref.target.should eq("Ideas")
      ref.id.should be_nil
      ref.label.should eq("Label")
    end

    # The escape is not a table's alone: in running text `[[A\|b]]` is the
    # same link, so a cell copied out of a table keeps working.
    it "reads it the same way outside a table" do
      ref = BurlMd::WikiLinks.extract("See [[Ideas\\|Label]] here.").first
      ref.target.should eq("Ideas")
      ref.label.should eq("Label")
    end

    it "binds before the backslash, so the escape survives" do
      bound, _ = BurlMd::WikiLinks.bind("| [[Ideas\\|Label]] |") { ID }
      bound.should eq("| [[Ideas::#{ID}\\|Label]] |")
    end

    it "leaves a backslash at the end of a target with no label alone" do
      BurlMd::WikiLinks.extract("[[C:\\]]").first.target.should eq("C:\\")
    end
  end

  # Predicted: only the id goes; the label, an embed's mark and the words
  # around a link stay, and so does a "::" that is no link's.
  it "says a text with each link as it reads" do
    id = "0123456789abcdef0123456789abcdef"
    {"See [[Plan::#{id}]] and [[Plan::#{id}|the plan]]" => "See [[Plan]] and [[Plan|the plan]]",
     "![[Plan::#{id}]]"                                 => "![[Plan]]",
     "a::b [[Plan]] c"                                  => "a::b [[Plan]] c",
     ""                                                 => ""}.each do |text, read|
      BurlMd::WikiLinks.as_read(text).should eq read
    end
  end
end
