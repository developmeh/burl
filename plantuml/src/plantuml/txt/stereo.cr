module PlantUML
  module Txt
    class Classic
      # `StereotypeDecoration.cutLabels`'s pattern: each `<<...>>` part.
      STEREO_PART = /<{2,3}.*?>{2,3}/
      # `StereotypeDecoration.circleChar`: a spot, `(C)` or `(C,colour)`,
      # then what is left of the label.
      STEREO_SPOT = /\A<<\s*\((\S)(?:\s*,\s*(#[0-9a-fA-F]{6}|\w+)\s*)?\)(?:,?(.*?))?>>\z/m
      # `StereotypeDecoration.circleSprite`: a `$sprite` spot.
      STEREO_SPRITE = /\A<<\s*\(?\$/

      # A participant's stereotype line as the text art prints it: the
      # `Stereotype` itself, as `toString` writes it -- the spot's
      # character and a space when there is one, then every part of the
      # label run together (`buildComplex`). `<<A>> <<B>>` is
      # `<<A>><<B>>`; `<< (C,#ADD1B2) Svc >>` is `C << Svc >>`; a spot
      # with no label left, `<<(C)>>`, is `C `; a part starting `<<<` is
      # dropped. Measured 2026-10-11 against 1.2026.3, 02 T13 and T14.
      def self.stereotype_text(full : String) : String
        label = ""
        spot = nil.as(Char?)
        full.scan(STEREO_PART) do |m|
          name = m[0]
          next if name.starts_with?("<<<")
          raise NotDrawn.new("a sprite in a stereotype") if STEREO_SPRITE.matches?(name)
          if s = STEREO_SPOT.match(name)
            if (colour = s[2]?) && !colour.starts_with?('#') && !Parser::COLOR_NAMES.includes?(colour.downcase)
              raise NotDrawn.new("a stereotype spot colour #{colour}")
            end
            rest = s[3]?
            # `StringUtils.isNotEmpty`: anything but spaces and tabs.
            name = rest && rest.each_char.any? { |c| c != ' ' && c != '\t' } ? "<<#{rest}>>" : ""
            spot = s[1][0]
          end
          label += name
        end
        spot ? "#{spot} #{label}" : label
      end
    end
  end
end
