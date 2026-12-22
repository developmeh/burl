require "./spec_helper"

# Epic RECIPES 2 (note 2883), the shared unit: a field of what a name
# holds, `task.due` or `call[Due date]` (SPEC 1, *The fields of each
# type*; SPEC 2, *Fields*). Each example says what was predicted.

private def lexed(line : String) : Array({BurlRecipe::TokenKind, String})
  BurlRecipe::Lexer.tokens(line).map { |t| {t.kind, t.text} }
end

describe BurlRecipe::Fields do
  # Predicted: a name, then a dot and a word or a column in brackets.
  # Whether the name is bound is the caller's to know, so a word such as
  # todo.txt has the shape too.
  it "splits a field into its name and what follows" do
    BurlRecipe::Fields.ref("late.due").should eq BurlRecipe::Fields::Ref.new("late", "due")
    BurlRecipe::Fields.ref("call[Due date]").should eq BurlRecipe::Fields::Ref.new("call", "Due date")
    BurlRecipe::Fields.ref("todo.txt").should eq BurlRecipe::Fields::Ref.new("todo", "txt")
    {".link", "late", "late.", "2026.1", "[Due date]", "a b.c"}.each do |text|
      BurlRecipe::Fields.ref(text).should be_nil
    end
  end

  it "gives each type's fields their kinds" do
    BurlRecipe::Fields.kind(BurlRecipe::Kind::Task, "due").should eq BurlRecipe::Kind::Date
    BurlRecipe::Fields.kind(BurlRecipe::Kind::Task, "note").should eq BurlRecipe::Kind::Note
    BurlRecipe::Fields.kind(BurlRecipe::Kind::Note, "parent").should eq BurlRecipe::Kind::Note
    BurlRecipe::Fields.kind(BurlRecipe::Kind::Row, "Any column").should eq BurlRecipe::Kind::Text
    BurlRecipe::Fields.kind(BurlRecipe::Kind::Task, "colour").should be_nil
    BurlRecipe::Fields.kind(BurlRecipe::Kind::Tasks, "due").should be_nil
  end

  # Predicted: the mark lists the fields the type has; a list has none,
  # and says so.
  it "says which fields a type has" do
    BurlRecipe::Fields.problem(BurlRecipe::Fields::Ref.new("part", "colour"), BurlRecipe::Kind::Line)
      .should eq "colour is no field of a line; its fields are text, note."
    BurlRecipe::Fields.problem(BurlRecipe::Fields::Ref.new("late", "due"), BurlRecipe::Kind::Tasks)
      .should eq "late is tasks, and a list has no fields. Take one item first, as Decompose late as first and rest."
    BurlRecipe::Fields.problem(BurlRecipe::Fields::Ref.new("late", "due"), BurlRecipe::Kind::Task).should be_nil
  end
end

describe "BurlRecipe::Lexer, a column in brackets" do
  # Predicted: one word, spaces included, when the bracket follows a name;
  # JSON, a link and an unclosed bracket read as they did.
  it "keeps a name and its column together" do
    lexed("Rename x to call[Due date]").last.should eq({BurlRecipe::TokenKind::Word, "call[Due date]"})
    lexed("Use call[a [b] c] as d").map(&.[1]).should eq ["Use", "call[a [b] c]", "as", "d"]
    lexed("Add rows with call[Due date]:").last[1].should eq "call[Due date]:"
    lexed("Use call[Due date").map(&.[1]).should eq ["Use", "call[Due", "date"]
    lexed(%(Use [{"a": "b"}])).last[0].should eq BurlRecipe::TokenKind::Json
    lexed("Use a [[Log]]").last[0].should eq BurlRecipe::TokenKind::Link
  end
end
