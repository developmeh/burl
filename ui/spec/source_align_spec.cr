require "./spec_helper"
require "../src/burl_ui/source_align"

# #476: every case is "the drawn text is the source minus some
# characters", and what is asserted is that each drawn character lands on
# the source character it was drawn from -- sliced back out and compared,
# so a wrong offset reads as a wrong character rather than a wrong number.
private def landed(drawn : String, source : String, from = 0, to = source.size) : String
  Burl::UI::SourceAlign.align(drawn, source, from, to).map { |i| source[i] }.join
end

describe Burl::UI::SourceAlign do
  it "is the identity on text drawn as written" do
    Burl::UI::SourceAlign.align("plain", "plain", 0, 5).should eq [0, 1, 2, 3, 4]
  end

  it "skips an entity's tail, an escape's backslash and a hidden link id" do
    Burl::UI::SourceAlign.align("a & b", "a &amp; b", 0, 9).should eq [0, 1, 2, 7, 8]
    Burl::UI::SourceAlign.align("*x", "\\*x", 0, 3).should eq [1, 2]
    landed("[[Title]]", "[[Title::01a0ffee]]").should eq "[[Title]]"
    Burl::UI::SourceAlign.align("[[Title]]", "[[Title::01a0ffee]]", 0, 19)[7].should eq 17
  end

  it "lands a soft break's space on the newline it replaced" do
    Burl::UI::SourceAlign.align("a b", "a\nb", 0, 3).should eq [0, 1, 2]
  end

  it "stays inside the range it was given" do
    Burl::UI::SourceAlign.align("bold", "**bold**", 2, 6).should eq [2, 3, 4, 5]
  end

  it "does not let one unmatched character drag the rest to the end" do
    # `&#42;` decodes to `*`, which its spelling does not contain.
    offsets = Burl::UI::SourceAlign.align("* x", "&#42; x", 0, 7)
    offsets[0].should eq 0
    offsets[1..].should eq [5, 6]
  end
end

# #574: `.align` reads the source through `SourceAlign::Source`, whose
# characters are a table rather than `String#[]` -- which on a body that
# is not pure ASCII walks from the first byte for every character, and
# made a 1,080-line note take seconds to open. This is that indexing,
# kept verbatim as the reference the table must agree with.
private def reference_align(drawn : String, source : String, from : Int32, to : Int32) : Array(Int32)
  to = to.clamp(0, source.size)
  from = from.clamp(0, to)
  at = from
  offsets = Array(Int32).new(drawn.size)
  drawn.each_char do |c|
    j = at
    while j < to && !(c == source[j] || (c.whitespace? && source[j].whitespace?))
      j += 1
    end
    if j < to
      offsets << j
      at = j + 1
    else
      offsets << {at, to - 1}.min.clamp(from, to)
    end
  end
  offsets
end

describe Burl::UI::SourceAlign::Source do
  it "reads the same characters as String#[], multi-byte and invalid bytes included" do
    ["plain", "a — b", "漢字かな", "x 😀 y\u{1F468}\u{200D}\u{1F469}", "é́",
     String.new(Bytes[0x61, 0xFF, 0xE2, 0x80, 0x62, 0xC3]), ""].each do |s|
      source = Burl::UI::SourceAlign::Source.new(s)
      source.size.should eq s.size
      (0...s.size).map { |j| source[j] }.should eq (0...s.size).map { |j| s[j] }
    end
  end

  it "finds a character from an offset as String#index does" do
    s = "漢\nb — c\n😀\n\nend"
    source = Burl::UI::SourceAlign::Source.new(s)
    (0..s.size).each { |from| source.index('\n', from).should eq s.index('\n', from) }
    source.index('z', 0).should be_nil
  end

  it "gives the whole line an offset is on" do
    source = Burl::UI::SourceAlign::Source.new("é one\n  ```recipe\nlast")
    source.line_at(0).should eq "é one"
    source.line_at(5).should eq "é one"
    source.line_at(8).should eq "  ```recipe"
    source.line_at(source.size - 1).should eq "last"
    source.line_at(-1).should eq ""
    source.line_at(source.size).should eq ""
  end

  it "sees a fence where slicing and stripping the String did" do
    s = "漢 ```x\n  ~~~\n`` ` ~~\n```"
    source = Burl::UI::SourceAlign::Source.new(s)
    fences = 0
    (0..s.size).each do |from|
      (from..s.size + 2).each do |to|
        head = s[from...to].lstrip(' ')
        expected = head.starts_with?("```") || head.starts_with?("~~~")
        fences += 1 if expected
        source.fence?(from, to).should eq expected
      end
    end
    fences.should be > 0
  end
end

describe "Burl::UI::SourceAlign on non-ASCII bodies (#574)" do
  it "agrees with String indexing on em dashes, CJK and emoji" do
    source = "Paul — said **漢字** and &amp; 😀 [[Note — ü::01a0ffee]]\nnext — 日本 line"
    drawn = "Paul — said 漢字 and & 😀 [[Note — ü]] next — 日本 line"
    Burl::UI::SourceAlign.align(drawn, source, 0, source.size)
      .should eq reference_align(drawn, source, 0, source.size)
    # And in pieces against one shared `Source`, which is how the
    # reading view calls it.
    shared = Burl::UI::SourceAlign::Source.new(source)
    Burl::UI::SourceAlign.align("漢字", shared, 14, 16).should eq reference_align("漢字", source, 14, 16)
    Burl::UI::SourceAlign.align("日本 line", shared, 67, source.size)
      .should eq reference_align("日本 line", source, 67, source.size)
  end

  it "agrees with String indexing on random subsequences of random non-ASCII text" do
    random = Random.new(574)
    alphabet = ['a', 'b', ' ', '\n', '*', '&', '—', 'é', '漢', '字', '😀', '\u{10FFFF}', '\t']
    300.times do
      source = String.build { |io| random.rand(0..60).times { io << alphabet.sample(random) } }
      from = random.rand(0..source.size)
      to = random.rand(from..source.size)
      # Mostly a subsequence of the range, with the odd stranger mixed in
      # so the no-match branch is exercised too.
      drawn = String.build do |io|
        (from...to).each { |j| io << source[j] if random.rand < 0.7 }
        io << '#' if random.rand < 0.3
      end
      Burl::UI::SourceAlign.align(drawn, source, from, to)
        .should eq reference_align(drawn, source, from, to)
    end
  end

  # The complexity guard. The reference above takes seconds on this body
  # (each `source[j]` scans from byte 0, so the whole call is quadratic);
  # the table makes it linear, a few milliseconds. The bound is generous
  # enough for a loaded box and still an order of magnitude under what
  # String indexing costs here.
  it "aligns a 100 KB non-ASCII body in linear time" do
    line = "An em dash — 漢字 and 😀 here, **bold** too.\n"
    source = line * (100_000 // line.bytesize + 1)
    source.bytesize.should be >= 100_000
    source.ascii_only?.should be_false
    drawn = source.gsub("**", "")
    shared = Burl::UI::SourceAlign::Source.new(source)
    offsets = Burl::UI::SourceAlign.align(drawn, shared, 0, source.size)
    offsets.size.should eq drawn.size
    offsets.last.should eq source.size - 1
    # Its time budget moved to the perf harness (plan 281 LOADBOUNDS, plan
    # 1509), for markdown_spec's 100 KB parse's reason.
  end
end
