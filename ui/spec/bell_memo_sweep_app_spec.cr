require "./spec_helper"
require "../src/burl_ui/*"

# Plan 1509 (i), burl-support2's question about `Bell::Memo`: does a
# refresh whose bell summary was reused let `refresh_seen!`'s sweep drop
# the unseen notes' diffs, so the next compute works them all out again?
# Measured on the box: it does not. `Seen#unseen_ids`, which every refresh
# calls before the bell, asks the memo for each unseen note's diff, so the
# sweep keeps them whether or not the bell computed. This holds that
# property: a refresh that reuses the summary, then a compute, works out
# only the newly changed note's diff.
class Burl::Seen::Memo
  # How many diffs were worked out rather than found, since the spec last
  # reset the count.
  class_property bms_misses = 0

  def fetch(key : {Int64, String, String}, & : -> Array(Burl::Seen::Change)?) : Array(Burl::Seen::Change)?
    self.class.bms_misses += 1 unless @diffs.has_key?(key)
    previous_def { yield }
  end
end

class Burl::UI::App
  def bms_refresh! : Nil
    refresh_seen!
  end

  def bms_memo_size : Int32
    @seen_memo.size
  end

  def bms_bell : Burl::Bell::Summary?
    @bell
  end

  def bms_computed : Int32
    @bell_memo.try(&.computed) || 0
  end
end

describe "the seen memo across a reused bell summary (plan 1509 (i))" do
  it "keeps the unseen notes' diffs through a refresh that reused the summary, so the next compute works out only the new one" do
    previous = ENV["BURL_UI_SETTINGS"]?
    with_test_dir do |dir|
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      begin
        with_test_db do |db|
          notes = Burl::Notes.new(db.db)
          Burl::Seen.new(db.db, notes).enable!
          ids = (1..5).map { |i| notes.create(nil, "Note #{i}", body: "first version of #{i}").id }
          db.save
          app = Burl::UI::App.new(notes, db)
          app.bms_refresh!
          # Every note looked at as it is now, so only what changes below is
          # unseen. (The first refresh's catch-up was assumed to do this, and
          # left one note unseen: the first run counted 5 changed, not 4.)
          looked = Burl::Seen.new(db.db, notes)
          ids.each { |id| looked.mark!(id) }
          app.bms_refresh!
          app.bms_bell.not_nil!.changed.should eq(0)
          ids[0, 4].each { |id| notes.set_body(id, "changed since you looked") }
          app.bms_refresh!                           # four unseen notes, each diffed for the bell's rows
          app.bms_bell.not_nil!.changed.should eq(4) # the fixture fired
          app.bms_memo_size.should eq(4)
          computed = app.bms_computed
          app.bms_refresh!                     # nothing changed: the summary is reused
          app.bms_computed.should eq(computed) # the fixture fired: it was reused
          app.bms_memo_size.should eq(4)
          notes.set_body(ids[4], "the fifth, changed too")
          Burl::Seen::Memo.bms_misses = 0
          app.bms_refresh! # a compute: the four are found, the fifth is worked out
          app.bms_bell.not_nil!.changed.should eq(5)
          Burl::Seen::Memo.bms_misses.should eq(1)
        end
      ensure
        previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
      end
    end
  end
end
