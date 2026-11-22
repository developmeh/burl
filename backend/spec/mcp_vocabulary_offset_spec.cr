require "./spec_helper"
require "../src/burl/mcp"

# Plan 284's backlog, from #539: burl_search_vocabulary listed the first
# `limit` words and had no offset, so a vocabulary longer than one page
# was unreachable past it. It now pages like every other listing.

# Five projects, used 5, 4, 3, 2 and 1 times, so most-used-first is
# a, b, c, d, e with no ties.
private BODY = (1..5).flat_map { |n| %w[a b c d e].first(6 - n).map { |tag| "task #{n} +#{tag}" } }.join("\n")

private def with_projects(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Projects", body: BODY, format: "todotxt")
    yield Burl::MCP::Tools.new(notes, db)
  end
end

private def page(tools : Burl::MCP::Tools, extra : String) : JSON::Any
  JSON.parse(tools.call("burl_search_vocabulary",
    JSON.parse(%({"family":"project","limit":2#{extra}}))))
end

private def names(answer : JSON::Any) : Array(String)
  answer["terms"].as_a.map(&.["name"].as_s)
end

describe "burl_search_vocabulary's offset (plan 284, from #539)" do
  it "lists the first page with no offset, as before, and says it was cut" do
    with_projects do |tools|
      first = page(tools, "")
      names(first).should eq(%w[a b])
      {first["count"].as_i, first["offset"].as_i, first["truncated"].as_bool}.should eq({5, 0, true})
    end
  end

  it "reaches every page after the first, and the last one says it is the last" do
    with_projects do |tools|
      names(page(tools, %(,"offset":2))).should eq(%w[c d])
      last = page(tools, %(,"offset":4))
      names(last).should eq(%w[e])
      last["truncated"].as_bool.should be_false
    end
  end

  it "answers an offset past the end with an empty page and the full count" do
    with_projects do |tools|
      past = page(tools, %(,"offset":9))
      names(past).should be_empty
      {past["count"].as_i, past["truncated"].as_bool}.should eq({5, false})
    end
  end

  it "refuses a negative offset" do
    with_projects do |tools|
      expect_raises(Burl::MCP::Tools::ToolFailure, /offset must be 0 or greater, got -1/) do
        page(tools, %(,"offset":-1))
      end
    end
  end

  it "publishes offset in its schema" do
    vocabulary = Burl::MCP::Tools::DEFINITIONS.find! { |d| d.name == "burl_search_vocabulary" }
    JSON.parse(vocabulary.input_schema)["properties"].as_h.has_key?("offset").should be_true
  end
end
