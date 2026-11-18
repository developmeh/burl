module PlantUML::Render
  # `skinparam Shadowing` and `noteShadowing` (07, T40, T41). The picture
  # oracle reads the value as a shadow depth. `false` and `no` are 0, and
  # `true` and `yes` are 3, in any case. From any other value it keeps
  # only the digits and dots and parses those, so `off2` is 2, `0abc` is 0
  # and `-1` is 1 (`ValueImpl.asDouble`). A value that leaves no number,
  # such as `off`, `none`, `.` or `1.2.3`, is 0 (`Style.getShadowing`'s
  # default since upstream 96380842, read at a00eddaf). 1.2026.8 crashed
  # on those instead. A depth of 0 draws the plain SVG, byte for byte. A
  # depth above 0 adds a drop-shadow filter whose id the oracle derives
  # per diagram, plus room that moves every column unevenly, so it is
  # refused by name until it is drawn.
  module Shadowing
    KEYS = %w(shadowing noteshadowing)

    def self.check(d : Diagram) : Nil
      d.skinparams.each do |k, v|
        next unless KEYS.includes?(Skinparam.normalize(k))
        raise Refused.new("skinparam #{k} #{v}") unless depth(v) == 0.0
      end
    end

    # True when every `Shadowing` and `noteShadowing` line in *d*, early
    # or late, reads as depth 0. 1.2026.10 then draws the plain SVG
    # wherever the lines are written (shadow-late-off, shadow-late-mid),
    # so `SkinPosition` lets a late one through. One line above 0 makes
    # the depth change part way down: `Shadowing 1` early and `off` after
    # the participants shadows 8 of the 11 elements an early `1` alone
    # does (shadow-late-mixed). So the late key stays refused by position.
    def self.plain?(d : Diagram) : Bool
      d.elements.all? do |el|
        !el.is_a?(Skinparam) || !KEYS.includes?(el.normalized_key.sub(/<<.*\z/, "")) || depth(el.value) == 0.0
      end
    end

    # The depth 1.2026.10 reads from *v*.
    def self.depth(v : String) : Float64
      s = v.strip.downcase
      return 0.0 if s == "false" || s == "no"
      return 3.0 if s == "true" || s == "yes"
      s.gsub(/[^0-9.]/, "").to_f? || 0.0
    end
  end

  Shadowing::KEYS.each { |k| DiagramChecks.accept_skinparam(k) }
end
