require "./spec_helper"
require "../src/burl/serve"

# What a Serve panel, the footer and a router's page say was done with a code
# (Paul, REVIEW 3026 item 4): the lines, which are drawn, and what a person's
# answer clears.

private alias UseKind = Burl::Serve::CodeUses::Kind

private class UsesClock
  property now = Time.utc(2026, 12, 25, 14, 32, 0)

  def proc : Proc(Time)
    -> { @now }
  end
end

private def uses_at(clock : UsesClock, max : Int32 = Burl::Serve::CodeUses::MAX_LINES) : Burl::Serve::CodeUses
  Burl::Serve::CodeUses.new(clock: clock.proc, max_lines: max)
end

private def drawn(uses : Burl::Serve::CodeUses) : Array({UseKind, String, Int32})
  uses.view.lines.map { |line| {line.kind, line.address, line.count} }
end

describe Burl::Serve::CodeUses do
  it "keeps one line for each address and each thing done, with how often and the last time" do
    clock = UsesClock.new
    uses = uses_at(clock)
    uses.empty?.should be_true
    uses.foremost.should be_nil
    3.times do
      uses.note!(UseKind::Fetched, "192.168.1.77")
      clock.now += 1.minute
    end
    uses.note!(UseKind::Fetched, "192.168.1.78")
    uses.note!(UseKind::Sent, "192.168.1.77")
    drawn(uses).should eq([{UseKind::Fetched, "192.168.1.77", 3}, {UseKind::Fetched, "192.168.1.78", 1}, {UseKind::Sent, "192.168.1.77", 1}])
    uses.view.lines.first.at.should eq(Time.utc(2026, 12, 25, 14, 34, 0))
  end

  it "says an address connected only while it did nothing else" do
    uses = uses_at(UsesClock.new)
    uses.note!(UseKind::Connected, "192.168.1.77")
    uses.note!(UseKind::Connected, "192.168.1.78")
    uses.note!(UseKind::Fetched, "192.168.1.77")
    uses.note!(UseKind::Connected, "192.168.1.77")
    drawn(uses).should eq([{UseKind::Connected, "192.168.1.78", 1}, {UseKind::Fetched, "192.168.1.77", 1}])
  end

  it "draws a fetch and a send however many small requests come before and after" do
    clock = UsesClock.new
    uses = uses_at(clock, max: 20)
    50.times { |i| uses.note!(UseKind::AskedToLink, "10.0.0.#{i}") }
    clock.now += 1.minute
    uses.note!(UseKind::Fetched, "192.168.1.77")
    uses.note!(UseKind::Sent, "192.168.1.78")
    clock.now += 1.minute
    50.times { |i| uses.note!(UseKind::Connected, "10.0.1.#{i}") }
    view = uses.view
    view.lines.count { |line| {UseKind::Fetched, UseKind::Sent}.includes?(line.kind) }.should eq(2)
    view.lines.size.should eq(Burl::Serve::CodeUses::DRAWN)
    view.more.should eq(98)
    view.more_moved.should eq(0)
    uses.foremost.not_nil!.kind.moved?.should be_true
  end

  it "counts, of the lines it has no room for, the ones that fetched or sent something" do
    clock = UsesClock.new
    uses = uses_at(clock, max: 6)
    9.times do |i|
      clock.now += 1.minute
      uses.note!(UseKind::FetchedPart, "10.0.0.#{i}")
    end
    uses.note!(UseKind::AskedToLink, "10.0.0.99")
    view = uses.view
    view.lines.size.should eq(4)
    view.more.should eq(6)
    view.more_moved.should eq(5)
  end

  it "says how many more fetched or sent something when a second address leaves no room for a whole fetch" do
    clock = UsesClock.new
    uses = uses_at(clock)
    uses.note!(UseKind::Fetched, "192.168.1.77")
    3.times do |i|
      clock.now += 1.minute
      {UseKind::FetchedPart, UseKind::Sent, UseKind::Fetched}.each { |kind| uses.note!(kind, "192.168.1.8#{i}") }
      view = uses.view
      all = 1 + 3 * (i + 1)
      {view.lines.size, view.more, view.more_moved}.should eq({4, all - 4, all - 4})
    end
    uses.view.lines.any?(&.address.==("192.168.1.77")).should be_false
  end

  it "draws fetches before sign-ins, and sign-ins before the rest, when there are too many" do
    clock = UsesClock.new
    uses = uses_at(clock)
    uses.note!(UseKind::Fetched, "192.168.1.77")
    5.times do |i|
      clock.now += 1.minute
      uses.note!(UseKind::SignedIn, "10.0.0.#{i}")
    end
    uses.note!(UseKind::AskedToSignIn, "10.0.0.9")
    drawn(uses).first.should eq({UseKind::Fetched, "192.168.1.77", 1})
    uses.view.lines.count(&.kind.signed_in?).should eq(3)
    uses.foremost.not_nil!.kind.should eq(UseKind::Fetched)
  end

  it "clears the lines a person saw, and keeps a use that came since" do
    clock = UsesClock.new
    uses = uses_at(clock)
    2.times { uses.note!(UseKind::Fetched, "192.168.1.77") }
    uses.note!(UseKind::SignedIn, "192.168.1.77")
    seen = uses.view.seen
    clock.now += 1.minute
    uses.note!(UseKind::Fetched, "192.168.1.77")
    uses.note!(UseKind::Sent, "192.168.1.78")
    before = uses.version
    uses.clear!(seen)
    uses.version.should be > before
    drawn(uses).should eq([{UseKind::Fetched, "192.168.1.77", 1}, {UseKind::Sent, "192.168.1.78", 1}])
    uses.clear!(uses.view.seen)
    uses.empty?.should be_true
  end

  it "does not clear a line that was not drawn" do
    uses = uses_at(UsesClock.new)
    6.times { |i| uses.note!(UseKind::Fetched, "10.0.0.#{i}") }
    uses.clear!(uses.view.seen)
    drawn(uses).size.should eq(2)
  end

  it "reads back what a window says it drew, and nothing else" do
    seen = [{12_i64, 3}, {15_i64, 1}]
    text = Burl::Serve::CodeUses.seen_text(seen)
    text.should eq("12:3,15:1")
    Burl::Serve::CodeUses.seen_from(text).should eq(seen)
    Burl::Serve::CodeUses.seen_from("").should eq([] of {Int64, Int32})
    {"12", "12:", "a:1", "12:3,", "12:99999999999"}.each { |bad| {bad, Burl::Serve::CodeUses.seen_from(bad)}.should eq({bad, nil}) }
  end

  it "keeps an address on one line and short, and one computer's two spellings together" do
    uses = uses_at(UsesClock.new)
    uses.note!(UseKind::Fetched, "10.0.0.1\n\e[31mhello\u202e" + "x" * 500)
    line = uses.view.lines.first.address
    line.size.should be <= Burl::Serve::CodeUses::MAX_ADDRESS
    line.each_char.any?(&.control?).should be_false
    line.should_not contain("\u202e")
    uses.note!(UseKind::Sent, "::ffff:192.0.2.7")
    uses.note!(UseKind::Sent, "192.0.2.7")
    uses.view.lines.select(&.kind.sent?).map { |sent| {sent.address, sent.count} }.should eq([{"192.0.2.7", 2}])
  end
end

describe Burl::Serve::CodeUse::Output do
  it "writes until access is ended, then drops the connection and writes no more" do
    wire = IO::Memory.new
    response = HTTP::Server::Response.new(wire)
    ended = false
    use = Burl::Serve::CodeUse.new(Burl::Serve::CodeUses.new, "192.168.1.77", -> { ended })
    response.output = Burl::Serve::CodeUse::Output.new(response, response.output, use)
    response.content_length = 8
    response.output.write("four".to_slice)
    response.output.flush
    wire.to_s.should end_with("four")
    ended = true
    expect_raises(Burl::Serve::CodeUse::Ended) { response.output.write("more".to_slice) }
    wire.closed?.should be_true
    response.closed?.should be_true
    response.output.close
  end
end
