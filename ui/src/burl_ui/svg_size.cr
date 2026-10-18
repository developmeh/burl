module Burl
  module UI
    # An SVG's natural size read off its root `<svg>` tag, without parsing
    # it (plan 418, lane-svgbudget). The body lays a picture out before
    # it is drawn, and it needs the size to reserve the picture's rows:
    # parsing for it costs 12 ms an SVG on note 410, and the parse now
    # runs off the frame (`App#request_svg!`). The parse's answer, when it
    # lands, is the one kept (`App#land_svg!`), so a probe that guessed
    # wrong costs one reflow, never a wrong picture.
    #
    # It answers only for the forms whose size usvg takes as written: a
    # `width` and `height` in px or without a unit, or a `viewBox` with
    # either a percentage or nothing in their place. Any other unit, a
    # gzipped `.svgz`, or a root it cannot find answers nil, and the body
    # reserves a provisional box until the parse says.
    module SvgSize
      # Far past any root tag a person writes; the tag is near the top.
      SCAN_BYTES = 64 * 1024

      NUMBER = /\A\s*([+-]?(?:\d+\.?\d*|\.\d+)(?:[eE][+-]?\d+)?)\s*(px|%)?\s*\z/

      def self.of(bytes : Bytes) : {Float64, Float64}?
        return nil if bytes.size >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b
        attrs = root_attributes(String.new(bytes[0, {bytes.size, SCAN_BYTES}.min]).scrub) || return nil
        width = length(attrs["width"]?)
        height = length(attrs["height"]?)
        box = view_box(attrs["viewBox"]?)
        # Written but not read (another unit, not a number): not guessed.
        return nil if (attrs.has_key?("width") && !width) || (attrs.has_key?("height") && !height)
        return nil if attrs.has_key?("viewBox") && !box
        w, h = sides(width, height, box) || return nil
        return nil unless w && h && w > 0 && h > 0 && w.finite? && h.finite?
        {w, h}
      end

      # Both sides, as usvg resolves them: each as written, or as a
      # percentage of the viewBox's side; a side left out follows the
      # other by the viewBox's aspect (measured: `width="50%"` on a
      # 400x300 viewBox is 200x150), and with neither it is the viewBox's.
      # Nil without a viewBox when either is left out or a percentage.
      private def self.sides(width : {Float64, Bool}?, height : {Float64, Bool}?,
                             box : {Float64, Float64}?) : {Float64, Float64}?
        unless box
          return nil if width.nil? || height.nil? || width[1] || height[1]
          return {width[0], height[0]}
        end
        w = width.try { |v| side(v, box[0]) }
        h = height.try { |v| side(v, box[1]) }
        return {w, h} if w && h
        return {w, w * box[1] / box[0]} if w
        return {h * box[0] / box[1], h} if h
        box
      end

      private def self.side(value : {Float64, Bool}, box_side : Float64) : Float64
        number, percent = value
        percent ? box_side * number / 100.0 : number
      end

      # A length and whether it was a percentage, or nil for any other
      # unit, or an attribute that is not a number at all.
      private def self.length(raw : String?) : {Float64, Bool}?
        return nil unless raw
        m = NUMBER.match(raw) || return nil
        {m[1].to_f, m[2]? == "%"}
      end

      private def self.view_box(raw : String?) : {Float64, Float64}?
        return nil unless raw
        parts = raw.split(/[\s,]+/).reject(&.empty?)
        return nil unless parts.size == 4
        w = parts[2].to_f? || return nil
        h = parts[3].to_f? || return nil
        w > 0 && h > 0 ? {w, h} : nil
      end

      # The attributes of the first `<svg` start tag after any XML
      # declaration, comments and doctype, read up to its `>` with quotes
      # respected. Nil when there is none in the first `SCAN_BYTES`.
      private def self.root_attributes(text : String) : Hash(String, String)?
        i = 0
        loop do
          i = text.byte_index('<', i) || return nil
          if text.byte_slice?(i, 4) == "<!--"
            i = (text.byte_index("-->", i) || return nil) + 3
          elsif (two = text.byte_slice?(i, 2)) && (two == "<?" || two == "<!")
            i = (text.byte_index('>', i) || return nil) + 1
          else
            break
          end
        end
        return nil unless text.byte_slice(i, 64).scrub.matches?(/\A<(?:[A-Za-z_][\w.-]*:)?svg[\s\/>]/)
        tag_end = tag_end(text.to_slice, i) || return nil
        tag = text.byte_slice(i, tag_end - i)
        attrs = {} of String => String
        tag.scan(/\s([A-Za-z_:][\w.:-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')/) do |m|
          attrs[m[1]] = m[2]? || m[3]? || ""
        end
        attrs
      end

      # The byte offset of the `>` that ends the tag at `from`, skipping
      # any inside a quoted value.
      private def self.tag_end(bytes : Bytes, from : Int32) : Int32?
        quote = 0_u8
        (from...bytes.size).each do |i|
          c = bytes[i]
          if quote != 0
            quote = 0_u8 if c == quote
          elsif c == 0x22 || c == 0x27
            quote = c
          elsif c == 0x3e
            return i
          end
        end
        nil
      end
    end
  end
end
