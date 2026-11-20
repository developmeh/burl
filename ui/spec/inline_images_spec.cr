require "./spec_helper"
require "../src/burl_ui/inline_images"
# #261's scale range lives in `Settings` (it is a preference's bounds,
# not a fact about images), and `.scaled_bound` is asserted against the
# real constants rather than against literals repeating them. Both files
# are raylib-free, which is the property `checks.burl-ui-spec` builds
# `ui/spec/` without a GPU to keep.
require "../src/burl_ui/settings"

private def attachment(filename : String, kind = Burl::Attachment::Kind::Sqlar,
                       note_id = 1_i64, size : Int64? = 100_i64,
                       created_at = "2026-08-25 10:00:00",
                       external_path : String? = nil) : Burl::Attachment
  Burl::Attachment.new(kind, note_id, filename, nil, size, created_at,
    external_path: external_path)
end

# The raylib-free half of ticket #87: which attachment an
# `![alt](outline.png)` names, and how big the thumbnail is allowed to be.
describe Burl::UI::InlineImages do
  describe Burl::UI::InlineImages::Key do
    # ADR-0019's key, and the property it exists for: remove
    # `outline.png` and attach a different `outline.png`, and the name
    # and the note have not moved while the bytes have.
    it "separates two attachments that differ only in when they arrived" do
      a = Burl::UI::InlineImages::Key.for(attachment("outline.png", created_at: "2026-08-25 10:00:00"))
      b = Burl::UI::InlineImages::Key.for(attachment("outline.png", created_at: "2026-08-25 11:00:00"))
      a.should_not eq b
    end

    it "separates two attachments that differ only in size" do
      a = Burl::UI::InlineImages::Key.for(attachment("outline.png", size: 100_i64))
      b = Burl::UI::InlineImages::Key.for(attachment("outline.png", size: 200_i64))
      a.should_not eq b
    end

    # The one that matters after File > Open, and the reason
    # `App#reset_to!` empties the cache rather than trusting this.
    it "separates the same filename on two notes" do
      a = Burl::UI::InlineImages::Key.for(attachment("outline.png", note_id: 1_i64))
      b = Burl::UI::InlineImages::Key.for(attachment("outline.png", note_id: 2_i64))
      a.should_not eq b
    end

    # Plan 418 backlog: a rename keeps a row's size and created_at. Two
    # same-size pictures attached in one millisecond (one drop, one drain),
    # `a.png` deleted and `b.png` renamed to `a.png`: the name, the size and
    # the arrival all match the old `a.png`, and only the row differs.
    it "separates a renamed attachment from the one it replaced under that name" do
      with_test_db do |db|
        note = Burl::Notes.new(db.db).create(nil, "Pictures")
        attachments = Burl::Attachments.new(db.db)
        attachments.add(note.id, "a.png", "AAAA".to_slice)
        attachments.add(note.id, "b.png", "BBBB".to_slice)
        db.db.exec "UPDATE sqlar SET created_at = '2026-11-20T01:00:00.000Z'"
        before = Burl::UI::InlineImages::Key.for(attachments.list(note.id).find(&.filename.==("a.png")).not_nil!)
        attachments.remove(attachments.list(note.id).find(&.filename.==("a.png")).not_nil!)
        attachments.rename(attachments.list(note.id).find(&.filename.==("b.png")).not_nil!, "a.png")
        renamed = attachments.list(note.id).find(&.filename.==("a.png")).not_nil!
        # The fixture fired: everything the old key held is the same.
        {renamed.size, renamed.created_at}.should eq({before.size, before.created_at})
        after = Burl::UI::InlineImages::Key.for(renamed)
        after.should_not eq before
        # The control: the same attachment listed again keeps its key, so
        # an unchanged picture still hits the cache.
        Burl::UI::InlineImages::Key.for(attachments.list(note.id).find(&.filename.==("a.png")).not_nil!).should eq after
      end
    end

    it "is the same key for the same attachment read twice" do
      a = Burl::UI::InlineImages::Key.for(attachment("outline.png"))
      b = Burl::UI::InlineImages::Key.for(attachment("outline.png"))
      a.should eq b
    end

    # A shortcut has no size in the database, and its external file is
    # allowed not to exist -- `Attachments#add_shortcut` records a path
    # and reads nothing. Neither may raise on the way to a cache key.
    it "gives a dangling shortcut a stable identity rather than raising" do
      shortcut = attachment("gone.png", Burl::Attachment::Kind::Shortcut, size: nil,
        external_path: "/nowhere/at/all/gone.png")
      Burl::UI::InlineImages::Key.for(shortcut).size.should eq -1_i64
    end

    it "keys a live shortcut on the size of the file it points at" do
      path = File.tempname("burl-inline-image", ".png")
      File.write(path, "0123456789")
      begin
        shortcut = attachment("live.png", Burl::Attachment::Kind::Shortcut, size: nil,
          external_path: path)
        Burl::UI::InlineImages::Key.for(shortcut).size.should eq 10_i64
      ensure
        File.delete(path) if File.exists?(path)
      end
    end

    # burl-3a's S1 on plan 418 slice 1, red before the fix: a text SVG
    # edited in place very often keeps its length (`#ff0000` to
    # `#00ff00`), so size alone served the old drawing. The times are
    # set rather than waited for, as an editor's save would move them.
    # The untouched read is the control that the key is otherwise stable.
    it "re-keys a shortcut edited in place at the same size" do
      path = File.tempname("burl-inline-image", ".svg")
      File.write(path, %(<svg><rect fill="#ff0000"/></svg>))
      begin
        File.utime(Time.unix(1_000_000), Time.unix(1_000_000), path)
        shortcut = attachment("frame.svg", Burl::Attachment::Kind::Shortcut, size: nil,
          external_path: path)
        before = Burl::UI::InlineImages::Key.for(shortcut)
        Burl::UI::InlineImages::Key.for(shortcut).should eq before
        size = File.size(path)
        File.write(path, %(<svg><rect fill="#00ff00"/></svg>))
        File.utime(Time.unix(1_000_001), Time.unix(1_000_001), path)
        File.size(path).should eq size
        Burl::UI::InlineImages::Key.for(shortcut).should_not eq before
      ensure
        File.delete(path) if File.exists?(path)
      end
    end
  end

  describe ".fit" do
    # The bound the ticket calls non-negotiable, in both axes.
    it "leaves an image that already fits alone" do
      Burl::UI::InlineImages.fit(100, 50, 400, 176).should eq({100, 50})
    end

    it "never scales a small image up" do
      Burl::UI::InlineImages.fit(8, 8, 400, 176).should eq({8, 8})
    end

    it "fits to the width, preserving aspect" do
      Burl::UI::InlineImages.fit(800, 400, 400, 500).should eq({400, 200})
    end

    it "caps the height even when the width would allow more" do
      w, h = Burl::UI::InlineImages.fit(200, 400, 400, 176)
      h.should eq 176
      w.should eq 88
    end

    # A corrupt header can decode to a zero dimension; the arithmetic
    # below it divides.
    it "fits a degenerate size to nothing rather than dividing by zero" do
      Burl::UI::InlineImages.fit(0, 100, 400, 176).should eq({0, 0})
      Burl::UI::InlineImages.fit(100, 0, 400, 176).should eq({0, 0})
      Burl::UI::InlineImages.fit(100, 100, 0, 176).should eq({0, 0})
    end

    # A very wide, very short banner reduces to less than one pixel tall
    # by arithmetic. One pixel is the floor, because zero is the value
    # that means "unavailable" one layer up.
    it "never reduces a dimension below one pixel" do
      w, h = Burl::UI::InlineImages.fit(10_000, 4, 400, 176)
      w.should eq 400
      h.should eq 1
    end
  end

  describe ".texture_size" do
    it "reduces an oversized image to the upload bound" do
      Burl::UI::InlineImages.texture_size(4000, 2000).should eq({512, 256})
    end

    it "uploads a small image at its own size" do
      Burl::UI::InlineImages.texture_size(64, 48).should eq({64, 48})
    end
  end

  describe ".max_width" do
    # #262: the bound is the width the line actually has, which is what
    # `#wrapped_spans` wraps every other run on it against.
    it "is the pane less the line's own indent" do
      Burl::UI::InlineImages.max_width(390, 0).should eq 390
      Burl::UI::InlineImages.max_width(390, 22).should eq 368
      Burl::UI::InlineImages.max_width(390, 64).should eq 326
    end

    # The regression this ticket is, stated as a number: an image two
    # list levels in used to be measured against `pane - 16` whatever
    # its line's indent was, so it was drawn six pixels past the margin
    # its neighbouring words stop at and clipped by the pane's scissor.
    it "no longer agrees with the fixed inset once the indent passes it" do
      Burl::UI::InlineImages.max_width(390, 16).should eq 374
      Burl::UI::InlineImages.max_width(390, 48).should_not eq 374
    end

    it "never goes below one pixel, however deep the indent" do
      Burl::UI::InlineImages.max_width(390, 390).should eq 1
      Burl::UI::InlineImages.max_width(390, 900).should eq 1
    end
  end

  describe ".scaled_bound" do
    # #261. The default is an identity by construction rather than by
    # arithmetic that happens to come out right, which is what makes it
    # cost nothing and move no committed golden.
    it "is the bound itself at 100 percent" do
      Burl::UI::InlineImages.scaled_bound(176, 100).should eq 176
      Burl::UI::InlineImages.scaled_bound(390, 100).should eq 390
      Burl::UI::InlineImages.scaled_bound(1, 100).should eq 1
    end

    it "reduces both bounds by the same fraction" do
      Burl::UI::InlineImages.scaled_bound(176, 50).should eq 88
      Burl::UI::InlineImages.scaled_bound(390, 50).should eq 195
      Burl::UI::InlineImages.scaled_bound(176, 25).should eq 44
    end

    # Floored, not rounded, and the distinction is the point: this is a
    # *bound*, and a bound that rounds up can exceed the thing it
    # bounds. `.fit` rounds because it is producing a size; this is
    # producing a ceiling for one.
    it "floors rather than rounds, so a bound can never grow" do
      Burl::UI::InlineImages.scaled_bound(175, 90).should eq 157
      Burl::UI::InlineImages.scaled_bound(101, 99).should eq 99
    end

    # The height cap is the one bound #87 called non-negotiable, and
    # `Settings` clamps the percentage to 100 at both ends so nothing
    # can hand a number here that would raise it. Asserted anyway,
    # because "the caller clamps" is exactly the kind of guarantee that
    # stops being true when a second caller arrives.
    it "cannot raise a bound even when handed a percentage over 100" do
      Burl::UI::InlineImages.scaled_bound(176, 100).should eq 176
      Burl::UI::InlineImages.scaled_bound(176, Burl::UI::Settings::MAX_IMAGE_SCALE_PERCENT)
        .should eq 176
    end

    # One pixel is the floor for `.fit`'s reason: a zero bound fits to
    # nothing at all, and "the smallest allowed scale hides images"
    # would be a mode change disguised as a number.
    it "never floors a bound out of existence" do
      Burl::UI::InlineImages.scaled_bound(5, Burl::UI::Settings::MIN_IMAGE_SCALE_PERCENT)
        .should eq 1
      Burl::UI::InlineImages.scaled_bound(0, 50).should eq 1
      Burl::UI::InlineImages.scaled_bound(100, 0).should eq 1
    end

    # The two halves of #261 composed, which is the arithmetic
    # `body-image-scaled` photographs: at half scale a 200x400 image in
    # a 390-wide pane is still decided by the height cap, and the cap is
    # now 88 rather than 176.
    it "moves where the height cap binds without letting the width take over" do
      max_w = Burl::UI::InlineImages.scaled_bound(
        Burl::UI::InlineImages.max_width(390, 0), 50)
      max_h = Burl::UI::InlineImages.scaled_bound(22 * Burl::UI::InlineImages::MAX_ROWS, 50)
      Burl::UI::InlineImages.fit(200, 400, max_w, max_h).should eq({44, 88})
    end
  end

  describe ".rows" do
    # #84's grid does not learn variable heights, so an image takes a
    # whole number of rows and leaves the remainder as air.
    it "rounds up to whole rows" do
      Burl::UI::InlineImages.rows(22, 22).should eq 1
      Burl::UI::InlineImages.rows(23, 22).should eq 2
      Burl::UI::InlineImages.rows(176, 22).should eq 8
    end

    it "is at least one row for any height" do
      Burl::UI::InlineImages.rows(1, 22).should eq 1
      Burl::UI::InlineImages.rows(0, 22).should eq 1
    end
  end
end

# Plan 418: an SVG is told apart by its extension, and fitted under the
# bounds its caller hands it (Paul, 2026-10-14: the line's width and the
# body pane's visible height, not #87's eight rows).
describe "InlineImages for SVG" do
  it "names .svg and .svgz in any case as SVG, and nothing else" do
    {"a.svg" => true, "A.SVG" => true, "d.svgz" => true, "a.png" => false,
     "svg" => false, "a.svg.png" => false, "a" => false}.each do |name, want|
      Burl::UI::InlineImages.svg?(name).should eq(want), name
    end
  end

  # Note 413's ID-0 is 1280 x 860; the default body pane is 800 wide.
  it "fits a frame wider than its line to the line's width, aspect kept" do
    Burl::UI::InlineImages.fit_svg(1280.0, 860.0, 800, 600).should eq({800, 538})
  end

  it "fits by height when the pane is the tighter bound" do
    Burl::UI::InlineImages.fit_svg(1280.0, 860.0, 800, 300).should eq({447, 300})
  end

  it "fits a degenerate or non-finite size to nothing" do
    Burl::UI::InlineImages.fit_svg(0.0, 10.0, 800, 600).should eq({0, 0})
    Burl::UI::InlineImages.fit_svg(Float64::INFINITY, 10.0, 800, 600).should eq({0, 0})
    Burl::UI::InlineImages.fit_svg(Float64::NAN, 10.0, 800, 600).should eq({0, 0})
  end
end

# Paul, 2026-10-14: "Never larger than its own size". The control is a
# frame larger than the line, which the same call reduces.
describe "InlineImages.fit_svg on a small SVG" do
  it "draws an SVG smaller than its line at its own size, not enlarged" do
    Burl::UI::InlineImages.fit_svg(16.0, 16.0, 800, 600).should eq({16, 16})
    Burl::UI::InlineImages.fit_svg(200.0, 100.0, 800, 600).should eq({200, 100})
    Burl::UI::InlineImages.fit_svg(1600.0, 800.0, 800, 600).should eq({800, 400})
  end
end
