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
    # - ~~`#324`'s repaint gate freezes anything that animates without
    #   input.~~ **Answered by plan 186's `AnimationGate` (master
    #   `95b573fd`).** It was true when this list was written: since
    #   #326 the gate is on by default, and `IconShaders::DIAMOND`, which
    #   spins on `u_time`, would have redrawn at `Composite::FLOOR_SECONDS`,
    #   twice a second, for everybody. `AnimationGate#due?` now asks for
    #   a redraw at `AnimationGate#fps` while a shader that reads `time`
    #   or `frame` was painted, and stops after the idle time or when the
    #   window is unfocused. `Composite#idle?` is the one caller, and
    #   `animation-gate-forces` (render scenario) asserts through it that
    #   `forced_repaints` rises. What stays open is cost, not correctness:
    #   the settings rows for it (`259bee3e`) are hidden until this
    #   flips, and Paul has not run the bench on a real GPU.
    # - ~~An animated icon read off the frame clock cannot be
    #   photographed.~~ **Answered by #268.** It was true when this list
    #   was written: `#draw_queued_icons` pushed `u_time` from
    #   `Raylib.get_time`, so any scenario carrying an animated icon
    #   would have photographed a wall clock, and `TODAY_OVERRIDE` was
    #   named here as the precedent for what to do about it.
    #   `App#elapsed` is that precedent applied -- the same seconds in
    #   production, a function of the frame count under
    #   `BURL_UI_FRAME_TIME` -- and `u_time` reads it now. A scenario
    #   wearing a shader icon is a picture of a frame number, which is
    #   the thing a golden is allowed to be. What this does *not* retire
    #   is the item above it: a shader that animates still has to answer
    #   `#repaint_hint?`, and pinning the clock does not tell
    #   `Composite` anything about whether the frame changed.
    module ShaderFeature
      # False, deliberately. See this module's comment for the three
      # places that read it and for what flipping it costs.
      ENABLED = false

      @@forced = false

      # Whether the feature's runtime paths are open: `ENABLED`, or a
      # harness forcing it. `ENABLED` itself stays a compile-time constant
      # because `app_settings.cr` sizes rows from it; what a spec or a
      # render scenario needs is the readers that ask at run time
      # (`ShaderInventory.by_name`), and this is what they ask.
      def self.on? : Bool
        ENABLED || @@forced
      end

      # For specs and for the render harness's `shader-feature-on` step,
      # which is a step and not an action so no person can arm it (plan
      # 186 slice 13, Paul 2026-11-24: nobody flips the real switch; slice
      # 12 waits for his separate go).
      def self.force! : Nil
        @@forced = true
      end

      def self.unforce! : Nil
        @@forced = false
      end
    end
  end
end
