require "./spec_helper"
require "../src/burl_ui/router_pairs"

# The notice that a code was used on a router notebook's page (Paul, REVIEW
# 3026 item 4, drawing 9): what it asks the service, and what each button
# sends. The drawing is the router-render scenarios.

private class CodeUsesClient < Burl::Router::Control::Client
  getter asked = [] of {String, Hash(String, String)}
  property answer : JSON::Any = JSON::Any.new(nil)
  property failure : Exception? = nil

  def initialize
    super("/nonexistent.sock")
  end

  def call(cmd : String, args : Hash(String, String) = {} of String => String) : JSON::Any
    @asked << {cmd, args}
    @failure.try { |ex| raise ex }
    @answer
  end
end

private def code_uses_answer(count : Int32) : JSON::Any
  JSON.parse(%({"lines":[{"id":12,"kind":"fetched","address":"192.168.1.77","count":#{count},"at":1798209120},) +
             %({"id":15,"kind":"signed_in","address":"192.168.1.77","count":1,"at":1798209180}],) +
             %("more":2,"more_moved":1,"showing":true,"browsers":1,"links":0,"sending":2,"requests":3}))
end

private NO_CODE_USES = JSON.parse(%({"lines":[],"more":0,"more_moved":0,"showing":false,"browsers":0,"links":0,"sending":0}))

private def code_uses_page : Burl::UI::RouterWindow::PairsPage
  Burl::UI::RouterWindow::PairsPage.new("recipes", "/n/recipes/", "/home/p/recipes.burl", "serving")
end

describe "a router notebook's page: the notice that a code was used" do
  it "reads this notebook's lines, and answers for the drawn ones alone" do
    client = CodeUsesClient.new
    client.answer = code_uses_answer(3)
    page = code_uses_page
    page.code_uses.reload!(client)
    client.asked.should eq([{"code-uses", {"name" => "recipes"}}])
    notice = page.code_uses
    notice.uses.map { |use| {use.kind, use.count} }.should eq([{"fetched", 3}, {"signed_in", 1}])
    {notice.more, notice.more_moved, notice.access}.should eq({2, 1, Burl::UI::CodeUseWords::Access.new(true, 1, 0, 2, 3)})

    notice.saw!(notice.uses, [notice.uses[0]])
    client.answer = NO_CODE_USES
    page.code_was_me!(client).should be_true
    client.asked.last.should eq({"clear-code-uses", {"name" => "recipes", "seen" => "12:3"}})
    notice.uses.should be_empty
    notice.ended?.should be_false
  end

  it "ends access, and says so until the next use" do
    client = CodeUsesClient.new
    client.answer = code_uses_answer(1)
    page = code_uses_page
    page.code_uses.reload!(client)
    page.code_uses.saw!(page.code_uses.uses, page.code_uses.uses)
    client.answer = NO_CODE_USES
    page.end_code_access!(client).should be_true
    client.asked.last.should eq({"end-code-access", {"name" => "recipes", "seen" => "12:1,15:1"}})
    page.code_uses.reload!(client)
    page.code_uses.ended?.should be_true
    client.answer = code_uses_answer(1)
    page.code_uses.reload!(client)
    page.code_uses.ended?.should be_false
  end

  it "keeps the notice and the service's sentence when a press does not go through" do
    client = CodeUsesClient.new
    client.answer = code_uses_answer(1)
    page = code_uses_page
    page.code_uses.reload!(client)
    client.failure = Burl::Router::Refused.new("recipes is not being served, so no code of it is open")
    page.end_code_access!(client).should be_false
    page.error.should eq("recipes is not being served, so no code of it is open")
    page.code_uses.uses.size.should eq(2)
    page.code_uses.ended?.should be_false
  end

  it "keeps End access where a service does not say what is left" do
    client = CodeUsesClient.new
    client.answer = NO_CODE_USES
    page = code_uses_page
    page.code_uses.reload!(client)
    page.code_uses.access.none?.should be_true
    client.answer = JSON.parse(%({"lines":[],"more":0,"more_moved":0,"showing":false,"browsers":0}))
    page.code_uses.reload!(client)
    page.code_uses.access.none?.should be_false
  end

  it "has no notice from a service that does not know the question" do
    client = CodeUsesClient.new
    client.failure = Burl::Router::Refused.new("\"code-uses\" is not a router command")
    page = code_uses_page
    page.code_uses.reload!(client)
    page.code_uses.uses.should be_empty
    page.error.should be_nil
  end
end
