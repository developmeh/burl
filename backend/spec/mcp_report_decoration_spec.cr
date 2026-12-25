require "./spec_helper"
require "../src/burl/mcp"

# `burl_merge_report` answered `empty` true for a copy whose only changes
# were its shaders or bindings, and listed none of them, though a drain
# applies them (audit, note 3045).

private def report_args(value) : JSON::Any
  JSON.parse(value.to_json)
end

private def with_copy(&)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    notes.create(nil, "Alpha", body: "one")
    path = File.tempname("burl-report", ".burl")
    begin
      db.save
      db.publish_copy_to(path)
      yield Burl::MCP::Tools.new(notes, db), path
    ensure
      File.delete(path) if File.exists?(path)
    end
  end
end

private def change_the_look(path : String) : Nil
  copy = Burl::Database.open(path)
  begin
    tools = Burl::MCP::Tools.new(Burl::Notes.new(copy.db), copy)
    tools.call("burl_shader_set", report_args({name: "sh", source: "void main(){}"}))
    tools.call("burl_binding_set", report_args({region: "tree", shader: "sh"}))
    copy.save
  ensure
    copy.close
  end
end

private def report(tools, path) : JSON::Any
  JSON.parse(tools.call("burl_merge_report", report_args({path: path})))
end

describe "burl_merge_report and a copy's shaders and bindings" do
  it "lists them, and does not call the report empty" do
    with_copy do |tools, path|
      change_the_look(path)
      answer = report(tools, path)
      answer["empty"].as_bool.should be_false
      answer["decoration"].as_a.should_not be_empty
    end
  end

  it "stays empty, with an empty list, for a copy that changed nothing" do
    with_copy do |tools, path|
      answer = report(tools, path)
      answer["empty"].as_bool.should be_true
      answer["decoration"].as_a.should be_empty
    end
  end

  it "says so" do
    with_copy do |tools, _path|
      tool = tools.definitions.find! { |definition| definition.name == "burl_merge_report" }
      tool.description.should contain("decoration names")
    end
  end
end
