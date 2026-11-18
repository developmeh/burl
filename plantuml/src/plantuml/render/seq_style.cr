module PlantUML::Render
  # What a sequence diagram's `<style>` draws (plan 1354 S12c): a
  # participant's Padding, and an arrow's LineColor and MaximumWidth, the
  # forms pop25013 writes. Every sequence element asks the sheet for its
  # query's properties, as 1.2026.10 asks (`StyleQueries.SEQUENCEDIAG_*`,
  # read at a00eddaf), and any property resolved that is not drawn here is
  # refused by name.
  #
  # Measured on 1.2026.10, 2026-11-18. `participant { Padding P }` puts P
  # around a participant's name on every side, where the default is 7
  # (`Rose.java:134`): Alice's box grows from 44.786 by 33.068 to 70.786 by
  # 59.068 under P = 20, and an actor's head is unchanged. `arrow {
  # LineColor C }` paints every message arrow as `skinparam ArrowColor C`
  # does, and `arrow { MaximumWidth W }` wraps a label as `skinparam
  # maxMessageSize W` does (`Rose.java:289`). A `<style>` reaches only what
  # is written after it: a block after the messages draws nothing.
  class SeqStyle
    # The element kinds a sequence page asks a style for, each the names
    # its query adds to `root element sequenceDiagram`.
    KINDS = {
      "participant" => %w(participant), "actor" => %w(actor), "boundary" => %w(boundary), "control" => %w(control),
      "entity" => %w(entity), "database" => %w(database), "collections" => %w(collections), "queue" => %w(queue),
      "arrow" => %w(arrow), "lifeline" => %w(lifeline), "lifeline's delay" => %w(lifeline delay),
      "lifeline's destroy" => %w(lifeline destroy), "activation box" => %w(activationbox), "note" => %w(note),
      "hnote" => %w(note hnote), "rnote" => %w(note rnote), "group" => %w(group), "group's header" => %w(group header),
      "group header" => %w(groupheader), "separator" => %w(separator), "delay" => %w(delay), "reference" => %w(reference),
      "reference's header" => %w(reference header), "reference header" => %w(referenceheader), "box" => %w(box),
      "newpage" => %w(newpage), "partition" => %w(partition), "partition's header" => %w(partition header),
    }

    # The page's own queries: the document, and its title, header,
    # footer, caption and legend.
    PAGE = [%w(root document sequencediagram)] +
           %w(title header footer caption legend).map { |n| %w(root document sequencediagram) + [n] }

    # The kinds a participant is declared as (`ParticipantKind`).
    PARTICIPANT_KINDS = %w(participant actor boundary control entity database collections queue)

    # What is drawn, by kind.
    DRAWN = {"participant" => %w(Padding), "arrow" => %w(LineColor MaximumWidth)}

    # The default space around a participant's name (`Heads::BOX_PAD`).
    DEFAULT_PADDING = 7.0

    getter participant_padding : Float64?
    getter arrow_colour : String?
    getter arrow_wrap : String?

    def self.of(d : Diagram) : SeqStyle
      new(d)
    end

    def initialize(d : Diagram)
      sheet = d.style_sheet
      return if sheet.rules.empty?
      after_first(d)
      forms(sheet)
      PAGE.each do |q|
        sheet.resolve(q).each_key { |k| raise Refused.new("a <style> #{k} on the page in a sequence diagram") }
      end
      found = {} of String => Hash(String, String)
      # A participant kind is asked only when one is on the page, so a
      # refusal names a kind the page has (burl-support's break pass on
      # 8bac2b70: `element { Padding 3 }` on `A -> B` was refused as an
      # actor's). Every other element is asked whether or not it is drawn.
      present = d.participants.map(&.kind.to_s.downcase).to_set
      KINDS.each do |kind, names|
        next if PARTICIPANT_KINDS.includes?(kind) && !present.includes?(kind)
        props = sheet.resolve(%w(root element sequencediagram) + names)
        props.each_key do |k|
          raise Refused.new("a <style> #{k} on #{kind[0].in?('a', 'e', 'o') ? "an" : "a"} #{kind} in a sequence diagram") unless DRAWN[kind]?.try(&.includes?(k))
        end
        found[kind] = props
      end
      if v = found["participant"]?.try(&.["Padding"]?)
        @participant_padding = padding(v)
        combined(d, "a <style> participant Padding", %w(padding minclasswidth))
      end
      if v = found["arrow"]["LineColor"]?
        c = Colour.parse(v, "a <style> arrow LineColor")
        raise Refused.new("a transparent <style> arrow LineColor") if c == Colour::NONE
        @arrow_colour = c
        combined(d, "a <style> arrow LineColor", %w(arrowcolor), qualified: true)
      end
      if v = found["arrow"]["MaximumWidth"]?
        StyleSheet.number(v) || raise Refused.new("a <style> arrow MaximumWidth #{v}")
        @arrow_wrap = v
        combined(d, "a <style> arrow MaximumWidth", %w(maxmessagesize wrapmessagewidth wrapwidth))
      end
    end

    # The space a participant's name takes beyond the default 7 on each
    # side: 0 with no `<style>` Padding.
    def participant_extra : Float64
      (@participant_padding || DEFAULT_PADDING) - DEFAULT_PADDING
    end

    # A `<style>` reaches what is written after it (c02, c13: a block after
    # the messages changes nothing). Drawing it as applying to the whole
    # page is right only when it comes before every element that draws (a
    # skinparam, a pragma, a sprite or C4's own style blocks draw nothing);
    # a later one is refused.
    private def after_first(d : Diagram) : Nil
      last = d.style_lines.max? || return
      first = d.elements.find { |e| !e.is_a?(Skinparam) && !e.is_a?(StyleBlock) && !e.is_a?(Pragma) && !e.is_a?(SpriteDecl) }
      if first && first.line_number < last
        raise Refused.new("a <style> written after the diagram's first element", last)
      end
    end

    # `depth(n)`, `*`, `@media` and a stereotype selector: none is drawn.
    private def forms(sheet : StyleSheet::Sheet) : Nil
      sheet.live.each do |r|
        construct = if r.depth
                      "depth(n)"
                    elsif r.star
                      "a starred selector (*)"
                    elsif r.media
                      "@media"
                    elsif !r.stereotypes.empty?
                      "a stereotype selector .#{r.stereotypes.first}"
                    end
        raise Refused.new("#{construct} in a <style> in a sequence diagram", r.line) if construct
      end
    end

    # A participant's Padding is one number (`10`, `10px`); the jar's
    # several-value forms are unmeasured.
    private def padding(v : String) : Float64
      raise Refused.new("a <style> participant Padding #{v}") unless v.strip.matches?(/\A\d+(?:\.\d+)?(?:px)?\z/)
      StyleSheet.number(v).as(Float64)
    end

    # A `<style>` property beside the skinparam that sets the same thing:
    # which one wins is not the same for every pair on 1.2026.10 (the
    # later of ArrowColor and `arrow { LineColor }` wins; `MaximumWidth`
    # beats maxMessageSize in either order), so the pair is refused.
    private def combined(d : Diagram, what : String, keys : Array(String), qualified : Bool = false) : Nil
      d.skinparams.each_key do |k|
        n = Skinparam.normalize(k)
        n = n.sub(/<<.*>>/, "") if qualified
        raise Refused.new("#{what} beside skinparam #{k}") if keys.includes?(n)
      end
    end
  end
end
