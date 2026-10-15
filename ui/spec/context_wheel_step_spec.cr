require "./spec_helper"
require "../src/burl_ui/*"

# Plan 283 Unit B, slice 4: a `context-wheel:` script step that scrolls
# nothing used to return in silence, and the scenario then recorded a
# golden of a column that never moved. It refuses now, naming the step's
# coordinates and why the handler declined, as `guidance-wheel:` does.
# The opposite arm, `:declines`, is the step for a scenario whose subject
# is the decline (#327's `context-scroll-nothing-to-scroll`), and it is
# the corpus that exercises a wheel that does scroll (context-scroll-to-*).
class Burl::UI::App
  def cw_step(step : String) : Nil
    run_script(step)
  end
end

private def cw_app(&)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Mine", "body")
        yield Burl::UI::App.new(notes, db)
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the context-wheel: script step (plan 283 Unit B)" do
  it "refuses a wheel over no column, naming the step and why" do
    cw_app do |app|
      expect_raises(Exception, /context-wheel: declined at \(5, 5\) where the step expects it to scroll -- scrolls=\w+ in_column=false/) do
        app.cw_step("context-wheel:5:5:3")
      end
    end
  end

  # burl-ff on 7d0feeda: `:declines` accepted ANY decline, so a wheel that
  # missed the column passed as "nothing to scroll". It now asserts the
  # decline it names: the pointer in the column, and nothing to scroll.
  it "refuses a declines step whose wheel missed the column" do
    cw_app do |app|
      expect_raises(Exception, /context-wheel: declines expects the wheel inside the column with nothing to scroll -- in_column=false/) do
        app.cw_step("context-wheel:5:5:3:declines")
      end
    end
  end

  it "refuses a fourth argument it does not know" do
    cw_app do |app|
      expect_raises(Exception, /unknown fourth argument "sideways"/) do
        app.cw_step("context-wheel:5:5:3:sideways")
      end
    end
  end
end
