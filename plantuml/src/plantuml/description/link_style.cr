require "../render/colour"

module PlantUML::Description
  # A plain link's style (12 S41): the bracket of `-[...]->` and the inline
  # style after its far end, read into a `PlainPaint` and whether it is
  # hidden, or the words a refusal names it by.
  module LinkStyle
    DASHED = [7.0, 7.0]
    DOTTED = [1.0, 3.0]

    record Read, paint : PlainPaint, hidden : Bool

    def self.read(bracket : String?, inline : String?) : Read | String
      return "an inline style on a link with a bracket" if bracket && inline
      colours = [] of String
      width = nil.as(Float64?)
      dash = nil.as(Array(Float64)?)
      text = nil.as(String?)
      hidden = false
      (bracket.try(&.split(',')) || [] of String).each do |w|
        case w = w.strip
        when "bold"                then width = 2.0
        when "dashed"              then dash = DASHED
        when "dotted"              then dash = DOTTED
        when "plain"               then dash = nil
        when "hidden"              then hidden = true
        when /\Athickness=(\d+)\z/ then width = $~[1].to_f
        when /\A#/
          w.split(';').each { |c| colours << (colour(c) || return "a link colour #{w}") }
        else
          return "a link style [#{w}]"
        end
      end
      if inline
        inline.lchop('#').split(';').each_with_index do |part, k|
          case part
          when "line.bold"     then width = 2.0
          when "line.dashed"   then dash = DASHED
          when "line.dotted"   then dash = DOTTED
          when /\Atext:(.+)\z/ then text = colour($~[1]) || return "a link colour #{part}"
          when /\Aline:(.+)\z/ then colours = [colour($~[1]) || return "a link colour #{part}"]
          else
            # Only its first part may be a bare colour (`#green;line.dashed`).
            return "a link style ##{inline.lchop('#')}" unless k == 0
            colours = [colour(part) || return "a link colour #{part}"]
          end
        end
      end
      Read.new(PlainPaint.new(colours, width, dash, text), hidden)
    end

    # A colour a link may be drawn in: `none` and its kin are unmeasured.
    private def self.colour(c : String) : String?
      Render::Colour.parse?(c).try { |hex| hex == Render::Colour::NONE ? nil : hex }
    end
  end
end
