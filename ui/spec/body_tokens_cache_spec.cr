require "./spec_helper"
require "../src/burl_ui/body_tokens"

# Plan 1509: `BodyTokens::LineCache` must not change a single token. The
# walk with a cache and the walk without one are meant to be the same
# function, so every case here is an oracle: after each edit, the cached
# walk is compared with a fresh one over the same lines.
private CORPUS = [
  "# A heading", "Some *emphasis* and **strong** text with `code`.", "",
  "- a list item", "  a hanging line", "1. numbered", "> a quote",
  "    indented code", "---", "A paragraph line", "===", "```", "```crystal",
  "def greet # hi", "/* a block comment", "still inside */", %(x = "str),
  "```recipe", "[[A link]] and ![[cite #01a1]]", "see https://example.com/x", "|a|b|",
  "línea con ñ y ツ y 🙂 `código`", "    ", "~~~", "* * *",
]

private def walk(lines : Array(String), cache, markdown = true, language = nil)
  Burl::UI::BodyTokens.for_lines(lines, language, markdown: markdown, cache: cache)
end

private def fresh(lines : Array(String), markdown = true, language = nil)
  Burl::UI::BodyTokens.for_lines(lines, language, markdown: markdown)
end

# One random edit to `lines`, in place, as typing and deleting would make.
private def edit!(lines : Array(String), rng : Random) : Nil
  lines << "" if lines.empty?
  i = rng.rand(lines.size)
  line = lines[i]
  case rng.rand(7)
  when 0, 1 # type a character (often a markdown one)
    c = "`*_-#>[]! a1ñ~".chars.sample(rng)
    at = rng.rand(line.size + 1)
    lines[i] = line[0, at] + c + line[at..]
  when 2 # delete a character
    unless line.empty?
      at = rng.rand(line.size)
      lines[i] = line[0, at] + line[(at + 1)..]
    end
  when 3 then lines.insert(i, CORPUS.sample(rng))  # paste a line
  when 4 then lines.delete_at(i) if lines.size > 1 # delete a line
  when 5                                           # Enter: split the line
    at = rng.rand(line.size + 1)
    lines[i] = line[0, at]
    lines.insert(i + 1, line[at..])
  else # Backspace at a line start: join with the line above
    if i > 0
      lines[i - 1] = lines[i - 1] + line
      lines.delete_at(i)
    end
  end
end

describe Burl::UI::BodyTokens::LineCache do
  it "gives the same tokens as no cache after every one of 3,000 random edits to a markdown body" do
    rng = Random.new(1509)
    lines = (1..120).map { CORPUS.sample(rng) }
    cache = Burl::UI::BodyTokens::LineCache.new
    3000.times do |step|
      edit!(lines, rng)
      walk(lines, cache).should eq(fresh(lines)), "step #{step}"
    end
  end

  it "gives the same tokens in a code note (a block comment open across lines)" do
    rng = Random.new(1510)
    language = RaylibWidgets::SyntaxHighlighter.language("c")
    lines = (1..80).map { CORPUS.sample(rng) }
    cache = Burl::UI::BodyTokens::LineCache.new
    1000.times do |step|
      edit!(lines, rng)
      walk(lines, cache, false, language).should eq(fresh(lines, false, language)), "step #{step}"
    end
  end

  it "re-reads every line below a fence typed and deleted a character at a time, and agrees at each one" do
    lines = (1..60).map { |i| i.even? ? "Prose *line* #{i}" : "- item `#{i}`" }
    cache = Burl::UI::BodyTokens::LineCache.new
    walk(lines, cache)
    at = 10
    lines.insert(at, "")
    ["`", "``", "```", "```c"].each do |typed| # open a fence
      lines[at] = typed
      walk(lines, cache).should eq(fresh(lines))
    end
    # Opening the fence turned every line below into code: they all missed.
    cache.misses.should be >= lines.size - at - 1
    lines.insert(40, "```") # and closed it again further down
    walk(lines, cache).should eq(fresh(lines))
    ["``", "`", ""].each do |left| # delete the opener
      lines[at] = left
      walk(lines, cache).should eq(fresh(lines))
    end
  end

  # Every tag the highlighter does not know has the same rules, so the
  # language alone does not say that a fence has become a recipe.
  it "re-reads a fence's lines when its tag becomes recipe, and when it stops being one" do
    lines = ["```recip", "Archive [[Inbox]] with \"x\"", "```"]
    cache = Burl::UI::BodyTokens::LineCache.new
    walk(lines, cache)
    ["```recipe", "```recipes", "```recipe"].each do |opener|
      lines[0] = opener
      walk(lines, cache).should eq(fresh(lines))
    end
  end

  it "walks only the edited line when nothing it carries changes" do
    lines = (1..300).map { |i| "Plain prose line #{i} with *one* word stressed." }
    cache = Burl::UI::BodyTokens::LineCache.new
    walk(lines, cache)
    cache.misses.should eq(300)
    lines[150] = lines[150] + "x"
    walk(lines, cache).should eq(fresh(lines))
    cache.misses.should eq(1)
    cache.hits.should eq(299)
  end

  it "starts empty for a walk of another kind" do
    lines = ["# x", "/* y"]
    cache = Burl::UI::BodyTokens::LineCache.new
    walk(lines, cache)
    language = RaylibWidgets::SyntaxHighlighter.language("c")
    walk(lines, cache, false, language).should eq(fresh(lines, false, language))
    cache.hits.should eq(0)
  end
end

describe "Burl::UI::BodyTokens::LineCache across a change of language" do
  # A code line's cache key is its text and the delimiter open at its
  # start, not the language, so only the scope check at the start of a
  # walk keeps one language's tokens out of another's. A note whose
  # extension changes from .c to .py is walked again with the same cache.
  it "tokenizes every line again when the same lines are walked in another language" do
    lines = ["# x = 1", "// y", "def f(): pass"]
    c = RaylibWidgets::SyntaxHighlighter.language("c")
    python = RaylibWidgets::SyntaxHighlighter.language("py")
    fresh(lines, false, c).should_not eq(fresh(lines, false, python))
    cache = Burl::UI::BodyTokens::LineCache.new
    walk(lines, cache, false, c)
    walk(lines, cache, false, python).should eq(fresh(lines, false, python))
    cache.hits.should eq(0)
  end
end
