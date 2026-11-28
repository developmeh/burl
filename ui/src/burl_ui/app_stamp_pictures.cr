require "digest/sha256"
require "./app"
require "./stamp_panel"
require "./picture_caps"
require "./picture_still"
require "./gif_delays"
require "./stamp_picture_label"

module Burl
  module UI
    # `+ picture`: a person's own picture or GIF as a sticker (plan 1857
    # STAMPS S1d, ADR-0062; frames pic-1 to pic-4, Paul 2026-11-27: "Yes, as
    # drawn, with all four choices").
    #
    # The "+ picture" tile opens the file browser on folders and pictures
    # (`BrowsePurpose::PictureSticker`). A choice is checked by its bytes
    # (`PictureCaps`): a GIF over 1 MiB or 60 frames, or a file that is no
    # picture, is refused with the reason in the footer and the panel stays
    # open (pic-3). Otherwise it is attached to the note the panel is on, so
    # it travels with the note, and joins the grid as the chosen tile
    # (pic-4): a still as its copy scaled to fit 512 by 512 (`PictureStill`),
    # a GIF as it is.
    class App
      # The tile's press: the browser, over the panel.
      def open_picture_browser! : Nil
        return unless @stamp_panel
        open_file_browser!(BrowsePurpose::PictureSticker)
      end

      # The browser's choice. Says why in the footer when it is not added.
      def add_stamp_picture!(path : String) : Nil
        panel = @stamp_panel || return
        note = @stamp_panel_note || return
        name = File.basename(path)
        bytes = File.read(path).to_slice
        if refusal = PictureCaps.refusal(name, bytes)
          say_refusal!(refusal)
          return
        end
        stored, filename, label = stamp_picture_copy(name, bytes) || begin
          say_refusal!(PictureCaps.unreadable(name))
          return
        end
        return if attach_refused?(path)
        hash = Burl::Attachments.content_digest(stored)
        store_stamp_picture!(note, filename, stored, hash)
        # The same bytes as a tile already in the grid (one of burl's own, or
        # a picture added before) choose that tile rather than add a twin.
        if same = panel.choices.index { |c| c.image_hash == hash }
          panel.select!(same)
        else
          panel.add!(StampPanel::Choice.new(StampPanel::PICTURE, label, "", "once", image_hash: hash))
        end
      rescue ex : IO::Error | File::Error
        say_refusal!(PictureCaps.unreadable(File.basename(path)))
      end

      # The pictures stickers in this file have used, as tiles for a panel
      # that opens again (plan 1857 PICTURE-REOPEN; Paul's answers on the
      # "Earlier pictures" review: B, A, newest first). Newest use first,
      # removed stickers included. burl's own are left out because they
      # already have their tiles, and a picture whose bytes are not in the
      # file is left out because it would draw an empty tile. A picture added
      # but never placed has no sticker row, so it is not here.
      private def earlier_picture_choices : Array(StampPanel::Choice)
        pictures = Burl::PictureBytes.new(@db.db)
        Burl::Stamps.new(@db.db).pictures_used.compact_map do |hash|
          next if StickerPictures.for_hash(hash)
          bytes = pictures.read(hash) || next
          name = pictures.filename(hash) || next
          StampPanel::Choice.new(StampPanel::PICTURE, earlier_picture_label(name, bytes), "", "once", image_hash: hash)
        end
      end

      # The label the tile had when the picture was added
      # (`#stamp_picture_copy`), read off the stored copy, whose name already
      # carries the stored format's extension.
      private def earlier_picture_label(name : String, bytes : Bytes) : String
        stem = File.basename(name, File.extname(name))
        if PictureCaps.format(bytes).try(&.gif?)
          StampPictureLabel.gif(stem, GifDelays.read(bytes).try(&.frames) || 0)
        else
          StampPictureLabel.still(stem, bytes.size)
        end
      end

      # What is stored, under which name, and the tile's label line: a still
      # becomes its scaled copy (PNG if it has transparency, else JPEG, so
      # the name's extension follows the format); a GIF is kept as it is.
      private def stamp_picture_copy(name : String, bytes : Bytes) : {Bytes, String, String}?
        stem = File.basename(name, File.extname(name))
        if PictureCaps.format(bytes).try(&.gif?)
          frames = GifDelays.read(bytes).try(&.frames) || 0
          return {bytes, name, StampPictureLabel.gif(stem, frames)}
        end
        prepared = PictureStill.prepare(bytes) || return
        ext = prepared.format.png? ? ".png" : ".jpg"
        {prepared.bytes, "#{stem}#{ext}", StampPictureLabel.still(stem, prepared.bytes.size)}
      end

      # Attaches the stored copy to the note, unless these bytes already are
      # one of its attachments; a name another file holds gets " (2)".
      private def store_stamp_picture!(note : Int64, filename : String, bytes : Bytes, hash : String) : Nil
        held = @db.db.query_one?("SELECT 1 FROM sqlar WHERE note_id = :note AND content_hash = :hash LIMIT 1",
          note, hash, as: Int64)
        return if held
        taken = @attachment_store.list(note).map(&.filename).to_set
        @attachment_store.add(note, StampPictureLabel.free_name(filename, taken), bytes)
        @tail_autosaver.edited
        refresh_attachments
      end
    end
  end
end
