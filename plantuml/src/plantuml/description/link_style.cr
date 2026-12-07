require "../render/link_style"

module PlantUML::Description
  # A plain link's style (12 S41): the bracket of `-[...]->` and the inline
  # style after its far end, read into a `PlainPaint` and whether it is
  # hidden, or the words a refusal names it by. The reading is the class
  # path's too (`Render::LinkStyle`); this path takes what its policy,
  # `Render::LinkStyle::DESCRIPTION`, says.
  module LinkStyle
    record Read, paint : PlainPaint, hidden : Bool

    def self.read(bracket : String?, inline : String?) : Read | String
      st = Render::LinkStyle::State.new
      brackets = bracket ? [bracket] : [] of String
      if r = Render::LinkStyle.read(brackets, inline, st, Render::LinkStyle::DESCRIPTION)
        return r.text
      end
      Read.new(PlainPaint.new(st.colours, st.width, st.dash, st.text), st.hidden?)
    end
  end
end
