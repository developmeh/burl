require "./spec_helper"
# Everything, for `App`, on `remark_remove_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# SLICE CARDNAME (plan 185, REVIEW 1328 item 1, frames N1 and N2): an
# agent's remark names it before its time, and a person's stays time-only.
# The pixels are the render scenarios' (remark-card-agent and its narrow
# and device-author siblings); this holds the rule behind them, on a real
# `App` with no window.
class Burl::UI::App
  # The card's rows as text, header first, "+ add remark" last. A row with no text
  # is the one a remark keeps for "remove" when it does not fit beside the
  # time (REVIEW 1699 T-1 = B); `reserved: true` keeps it, and by default the
  # rows are the ones that say something.
  def spec_card_text(line_id : String, reserved : Bool = false) : Array(String)
    remarks = @notes.annotations(@body_note_id.not_nil!).select { |a| a.line_stable_id == line_id }
    rows = remark_card_lines(line_id, remarks).map { |line| line.spans.map(&.text).reject(&.empty?).join }
    reserved ? rows : rows.reject(&.empty?)
  end
end

private DEVICE = "0123456789abcdef0123456789abcdef"
private AGENT  = "burl-mcp on nixos"
private TIME   = /\d\d[A-Z][a-z]{2}\d{4} \d\d:\d\d \w+/

private def with_card(*authors : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    begin
      with_test_db do |db|
        notes = Burl::Notes.new(db.db)
        note = notes.create(nil, "Remarked", "mine at the desk\nsecond", format: "markdown")
        lines = notes.blocks.of(note.id).map(&.stable_id)
        authors.each_with_index do |who, k|
          notes.annotate(note.id, lines[0], "remark #{k}", who, "2026-08-23T14:3#{k}:00.000Z")
        end
        db.save
        app = Burl::UI::App.new(notes, db)
        app.spec_select!(note.id)
        app.spec_step("edit-body")
        yield app, lines[0]
      end
    ensure
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "a remark card names an agent's remarks (plan 185 SLICE CARDNAME; frames N1, N2)" do
  it "shows an agent's name before its time, and a person's time alone (N1)" do
    with_card(DEVICE, AGENT) do |app, line|
      rows = app.spec_card_text(line)
      rows[1].should match(/\A#{TIME}\z/)
      rows[3].should match(/\A#{AGENT} #{TIME}\z/)
    end
  end

  # The control: the same remark under a device-id-shaped author reads
  # exactly as a person's, so the rule cannot name a person.
  it "never names a remark whose author is a device id" do
    with_card(DEVICE, DEVICE) do |app, line|
      rows = app.spec_card_text(line)
      rows.size.should eq(6)
      rows[1].should match(/\A#{TIME}\z/)
      rows[3].should match(/\A#{TIME}\z/)
    end
  end

  it "reads the name as given for an --as name" do
    with_card("burl-annmcp") do |app, line|
      app.spec_card_text(line)[1].should match(/\Aburl-annmcp #{TIME}\z/)
    end
  end

  # B (REVIEW 1699 T-1): where "remove" does not fit beside the time, each live
  # remark keeps a row under its time for it, whether or not it is hovered, so the
  # card is a row taller per remark and never taller for the pointer. A windowless
  # `App` measures narrow enough for that to be so here; the rows with no text are
  # those, and two remarks make two.
  it "keeps a row for \"remove\" under each remark's time when it does not fit beside it" do
    with_card(DEVICE, DEVICE) do |app, line|
      all = app.spec_card_text(line, reserved: true)
      all.size.should eq(8)
      all.count(&.empty?).should eq(2)
      all.each_with_index { |row, k| all[k - 1].should match(TIME) if row.empty? }
    end
  end

  # N2 (the name on its own row) needs real glyph widths, which a windowless
  # `App` does not measure; remark-card-agent-narrow's rules and golden hold it.
end

# `BURL_DEVICE_ID` overrides this device's id with a name (the render
# harness's "burl-demo-fixture", other specs' "device-a"). The remarks this
# device writes are still a person's, and any other non-hex author is an agent.
describe "a remark card under a BURL_DEVICE_ID override" do
  it "keeps this device's own remarks time-only, and names any other author" do
    previous = ENV["BURL_DEVICE_ID"]?
    ENV["BURL_DEVICE_ID"] = "device-a"
    begin
      with_card("device-a", "device-b") do |app, line|
        rows = app.spec_card_text(line)
        rows[1].should match(/\A#{TIME}\z/)
        rows[3].should match(/\Adevice-b #{TIME}\z/)
      end
    ensure
      previous ? (ENV["BURL_DEVICE_ID"] = previous) : ENV.delete("BURL_DEVICE_ID")
    end
  end

  # Another machine's person: a 32-hex id that is not this device's. Only
  # `shaped?` can make it time-only, so the own-id arm cannot hide a broken one.
  it "keeps a foreign device id time-only" do
    previous = ENV["BURL_DEVICE_ID"]?
    ENV["BURL_DEVICE_ID"] = "device-a"
    begin
      with_card(DEVICE, "device-b") do |app, line|
        app.spec_card_text(line)[1].should match(/\A#{TIME}\z/)
      end
    ensure
      previous ? (ENV["BURL_DEVICE_ID"] = previous) : ENV.delete("BURL_DEVICE_ID")
    end
  end
end
