require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"

# The notice that a code was used (Paul, REVIEW 3026 item 4, drawings 7 to 9):
# its words, the footer, and what "It was me" and End access do. The drawing is
# the render scenarios'.

private alias UseWords = Burl::UI::CodeUseWords
private alias NoticeKind = Burl::Serve::CodeUses::Kind
private alias Left = Burl::UI::CodeUseWords::Access

class Burl::UI::App
  def cun_footer : String?
    serving_status_text
  end

  def cun_saw! : Nil
    saw_code_uses!(code_uses.view.seen, Set(Int32).new)
  end

  def cun_start!(gate : Burl::Serve::Gate) : Burl::Serve::Host
    @serve_host = serve_host_for(gate, Burl::Serve::HostKey.generate).tap(&.code_uses=(code_uses))
  end

  def cun_stop! : Nil
    stop_serving!
  end

  def cun_scrolls? : Bool
    @code_uses_reveal
  end

  def cun_notice : String?
    serve_notice_text
  end
end

private NOTICE_NOW = Time.local(2026, 12, 25, 15, 0, 0)

private def use(kind : String, count : Int32 = 1, at : Time = Time.local(2026, 12, 25, 14, 32, 0), id : Int64 = 1_i64) : UseWords::Use
  UseWords::Use.new(id, kind, "192.168.1.77", count, at)
end

private def with_notice_app(&)
  with_test_db do |db|
    app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
    begin
      yield app
    ensure
      app.cun_stop!
    end
  end
end

describe Burl::UI::CodeUseWords do
  it "has words for every kind of use" do
    NoticeKind.values.map(&.to_s.underscore).sort!.should eq(UseWords::DID.keys.sort!)
  end

  it "says the time, the address and what was done, and how often past once" do
    UseWords.line(use("fetched"), NOTICE_NOW).should eq("14:32  192.168.1.77 fetched this whole notebook")
    UseWords.line(use("fetched", 3), NOTICE_NOW).should eq("14:32  192.168.1.77 fetched this whole notebook (3 times)")
    UseWords.router_line(use("fetched"), NOTICE_NOW).should eq("14:32  192.168.1.77 fetched the whole notebook")
    UseWords.footer(use("signed_in"), NOTICE_NOW).should eq("192.168.1.77 signed in with a browser at 14:32")
    UseWords.line(use("connected"), NOTICE_NOW + 1.day).should eq("Dec 25 14:32  192.168.1.77 connected with the code")
  end

  it "says how many more there are, and how many of those fetched or sent something" do
    UseWords.more(0, 0).should be_nil
    UseWords.more(2, 0).should eq("2 more")
    UseWords.more(9, 4).should eq("9 more, 4 of them fetched or sent something")
  end

  it "says what End access would end, or that nothing is left to end" do
    UseWords.ends(Left.new(true, 1), that: true).should eq("Not you? This ends the code and that sign-in.")
    UseWords.ends(Left.new(true)).should eq("Not you? This ends the code.")
    UseWords.ends(Left.new(true, 1, 1, 2)).should eq("Not you? This ends the code and every browser sign-in to this notebook.")
    UseWords.ends(Left.new(true, 2), that: true).should eq("Not you? This ends the code and every browser sign-in to this notebook.")
    UseWords.ends(Left.new(true, 2), "Recipes").should eq("Not you? This ends the code and every browser sign-in for Recipes.")
    UseWords.ends(Left.new(false, 1), "Recipes").should eq("Not you? This ends every browser sign-in for Recipes.")
    UseWords.ends(Left.new(true, requests: 1)).should eq("Not you? This ends the code and the request to pair.")
    UseWords.ends(Left.new(true, 1, requests: 2), that: true).should eq("Not you? This ends the code, that sign-in and every request to pair.")
    UseWords.ends(Left.new(requests: 1), "Recipes").should eq("Not you? This ends the request to pair.")
    UseWords.ends(Left.new(sending: 1)).should eq("Not you? This stops what is still being sent.")
    UseWords.ends(Left.new).should eq("Not you? The code has stopped and no browser is signed in.")
  end

  it "has nothing left to end only when everything is known to be over" do
    Left.new.none?.should be_true
    {Left.new(true), Left.new(browsers: 1), Left.new(links: 1), Left.new(sending: 1), Left.new(links: nil), Left.new(sending: nil),
     Left.new(requests: 1)}.each do |left|
      {left, left.none?}.should eq({left, false})
    end
    UseWords.ends(Left.new(sending: nil)).should be_nil
  end

  it "says that sign-in only where one line names the one there was" do
    UseWords.one_sign_in?([use("fetched"), use("signed_in")], 0).should be_true
    UseWords.one_sign_in?([use("fetched")], 0).should be_false
    UseWords.one_sign_in?([use("signed_in", 2)], 0).should be_false
    UseWords.one_sign_in?([use("signed_in"), use("signed_in")], 0).should be_false
    UseWords.one_sign_in?([use("signed_in")], 1).should be_false
  end

  it "folds away the least telling lines first" do
    uses = [use("fetched", id: 1_i64), use("asked_to_link", id: 2_i64), use("signed_in", id: 3_i64), use("sent", id: 4_i64)]
    drawn, more, moved = UseWords.fold(uses, 2)
    {drawn.map(&.id), more, moved}.should eq({[1_i64, 4_i64], 2, 0})
    drawn, more, moved = UseWords.fold(uses, 1)
    {drawn.map(&.id), more, moved}.should eq({[4_i64], 3, 1})
  end
end

describe "the notice in burl" do
  it "takes the code's place in the footer, and stays after Stop until it is answered" do
    with_notice_app do |app|
      app.cun_footer.should be_nil
      app.code_uses.note!(NoticeKind::Fetched, "192.168.1.77")
      app.code_uses.note!(NoticeKind::AskedToLink, "192.168.1.78")
      app.cun_footer.not_nil!.should start_with("192.168.1.77 fetched this whole notebook at ")
      app.footer_file_notice.should eq(app.cun_footer)
      app.cun_saw!
      app.code_uses.note!(NoticeKind::Sent, "192.168.1.77")
      app.code_was_me!
      app.code_uses.view.lines.map(&.kind).should eq([NoticeKind::Sent])
      app.cun_saw!
      app.code_was_me!
      app.cun_footer.should be_nil
      app.footer_file_notice.should be_nil
    end
  end

  it "keeps a line that was scrolled away when a person answers, until it was on the screen" do
    with_notice_app do |app|
      app.code_uses.note!(NoticeKind::Fetched, "192.168.1.77")
      app.code_uses.note!(NoticeKind::Sent, "192.168.1.78")
      app.saw_code_uses!(app.code_uses.view.seen, Set{0})
      app.code_was_me!
      app.cun_scrolls?.should be_true
      app.code_uses.view.lines.map(&.kind).should eq([NoticeKind::Fetched])
      app.cun_saw!
      app.code_uses.note!(NoticeKind::Fetched, "192.168.1.77")
      app.saw_code_uses!(app.code_uses.view.seen, Set{0})
      app.code_was_me!
      app.code_uses.view.lines.map(&.count).should eq([1])
      app.cun_saw!
      app.code_was_me!
      app.code_uses.empty?.should be_true
      app.code_uses.note!(NoticeKind::Fetched, "192.168.1.77")
      app.cun_scrolls?.should be_false
    end
  end

  it "after Stop, says what is still being sent and ends that" do
    with_notice_app do |app|
      gate = Burl::Serve::Gate.new(on_demand: true)
      gate.show!
      app.cun_start!(gate)
      use = Burl::Serve::CodeUse.new(app.code_uses, "192.168.1.77", -> { false })
      app.code_access.should eq(Left.new(true, sending: 1))
      app.cun_stop!
      app.code_access.should eq(Left.new(sending: 1))
      app.end_code_access!
      use.ended?.should be_true
      app.code_access.none?.should be_true
    end
  end

  it "ends access, clears what was on the screen and says it is done" do
    with_notice_app do |app|
      gate = Burl::Serve::Gate.new(on_demand: true)
      gate.show!
      app.cun_start!(gate)
      app.code_uses.note!(NoticeKind::Fetched, "192.168.1.77")
      app.cun_saw!
      app.end_code_access!
      gate.showing?.should be_false
      app.code_uses.empty?.should be_true
      app.cun_notice.should eq("Access ended. What was fetched stays with whoever fetched it.")
    end
  end
end
