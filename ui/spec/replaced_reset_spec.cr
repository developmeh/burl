require "./spec_helper"
require "../src/burl_ui/*"

# Plan 285 backlog (burl-support2, read off source, low): "`#reset_replaced_state!`
# clears `@keep_failed` and `@keep_ran` but not `@failed_entries` or
# `@refused_lost`", so a failed keep's text could be written under the next
# notebook's name after a switch. On master the reset ends in
# `#forget_away_file!`, which empties both (since ec284c1d5, 2026-11-17): the
# backlog's reading missed that call. This pins it, so a reset that stops
# calling it, or a forget that stops clearing them, goes red.
class Burl::UI::App
  def rr_remember_failed_keep!(entries : Array(Recovered::Entry)) : Nil
    @failed_entries = entries
    @refused_lost = entries
    @keep_failed = true
    @keep_ran = true
  end

  def rr_reset! : Nil
    reset_replaced_state!
  end

  def rr_failed_entries : Array(Recovered::Entry)
    @failed_entries
  end

  def rr_refused_lost : Array(Recovered::Entry)
    @refused_lost
  end
end

describe "leaving a notebook after a failed keep (#reset_replaced_state!)" do
  it "forgets the failed keep's text and the refused quit, so neither reaches the next notebook" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          notes.create(nil, "Typed", "first line", format: "markdown")
          db.save
          app = Burl::UI::App.new(notes, db)
          left = [Burl::UI::Recovered::Entry.new("Typed (body)", "the left notebook's text")]
          app.rr_remember_failed_keep!(left)
          app.rr_failed_entries.should eq(left)

          app.rr_reset!

          app.rr_failed_entries.should be_empty
          app.rr_refused_lost.should be_empty
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
