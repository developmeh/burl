require "./colour"

module PlantUML::Render
  # What `skinparam arrow<<S>>Color` paints on a message written `<<S>>`:
  # C4's `AddRelTag("async", $textColor="green", $lineStyle=DashedLine())`
  # writes `skinparam arrow<<async>> { Color ;text:green;line.dashed }`,
  # and `Rel(..., $tags="async")` the message `u -> s <<async>> : …`
  # (07 T146, measured 2026-11-08 on the 1.2026.8 jar).
  #
  # The value is a colour, then `;`-separated parts, each optional:
  # `#c;text:C;line.dashed`. `#c` strokes the arrow and fills its head;
  # `text:C` colours the label and its autonumber; `line.dashed` and
  # `line.dotted` dash the shaft 7,7 and 1,3, and `line.bold` makes every
  # stroke but the head's 2 wide. Each is read on its own, from the keys
  # written before the message that apply to its labels (`Skin.applying`
  # says which apply and how they rank): the highest-ranked key that sets
  # it. With `arrow<<a>>Color #f00;text:#0f0` then `arrow<<b>>Color #00f`,
  # both `<<a>><<b>>` and `<<b>><<a>>` draw blue with green text
  # (1.2026.10, probes q01, q02, q05, f4, plan 1354 M8, 2026-11-17). A message's own `-[#c]->`
  # beats the tag's colour, and the tag's dash beats `-->`'s and
  # `-[dotted]->`'s. A self-message's legs never take the tag's dash.
  #
  # Any other part, a space anywhere in the value, or a part in capitals
  # is refused by name: the jar reads `TEXT:` and `line.wavy` as nothing
  # and ` ; ` as a white arrow, unmeasured beyond that.
  record ArrowTag, colour : String?, text : String?, dash : Array(Float64)?, bold : Bool do
    KEY = "arrowcolor"

    # One written value, its parts as written, or a refusal naming it.
    record Parts, colour : String?, text : String?, dash : Array(Float64)?, bold : Bool

    def self.parse(value : String, key : String, line : Int32) : Parts
      refuse = -> { Refused.new("skinparam #{key} #{value.strip}", line) }
      v = value.strip
      raise refuse.call if v.empty? || v.matches?(/\s/)
      head, *rest = v.split(';')
      colour = head.empty? ? nil : Colour.parse(head, "skinparam #{key}", line)
      text = nil
      dash = nil
      bold = false
      rest.each do |part|
        case part
        when /\Atext:(.+)\z/ then text = Colour.parse($1, "skinparam #{key}", line)
        when "line.dashed"   then dash = [7.0, 7.0]
        when "line.dotted"   then dash = [1.0, 3.0]
        when "line.bold"     then bold = true
        else                      raise refuse.call
        end
      end
      Parts.new(colour, text, dash, bold)
    end

    # A message stereotype's labels, as a qualified key names them:
    # `<<a>><<b>>` is `a` and `b` (`Skinparam.normalize`'s spelling).
    def self.labels(stereotype : String) : Array(String)
      stereotype.scan(/<<(.*?)>>/).map(&.[1].strip.downcase.gsub(/[_.]/, ""))
    end

    # The tag for a message written with `stereotype`, from the keys
    # written before the element at `before`; nil when no key matches.
    def self.for(d : Diagram, stereotype : String?, before : Int32) : ArrowTag?
      return nil unless stereotype
      wanted = labels(stereotype)
      written = [] of {Int32, Int32, Parts}
      d.elements.each_with_index do |el, i|
        break if i >= before
        next unless el.is_a?(Skinparam)
        next unless m = /\A#{KEY}<<(.*)>>\z/.match(el.normalized_key)
        parts = Skin.qualifier_parts(m[1].strip)
        next if parts.empty? || !parts.all? { |p| wanted.includes?(p) }
        written << {parts.size, i, parse(el.value, el.key, el.line_number)}
      end
      return nil if written.empty?
      ranked = written.sort_by { |count, i, _| {-count, -i} }.map(&.[2])
      new(colour: ranked.compact_map(&.colour).first?, text: ranked.compact_map(&.text).first?,
        dash: ranked.compact_map(&.dash).first?, bold: ranked.any?(&.bold))
    end
  end
end
