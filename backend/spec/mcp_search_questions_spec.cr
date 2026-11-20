require "./spec_helper"
require "../src/burl/mcp"

# Plan 369's backlog Q3: burl_search_query reaches questions through the
# questions kind and a state term in a group, and its description and its
# refusal for a bad group term now say so. Each example below is the
# behaviour the description describes, so a change to either shows red.

private QUESTIONS_BODY = <<-MD
  Intro line.

  ## Ship it? {single}

  - [ ] Yes
  - [ ] No

  ## Name it? {single}

  - [x] Juniper
  - [ ] Oak
  MD

private def with_questions(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    asks = notes.create(nil, "Asks", body: QUESTIONS_BODY)
    notes.create(nil, "Plain", body: "Nothing to ask.")
    yield Burl::MCP::Tools.new(notes, db), asks.id
  end
end

# The question heading lines a query matched, as [line, text].
private def question_lines(tools : Burl::MCP::Tools, arguments : String) : Array({Int32, String})
  merged = %(#{arguments.rchop},"include_lines":true})
  JSON.parse(tools.call("burl_search_query", JSON.parse(merged)))["lines"]["lines"].as_a
    .select { |row| row["reasons"].as_a.map(&.as_s).includes?("questions") }
    .map { |row| {row["line"].as_i, row["text"].as_s} }
end

describe "burl_search_query and questions (plan 369 backlog Q3)" do
  it "lists every question's heading under the questions kind" do
    with_questions do |tools|
      question_lines(tools, %({"kind":["questions"]}))
        .should eq([{2, "## Ship it? {single}"}, {7, "## Name it? {single}"}])
    end
  end

  it "narrows to unanswered with ?open and to answered with ?done, as group terms" do
    with_questions do |tools|
      question_lines(tools, %({"kind":["questions"],"group":[{"join":"all","terms":["?open"]}]}))
        .should eq([{2, "## Ship it? {single}"}])
      question_lines(tools, %({"kind":["questions"],"group":[{"join":"all","terms":["?done"]}]}))
        .should eq([{7, "## Name it? {single}"}])
    end
  end

  # The drawer's rule (Paul, 2026-10-11: typing ?open turns the questions
  # toggle on), applied to a query an agent builds in one call
  # (burl-coordinator, 2026-11-19). Until then this answered nothing,
  # silently. Both tools build through the same query, so both carry it.
  it "turns the questions kind on for a state term, as the drawer does" do
    with_questions do |tools|
      answer = JSON.parse(tools.call("burl_search_query",
        JSON.parse(%({"group":[{"join":"all","terms":["?open"]}],"include_lines":true}))))
      answer["query"].as_a.map(&.as_s).should contain("kind:questions")
      question_lines(tools, %({"group":[{"join":"all","terms":["?open"]}]}))
        .should eq([{2, "## Ship it? {single}"}])
    end
  end

  it "stores the questions kind in a view made from a state term alone" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      notes.create(nil, "Asks", body: QUESTIONS_BODY)
      tools = Burl::MCP::Tools.new(notes, db)
      made = JSON.parse(tools.call("burl_view_create",
        JSON.parse(%({"group":[{"join":"all","terms":["?open"]}]}))))
      notes.find(made["id"].as_i64).not_nil!.body.lines.should contain("kind:questions")
    end
  end

  # The control: a query with no question term keeps exactly the kinds it
  # was given, so the rule cannot pass by adding the kind everywhere.
  it "leaves the kinds alone when no term is a question state" do
    with_questions do |tools|
      answer = JSON.parse(tools.call("burl_search_query", JSON.parse(%({"find":"Intro"}))))
      answer["query"].as_a.map(&.as_s).should_not contain("kind:questions")
    end
  end

  it "names the question states when it refuses a group term" do
    with_questions do |tools|
      error = expect_raises(Burl::MCP::Tools::ToolFailure) do
        tools.call("burl_search_query",
          JSON.parse(%({"kind":["questions"],"group":[{"join":"all","terms":["?bogus"]}]})))
      end
      message = error.message.not_nil!
      {"?open", "?done", "?stale", %(got "?bogus")}.each { |word| message.should contain(word) }
    end
  end

  it "says in its description how questions are searched" do
    query = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == "burl_search_query" }.not_nil!
    {"kind [\"questions\"]", "?open", "?done", "?stale",
     "A state term turns the questions kind on"}.each do |words|
      query.description.should contain(words)
    end
  end

  it "says in both tools' group schemas that a group term may be a question state" do
    {"burl_search_query", "burl_view_create"}.each do |name|
      definition = Burl::MCP::Tools::DEFINITIONS.find { |d| d.name == name }.not_nil!
      terms = JSON.parse(definition.input_schema)["properties"]["group"]["items"]["properties"]["terms"]
      terms["description"].as_s.should contain("?open, ?done or ?stale, which turns the questions kind on")
    end
  end
end
