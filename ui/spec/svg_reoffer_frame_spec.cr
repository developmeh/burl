require "./spec_helper"
# Everything, for `App`, on `app_trace_spec.cr`'s precedent.
require "../src/burl_ui/*"
require "./support/app_helpers"

# The "+ copy its N pictures" rows are worked out in `App#update`, outside
# any action. An SVG whose pictures cannot be looked for gets no row, the
# note's other SVGs keep theirs, and the frame goes on.

class Burl::UI::App
  def srf_select!(id : Int64) : Nil
    @tree.select_item(id)
  end

  def srf_log=(io : IO) : IO
    @action_failure_io = io
  end

  def srf_rows : Array(String)
    @svg_reoffers.map(&.svg.filename)
  end
end

# Raises for one address, as a scan nobody foresaw would.
private class SrfOddApp < Burl::UI::App
  private def svg_offer_rows_for(refs : Array(Burl::UI::SvgRefs::Ref), svg_dir : String) : Array(SvgOfferRow)
    raise "odd" if refs.any?(&.href.==("odd.png"))
    super
  end
end

private SRF_PNG = Bytes[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x30, 0x30]

private def srf_svg(href : String) : Bytes
  %(<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10"><image href="#{href}" width="1" height="1"/></svg>).to_slice
end

# An app showing a note that holds `odd.svg`, naming `href`, and
# `plain.svg`, naming a picture that is there; both attached from `dir`.
private def with_srf_app(type : Burl::UI::App.class, href : String, &)
  previous = ENV["BURL_UI_SETTINGS"]?
  with_test_dir do |dir|
    ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
    File.write(File.join(dir, "card.png"), SRF_PNG)
    db = Burl::Database.create(File.join(dir, "notes.burl"))
    begin
      notes = Burl::Notes.new(db.db)
      id = notes.create(nil, "Pictures", body: "two").id
      store = Burl::Attachments.new(db.db)
      store.add(id, "odd.svg", srf_svg(href))
      store.add(id, "plain.svg", srf_svg("card.png"))
      db.save
      app = type.new(notes, db)
      log = IO::Memory.new
      app.srf_log = log
      {"odd.svg", "plain.svg"}.each do |name|
        app.settings.svg_origins[Burl::UI::Settings.svg_origin_key(db.path, id, name)] = dir
      end
      app.srf_select!(id)
      yield app, log
    ensure
      db.close
      previous ? (ENV["BURL_UI_SETTINGS"] = previous) : ENV.delete("BURL_UI_SETTINGS")
    end
  end
end

describe "the rows that offer an SVG's pictures again, in a frame" do
  it "leaves out an SVG that names a path with a zero byte" do
    with_srf_app(Burl::UI::App, "a\u0000b.png") do |app, _log|
      2.times { app.update_guarded }
      app.srf_rows.should eq(["plain.svg"])
    end
  end

  it "leaves out an SVG whose pictures cannot be looked for, and logs it once" do
    with_srf_app(SrfOddApp, "odd.png") do |app, log|
      2.times { app.update_guarded }
      app.srf_rows.should eq(["plain.svg"])
      log.to_s.should eq(%(burl: could not look for the pictures "odd.svg" names: Exception: "odd"\n))
    end
  end
end
