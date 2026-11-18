module PlantUML::State
  # What a state page's `<style>` sheet draws (plan 1355 S12a): the paint
  # of a plain state, a choice and a transition. Every element on the page
  # asks the sheet for its query's properties, as 1.2026.10 asks for each
  # (`StyleQueries`, read at a00eddaf), and any property it resolves that
  # is not drawn here is refused by name, so a `<style>` is never drawn as
  # if it were not there.
  #
  # Measured on 1.2026.10, 2026-11-17: a state's BackgroundColor fills its
  # box, its LineColor and LineThickness stroke the box and the line under
  # the name, and its FontColor inks the name and the description. A
  # transition's LineColor and LineThickness stroke its path and its head,
  # which LineColor also fills, and its FontColor inks its label. A choice
  # asks activityDiagram's diamond query, so `diamond {…}` and
  # `activityDiagram { diamond {…} }` paint it and `stateDiagram { diamond
  # {…} }` does not (fixtures s12-diamond-*).
  class Styled
    # The queries, as sets of `StyleSheet::SNAMES` names.
    DOCUMENT = %w(root document statediagram)
    STATE    = %w(root element statediagram state)
    ARROW    = %w(root element arrow statediagram)
    CHOICE   = %w(root element activitydiagram activity diamond)
    NOTE     = %w(root element note statediagram)
    START    = %w(root element circle start statediagram)
    FINISH   = %w(root element circle end statediagram)
    BAR      = %w(root element activitydiagram activitybar)
    HISTORY  = %w(root element diamond statediagram)

    # A paint for a box: its fill, its stroke's colour and width, and its
    # text's ink.
    record Paint, fill : String, line : String, width : Float64, ink : String

    getter state : Paint
    # Each plain state painted by a stereotype selector of its own, and
    # each composite the sheet paints (S12b).
    @paints = {} of String => Paint
    getter groups = {} of String => Style
    getter choice : Paint
    getter arrow_line : String?
    getter arrow_width : Float64?
    getter arrow_ink : String?

    # The paint of the plain state `name`: its own, or every plain state's.
    def state_of(name : String) : Paint
      @paints[name]? || @state
    end

    def initialize(g : Graph)
      @state = Paint.new(Draw::FILL, Draw::BORDER, Draw::BORDER_WIDTH, Draw::INK)
      @choice = Paint.new(Draw::FILL, Draw::BORDER, Draw::BORDER_WIDTH, Draw::INK)
      @sheet = g.style
      return if @sheet.rules.empty?
      # A frame, a mainframe and a json entity (S13) take styles 1.2026.10
      # draws and this does not read: refused beside any `<style>`, as agreed
      # with S13.
      raise Render::Refused.new("a <style> beside a mainframe in a state diagram") if g.mainframe
      raise Render::Refused.new("a <style> beside a frame in a state diagram") unless g.frames.empty?
      raise Render::Refused.new("a <style> beside a json entity in a state diagram") unless g.json.empty?
      refuse_forms
      ask("the page", DOCUMENT, [] of String)
      states(g)
      pseudo(g)
      arrows(g)
    end

    # `depth(n)`, `*` and `@media`: none is drawn, so a sheet that writes
    # one is refused. A stereotype selector is read (S12b).
    private def refuse_forms : Nil
      @sheet.live.each do |r|
        construct = if r.depth
                      "depth(n)"
                    elsif r.star
                      "a starred selector (*)"
                    elsif r.media
                      "@media"
                    end
        raise Render::Refused.new("#{construct} in a <style>", r.line) if construct
      end
    end

    # Each state's box, name and description, asked with its own
    # stereotype (S12b; `.x { state {…} }`). A plain state's is a Paint;
    # a composite's is a Style its container draws: the band and the body
    # filled, the outline and the name's line stroked, the title inked
    # (w38, group2783's styled sources; a `body` of `transparent` leaves the
    # body unfilled). A property a part resolves differently from the box,
    # other than FontColor on the name and description, and a body's other
    # than BackgroundColor on a composite, is refused: nothing here draws
    # it.
    private def states(g : Graph) : Nil
      painted = false
      g.entities.each do |e|
        next unless e.kind.state?
        stereo = g.stereotypes[e.alias]?.try { |s| [s] } || [] of String
        composite = g.composites.includes?(e.alias)
        box = ask("a state", STATE, %w(BackGroundColor LineColor LineThickness FontColor), stereo)
        body_none = parts(STATE, box, stereo, composite)
        next if box.empty? && !body_none
        painted = true
        # An inline colour or border (S10) beside a `<style>`: which wins is
        # unmeasured.
        raise Render::Refused.new("a <style> on a state with an inline colour or border in a state diagram", e.line_number) if g.styles[e.alias]?
        if composite
          raise Render::Refused.new("a <style> LineThickness on a composite state in a state diagram", e.line_number) if box["LineThickness"]?
          @groups[e.alias] = Style.new(back: box["BackGroundColor"]?.try { |v| colour(v, Draw::FILL, "a composite state's BackgroundColor") },
            line: box["LineColor"]?.try { |v| colour(v, Draw::BORDER, "a composite state's LineColor") },
            title: box["FontColor"]?.try { |v| colour(v, Draw::INK, "a composite state's FontColor") }, body_none: body_none)
        else
          ink = @sheet.resolve(STATE + ["name"], stereo)["FontColor"]?
          desc = @sheet.resolve(STATE + ["description"], stereo)["FontColor"]?
          raise Render::Refused.new("a <style> FontColor that differs between a state's name and its description") if ink != desc
          @paints[e.alias] = Paint.new(colour(box["BackGroundColor"]?, Draw::FILL, "a state's BackgroundColor"),
            colour(box["LineColor"]?, Draw::BORDER, "a state's LineColor"),
            width(box["LineThickness"]?, Draw::BORDER_WIDTH), colour(ink, Draw::INK, "a state's FontColor"))
        end
      end
      return unless painted
      raise Render::Refused.new("a <style> on a state with concurrent regions in a state diagram") unless g.regions.empty?
      raise Render::Refused.new("a <style> on an entry or exit point or a pin in a state diagram") if g.entities.any?(&.kind.port?)
      raise Render::Refused.new("a <style> on an <<sdlreceive>> state in a state diagram") if g.entities.any?(&.kind.sdl?)
    end

    # The name's, the description's and the body's properties beside the
    # box's, refusing any that differ and are not drawn; true when a
    # composite's body is `transparent`, which leaves it unfilled.
    private def parts(query : Array(String), box : Hash(String, String), stereo : Array(String), composite : Bool) : Bool
      body_none = false
      %w(name description body).each do |part|
        @sheet.resolve(query + [part], stereo).each do |k, v|
          next if box[k]? == v || (k == "FontColor" && part != "body")
          if composite && part == "body" && k == "BackGroundColor" && Render::Colour.parse?(v) == Render::DL::NONE
            body_none = true
            next
          end
          raise Render::Refused.new("a <style> #{k} on a state's #{part} in a state diagram")
        end
      end
      if composite
        @sheet.resolve(query + ["group"], stereo).each do |k, v|
          raise Render::Refused.new("a <style> #{k} on a composite state's group in a state diagram") unless box[k]? == v
        end
      end
      body_none
    end

    private def pseudo(g : Graph) : Nil
      kinds = g.entities.map(&.kind).to_set
      if kinds.includes?(Kind::Choice)
        c = ask("a choice", CHOICE, %w(BackGroundColor LineColor LineThickness))
        @choice = Paint.new(colour(c["BackGroundColor"]?, Draw::FILL, "a choice's BackgroundColor"),
          colour(c["LineColor"]?, Draw::BORDER, "a choice's LineColor"), width(c["LineThickness"]?, Draw::BORDER_WIDTH), Draw::INK)
      end
      ask("a start", START, [] of String) if kinds.includes?(Kind::Start)
      ask("an end", FINISH, [] of String) if kinds.includes?(Kind::End)
      ask("a fork or a join", BAR, [] of String) if kinds.includes?(Kind::ForkJoin)
      ask("a history", HISTORY, [] of String) if kinds.includes?(Kind::History) || kinds.includes?(Kind::DeepHistory)
      ask("a note", NOTE, [] of String) if kinds.includes?(Kind::Note) || g.link_notes.size > 0
    end

    # A transition's paint. Its inline style (S5), its x or o heads and a
    # note's dashed pointer are drawn without a `<style>`: beside one, how
    # the two combine is unmeasured, and is refused.
    private def arrows(g : Graph) : Nil
      drawn = g.links.reject(&.hidden)
      return if drawn.empty?
      a = ask("a transition", ARROW, %w(LineColor LineThickness FontColor))
      return if a.empty?
      drawn.each do |l|
        inline = l.tags.any? { |t| t.starts_with?("colour:") || t.starts_with?("line:") || t.starts_with?("start:") || t.starts_with?("end:") }
        raise Render::Refused.new("a <style> on a transition with an inline style or an x or o head", l.line_number) if inline
        raise Render::Refused.new("a <style> on a note's pointer", l.line_number) if g.note_link?(l)
      end
      raise Render::Refused.new("a <style> on a transition with a note on it") unless g.link_notes.empty?
      @arrow_line = a["LineColor"]?.try { |v| colour(v, Draw::BORDER, "a transition's LineColor") }
      @arrow_width = a["LineThickness"]?.try { |v| width(v, 1.0) }
      @arrow_ink = a["FontColor"]?.try { |v| colour(v, Draw::INK, "a transition's FontColor") }
    end

    # The properties `query` resolves to, refusing any not in `drawn`.
    private def ask(what : String, query : Array(String), drawn : Array(String), stereo : Array(String) = [] of String) : Hash(String, String)
      props = @sheet.resolve(query, stereo)
      props.each_key do |k|
        raise Render::Refused.new("a <style> #{k} on #{what} in a state diagram") unless drawn.includes?(k)
      end
      props
    end

    # A transparent colour is unmeasured in a `<style>` (S12b's group2783
    # writes one on a body), and refused.
    private def colour(v : String?, default : String, what : String) : String
      return default unless v
      c = Render::Colour.parse(v, "a <style> colour for #{what}:")
      raise Render::Refused.new("a transparent <style> colour for #{what}") if c == Render::DL::NONE
      c
    end

    private def width(v : String?, default : Float64) : Float64
      return default unless v
      StyleSheet.number(v) || default
    end
  end
end
