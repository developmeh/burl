require "raylib-cr"
# `rlGetShaderIdDefault` lives in the separate `lib RLGL`, not in
# `lib Raylib`, and this require is the whole reason the link half of the
# gate below compiles. ADR-0023 §2 spelled it `Raylib.` for one revision
# and would not have built.
require "raylib-cr/rlgl"
require "burl-backend/burl"
require "./shader_log"
require "./decoration_trace"

module Burl
  module UI
    # GLSL in, one GL program out, once per distinct source per process
    # (ADR-0023 §2, ticket #121).
    #
    # ## What the key is, and why it is not the name
    #
    # `Burl::Shader#content_hash` — SHA-256 of the source, derived at
    # load and deliberately not a column (see `backend/db/schema.sql`).
    # Twenty rows wearing one icon are twenty lookups of one entry and
    # one compiled program. Keying on the *name* would be wrong in both
    # directions: two files can spell the same diamond differently under
    # one name, and editing a shader in place would hand every row back
    # the program built from the bytes that are gone.
    #
    # The lifetime is the GL context's, which for burl is the process's.
    # Nothing is evicted by *size*: each entry is one program plus one
    # `RL_MAX_SHADER_LOCATIONS` int array, a file has a handful of
    # shaders, and nothing accumulates per frame. It is evicted by
    # *reference* — `#release_except` lets go of what the open file no
    # longer carries, which is what stops a shader edited under a live
    # session leaving every one of its revisions resident (ticket #129).
    # And it needs `#unload_all` **before `Raylib.close_window`** — the
    # programs belong to the context, and outliving it is undefined
    # rather than merely untidy. `ui.cr` calls it there.
    #
    # ## The gate is two conditions and everybody writes one
    #
    # `IsShaderValid` is `(id > 0) && (locs != NULL)`, which catches a
    # GLSL compile error exactly. It does **not** catch a link error: on
    # a failed link `rlLoadShaderProgram` substitutes raylib's *own*
    # default program id and `LoadShaderFromMemory` hands over the shared
    # default locs, so the check passes on a shader that is not yours and
    # the icon paints a default quad with no error state — precisely the
    # silently-wrong-picture the text-marker fallback exists to prevent.
    # The frame-effects prototype -- branch `shader-frame-effects`, never
    # merged, so its commit is not in master's history:
    # `fe5b3afd:ui/src/burl_ui/shaders.cr`, the guard at line 446 -- has
    # this hole and its comment shows the author believed otherwise,
    # so anyone copying that guard inherits the bug. `#compile` below
    # checks both, and the second condition has been fired for real
    # rather than reasoned about: `in vec3 fragTexCoord` against a vertex
    # stage emitting `vec2` links to raylib's default program on Mesa
    # 25.2.6, `IsShaderValid` says yes, and the id comparison is the only
    # thing between that and an icon quietly painting the wrong picture.
    #
    # ## Nothing here is fatal
    #
    # A shader that will not build is a shader that draws its text
    # marker. A `.burl` authored against a newer driver still opens, and
    # so does one authored against an older one. The failure is recorded
    # (for the icon UI to name, and in `ShaderLog` for the author to
    # count) and the frame carries on.
    #
    # ## Trust is not checked here
    #
    # On purpose, and it is the one thing to be careful about when
    # extending this. ADR-0023 §5's boundary is `App#shader_icons_enabled?`
    # and it is applied in `app_shader_icons.cr`, at the single seam every
    # caller goes through. A cache that decided for itself would be a
    # second policy, and the failure mode of the two disagreeing is
    # running somebody else's GLSL.
    class ShaderCache
      # One source's outcome. Three states, not two:
      #
      # - a `shader`, which is the program;
      # - a `failure`, which is a shader that will not build;
      # - **neither**, which is "not attempted, because there was no GL
      #   context". That state is never cached, so the first request made
      #   after `InitWindow` compiles for real. It exists because
      #   `App#initialize` runs before `Raylib.init_window` — see
      #   `#entry`.
      record Entry,
        content_hash : String,
        name : String,
        shader : Raylib::Shader?,
        failure : ShaderFailure? do
      end

      # Which `.burl` the sources being compiled came from, for the
      # logfile to name. Set by `App#warm_shader_cache!` on every
      # database swap; nil in a session that never adopted a file on
      # disk.
      property origin : String? = nil

      # The session's log. Its path is resolved here, once, so a date
      # that rolls over at midnight cannot split one session's failures
      # across two files.
      getter log : ShaderLog

      # How many times a program has been asked for, hit or miss, with or
      # without a window. A spec's witness that a path asked for none: an
      # untrusted file's bind-panel preview must leave it where it was.
      getter attempts = 0

      def initialize(@log : ShaderLog = ShaderLog.new)
        @entries = {} of String => Entry
      end

      # The full outcome, compiled on first ask and remembered after.
      #
      # **Failures are cached too**, which is not an optimisation: a
      # renderer asking per row per frame would otherwise recompile a
      # broken shader sixty times a second and append sixty lines to the
      # log every second. An edited source is a different hash and is
      # retried on its own merits.
      def entry(name : String, source : String) : Entry
        @attempts += 1
        key = Burl::Shader.content_hash_of(source)
        if hit = @entries[key]?
          return hit
        end
        # `rlLoadShaderProgram` bails with "GPU is not ready to load
        # data" and returns 0 with no context, which is indistinguishable
        # from a compile error at this level — so ask rather than compile
        # and mislabel. Not cached: `App` is built before `init_window`
        # and would otherwise poison every entry it touched on the way
        # up.
        return Entry.new(key, name, nil, nil) unless Raylib.window_ready?
        built = compile(key, name, source)
        @entries[key] = built
        built
      end

      # Drops every entry whose source is no longer one of `live`,
      # unloading the program behind it, and answers how many went.
      #
      # Not an eviction policy -- there is no size to bound. It exists
      # because a `.burl` can change *under a live session* (ticket
      # #129): `burl-mcp` rewrites a shader, or the icon picker installs
      # one, and the revision that arrives is different bytes and so a
      # different key rather than a replacement of the old entry.
      # Without this the superseded program stays resident for the life
      # of the process -- one GL program plus one
      # `RL_MAX_SHADER_LOCATIONS` int array per revision, which is a slow
      # leak rather than a crash right up until somebody spends an
      # afternoon iterating on a diamond.
      #
      # `live` is content hashes and not names, because that is what the
      # entries are keyed by; see the class comment for why the name
      # would be the wrong key in both directions. A failure is dropped
      # on the same terms as a program, and recompiled on its own merits
      # if those bytes ever come back.
      #
      # **A caller holding anything keyed by program id must forget it.**
      # GL is entitled to hand the next `glCreateProgram` the id it just
      # freed, so a uniform-location table keyed by that id would go on
      # answering -- with locations that are merely plausible, which is
      # the kind of wrong that paints a picture rather than raising.
      # `App#release_unreferenced_shaders!` is the one caller and is
      # where that is done.
      def release_except(live : Set(String)) : Int32
        stale = @entries.keys.reject { |key| live.includes?(key) }
        stale.each do |key|
          next unless entry = @entries.delete(key)
          # Only a success has anything to unload: `#fail` unloaded its
          # own at the moment it failed, which is what stops this
          # double-freeing one.
          if shader = entry.shader
            Raylib.unload_shader(shader)
          end
        end
        stale.size
      end

      # Called once, before `Raylib.close_window`, from `ui.cr`.
      #
      # Only the successes are here to unload: a failure was unloaded at
      # the moment it failed (see `#compile`) and is remembered as an
      # `Entry` carrying no shader, so this cannot double-free one.
      def unload_all : Nil
        @entries.each_value do |entry|
          if shader = entry.shader
            Raylib.unload_shader(shader)
          end
        end
        @entries.clear
      end

      # `Pointer(UInt8).null` and not `nil`: the binding's parameter is
      # `LibC::Char*` and Crystal will not coerce a nil into one. A null
      # vertex source is what asks `rlLoadShaderProgram` for raylib's own
      # default vertex stage, which is the fixed contract every icon is
      # written against — and the reason a link failure is a live case
      # here rather than a theoretical one.
      #
      # Every icon source carries its own `#version 330` as line 1.
      # raylib prepends nothing, and this build is `GRAPHICS_API_OPENGL_33`
      # (verified against the linked `libraylib.so.600`, not assumed).
      # `burl.ui.shader.compile` (plan 186's telemetry, ADR-0044 §1 and §3):
      # the compile's duration, whether it compiled, and the source's size.
      # Never the log: a GLSL error line can quote source. The shader is named
      # as `DecorationTrace.identify` names it.
      private def compile(key : String, name : String, source : String) : Entry
        Burl::Trace.tracer.span("burl.ui.shader.compile") do |span|
          entry = compile_source(key, name, source)
          DecorationTrace.describe_compile(span, name, source, entry.failure.nil?)
          entry
        end
      end

      private def compile_source(key : String, name : String, source : String) : Entry
        shader = Raylib.load_shader_from_memory(Pointer(UInt8).null, source)
        if !Raylib.shader_valid?(shader)
          # `id` stayed 0: the driver rejected the GLSL.
          fail(key, name, shader, ShaderFailure::Compile)
        elsif shader.id == RLGL.get_shader_id_default
          # Valid by `IsShaderValid`, and raylib's own program rather
          # than ours. The link is the only thing that can have put it
          # there.
          fail(key, name, shader, ShaderFailure::Link)
        else
          Entry.new(key, name, shader, nil)
        end
      end

      # A failure, unloaded and written down.
      #
      # **The unload is not tidiness.** A failed `LoadShaderFromMemory`
      # has already `calloc`'d the locs array before it discovers the
      # shader is no good, and dropping the struct on the floor leaks it
      # — once per rejected icon. `UnloadShader`'s own guard
      # (`id != rlGetShaderIdDefault()`) is what makes this correct for
      # both kinds: it frees the array on the compile path and does
      # nothing at all on the link path, where the locs are raylib's
      # shared default array and freeing them would corrupt every
      # subsequent draw. Never hand-roll that free.
      private def fail(key : String, name : String, shader : Raylib::Shader,
                       failure : ShaderFailure) : Entry
        Raylib.unload_shader(shader)
        # Once per distinct source, because the entry that gets cached
        # next is what stops this being reached again.
        STDERR.puts "burl: shader #{name.inspect} #{failure.label}; it draws its text marker " \
                    "(see #{@log.path})"
        @log.record(name, key, failure, @origin)
        Entry.new(key, name, nil, failure)
      end
    end
  end
end
