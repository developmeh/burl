# The shader tools (ADR-0023 section 1, ticket #133).
#
# The same thin wrapper over `Burl::Shaders` that the note tools
# are over `Notes`, and they exist because ADR-0023 already said
# they did: *"a shader is text, so have Claude write me a diamond
# is a `burl_note_set_body` shaped problem that mostly already
# works"*. The "mostly" was the whole sentence -- the `.burl` is a
# shader's only home, and until these three tools nothing outside
# a spec ever wrote that table.
#
# ## Where this came from
#
# Carved out of `mcp/tools.cr` by #518, so `git log` on this file
# starts shallow and says nothing about the code in it. These were
# lines 4085-4231 of that file, in the commit the split was
# made from:
#
#     split=$(git log --diff-filter=A --format=%H \
#              -- backend/src/burl/mcp/tools/shaders.cr | tail -1)
#     git log -L 4085,4231:backend/src/burl/mcp/tools.cr "$split^"
#
# **The commit is derived rather than written down.** A sha in a
# comment is a fact about the world, and a rebase expires it
# silently with nothing red: this branch cited one, was rebased
# once before it landed, and the sha it quoted stopped being on
# any branch. Deriving it from the file's own creation commit
# cannot go stale that way.
#
# Per line, `git blame -C -C` on this file reaches those commits
# directly. Plain `blame` credits the split, and `git log --follow`
# is the wrong instrument here -- a split is not a rename, and it
# was already losing 7 of tools.cr's 60 commits before one was made.

module Burl
  module MCP
    class Tools
      # Every shader without its source, or one named shader with it.
      #
      # The same split `burl_tree` and `burl_note_read` keep, for a
      # sharper version of the same reason: a shader is a whole GLSL
      # program, a listing is for orientation, and a file's entire shader
      # library arriving as one tool result is both large and the wrong
      # granularity when the caller wanted to know what is in here. Naming
      # one is a second call, and it is the call an editor makes anyway.
      private def shader_list(args : JSON::Any) : String
        if name = arg_s?(args, "name")
          shaders = [find_shader(name)]
          source = true
        else
          shaders = @shaders.all
          source = false
        end

        JSON.build do |json|
          json.object do
            json.field "count", shaders.size
            json.field "shaders" do
              json.array do
                shaders.each { |shader| json.object { write_shader(json, shader, source: source) } }
              end
            end
          end
        end
      end

      # Create-or-update, and the result says which it was.
      #
      # Refusing an existing name was the alternative, and it is worse in
      # every direction the argument runs. An assistant iterating on a
      # shader writes the same name repeatedly by definition — that is
      # what iterating *is* — and with a refusal the only way to spell it
      # is delete-then-create: two writes, two saves, two trust-digest
      # changes, and a window in between where the shader is not in the
      # file at all while burl may be drawing it. Idempotence is not a
      # convenience here, it is the difference between one intent and a
      # non-atomic pair of them.
      #
      # Nor is there content to lose. `burl_note_set_body` already
      # replaces a whole body outright and its safety comes from saying
      # so; a shader row is a name and a source, so replacing the source
      # replaces the row's entire meaning and there is no third thing
      # quietly discarded. The description tells the caller to list first
      # if that was not the intent, which is the same contract.
      #
      # Note what this deliberately is *not*: a rename. `Burl::Shaders`
      # has no `#rename` on purpose (schema.sql, ticket #131) — the name
      # is the reference every `notes.icon` carries, so renaming orphans
      # them. Writing under a new name and deleting the old is the honest
      # spelling of that, and it is exactly what these two tools compose
      # into.
      #
      # The description says the owner is asked to approve running
      # shaders from this file again, and stops there on purpose: *when*
      # they are asked is `ui/`'s problem and is moving (ticket #129 —
      # today a shader written while burl has the file open is not
      # noticed until reopen). What is true either side of that fix is
      # the part worth telling a model: the digest changed, an approval
      # is owed, and until it is given those notes draw text markers.
      private def shader_set(args : JSON::Any) : String
        name = arg_s(args, "name")
        source = arg_s(args, "source")

        # A byte cap, not a validation: every burl-ui that opens the
        # notebook compiles this text (plan 1967, L3).
        if source.bytesize > MAX_SHADER_SOURCE_BYTES
          raise ToolFailure.new("source is #{source.bytesize} bytes; the most a shader may hold " \
                                "is #{MAX_SHADER_SOURCE_BYTES}")
        end

        # No validation of the GLSL, and that is a decision rather than an
        # omission. There is no GL context in this process and there never
        # will be — `backend/` links no GL at all — so the only judge of a
        # shader is a real compile on a real driver, whose verdict depends
        # on that driver. `shader.cr` and schema.sql both state the
        # consequence: a source *this* machine would reject still has to
        # round-trip untouched for the machine that wrote it. A cheap
        # textual guess (`#version 330`?) would refuse legitimate GLES
        # sources and still pass everything that actually fails to link,
        # which is a validation that is wrong in both directions.
        updated = @shaders.set_source(name, source)
        created = updated.nil?
        shader = updated || @shaders.create(name, source)

        JSON.build do |json|
          json.object do
            json.field "created", created
            write_shader(json, shader, source: false)
          end
        end
      end

      # Removes a shader and hands its source back, which is the undo.
      #
      # The same shape as `burl_note_delete` and for the same reason:
      # there is no undo stack on this side of the app, so the payload is
      # it. Here it is a stronger guarantee than it is for notes —
      # `Shaders#delete` leaves every `notes.icon` naming this shader
      # exactly as it was, so writing the source back under the same name
      # brings every one of those notes' icons back with it, and not one
      # note was rewritten or rehashed in between.
      #
      # `used_by` is counted *before* the delete, because after it the
      # question is unanswerable in the direction that matters: those
      # notes now name a shader that is not here, which is a state the
      # file tolerates by design and a caller should still be told about.
      #
      # **`bound_regions` is the same sentence about decorations**
      # (ADR-0024, slice 7 of #250's plan), and it is a list rather than
      # a count because the two answers are used differently. `used_by`
      # tells you how much of the notebook goes back to a text marker,
      # and naming the notes would be a search result inside a delete.
      # A decoration is named by the region it paints and there are at
      # most a few dozen regions in the whole window, so the names *are*
      # the answer -- "the divider and the footer rule stop being
      # painted" is what a person needs in order to decide, and
      # `burl_binding_list` afterwards cannot supply it, because the
      # bindings are still there and still look correct.
      #
      # Taken before the delete for `used_by`'s reason exactly, though
      # it would survive being taken after: `Shaders#delete` removes no
      # binding (schema.sql argues at length for the absent foreign
      # key). Before, so that the two fields answer about one instant.
      private def shader_delete(args : JSON::Any) : String
        name = arg_s(args, "name")
        shader = find_shader(name)
        used_by = icon_users(name)
        bound_regions = @bindings.for_shader(name).map(&.region)
        @shaders.delete(name)

        JSON.build do |json|
          json.object do
            json.field "deleted", true
            json.field "used_by", used_by
            json.field "bound_regions", bound_regions
            json.field "name", shader.name
            json.field "source", shader.source
          end
        end
      end

      private def find_shader(name : String) : Shader
        @shaders.find(name) || raise ToolFailure.new("No shader named #{name.inspect}")
      end

      private def icon_users(name : String) : Int64
        @notes.count_with_icon("#{ICON_SHADER_PREFIX}#{name}")
      end

      # Fields only, into an object the caller has already opened —
      # unlike `#write_note`, which opens its own. That is what lets
      # `burl_shader_set` put `created` beside a shader's fields rather
      # than nesting them under a one-key object, and a listing still
      # spells its `json.object` a line above the call.
      private def write_shader(json : JSON::Builder, shader : Shader, source : Bool) : Nil
        json.field "name", shader.name
        # The cache key `ui/` compiles against (`Shader#content_hash`),
        # carried so a caller can tell "my edit landed" from "the source I
        # sent was byte-identical to what was already there" — which
        # `updated_at` cannot, since `shaders_set_updated_at` moves it
        # either way.
        json.field "content_hash", shader.content_hash
        json.field "source_bytes", shader.source.bytesize
        json.field "used_by", icon_users(shader.name)
        # And the other thing that can be wearing it: the regions this
        # shader decorates (ADR-0024). Named rather than counted, for
        # `burl_shader_delete`'s reason -- a region name is short and is
        # the whole answer, where a note id is not. Empty on every file
        # nobody has decorated, which is every file until somebody
        # calls `burl_binding_set`.
        #
        # **A shader with `used_by: 0` and a non-empty `bound_regions`
        # is in use**, which is the reading `used_by` alone got wrong
        # the moment this table existed: before decorations, "is
        # anything wearing this" and "how many notes wear this" were
        # the same question.
        json.field "bound_regions", @bindings.for_shader(shader.name).map(&.region)
        json.field "created_at", shader.created_at
        json.field "updated_at", shader.updated_at
        json.field "source", shader.source if source
      end
    end
  end
end
