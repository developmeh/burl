require "./colour"

module PlantUML::Render
  # A link's style, as the class path (14 S6) and the description path (12
  # S41) read it: the words of a `-[...]->` bracket, and the `;`-separated
  # parts of the inline style after the far end, `#c;line.bold;text:c`.
  # Both paths read one way and differ only in what they take, which each
  # passes in as a `Policy`. Each switch says whether it is the jar's
  # (measured) or only what that path has refused so far; the second kind
  # are questions on plan 2290's backlog, not settled behavior.
  module LinkStyle
    DASHED = [7.0, 7.0]
    DOTTED = [1.0, 3.0]

    # What a path takes.
    #
    # - `fold_case`: a word matches whatever its case. The jar's
    #   `WithLinkType.applyOneStyle` compares by `equalsIgnoreCase`, and the
    #   class path folds (measured). The description path matches lower
    #   case only: a lane refusal, not measured.
    # - `plain_clears_dash`: `plain` undoes a `dashed` or `dotted` written
    #   before it. The jar's `plain` does nothing, and the class path's
    #   neither (measured); the description path's clears it: not measured.
    # - `multi_colour`: a bracket's colour may be `#a;#b`, each `;` part one
    #   path, appended. The jar's class regex is `LINE_STYLE`, which has no
    #   `;`, so there `#a;#b` is no class syntax (measured, 14 G1); the
    #   description path's first bracket is `LINE_STYLE_MULTIPLES`. A class
    #   bracket's colour is one `#word`, the last written; a description
    #   bracket appends every colour, `,` as well as `;` (the jar overwrites
    #   on `,`: not measured).
    # - `bare_colour_anywhere`: any inline part may be a bare colour; else
    #   only the first, `#green;line.dashed`. Not measured on either path.
    # - `none_colour`: `none`, `transparent` and `background` are colours. The
    #   description path refuses them as unmeasured; not measured on either.
    # - `bracket_with_inline`: a link may have both. The description path
    #   refuses that pair; not measured on either.
    # - `named`: the words the jar's `KEY1` takes and the path refuses by
    #   name. Any other word is `foreign`: no class syntax, the class factory's
    #   `LINE_STYLE` does not take it (measured, 14 G1). The description path
    #   names every word and ignores `foreign`.
    record Policy, fold_case : Bool, plain_clears_dash : Bool, multi_colour : Bool, bare_colour_anywhere : Bool,
      none_colour : Bool, bracket_with_inline : Bool, named : Array(String)

    # The class path's policy (14 S6).
    CLASS = Policy.new(fold_case: true, plain_clears_dash: false, multi_colour: false, bare_colour_anywhere: true,
      none_colour: true, bracket_with_inline: true, named: %w(norank single node nonode))

    # The description path's policy (12 S41).
    DESCRIPTION = Policy.new(fold_case: false, plain_clears_dash: true, multi_colour: true, bare_colour_anywhere: false,
      none_colour: false, bracket_with_inline: false, named: [] of String)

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
      if !policy.bracket_with_inline && !brackets.empty? && inline
        return Refusal.new("an inline style on a link with a bracket")
      end
      brackets.each { |b| bracket(b, st, policy).try { |r| return r } }
      inline.try { |c| inline(c, st, policy) }
    end

    private def self.bracket(s : String, st : State, policy : Policy) : Refusal?
      s.split(',').map(&.strip).each do |w|
        k = policy.fold_case ? w.downcase : w
        case k
        when "bold"                then st.width = 2.0
        when "dashed"              then st.dash = DASHED
        when "dotted"              then st.dash = DOTTED
        when "plain"               then st.dash = nil if policy.plain_clears_dash
        when "hidden"              then st.hidden = true
        when /\Athickness=(\d+)\z/ then st.width = $~[1].to_f
        when policy.multi_colour ? /\A#/ : /\A#\w+\z/
          parts = policy.multi_colour ? w.split(';') : [w]
          parts.each do |c|
            hex = colour(c, policy) || return Refusal.new("a link colour #{w}")
            policy.multi_colour ? st.colours << hex : (st.colours = [hex])
          end
        else
          return Refusal.new("a link style [#{w}]", foreign: !policy.named.includes?(k))
        end
      end
      nil
    end

    private def self.inline(c : String, st : State, policy : Policy) : Refusal?
      c.lchop('#').split(';').each_with_index do |part, i|
        p = part.strip
        k = policy.fold_case ? p.downcase : p
        case k
        when "line.bold"   then st.width = 2.0
        when "line.dashed" then st.dash = DASHED
        when "line.dotted" then st.dash = DOTTED
        when /\Atext:(.+)\z/
          st.text = colour(p[5..], policy) || return Refusal.new("a link colour #{p}")
        when /\Aline:(.+)\z/
          st.colours = [colour(p[5..], policy) || return Refusal.new("a link colour #{p}")]
        else
          return Refusal.new("a link style ##{c.lchop('#')}") unless policy.bare_colour_anywhere || i == 0
          st.colours = [colour(p, policy) || return Refusal.new("a link colour #{p}")]
        end
      end
      nil
    end

    # A colour a link may be drawn in, or nil.
    private def self.colour(c : String, policy : Policy) : String?
      Colour.parse?(c).try { |hex| hex == Colour::NONE && !policy.none_colour ? nil : hex }
    end
  end
end
