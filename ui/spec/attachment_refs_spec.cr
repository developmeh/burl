require "./spec_helper"
require "../src/burl_ui/attachment_refs"
# Moved from `inline_images_spec.cr` with the code it covers (#93).
#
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
describe Burl::UI::AttachmentRefs do
  describe ".attachment_reference?" do
    it "accepts a bare filename and a relative path" do
      Burl::UI::AttachmentRefs.attachment_reference?("outline.png").should be_true
      Burl::UI::AttachmentRefs.attachment_reference?("img/outline.png").should be_true
      Burl::UI::AttachmentRefs.attachment_reference?("./outline.png").should be_true
    end

    # Not a fetch, not a filesystem walk. burl draws bytes it holds; see
    # the module header for why that is a decision and not a gap.
    it "refuses anything with a scheme, and an absolute path" do
      Burl::UI::AttachmentRefs.attachment_reference?("https://example.com/a.png").should be_false
      Burl::UI::AttachmentRefs.attachment_reference?("data:image/png;base64,AAAA").should be_false
      Burl::UI::AttachmentRefs.attachment_reference?("file:///tmp/a.png").should be_false
      Burl::UI::AttachmentRefs.attachment_reference?("/home/you/a.png").should be_false
      Burl::UI::AttachmentRefs.attachment_reference?("").should be_false
    end

    # A fragment is not refused here, and does not need to be: nothing
    # is attached under `#section`, so `.resolve` returns nil and the
    # body says the image is not attached. Refusing it a step earlier
    # would produce the same pixels for more code.
    it "leaves a fragment to fail at resolution instead" do
      Burl::UI::AttachmentRefs.attachment_reference?("#section").should be_true
      Burl::UI::AttachmentRefs.resolve([attachment("a.png")], "#section").should be_nil
    end
  end

  describe ".resolve" do
    it "finds an attachment by its exact filename" do
      list = [attachment("notes.md"), attachment("outline.png")]
      Burl::UI::AttachmentRefs.resolve(list, "outline.png").try(&.filename).should eq "outline.png"
    end

    it "finds one by basename when the author wrote a folder path" do
      list = [attachment("outline.png")]
      Burl::UI::AttachmentRefs.resolve(list, "img/outline.png").try(&.filename).should eq "outline.png"
    end

    it "decodes percent-escapes before matching" do
      list = [attachment("my diagram.png")]
      Burl::UI::AttachmentRefs.resolve(list, "my%20diagram.png")
        .try(&.filename).should eq "my diagram.png"
    end

    it "falls back to a case-insensitive match" do
      list = [attachment("Outline.PNG")]
      Burl::UI::AttachmentRefs.resolve(list, "outline.png")
        .try(&.filename).should eq "Outline.PNG"
    end

    # Exactness wins: two attachments differing only in case are two
    # files, and the one written is the one meant.
    it "prefers the exact match over the case-insensitive one" do
      list = [attachment("Outline.PNG"), attachment("outline.png")]
      Burl::UI::AttachmentRefs.resolve(list, "outline.png")
        .try(&.filename).should eq "outline.png"
    end

    it "resolves a shortcut like any other attachment" do
      list = [attachment("talk.pdf", Burl::Attachment::Kind::Shortcut, size: nil,
        external_path: "/home/you/talk.pdf")]
      Burl::UI::AttachmentRefs.resolve(list, "talk.pdf").try(&.kind)
        .should eq Burl::Attachment::Kind::Shortcut
    end

    it "returns nil for a name nothing is attached under" do
      Burl::UI::AttachmentRefs.resolve([attachment("outline.png")], "missing.png").should be_nil
    end

    it "returns nil for a URL, without looking at the list at all" do
      list = [attachment("a.png")]
      Burl::UI::AttachmentRefs.resolve(list, "https://example.com/a.png").should be_nil
    end
  end
  # --- #93's Ref: the value, not the resolution -----------------------
  #
  # A `Ref` keeps the destination **as written**, for the reason
  # `WikiLinks::Ref` keeps its target: what a run names may resolve to
  # different things -- or to nothing -- as attachments come and go
  # while the app is open. So these assert the value's own behaviour,
  # and the resolving is `.resolve`'s above.
  describe Burl::UI::AttachmentRefs::Ref do
    it "shows the label when there is one and the destination otherwise" do
      Burl::UI::AttachmentRefs::Ref.new("notes.pdf", "The notes").display
        .should eq("The notes")
      Burl::UI::AttachmentRefs::Ref.new("notes.pdf", nil).display
        .should eq("notes.pdf")
    end

    it "keeps the destination it was written with, unresolved" do
      # `img/notes.pdf` resolves by basename, but the Ref is not the
      # place that happens -- it reports what the author typed, so a
      # manifest or a status line can quote the note rather than the
      # database.
      ref = Burl::UI::AttachmentRefs::Ref.new("img/notes.pdf", nil)
      ref.destination.should eq("img/notes.pdf")
      ref.display.should eq("img/notes.pdf")
    end

    it "answers the half-open question a click asks" do
      # Mirrors `ExternalLinks::Ref#on?` exactly: the last character is
      # inside the run and the one past it is not.
      ref = Burl::UI::AttachmentRefs::Ref.new("a.pdf", nil, start: 10, size: 5)
      ref.end_index.should eq(15)
      ref.on?(10).should be_true
      ref.on?(14).should be_true
      ref.on?(15).should be_false
      ref.on?(9).should be_false
    end

    it "is unreachable until it is placed, like an unplaced button" do
      # The default `start: -1, size: 0` is a run nothing is inside,
      # which is the honest reading of "produced but not positioned".
      ref = Burl::UI::AttachmentRefs::Ref.new("a.pdf", nil)
      ref.on?(0).should be_false
      ref.on?(-1).should be_false
    end
  end
end
