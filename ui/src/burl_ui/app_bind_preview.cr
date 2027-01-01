require "./app"

module Burl
  module UI
    # The bind panel's live preview (plan 186 slice 9, frames DM5b and
    # DM5c, approved by Paul 2026-10-07): moving the selection onto a
    # shader paints it on the picked region before Bind, and Esc puts the
    # region back as it was.
    #
    # ## Nothing is stored
    #
    # The preview is read off the panel's own state every frame (the mode,
    # the picked region, the selected row), so there is nothing to restore:
    # leaving the panel is what removes it, and DM0's pixels come back
    # because nothing else ever changed.
    #
    # ## Trust (Paul, 2026-10-06: live preview never runs an untrusted shader)
    #
    # A preview is the first thing that compiles a shader from a hover, so
    # it asks `#shader_icons_enabled?` before it asks for any program, and
    # an untrusted file never reaches `ShaderCache#entry`. Trust here is
    # the file's, as ADR-0023 section 5 has it (one digest over every
    # shader), so the "not trusted - preview off" hint is on every shader
    # row at once or on none. DM5b and DM5c drew one row of three
    # untrusted; that mixed state cannot exist while trust is per file.
    #
    # Dormant with `ShaderFeature::ENABLED` false: every method here answers
    # "no preview" and no pixel or line of text moves.
    @[Part("window")]
    class App
      BIND_NOT_TRUSTED = "not trusted - preview off"

      # The shader the last drawn bind panel previewed, for the manifest: it is
      # written when no window is ready, where `#bind_preview_shader` cannot
      # ask for a program and would answer nil for a preview that was drawn.
      @bind_preview_drawn : String? = nil

      # Called by the panel's draw, so the manifest reads what the frame did.
      private def note_bind_preview_drawn! : Nil
        @bind_preview_drawn = bind_preview_shader
      end

      def bind_preview_drawn : String?
        @mode == Mode::DecorateBind ? @bind_preview_drawn : nil
      end

      # Does the panel show the hint on its shader rows this frame?
      def bind_untrusted_hint? : Bool
        @mode == Mode::DecorateBind && ShaderFeature.on? && bind_has_shaders? && !shader_icons_enabled?
      end

      # The shader the selection is previewing on the picked region, or nil
      # when nothing is: the feature is off, the file is untrusted, the
      # selection is on "none" or "+ new shader", the region is not one a
      # shader can paint (only edges are, today), or the program will not
      # build. Asking for the program is the compile; it is reached only
      # past the trust test.
      def bind_preview_shader : String?
        return unless @mode == Mode::DecorateBind && ShaderFeature.on?
        # `#icon_shader` answers nil for a shader that may not draw.
        region = @decorate_picked || return
        return unless EdgeBand.edge?(region)
        name = bind_selected_shader || return
        icon_shader(name) ? name : nil
      end

      # What `#paint_edge` paints on the edge `region` instead of its
      # binding: the preview, when the pick reaches `region`.
      #
      # The pick reaches an edge as a binding would: the selected shader is
      # laid over the file's bindings as if it were bound to the picked
      # name, and `EdgeBand.binding_for` answers, so the nearest-first rule
      # lives in one place (PREVIEWCASCADE). A pick of `panel.help` previews
      # on `panel.help.border`, a pick of `panel` on every panel's border,
      # and a more specific binding the file already has still wins over a
      # general pick, as it would once bound. The cascade is asked before
      # any program, so an edge the pick does not reach compiles nothing.
      #
      # Only the border is previewed, and `#bind_preview_shader`, which the
      # panel's words are read from, still answers nil for a panel pick. And
      # a person cannot see the preview on the picked panel today: that
      # panel is not drawn while the bind panel is up (plan 1857, review
      # item 6).
      protected def bind_preview_for(region : String) : String?
        return unless @mode == Mode::DecorateBind && ShaderFeature.on?
        picked = @decorate_picked || return
        return bind_preview_shader if region == picked
        return unless EdgeBand.edge?(region)
        name = bind_selected_shader || return
        return unless EdgeBand.binding_for(@edge_bindings.merge({picked => name}), region) == name
        icon_shader(name) ? name : nil
      end

      # The tail of the panel's "current:" line, DM5b and DM5c's words.
      private def bind_preview_note : String
        return "" unless @mode == Mode::DecorateBind && ShaderFeature.on?
        if name = bind_preview_shader
          " - previewing #{name}"
        elsif bind_untrusted_hint? && (name = bind_selected_shader)
          " - #{name} is not trusted"
        else
          ""
        end
      end

      # The hint, right-aligned in a shader row as DM5b draws it.
      private def draw_bind_hint(x : Int32, w : Int32, ry : Int32) : Nil
        width = measure_text(BIND_NOT_TRUSTED, 11)
        draw_text(BIND_NOT_TRUSTED, x + w - 16 - width, ry + 5, 11, Palette.muted)
      end
    end
  end
end
