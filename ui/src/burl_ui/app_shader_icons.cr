require "./app"
require "./shader_cache"
require "./shader_inventory"
require "./ground"

module Burl
  module UI
    # The App's half of the compile cache (ADR-0023 §2, ticket #121):
    # the one place a `notes.icon` name turns into a compiled GL program,
    # and the one place ADR-0023 §5's trust gate is applied to it.
    #
    # `shader_cache.cr` holds the compiling and the classifying;
    # `shader_inventory.cr` holds the single read of the `shaders` table;
    # `app_shader_offer.cr` holds the trust decision and the strip that
    # asks for it. What is here is the wiring, and it is short on purpose
    # — every interesting question is answered in one of those three.
    #
    # ## What #122 calls
    #
    # `#icon_shader(name)` for the program and `#icon_shader_failure(name)`
    # for why there is not one. Nothing else, and in particular **not**
    # `ShaderCache` directly: the trust gate is here, and a renderer
    # reaching past it would be a renderer that had quietly reintroduced
    # the vulnerability §5 exists for. It would look like it worked,
    # because it would.
    class App
      # Every shader *this* file carries, name => GLSL, refreshed by
      # `#refresh_shader_trust!` on every database swap — and, since
      # ticket #129, whenever the open file's shader set moves under a
      # live session.
      #
      # Held rather than queried per row per frame, which is the whole
      # reason it is an ivar: `#icon_shader` is on the draw path and a
      # `SELECT` per visible row per frame is the shape of mistake #65's
      # blob walk already was once.
      #
      # It is populated for an **untrusted** file too, and that is
      # correct: reading GLSL as text is not running it, the trust digest
      # is taken over exactly these bytes, and the count the offer strip
      # quotes comes from here. Nothing in this map reaches a driver
      # without passing `#shader_icons_enabled?` first.
      getter shader_sources : Hash(String, String) = {} of String => String

      # The compiled program for a `notes.icon` name, or nil.
      #
      # Nil is the ordinary answer and has four causes that the caller
      # deliberately cannot tell apart, because the response to all four
      # is the same text marker: the file is not trusted, it carries no
      # shader by that name (`Burl::Shaders#find`'s nil, and the reason
      # `notes.icon` has no foreign key), the source would not build, or
      # there is no GL context yet.
      def icon_shader(name : String) : Raylib::Shader?
        icon_shader_entry(name).try(&.shader)
      end

      # Why there is no program — `Compile`, `Link`, or nil for "there
      # was never a shader here to fail". What the icon UI (#123) puts
      # beside the shader, and the more useful half of the two, since
      # `Link` names the mistake an author is most likely to have made
      # against a vertex stage they do not control.
      def icon_shader_failure(name : String) : ShaderFailure?
        icon_shader_entry(name).try(&.failure)
      end

      # **The gate, and the only place it is applied to a compile.**
      # Untrusted file, no entry, nothing reaches a driver.
      private def icon_shader_entry(name : String) : ShaderCache::Entry?
        return nil unless shader_icons_enabled?
        return nil unless source = @shader_sources[name]?
        @shader_cache.entry(name, source)
      end

      # The program a ground draws with: `name`'s source with the contrast
      # floor appended (`Ground.floored`, plan 1857 G3), or nil for the same
      # causes as `#icon_shader`, and when the floor cannot be added. Behind
      # the same gate. The floored source is different bytes, so it is its
      # own cache entry beside the plain one an edge or sticker uses.
      def ground_shader(name : String) : Raylib::Shader?
        return nil unless shader_icons_enabled?
        return nil unless source = @shader_sources[name]?
        floored = Ground.floored(source) || return
        @shader_cache.entry(name, floored).shader
      end

      # Compiles this file's shaders now, rather than on the frame that
      # first draws one.
      #
      # Two reasons, and neither is speed. **The logfile is a count**:
      # "did three of my icons break or one" has no answer if only the
      # icons that happened to be on screen were ever attempted, and the
      # rows carrying the other two may be twelve scrolls down. And the
      # icon UI (#123) lists failures for shaders the tree is not
      # currently showing at all.
      #
      # It is not "eager on open", which ADR-0023 §5 is precisely about
      # preventing: `#shader_icons_enabled?` guards it, so an untrusted
      # file compiles nothing here or anywhere else. For a trusted file
      # this runs at the two moments the user has already said yes —
      # adopting the file, and clicking "Enable shaders".
      #
      # Safe to call before `Raylib.init_window`, which the launch path
      # does: `ShaderCache#entry` answers "not attempted" with no context
      # and caches nothing, and `ui.cr` calls this again once the window
      # is up. That second call is what actually compiles at launch.
      def warm_shader_cache! : Nil
        # Outside the guard, so the logfile names the right notebook even
        # for a session that trusts one mid-flight.
        @shader_cache.origin = @db.path
        return unless shader_icons_enabled?
        @shader_sources.each { |name, source| @shader_cache.entry(name, source) }
      end

      # Lets go of every compiled program `@shader_sources` no longer
      # refers to (ticket #129).
      #
      # Called from `#adopt_shader_sources!`, the one place that map is
      # replaced, so a single line covers both ways a program can be
      # superseded: a database swap, where the file just closed would
      # otherwise leave its programs resident for the rest of the run,
      # and a shader rewritten under a live session, where *every*
      # revision would. The cache keys on the source's content hash, so
      # an edited shader is a new entry beside the old one rather than a
      # replacement of it — which is right for the compile and is
      # exactly why the old one needs saying goodbye to here.
      #
      # **The uniform table goes with them, wholesale rather than by
      # id.** `@icon_uniforms` (`app_icon_paint.cr`) is keyed by GL
      # program id, and GL is entitled to hand the next
      # `glCreateProgram` the id it just freed — so a surviving entry
      # could answer for a program that is gone, with locations that are
      # merely plausible. That is the kind of wrong that paints a
      # picture instead of raising. Rebuilding it is eight
      # `glGetUniformLocation` per program, once, on a change the user
      # just made.
      protected def release_unreferenced_shaders! : Nil
        live = Set(String).new
        @shader_sources.each_value do |source|
          live << Burl::Shader.content_hash_of(source)
          # A ground's floored program (`#ground_shader`) lives as long as
          # its source does.
          if floored = Ground.floored(source)
            live << Burl::Shader.content_hash_of(floored)
          end
        end
        return if @shader_cache.release_except(live).zero?
        forget_icon_uniforms!
      end

      # Called from `ui.cr` immediately before `Raylib.close_window`.
      #
      # A GL program belongs to the context that created it, so this
      # ordering is a constraint rather than a habit — `UnloadShader`
      # after `CloseWindow` is undefined behaviour, not a late free.
      def unload_shader_cache! : Nil
        @shader_cache.unload_all
        # A picture sticker's texture belongs to the same context.
        unload_picture_textures!
        # The 1x1 texture #122's quads are drawn over belongs to the
        # same context and dies at the same moment, so it is freed here
        # rather than through a second call `ui.cr` would have to
        # remember to make in the right order.
        unload_icon_quad_texture!
      end
    end
  end
end
