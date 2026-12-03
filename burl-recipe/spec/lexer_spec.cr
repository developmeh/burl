require "./spec_helper"

private def kinds(line : String) : Array({BurlRecipe::TokenKind, String})
  BurlRecipe::Lexer.tokens(line).map { |t| {t.kind, t.text} }
end

describe BurlRecipe::Lexer do
  it "reads words, links and quoted values, as recipes always have" do
    kinds(%(Make note "{today}" under [[Journal]] as today)).should eq [
      {BurlRecipe::TokenKind::Word, "Make"},
      {BurlRecipe::TokenKind::Word, "note"},
      {BurlRecipe::TokenKind::Quoted, "{today}"},
      {BurlRecipe::TokenKind::Word, "under"},
      {BurlRecipe::TokenKind::Link, "[[Journal]]"},
      {BurlRecipe::TokenKind::Word, "as"},
      {BurlRecipe::TokenKind::Word, "today"},
    ]
  end

  it "marks a quote the line ends inside as not closed" do
    token = BurlRecipe::Lexer.tokens(%(Rename [[A]] to "half)).last
    token.kind.quoted?.should be_true
    token.closed.should be_false
  end

  it "reads a JSON object on the line as one value" do
    token = BurlRecipe::Lexer.tokens(%(Make people from {"name": "Ana", "tags": ["a]"]} as p))[3]
    token.kind.json?.should be_true
    token.text.should eq %({"name": "Ana", "tags": ["a]"]})
    token.closed.should be_true
  end

  it "reads a JSON array of objects as one value" do
    token = BurlRecipe::Lexer.tokens(%(Make people from [{"name": "Ana"}, {"name": "Ben"}]))[3]
    token.kind.json?.should be_true
    token.closed.should be_true
  end

  it "keeps a link a link, though it starts with a bracket" do
    kinds("Archive [[Old]]").last.should eq({BurlRecipe::TokenKind::Link, "[[Old]]"})
  end

  # A person typing a link has `[[Sec` on the line before the `]]`. That
  # is not JSON, and marking it as JSON would flash a wrong reason under
  # every link while it is typed (render scenarios recipe-complete-same-slot
  # and recipe-complete-slot-note caught this).
  it "reads a link still being typed as a word, not JSON" do
    token = BurlRecipe::Lexer.tokens("  Rename [[Sec").last
    {token.kind, token.text}.should eq({BurlRecipe::TokenKind::Word, "[[Sec"})
  end

  it "marks JSON that does not parse, and JSON the line ends inside" do
    BurlRecipe::Lexer.tokens(%(Use {"name": })).last.closed.should be_false
    BurlRecipe::Lexer.tokens(%(Use {"name": "Ana")).last.closed.should be_false
  end

  it "reads a transclusion as a word, not a link" do
    kinds("Show ![[Picture]]").last[0].should eq BurlRecipe::TokenKind::Word
  end

  it "gives each token its columns in the line" do
    token = BurlRecipe::Lexer.tokens("  Archive [[Old]]").last
    {token.start, token.stop}.should eq({10, 17})
  end
end
