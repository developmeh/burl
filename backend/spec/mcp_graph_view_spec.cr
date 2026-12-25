require "./spec_helper"
require "../src/burl/mcp"

# `burl_links_graph` failed with "Missing hash key" as soon as one saved
# view held a resolved link: views are not nodes, and their links were
# still made into edges (audit, note 3045).

private def graph_args(value) : JSON::Any
  JSON.parse(value.to_json)
end

private def with_linking_view(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    tools = Burl::MCP::Tools.new(notes, db)
    target = notes.create(nil, "Q", body: "x")
    view = JSON.parse(tools.call("burl_view_create", graph_args({find: "zzz [[Q]]"})))
    yield tools, notes, target, view["id"].as_i64
  end
end

private def graph(tools, arguments) : JSON::Any
  JSON.parse(tools.call("burl_links_graph", graph_args(arguments)))
end

describe "burl_links_graph beside a saved view" do
  it "answers for the whole notebook, with no node or edge for the view" do
    with_linking_view do |tools, _notes, _target, view|
      answer = graph(tools, NamedTuple.new)
      answer["nodes"].as_a.map(&.["id"].as_i64?).should_not contain(view)
      answer["edges"].as_a.should be_empty
    end
  end

  it "answers around a note the view links to" do
    with_linking_view do |tools, _notes, target, _view|
      graph(tools, {id: target.id})["node_count"].as_i.should eq(1)
    end
  end

  it "draws no shadow for a link to a view" do
    with_linking_view do |tools, notes, _target, view|
      notes.create(nil, "Pointer", body: "[[#{notes.find(view).not_nil!.title}]]")
      graph(tools, NamedTuple.new)["edges"].as_a.map(&.["kind"].as_s).should_not contain("link")
    end
  end

  it "says so when asked around a view" do
    with_linking_view do |tools, _notes, _target, view|
      expect_raises(Burl::MCP::Tools::ToolFailure, /saved view/) do
        graph(tools, {id: view})
      end
    end
  end
end
