module Burl
  module UI
    # How a sticker's caption fits its band (plan 1857 STAMPS S1d step 6,
    # ADR-0062): one line, at most `MAX_CHARS` characters, drawn in burl's
    # own font at the sticker's foot. It is drawn at `START` size and shrunk
    # a point at a time until it fits the band's width; at `FLOOR` it stops
    # shrinking, and the text is cut and ended with "..." instead.
    #
    # Pure: the caller hands in how wide a text is at a size (raylib's
    # `measure_text` in the app), so the rule is specced on the host with a
    # fake font.
    module CaptionFit
      MAX_CHARS = 60
      START     = 13
      FLOOR     =  8
      ELLIPSIS  = "..."

      record Fit, text : String, size : Int32

      # The caption as stored: one line, trimmed, at most `MAX_CHARS`.
      def self.clean(caption : String) : String
        caption.gsub(/[\r\n\t]+/, " ").strip[0, MAX_CHARS]
      end

      # The text and size to draw `caption` with in `width` pixels, or nil
      # when there is nothing to draw.
      def self.fit(caption : String, width : Int32, &measure : String, Int32 -> Int32) : Fit?
        text = clean(caption)
        return if text.empty? || width <= 0
        START.downto(FLOOR) do |size|
          return Fit.new(text, size) if measure.call(text, size) <= width
        end
        (text.size - 1).downto(0) do |keep|
          cut = text[0, keep].rstrip + ELLIPSIS
          return Fit.new(cut, FLOOR) if measure.call(cut, FLOOR) <= width
        end
        nil
      end
    end
  end
end
