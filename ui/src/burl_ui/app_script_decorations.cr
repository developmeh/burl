require "./app"
require "./tasks_feature"
require "./person_pairing"
require "./trusted_shaders"
require "./app_shader_trust_script"

module Burl
  module UI
    @[Part("window")]
    class App
      # The decoration steps: shaders opened and installed for a scenario,
      # stickers placed, and the composition, animation and frame-view
      # fixtures and switches: true when `step` was one. Moved byte for
      # byte out of `#run_hook_step?` (`app_script.cr`) to keep that file
      # under checks.burl-shape's 500 non-comment lines, on
      # `app_script_other.cr`'s precedent. Every one is a step, not an
      # action, so no person can reach it.
      private def run_decoration_step?(step : String) : Bool
        case step
        when "shader-feature-on"
          # Plan 186 slice 13: the feature's run-time paths open for this
          # scenario, with the file's shaders adopted and trusted, so a
          # bound edge paints. `ShaderFeature::ENABLED` stays false for
          # everyone (Paul, 2026-11-24). A step, not an action, so no
          # person can arm it.
          open_shader_feature_for_scenario!
        when "tasks-feature-on"
          # Plan 2052 S1: the Tasks view, off for everyone, opened for a
          # scenario that photographs it, so its frames keep running.
          TasksFeature.force!
        when "person-pairing-on"
          # Plan 411 TRUST-DIALOG: Add a person... offers pairing, off until
          # PAIR-PERSON, opened for the scenario that photographs P1.
          PersonPairing.force!
        when "trusted-shaders-on"
          # Plan 411 TRUST-DIALOG: the "their shaders run" wording, off until
          # SHADER-TRUST, opened for the scenarios that photograph it.
          TrustedShaders.force!
        when "shader-feature-untrusted"
          # The same run-time paths, the file's shaders adopted and NOT
          # trusted: the gate closed, for the bind panel's "preview off".
          open_shader_feature_untrusted_for_scenario!
        when .starts_with?("shader-signed:"), .starts_with?("shader-stopped:")
          # SHADER-TRUST (plan 411, REVIEW 2247): a shader signed by a
          # scenario person, or stopped as after a crash.
          run_shader_trust_step?(step)
        when "text-adapt-off"
          # Plan 1857 TEXT-ADAPT: text over grounds keeps its own colors, for
          # the scenario each adapted frame is compared with.
          text_adapt_off!
        when .starts_with?("edge-shader:")
          # "edge-shader:<name>" installs the shipped edge shader into this
          # file's `shaders` table under that name, as the icon picker
          # installs the diamond. Run before `shader-feature-on`, which
          # adopts what the table holds.
          install_edge_shader!(step[12..])
        when .starts_with?("stamp-")
          # Plan 1857 S1b: "stamp-place:<shader>:<line>:<dx>:<dy>:<animation>:<size>".
          script_stamp!(step)
        when "composition-fixture"
          load_composition_fixture!
        when .starts_with?("composition-mute:")
          # "composition-mute:<region>:<shader>" -- the composition view's
          # switch for that row turned off, without a click on a row whose
          # place depends on what drew. A step, not an action.
          region, _, shader = step[17..].partition(':')
          log = @animation_gate.composition
          log.toggle!(region, shader) unless log.muted?(region, shader)
        when "composition-all-on-click"
          # The composition view's "all on" box, clicked at its middle through
          # `#composition_click`, the handler a mouse press runs, so the
          # scenario holds no geometry of its own. The view must be open.
          x, y, _, _ = composition_panel_bounds
          composition_click(comp_cols(x)[5] + COMP_BOX // 2, y + 6 + (COMP_BOX + 8) // 2)
        when "animation-fixture"
          load_animation_fixture!
        when .starts_with?("frame-view-fixture:")
          load_frame_view_fixture!(step[19..])
        else
          return false
        end
        true
      end
    end
  end
end
