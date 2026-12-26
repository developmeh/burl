require "./spec_helper"
require "../src/burl_ui/router_pairs"

# The router window's Held forks page asks for its rows without the sizes, and
# a job asks for the sizes, which take long on a large notebook. The jobs are
# held here, so each step is looked at before the next runs.

private class HfrClient < Burl::Router::Control::Client
  # One entry per question, "rows" or "sizes": shared by the job's copy.
  getter asked = [] of String
  property forks = [] of {String, Int64}
  property failures = [] of Exception

  def initialize
    super("/nonexistent.sock")
  end

  def call(cmd : String, args : Hash(String, String) = {} of String => String) : JSON::Any
    return JSON.parse(%({"forgot":true})) if cmd == "forget-fork"
    sized = args["sizes"]? != "no"
    @asked << (sized ? "sizes" : "rows")
    @failures.shift?.try { |ex| raise ex } if sized
    JSON.parse(@forks.map { |(copy, bytes)|
      {copy_id: copy, note: copy.inspect, created_at: "2026-11-19T21:12:44Z", consumed_at: nil, bytes: sized ? bytes : nil}
    }.to_json)
  end
end

private def hfr_page : {Burl::UI::RouterWindow::HeldForksPage, HfrClient, SpecHeldJobs, Burl::UI::Jobs}
  client = HfrClient.new
  client.forks = [{"new", 293_i64}, {"old", 517_i64}]
  held = SpecHeldJobs.new
  jobs = Burl::UI::Jobs.new(held.launcher)
  {Burl::UI::RouterWindow::HeldForksPage.read("recipes", client, jobs), client, held, jobs}
end

private def hfr_lines(page : Burl::UI::RouterWindow::HeldForksPage) : Array(String)
  page.cards.map(&.holds_line(false))
end

private HFR_COUNTING = ["holds: counting...", "holds: counting..."]

describe "the router's Held forks page, its sizes counted off the frame" do
  it "has its rows at once, and their sizes when the job has them" do
    page, client, held, jobs = hfr_page
    hfr_lines(page).should eq(HFR_COUNTING)
    client.asked.should eq(["rows"])

    held.run_next
    jobs.apply_finished
    hfr_lines(page).should eq(["holds 293 B", "holds 517 B"])

    # The window's own reading keeps what is known, and counts nothing again.
    page.reload!(client)
    hfr_lines(page).should eq(["holds 293 B", "holds 517 B"])
    held.bodies.should be_empty
  end

  it "asks about a fork before its size is known, and drops that count when the fork is forgotten" do
    page, client, held, jobs = hfr_page
    page.ask(1)
    page.question_body.should start_with("It frees the space only this fork uses here. If a phone")

    client.forks = [{"new", 293_i64}]
    page.forget!(client).should be_true
    hfr_lines(page).should eq(["holds: counting..."])

    held.run_next
    jobs.apply_finished
    hfr_lines(page).should eq(["holds: counting..."])
    held.run_next
    jobs.apply_finished
    hfr_lines(page).should eq(["holds 293 B"])
  end

  it "shows the service's sentence when the count fails, and does not ask again by itself" do
    page, client, held, jobs = hfr_page
    client.failures << Burl::Router::Control::Slow.new("the router service did not answer")
    held.run_next
    jobs.apply_finished
    page.error.should eq("the router service did not answer")
    hfr_lines(page).should eq(HFR_COUNTING)
    page.reload!(client)
    held.bodies.should be_empty
  end
end
