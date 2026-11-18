require "./skin"

module PlantUML::Render
  # A skinparam written after an element it would reach is refused by name.
  #
  # 1.2026.8 fixes most of an element's skin when the element is created:
  # `note right of B : a` / `skinparam noteBackgroundColor #eeeeee` fills
  # the note `#FEFFDD`, the default, and the same key written before the
  # note fills it `#EEEEEE`. `Skin` resolves one skin for the whole
  # diagram, so a late key would recolour what came before it. The
  # refusal applies to the keys `skin_position.tsv` measures as positional
  # or partial. A global key (`maxMessageSize`, `sequenceMessageAlign`,
  # `backgroundColor`) draws wherever it is written, as it does in
  # 1.2026.8.
  module SkinPosition
    CLASSES = parse({{ read_file("#{__DIR__}/skin_position.tsv") }})

    # Every element a root key reaches by position (the `partial` rows).
    ALL = Skin::KINDS + Skin::NOTES + %w(arrow group divider reference activation delay)

    # The elements each positional key that is not in `Skin::KEYS`
    # reaches. Measured 2026-11-07 on the 1.2026.8 jar: the key written
    # just before one element and just after it, the rest of the diagram
    # following the key both times; the element is reached when the two
    # SVGs differ (reach.sh, plantuml.burl note 52). `noteShadowing`
    # shadows every element, as `shadowing` does. A key in neither table
    # reaches `ALL`, so an unmapped key is refused too often rather than
    # drawn wrong.
    REACH = {
      "arrowfontsize"   => %w(arrow),
      "wrapwidth"       => %w(arrow) + Skin::NOTES,
      "minclasswidth"   => Skin::KINDS,
      "noteshadowing"   => ALL,
      "shadowing"       => ALL,
      "defaultfontsize" => ALL,
      # A link's own keys reach only a label's link (11 S22).
      "hyperlinkcolor"     => %w(link),
      "hyperlinkunderline" => %w(link),
    }

    def self.parse(text : String) : Hash(String, String)
      rows = {} of String => String
      text.each_line do |line|
        next if line.starts_with?('#') || line.blank?
        key, klass = line.split('\t')
        rows[key] = klass
      end
      rows
    end

    # Normalised keys whose drawing reads, for each element, the last value
    # written before that element, as 1.2026.8 does. A late one is drawn
    # rather than refused. A tile registers its keys with `honours`.
    HONOURING = Set(String).new

    def self.honours(key : String) : Nil
      HONOURING << key
    end

    def self.check(d : Diagram, honouring : Set(String) = HONOURING) : Nil
      d.elements.each do |el|
        next unless el.is_a?(Skinparam)
        next if Skin.ignored?(el.key)
        k = el.normalized_key
        stereotype = nil
        if m = /\A(.*)<<(.*)>>\z/.match(k)
          k, stereotype = m[1], m[2].strip
        end
        next if honouring.includes?(k)
        next if stereotype.nil? && Shadowing::KEYS.includes?(k) && Shadowing.plain?(d)
        next unless CLASSES[k]?.in?("positional", "partial")
        hit = reach(k).compact_map { |name| first(d, name, stereotype).try { |line| {line, name} } }.min_by?(&.[0])
        next unless hit && hit[0] < el.line_number
        raise Refused.new("skinparam #{el.key} written after the #{noun(hit[1])} it would #{verb(k)} " \
                          "(1.2026.8 applies it only from its line onward)", el.line_number)
      end
    end

    # The element names `key` reaches, as `Skin::KEYS` names a role's
    # element. A group's header and body are the group's, and a ref's
    # header is the ref's.
    def self.reach(key : String) : Array(String)
      return ALL if CLASSES[key]? == "partial"
      if roles = Skin::KEYS[key]?
        return roles.map { |(element, _)| element.sub(/(header|body)\z/, "") }.uniq!
      end
      if m = /\A(.*)fontsize\z/.match(key)
        return [m[1]] if Skin::KINDS.includes?(m[1])
      end
      REACH[key]? || ALL
    end

    # The line the first element called `name` is created on, or nil. A
    # participant is created where it is declared or first mentioned
    # (`Participant#line_number`); a stereotype-qualified key reaches only
    # the participants carrying every stereotype it names (`a&b` names two,
    # `Skin.qualifier_parts`), as `Skin.applying` applies it. Matching the
    # whole `a&b` against one label reached nobody, so a late `&` key went
    # unrefused and recoloured a participant the jar leaves alone
    # (burl-support's t4 to t8, plan 1354 M8, 2026-11-17).
    def self.first(d : Diagram, name : String, stereotype : String?) : Int32?
      if kind = ParticipantKind.parse?(name)
        ps = d.participants.select(&.kind.==(kind))
        if stereotype
          parts = Skin.qualifier_parts(stereotype)
          ps = ps.select do |p|
            labels = p.stereotype.try { |s| Skin.labels(s) } || [] of String
            !parts.empty? && parts.all? { |part| labels.includes?(part) }
          end
        end
        return ps.min_of?(&.line_number)
      end
      d.elements.select { |el| creates?(el, name) }.min_of?(&.line_number)
    end

    private def self.creates?(el : Element, name : String) : Bool
      case name
      when "note"       then el.is_a?(Note) && el.shape.folded?
      when "hnote"      then el.is_a?(Note) && el.shape.hexagon?
      when "rnote"      then el.is_a?(Note) && el.shape.rectangle?
      when "arrow"      then el.is_a?(Message) || el.is_a?(Return)
      when "link"       then el.is_a?(Message | Return) && !!el.label.try(&.includes?("[["))
      when "group"      then el.is_a?(GroupStart)
      when "divider"    then el.is_a?(Divider)
      when "reference"  then el.is_a?(Ref)
      when "activation" then (el.is_a?(Lifeline) && el.action.activate?) || (el.is_a?(Message) && el.activates?)
      when "delay"      then el.is_a?(Spacer) && el.kind.delay?
      else                   false
      end
    end

    private def self.noun(name : String) : String
      case name
      when "arrow"     then "message"
      when "reference" then "ref"
      else                  name
      end
    end

    private def self.verb(key : String) : String
      return "colour" if key.ends_with?("color")
      return "size" if key.ends_with?("fontsize")
      "draw"
    end
  end
end
