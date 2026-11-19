module Burl
  module UI
    struct Theme
      # What a theme says about how the interface behaves, beside what it
      # looks like (plan 285, SLICE TREEBAR (b); Paul, 2026-11-18, REVIEW
      # note 1499 Q8 and Q10: *"tree and context, the main view should
      # always show it but since we are allowing this lets make it a theme
      # setting for all 3"*, in *"a field of the theme itself, so each theme
      # carries it"*).
      #
      # One flag a scrollbar: does it hide until it is wanted (the pointer
      # is over its pane, or its pane has just moved) or does it always
      # show. Defaults are Paul's words: the nav tree and the CONTEXT column
      # hide, the note pane always shows. Every shipped theme has them, since
      # a theme that said nothing would be a theme with no answer.
      #
      # Stored by name, as the fields that differ from the parent scheme's
      # (`Settings#custom_theme_behaviour`), so a hand-edited file with a
      # field this build does not know, or one of the wrong type, costs that
      # field and not the theme. No raylib here: `theme_spec` drives it.
      record Behaviour, autohide_tree : Bool = true, autohide_context : Bool = true,
        autohide_notes : Bool = false do
        FIELDS = {"autohide_tree", "autohide_context", "autohide_notes"}

        def self.default : Behaviour
          new
        end

        def field(name : String) : Bool
          case name
          when "autohide_tree"    then autohide_tree
          when "autohide_context" then autohide_context
          else                         autohide_notes
          end
        end

        # This behaviour with one field set; an unknown name changes nothing.
        def with_field(name : String, value : Bool) : Behaviour
          case name
          when "autohide_tree"    then Behaviour.new(value, autohide_context, autohide_notes)
          when "autohide_context" then Behaviour.new(autohide_tree, value, autohide_notes)
          when "autohide_notes"   then Behaviour.new(autohide_tree, autohide_context, value)
          else                         self
          end
        end

        # `stored` laid over `base`, field by field: a name that is absent
        # keeps the base's value.
        def self.restore(stored : Hash(String, Bool)?, base : Behaviour = default) : Behaviour
          return base unless stored
          FIELDS.reduce(base) { |acc, name| (value = stored[name]?).nil? ? acc : acc.with_field(name, value) }
        end

        # The fields that differ from `base`, or nil when none do.
        def stored_against(base : Behaviour) : Hash(String, Bool)?
          diff = FIELDS.select { |name| field(name) != base.field(name) }
          diff.empty? ? nil : diff.to_h { |name| {name, field(name)} }
        end
      end
    end
  end
end
