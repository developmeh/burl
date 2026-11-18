module PlantUML::State
  # The skinparams a state diagram draws (plan 1355 S11), read by the
  # shared reader (`skinparam_area`: one line, or a block whose keys are
  # its prefixes run together). Any other key is refused by name, so a
  # page never draws a skinparam it ignores by accident.
  class Parser < PlantUML::Parser
    # Normalised keys (`Skinparam.normalize`), and what each does:
    # `tabsize` moves nothing in a state's description (state_monoline
    # 01; 1, 2, 4 and unset draw alike, measured against 1.2026.10).
    # `ranksep`: the page run's separation (`ranksep_of`). And
    # `statediagramedgelabelstyle`: `node` draws labels as nodes, anything
    # else as written (`CommandLinkStateCommon.shouldUseNodeStyle`).
    STATE_SKINPARAMS = Set{"tabsize", "ranksep", "statediagramedgelabelstyle", "backgroundcolor",
                           "statebackgroundcolor", "statebordercolor", "statefontcolor", "statefontsize", "statefontstyle",
                           "statefontname", "statestartcolor", "stateendcolor", "stateattributefontcolor",
                           "stateattributefontname", "stateattributefontsize", "stateattributefontstyle"}

    # A stereotype's background, `statebackgroundcolor<<name>>`, is drawn too.
    private def state_skinparam?(key : String) : Bool
      STATE_SKINPARAMS.includes?(key) || key.matches?(/\Astatebackgroundcolor<<.+>>\z/)
    end

    # A `skinparam` line or block, through the shared reader (`check_skinparams`
    # refuses what a state page does not draw), or a `scale`, kept as the
    # sequence reader keeps it for the page to apply: the index after it, or
    # nil for any other line.
    private def setting(text, raw, number, lines, index) : Int32?
      if text =~ /\Askinparam(?:locked)?(?:#{WS}|\z)/i
        skinparam_area(text, raw, number, lines, index)
      elsif text =~ /\Ascale(?:#{WS}|\z)/i && scale(text, raw, number)
        index
      end
    end

    private def check_skinparams : Nil
      refused = @elements.compact_map do |el|
        el if el.is_a?(PlantUML::Skinparam) && !state_skinparam?(PlantUML::Skinparam.normalize(el.key))
      end
      refused.each { |el| gap(el.line_number, el.source, "skinparam #{el.key}") }
    end
  end
end

module PlantUML::State
  module Draw
    # `skinparam ranksep` (S11; w43-w45: 20 and 30 are written `0.277778`
    # and `0.416667`): the page run's separation in px, or nil for the
    # computed one. Zero is unset (`skinParam.getRanksep() != 0`).
    def self.ranksep_of(g : Graph) : Float64?
      v = nil
      g.diagram.skinparams.each { |k, value| v = value if PlantUML::Skinparam.normalize(k) == "ranksep" }
      v || return nil
      n = v.strip.to_f? || raise Render::Refused.new("skinparam ranksep #{v.strip}, not a number")
      n == 0 ? nil : n
    end
  end
end

module PlantUML::State
  module Draw
    # The `skinparam state` a page draws with (S11; w27, w28, measured
    # against 1.2026.10): the background (each stereotype's too), the
    # border, the text colour, size and weight. Each state's own inline
    # colours (S10) win over it. 1.2026.10 ignores `StartColor`,
    # `EndColor` and the `Attribute…` keys (w27's red end and w28's 9 pt
    # blue serif italic descriptions draw as without them); `FontName`
    # moves no width, every name the oracle has no face for falling back to
    # Noto Sans (w27's Impact, w28's Sansserif), but is written as the
    # family of a state's name and description lines, as given; a
    # transition label keeps the default.
    record Skin, back : String? = nil, backs : Hash(String, String) = {} of String => String, border : String? = nil,
      ink : String? = nil, size : Float64 = NAME_SIZE, bold : Bool = false, page : String? = nil, family : String? = nil do
      def styled? : Bool
        !back.nil? || !backs.empty? || !border.nil? || !ink.nil? || size != NAME_SIZE || bold || !family.nil?
      end
    end

    @@skin = Skin.new

    def self.skin : Skin
      @@skin
    end

    def self.name_size : Float64
      @@skin.size
    end

    # The skin `g`'s skinparams give, or a refusal naming the value.
    def self.skin_of(g : Graph) : Skin
      sk = Skin.new
      g.diagram.skinparams.each do |k, v|
        key = PlantUML::Skinparam.normalize(k)
        value = v.strip
        colour = -> { Render::Colour.parse?(value).try { |c| c == Render::Colour::NONE ? nil : c } || raise Render::Refused.new("skinparam #{k} #{value}") }
        case key
        when "backgroundcolor"      then sk = sk.copy_with(page: colour.call)
        when "statebackgroundcolor" then sk = sk.copy_with(back: colour.call)
        when /\Astatebackgroundcolor<<(.+)>>\z/
          backs = sk.backs.dup
          backs[$1] = colour.call
          sk = sk.copy_with(backs: backs)
        when "statebordercolor" then sk = sk.copy_with(border: colour.call)
        when "statefontname"
          # Measured only for names the oracle has no face for, which fall
          # back to Noto Sans; a face it has (Hack, a serif) would move
          # every width.
          raise Render::Refused.new("skinparam #{k} #{value}, a face unmeasured") unless value.downcase.in?("impact", "sansserif")
          sk = sk.copy_with(family: value)
        when "statefontcolor" then sk = sk.copy_with(ink: colour.call)
        when "statefontsize"
          n = value.to_i? || raise Render::Refused.new("skinparam #{k} #{value}")
          sk = sk.copy_with(size: n.to_f)
        when "statefontstyle"
          case value.downcase
          when "bold"  then sk = sk.copy_with(bold: true)
          when "plain" then sk = sk.copy_with(bold: false)
          else              raise Render::Refused.new("skinparam #{k} #{value}")
          end
        end
      end
      sk
    end

    # Lays the page out and draws it under `g`'s skin.
    def self.with_skin(g : Graph, &)
      @@skin = skin_of(g)
      begin
        yield
      ensure
        @@skin = Skin.new
      end
    end
  end
end

module PlantUML::State
  module Draw
    # Each state's style with the page's skin under it: its inline colours
    # first (S10), then its stereotype's background, then the skin's; and
    # each composite a `<style>` paints (S12b), which `Styled` keeps apart
    # from an inline colour.
    def self.styles_of(g : Graph, paints : Styled? = nil) : Hash(String, Style)
      groups = paints.try(&.groups)
      return g.styles.merge(groups) if groups && !groups.empty?
      sk = skin
      return g.styles unless sk.styled?
      out = {} of String => Style
      g.entities.each do |e|
        next unless e.kind.state?
        st = g.styles[e.alias]? || Style.new
        stereo = g.stereotypes[e.alias]?.try { |s| sk.backs[s.downcase]? }
        st = st.copy_with(back: stereo || sk.back) if st.back.nil?
        st = st.copy_with(line: sk.border) if st.line.nil?
        st = st.copy_with(text: sk.ink) if st.text.nil?
        out[e.alias] = st
      end
      out
    end

    # What a skinned page draws is measured on plain states, composites in
    # their own run, the start and end, and label nodes (w27, w28):
    # anything else under a `skinparam state` colour, size or weight is
    # refused by name.
    private def self.check_skin(g : Graph, tree : Tree) : Nil
      # Beside S12a and S13, unmeasured: a `<style>` and a skinparam on one
      # page; a `scale` or a page colour around a mainframe; a skin on a
      # frame or a mainframe.
      raise Render::Refused.new("a <style> beside a skinparam in a state diagram") unless g.style.rules.empty? || g.diagram.skinparams.empty?
      raise Render::Refused.new("a <style> beside a transition label drawn as a node in a state diagram") unless g.style.rules.empty? || g.entities.none?(&.kind.transition_label?)
      if g.mainframe
        raise Render::Refused.new("scale beside a mainframe in a state diagram") if g.diagram.elements.any?(PlantUML::Scale)
        raise Render::Refused.new("skinparam backgroundColor beside a mainframe in a state diagram") if skin.page
      end
      return unless skin.styled?
      raise Render::Refused.new("skinparam state beside a mainframe") if g.mainframe
      raise Render::Refused.new("skinparam state beside a frame") unless g.frames.empty?
      raise Render::Refused.new("skinparam state beside a composite state laid out as a cluster") unless tree.clusters.empty?
      # A stereotype's background on a composite (S12b reads composites'
      # stereotypes): unmeasured.
      g.composites.each do |c|
        s = g.stereotypes[c]? || next
        raise Render::Refused.new("skinparam stateBackgroundColor<<#{s}>> on a composite state") if skin.backs.has_key?(s.downcase)
      end
      raise Render::Refused.new("skinparam state under hide empty description") if g.hide_empty?
      g.entities.each do |e|
        next if e.kind.state? || e.kind.start? || e.kind.end? || e.kind.transition_label?
        raise Render::Refused.new("skinparam state beside a #{e.kind.to_s.underscore.tr("_", " ")}", e.line_number)
      end
    end
  end
end

module PlantUML::State
  module Draw
    # A line of text's height as the jar's string bounder gives it: its
    # ascent and descent added as Java floats, then widened (S11: at 18 pt
    # the double sum is 24.515846729…, the float one 24.5158462…, and a
    # composite's height lands on the other side of `%.6f`'s rounding).
    def self.text_h(m : Render::TextMeasure, size : Float64) : Float64
      (m.ascent(size).to_f32 + m.descent(size).to_f32).to_f64
    end
  end
end
