require "digest/sha256"

module Burl
  module UI
    # burl's own picture stickers (plan 1857 STAMPS S1d step 8, ADR-0062;
    # Paul, 2026-11-27: "Yes, ship all six as drawn"). Six GIFs of 96 by 96,
    # 8 frames each, made by `ui/stickers-src/make.sh` and embedded in the
    # binary at compile time, so they cannot go missing.
    #
    # They are offered in the stamp panel like burl's shader stickers, before
    # anything is in the file. Placing one copies its GIF into the note's
    # attachments, so from then on it is an ordinary attachment that travels
    # with the note, and the sticker names it by content hash like a picture
    # a person added.
    module StickerPictures
      record Sticker, file : String, label : String, feeling : String, motion : String,
        animation : String, bytes : Bytes, caption : String? = nil do
        def hash_hex : String
          Digest::SHA256.hexdigest(bytes)
        end
      end

      # In the sheet's order. "all fine" carries its words as its default
      # caption, drawn by burl, not in the GIF.
      ALL = [
        Sticker.new("shipit.gif", "ship it", "launch, momentum", "lifts off; rests", "once",
          {{ read_file("#{__DIR__}/stickers/shipit.gif") }}.to_slice),
        Sticker.new("sideeye.gif", "side eye", "doubt, skepticism", "eyes slide; rests", "once",
          {{ read_file("#{__DIR__}/stickers/sideeye.gif") }}.to_slice),
        Sticker.new("done.gif", "done", "finished, checked off", "pops in; rests", "once",
          {{ read_file("#{__DIR__}/stickers/done.gif") }}.to_slice),
        Sticker.new("coffee.gif", "coffee", "needed, morning", "steam, keeps going", "perpetual",
          {{ read_file("#{__DIR__}/stickers/coffee.gif") }}.to_slice),
        Sticker.new("zzz.gif", "zzz", "tired, out of juice", "z drifts, keeps going", "perpetual",
          {{ read_file("#{__DIR__}/stickers/zzz.gif") }}.to_slice),
        Sticker.new("allfine.gif", "all fine", "calm in chaos", "flames lick, keeps going", "perpetual",
          {{ read_file("#{__DIR__}/stickers/allfine.gif") }}.to_slice, "all fine"),
      ]

      BY_HASH = ALL.to_h { |sticker| {sticker.hash_hex, sticker} }

      # The bundled sticker whose GIF has these bytes' hash, or nil.
      def self.for_hash(hash : String) : Sticker?
        BY_HASH[hash]?
      end
    end
  end
end
