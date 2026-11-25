module Burl
  module UI
    # **ADR-0023's shaders are on.** This constant is the whole of the
    # switch, and it is `true` since plan 186 slice 12 (Paul, 2026-11-25:
    # "Yes, flip ENABLED for edges", REVIEW 1797).
    #
    # It is a constant and not a setting on purpose. A setting promises
    # that both values work, and the branches below it are for a feature
    # that can put a trust prompt in front of a person, so the value is
    # fixed when burl is built and no environment variable can change it.
    # Setting it back to `false` makes the three seams below answer "no
    # shaders" again; it is how the feature was kept off while it was
    # built, and it still works as a way to turn the feature off.
    #
    # ## The three seams it gates
    #
    # 1. `ShaderInventory.by_name` (`shader_inventory.cr`) -- the one
    #    reader of "what GLSL would this file run". An empty answer means
    #    no digest, so `App#shader_icons_enabled?` is false, no shader is
    #    queued, and `App#shader_offer_wanted?` is false, so the trust
    #    strip never opens and every pane is laid out without it.
    #
    # 2. `IconPicker.build` (`icon_picker.cr`) -- the picker's two
    #    shader-bearing sections, including burl's shipped diamond, which
    #    the picker offers to install.
    #
    # 3. `App::SETTINGS_FORM_ROWS` (`app_settings.cr`) -- the settings
    #    panel's shader row, and the two Animation rows and their cost
    #    line, which change nothing while nothing animates.
    #
    # Everything else needs no gate: these three are where the feature is
    # reachable from, not every place it is mentioned.
    #
    # ## What turning it on changed
    #
    # - The settings panel has four more rows (the shader row, Animation
    #   fps, Animation stops and the cost line), and its scroll total went
    #   from 27 to 31. At a 500x300 window the extra rows scroll.
    # - Any file that carries shaders it has not been trusted for shows
    #   the offer strip, in every mode. Files with no shaders look as they
    #   did.
    # - A shader that reads `time` or `frame` redraws at
    #   `AnimationGate#fps` while it is on screen, and stops after the
    #   idle time or when the window is unfocused (`animation-gate-forces`
    #   asserts this through `Composite#idle?`). What is still unmeasured
    #   is the cost on a real GPU: the recorded figures are software
    #   rasterization (llvmpipe).
    # - A scenario that wears an animated shader photographs a frame
    #   number, not a wall clock: `App#elapsed` is a function of the frame
    #   count under `BURL_UI_FRAME_TIME`.
    module ShaderFeature
      # True since plan 186 slice 12. See this module's comment for the
      # three places that read it.
      ENABLED = true

      @@forced = false

      # Whether the feature's runtime paths are open: `ENABLED`, or a
      # harness forcing it. `ENABLED` stays a compile-time constant
      # because `app_settings.cr` sizes rows from it; the readers that ask
      # at run time (`ShaderInventory.by_name`) ask this. With `ENABLED`
      # true, `force!` changes nothing; the render harness's
      # `shader-feature-on` step still calls it so a scenario states that
      # it needs the feature.
      def self.on? : Bool
        ENABLED || @@forced
      end

      # For specs and for the render harness's `shader-feature-on` step,
      # which is a step and not an action so no person can arm it.
      def self.force! : Nil
        @@forced = true
      end

      def self.unforce! : Nil
        @@forced = false
      end
    end
  end
end
