require "./spec_helper"
require "../src/burl_ui/*"

# Plan 188's backlog (lane-583-link-ids): the export dialog's absolute,
# empty-Base-URL state has no render golden, because its hint names the
# export folder's absolute path and under the harness that is a per-run
# temporary directory; a golden cannot hold it, and the frame elides the
# hint from the left, so the random part is what shows. The state's
# layout is the absolute row's, which `export-html-links-absolute`'s
# golden already pins with a typed URL. What was unpinned is what the
# hint SAYS with the field empty, and that it says what the export does:
# Paul's ruling (2026-09-26 night), "export absolute to the export
# location" -- an empty Base URL means links under the export folder's
# own absolute path.
#
# So this opens Export HTML on a real App with no window, beside a
# notebook in a folder whose name has a space, chooses absolute, reads
# the hint and the destination, runs the export the dialog's confirm
# runs, and holds the written pages' links to the hint.
module Burl::UI
  class App
    # Export HTML opened as the File menu opens it, with absolute links
    # chosen and the Base URL left empty: the hint, and where it exports.
    def elb_absolute_empty : {String, String}
      open_file_browser!(BrowsePurpose::ExportHtml)
      @actions["browse-links-absolute"].call
      {export_links_hint, destination_path.not_nil!}
    end

    # The confirm's own export call, with the dialog's choice.
    def elb_export!(path : String) : Nil
      export_html_with_links!(path)
    end
  end
end

describe "Export HTML with absolute links and an empty Base URL (plan 188's backlog)" do
  it "says the links go under the export folder's absolute path, and the export writes them there" do
    with_test_dir do |dir|
      folder = File.join(dir, "Export here")
      Dir.mkdir_p(folder)
      settings_was = ENV["BURL_UI_SETTINGS"]?
      ENV["BURL_UI_SETTINGS"] = File.join(dir, "settings.json")
      db = Burl::Database.create(File.join(folder, "n.burl"))
      begin
        notes = Burl::Notes.new(db.db)
        notes.create(nil, "Target")
        notes.create(nil, "Source", body: "See [[Target]].")
        app = Burl::UI::App.new(notes, db)
        hint, destination = app.elb_absolute_empty

        # The export location, absolute, encoded as a URL path: the
        # folder's space is %20, as the written hrefs spell it.
        destination.should start_with(folder)
        base = "#{URI.encode_path(File.expand_path(destination))}/"
        base.should contain("Export%20here")
        hint.should eq("links are written as #{base}notes/…")

        # And that is what the export writes: an inter-page link in the
        # written site is under exactly the hint's base.
        app.elb_export!(destination)
        hrefs = Dir.glob(File.join(destination, "**", "*.html")).flat_map do |page|
          File.read(page).scan(/href="([^"]+)"/).map(&.[1])
        end
        to_target = hrefs.select(&.includes?("notes/"))
        to_target.should_not be_empty
        to_target.each(&.should(start_with(base)))
      ensure
        db.close
        if was = settings_was
          ENV["BURL_UI_SETTINGS"] = was
        else
          ENV.delete("BURL_UI_SETTINGS")
        end
      end
    end
  end
end
