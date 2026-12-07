require "./colour"

module PlantUML::Render
  # A link's style, as the class path (14 S6) and the description path (12
  # S41) read it: the words of a `-[...]->` bracket, and the `;`-separated
  # parts of the inline style after the far end, `#c;line.bold;text:c`.
  # Both paths read it one way, the jar's (1.2026.10, a00eddaf:
  # `WithLinkType.applyOneStyle`, `CommandLinkElement.LINE_STYLE`), measured
  # by the probes in `fixtures/description/qls-*` and `fixtures/class/qls-*`
  # (plan 2290, Q-LS1 to Q-LS6, 2026-12-07):
  #
  # - a word matches whatever its case: `[Bold]`, `#Line.Bold` (Q-LS1);
  # - `plain` does nothing: `[dashed,plain]` stays dashed (Q-LS2);
  # - a color is one path per `;` part, and a `,` overwrites the color of
  #   its part: `[#red,#blue]` is one blue path (Q-LS3);
  # - only an inline style's first part may be a bare color: the jar refuses
  #   `#line.dashed;red` as a syntax error on both paths (Q-LS4);
  # - a bracket's `#none` draws white, its path and its head
  #   (`HColorSet.getColorOrWhite`); an inline `none`, `transparent` or
  #   `background` draws a stub with no stroke and is refused, and so are a
  #   bracket's `transparent` and `background`, not probed (Q-LS5);
  # - a bracket and an inline style apply both, the inline after (Q-LS6).
  #
  # The paths still differ in what each takes, passed in as a `Policy`.
  module LinkStyle
    DASHED = [7.0, 7.0]
    DOTTED = [1.0, 3.0]
    # A bracket's `#none` (Q-LS5).
    WHITE = "#FFFFFF"

    # What a path takes.
    #
    # - `multi_colour`: a bracket's color may be `#a;#b`, one path per part.
    #   The jar's class regex is `LINE_STYLE`, which has no `;`, so there
    #   `#a;#b` is no class syntax (measured, 14 G1); the description path's
    #   first bracket is `LINE_STYLE_MULTIPLES`.
    # - `named`: the words the jar's `KEY1` takes and the path refuses by
    #   name. Any other word is `foreign`: no class syntax, the class factory's
    #   `LINE_STYLE` does not take it (measured, 14 G1). The description path
    #   names every word and ignores `foreign`.
    record Policy, multi_colour : Bool, named : Array(String)

    # The class path's policy (14 S6).
    CLASS = Policy.new(multi_colour: false, named: %w(norank single node nonode))

    # The description path's policy (12 S41).
    DESCRIPTION = Policy.new(multi_colour: true, named: [] of String)

    # A style as it is read: each path seeds it with its own defaults.
    class State
      property colours : Array(String)
      property width : Float64?
      property dash : Array(Float64)?
      property? hidden : Bool
      property text : String?

      def initialize(@colours = [] of String, @width = nil, @dash = nil, @hidden = false, @text = nil)
      end
    end

    # Why a style is refused, by the words a refusal names it with. `foreign`
    # is a bracket word no `LINE_STYLE` takes.
    record Refusal, text : String, foreign : Bool = false

    # Reads `brackets`, in order, then `inline` into `st`: nil, or the first
    # refusal.
    def self.read(brackets : Array(String), inline : String?, st : State, policy : Policy) : Refusal?
      brackets.each { |b| bracket(b, st, policy).try { |r| return r } }
      inline.try { |c| inline(c, st) }
    end

    private def self.bracket(s : String, st : State, policy : Policy) : Refusal?
      part = 0
      s.split(',').map(&.strip).each do |w|
        k = w.downcase
        case k
        when "bold"                then st.width = 2.0
        when "dashed"              then st.dash = DASHED
        when "dotted"              then st.dash = DOTTED
        when "plain"               then nil
        when "hidden"              then st.hidden = true
        when /\Athickness=(\d+)\z/ then st.width = $~[1].to_f
        when policy.multi_colour ? /\A#/ : /\A#\w+\z/
          (policy.multi_colour ? w.split(';') : [w]).each_with_index do |c, j|
            part += 1 if j > 0
            hex = bracket_colour(c) || return Refusal.new("a link color #{w}")
            part < st.colours.size ? (st.colours[part] = hex) : (st.colours << hex)
          end
        else
          return Refusal.new("a link style [#{w}]", foreign: !policy.named.includes?(k))
        end
      end
      nil
    end

    private def self.inline(c : String, st : State) : Refusal?
      c.lchop('#').split(';').each_with_index do |part, i|
        p = part.strip
        case p.downcase
        when "line.bold"   then st.width = 2.0
        when "line.dashed" then st.dash = DASHED
        when "line.dotted" then st.dash = DOTTED
        when /\Atext:(.+)\z/
          st.text = colour(p[5..]) || return Refusal.new("a link color #{p}")
        when /\Aline:(.+)\z/
          st.colours = [colour(p[5..]) || return Refusal.new("a link color #{p}")]
        else
          return Refusal.new("a link style ##{c.lchop('#')}") unless i == 0
          st.colours = [colour(p) || return Refusal.new("a link color #{p}")]
        end
      end
      nil
    end

    # A bracket's color: `#none` is white (Q-LS5).
    private def self.bracket_colour(c : String) : String?
      c.strip.lchop('#').downcase == "none" ? WHITE : colour(c)
    end

    # A color a link may be drawn in, or nil: `none` and its kin draw a
    # stub with no stroke (Q-LS5).
    private def self.colour(c : String) : String?
      Colour.parse?(c).try { |hex| hex == Colour::NONE ? nil : hex }
    end
  end
end
