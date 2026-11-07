module PlantUML::Render
  # `skinparam Shadowing` and `noteShadowing` (07, T40, T41). 1.2026.8
  # reads the value as a shadow depth. `false` and `no` are 0, and `true`
  # and `yes` are 3, in any case. From any other value it keeps only the
  # digits and dots and parses those, so `off2` is 2, `0abc` is 0 and
  # `-1` is 1 (`ValueImpl.asDouble`). A depth of 0 draws the plain SVG,
  # byte for byte. A depth above 0 adds a drop-shadow filter whose id the
  # oracle derives per diagram, plus room that moves every column
  # unevenly, so it is refused by name until it is drawn. A value with no
  # digit, such as `off`, is NaN. 1.2026.8 does not catch the NaN, and
  # sizing the head of any participant created after the key throws an
  # IllegalArgumentException. Dots that do not parse, such as `.` or
  # `1.2.3`, crash it with a NumberFormatException. Measured 2026-11-07
  # on 1.2026.8 (plan 318, lane-puml-shadowing): all 13 pop25013 sources
  # that write `off` crash it. Written after every participant, `off`
  # draws the plain SVG there, and is refused here all the same.
  module Shadowing
    KEYS = %w(shadowing noteshadowing)

    def self.check(d : Diagram) : Nil
      d.skinparams.each do |k, v|
        next unless KEYS.includes?(Skinparam.normalize(k))
        depth = depth(v)
        next if depth == 0.0
        raise Refused.new("skinparam #{k} #{v}") if depth
        raise Refused.new("skinparam #{k} #{v}, which crashes the reference implementation (#{crash(v)})")
      end
    end

    # The depth 1.2026.8 reads from *v*, or nil where it crashes.
    def self.depth(v : String) : Float64?
      s = v.strip.downcase
      return 0.0 if s == "false" || s == "no"
      return 3.0 if s == "true" || s == "yes"
      digits = s.gsub(/[^0-9.]/, "")
      digits.empty? ? nil : digits.to_f?
    end

    private def self.crash(v : String) : String
      v.matches?(/[0-9.]/) ? "NumberFormatException" : "IllegalArgumentException"
    end
  end

  Shadowing::KEYS.each { |k| DiagramChecks.accept_skinparam(k) }
end
