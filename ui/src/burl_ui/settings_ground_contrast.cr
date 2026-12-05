require "./settings"

module Burl
  module UI
    # Text contrast: how far text over a ground changes color to stay
    # readable (plan 1857 G4, then TEXT-ADAPT, which Paul ruled on
    # 2026-12-05: the floor went, and this row now sets the letters; see
    # `TextAdapt`). It
    # follows the person and a file can pin it, as Wrap at does: the property
    # is the person's field, `#ground_contrast` the effective value.
    class Settings
      # Only these values; anything else, a hand edit or a value written by
      # a newer burl, reads as the default rather than as Off, so a garbled
      # value never takes the guard away.
      GROUND_CONTRAST_OPTIONS = ["off", "3", "4.5", "7"]
      # `GuiDropdownBox`'s `;`-separated form of the list above, in the same
      # order (`WRAP_AT_LABELS` says why it is a string).
      GROUND_CONTRAST_LABELS  = "Off;3:1;4.5:1;7:1"
      DEFAULT_GROUND_CONTRAST = "4.5"

      def set_ground_contrast!(value : String) : Nil
        @ground_contrast = GROUND_CONTRAST_OPTIONS.includes?(value) ? value : DEFAULT_GROUND_CONTRAST
      end

      def ground_contrast_index : Int32
        GROUND_CONTRAST_OPTIONS.index(ground_contrast) || GROUND_CONTRAST_OPTIONS.index!(DEFAULT_GROUND_CONTRAST)
      end

      # The ratio body text over a ground keeps, or nil for Off, when text
      # keeps its own colors.
      def ground_contrast_ratio : Float32?
        value = ground_contrast
        value == "off" ? nil : value.to_f32
      end

      # How the row and the pin button name a value: "4.5:1", "Off".
      def self.ground_contrast_label(value : String) : String
        GROUND_CONTRAST_LABELS.split(';')[GROUND_CONTRAST_OPTIONS.index(value) || GROUND_CONTRAST_OPTIONS.index!(DEFAULT_GROUND_CONTRAST)]
      end
    end
  end
end
