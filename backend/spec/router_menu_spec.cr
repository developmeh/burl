require "./spec_helper"
require "../src/burl/router"

# Plan 1629, ROUTER-9a: `burl-backend router menu` prints what the macOS menu bar item shows as one JSON
# line (frames menu-1 and menu-2 on REVIEW 1679), so the Objective-C helper only asks it and draws the
# answer. The words are specced here, on Linux; the item itself is the helper's.
private def rows(*states : String) : JSON::Any
  JSON.parse(states.to_a.map_with_index { |state, i| {"name" => "n#{i}", "state" => state}.to_h }.to_json)
end

private def rows : JSON::Any
  JSON.parse("[]")
end

private def waiting(count : Int32) : JSON::Any
  JSON.parse(Array.new(count) { |i| {"id" => "r#{i}"} }.to_json)
end

describe Burl::Router::Menu do
  it "says the service is not running when nothing answered" do
    menu = Burl::Router::Menu.for(nil, nil)
    {menu.title, menu.running, menu.serving, menu.waiting, menu.attention}.should eq({"burl router - not running", false, 0, 0, false})
  end

  it "counts the notebooks that are serving, not the ones attached" do
    menu = Burl::Router::Menu.for(rows("serving", "paused", "serving", "failed"), waiting(0))
    menu.title.should eq("burl router - serving 2 notebooks")
    menu.serving.should eq(2)
  end

  it "says one notebook in the singular" do
    Burl::Router::Menu.for(rows("serving"), waiting(0)).title.should eq("burl router - serving 1 notebook")
  end

  it "says when nothing is being served" do
    Burl::Router::Menu.for(rows, waiting(0)).title.should eq("burl router - no notebook is being served")
    Burl::Router::Menu.for(rows("paused"), waiting(0)).title.should eq("burl router - no notebook is being served")
  end

  it "adds the pair requests waiting, and asks for attention" do
    one = Burl::Router::Menu.for(rows("serving", "serving"), waiting(1))
    one.title.should eq("burl router - serving 2 notebooks - 1 waiting to pair")
    one.attention.should be_true
    Burl::Router::Menu.for(rows("serving"), waiting(3)).title.should end_with(" - 3 waiting to pair")
  end

  it "does not ask for attention when nothing waits" do
    Burl::Router::Menu.for(rows("serving"), waiting(0)).attention.should be_false
  end

  it "is one JSON line with the fields the helper reads" do
    line = Burl::Router::Menu.for(rows("serving"), waiting(2)).to_json
    line.should_not contain("\n")
    parsed = JSON.parse(line)
    {parsed["title"].as_s, parsed["running"].as_bool, parsed["serving"].as_i, parsed["waiting"].as_i, parsed["attention"].as_bool}
      .should eq({"burl router - serving 1 notebook - 2 waiting to pair", true, 1, 2, true})
  end
end

describe "burl-backend router menu" do
  it "prints the not-running line, and succeeds, when no service answers" do
    dir = File.tempname("burl-router-menu")
    Dir.mkdir_p(dir)
    saved = ENV["BURL_ROUTER_SOCKET"]?
    ENV["BURL_ROUTER_SOCKET"] = File.join(dir, "none.sock")
    begin
      stdout = IO::Memory.new
      stderr = IO::Memory.new
      Burl::Router::CLI.run(["menu"], stdout, stderr).should eq(0)
      JSON.parse(stdout.to_s)["title"].as_s.should eq("burl router - not running")
      JSON.parse(stdout.to_s)["socket"].as_s.should eq(File.join(dir, "none.sock"))
      stdout.to_s.lines.size.should eq(1)
    ensure
      saved ? (ENV["BURL_ROUTER_SOCKET"] = saved) : ENV.delete("BURL_ROUTER_SOCKET")
      FileUtils.rm_rf(dir)
    end
  end

  it "names the control socket, so the helper can send it a stop without knowing where it lives" do
    Burl::Router::Menu.for(nil, nil, "/x/y.sock").socket.should eq("/x/y.sock")
    JSON.parse(Burl::Router::Menu.for(rows("serving"), waiting(0), "/x/y.sock").to_json)["socket"].as_s.should eq("/x/y.sock")
  end

  it "refuses an argument it does not take" do
    stdout = IO::Memory.new
    stderr = IO::Memory.new
    Burl::Router::CLI.run(["menu", "now"], stdout, stderr).should eq(1)
    stderr.to_s.should contain("usage")
  end
end
