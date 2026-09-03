module Burl
  module UI
    # **ADR-0023 ships dormant, and this is the whole of the switch.**
    #
    # The feature is built -- the `shaders` table, the compile cache,
    # the uniform contract, the icon picker, the per-file trust
    # boundary, the bench -- and none of it is reachable in a running
    # burl. That is a deliberate state and not a half-finished one, so
    # it gets a name, one definition, and a written account of what
    # turning it on would mean. A feature that is off because three
    # unrelated edits happen to make it unreachable is a feature that
    # comes back on by accident.
    #
    # ## Why dormant rather than deleted
    #
    # Deleting it means writing it again, and the parts that were
    # expensive to get right -- what a shader is allowed to know
    # (ADR-0023 section 2), what stops a `.burl` running GLSL because it
    # merely carries some (section 5), what a batch flush costs per row
    # (#125) -- are exactly the parts that would have to be rediscovered
    # rather than retyped. The decision was "not for now", which is a
    # statement about the surface, not about the work.
    #
    # ## Why a constant rather than a setting
    #
    # A setting is a promise that both values work, and this one has
    # only ever been run in the `true` direction by its own author. It
    # is `false` here at compile time so that the branches below it are
    # unreachable code in the built binary rather than a path a
    # mistyped environment variable can reach -- which matters most for
    # the one thing this switch is really about: **nothing asks the
    # person at the screen to trust anything.** An environment variable
    # that could raise a security prompt would be a security prompt
    # somebody can be made to see.
    #
    # ## The three seams it gates, and why exactly three
    #
    # 1. `ShaderInventory.by_name` (`shader_inventory.cr`) -- the one
    #    reader of "what GLSL would this file run". Empty means no
    #    digest, so `App#shader_icons_enabled?` is false, so
    #    `App#icon_shader` is nil, so `App#paint_slot` never queues one
    #    and `Raylib.begin_shader_mode` is never reached; and it means
    #    `App#shader_offer_wanted?` is false, so the trust strip never
    #    latches, `App#shader_offer_h` stays 0 and every pane is laid
    #    out exactly as it is on master. That module's own comment
    #    already argues that an empty answer is the safe one -- this
    #    makes the safe answer the only answer.
    #
    # 2. `IconPicker.build` (`icon_picker.cr`) -- the picker's two
    #    shader-bearing sections. The file's own shaders would be empty
    #    anyway once (1) holds, but `IconShaders::LIBRARY` is burl's
    #    shipped diamond and would still offer to *install* itself.
    #    An offer to install is a surface.
    #
    # 3. `App::SETTINGS_FORM_ROWS` (`app_settings.cr`) -- the settings
    #    panel's shader row. It would say "No shaders in this file"
    #    forever and carry no button, which is a row that exists to
    #    explain a feature that is not there.
    #
    # Everything else needs no gate, and that is the property to keep
    # when editing any of this: the surfaces above are the only places
    # the feature is *reachable from*, rather than the only places it
    # is mentioned.
    #
    # ## Turning it back on
    #
    # Flip `ENABLED` to `true`. Then, and only then, the four things
    # that were true when this was written and will need re-checking:
    #
    # - The settings panel goes back to nine rows, which is 2px of
    #   headroom at a 500x300 window. `settings-small-window` and
    #   `rules.cr`'s overlay invariant are what say so; the row after
    #   that one does not fit however it is placed.
    # - Seven settings goldens and the icon picker's rows move.
    # - `#324`'s repaint gate freezes anything that animates without
    #   input. `IconShaders::DIAMOND` spins on `Raylib.get_time`, and
    #   `BURL_UI_COMPOSITE=1` makes it stop. `App#repaint_hint?` is the
    #   only seam an "something is moving" answer could use, and a hint
    #   that is true every frame an animation runs is compositing
    #   switched off for the duration -- so an animated icon and a
    #   composited window are a design question, not a merge.
    # - An animated icon read off the frame clock cannot be
    #   photographed. The render harness compares pixels across 245
    #   scenarios; wall-clock time makes every scenario carrying one
    #   non-deterministic. `TODAY_OVERRIDE` is the precedent -- the
    #   clock has to be something the harness can pin.
    module ShaderFeature
      # False, deliberately. See this module's comment for the three
      # places that read it and for what flipping it costs.
      ENABLED = false
    end
  end
end
