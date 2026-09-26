# The decoration tools (ADR-0024, slice 7 of #250's plan).
#
# The same thin wrapper over `Burl::Bindings` that the shader
# tools beside them are over `Burl::Shaders`, and they exist for a
# reason that will expire. ADR-0024's model is that a person enters
# Decorate mode, hovers a region and picks a shader for it — and
# Decorate mode is slice 9. Paul ruled on 2026-09-26, through the
# coordinator, that until it exists **a binding is written through
# the MCP**, so these three are the only way a `.burl` becomes
# decorated at all. They are not scaffolding: a theme import
# (ADR-0024 §5) writes bindings the same way, and an assistant
# asked to decorate a notebook reaches for exactly this.
#
# ## What they deliberately do not do
#
# **Nothing here validates a region name**, and the reason is
# structural rather than lazy: `backend/` draws no frame and holds
# no list of regions, because ADR-0024 §1 rules out a second copy
# of the namespace `ui/src/burl_ui/regions.cr` owns. §1 also says
# what happens to a name this build does not know — "an unknown
# target id is ignored and draws the default" — so a misspelt
# region is stored, is never painted, and reports no error. That
# is the one thing about these tools a caller has to be told, and
# `burl_binding_set`'s description says it in those words.
#
# **The shader is checked, because it is in this file.** That is
# the half of "did my binding land" the backend can answer, and
# answering it turns the commonest typo from a silent no-op into a
# refusal that names the shaders there are. The *table* still
# admits a dangling binding — see `Burl::Bindings` and schema.sql
# — because that is what a shader deleted and not yet put back
# leaves behind, and `burl_shader_delete`'s undo depends on it.

module Burl
  module MCP
    class Tools
      # Every binding, or one region's.
      #
      # Unlike `burl_shader_list` this has no large half to withhold: a
      # binding is two names, and a file has at most one per region. So
      # the listing is always complete, and `region` narrows it for a
      # caller that has one in mind rather than unlocking anything.
      #
      # `shader_missing` is the field worth having. A binding whose
      # shader is not in this file is legal and draws undecorated, and it
      # is indistinguishable from a working decoration in every other
      # field — so a listing that did not say so would let somebody stare
      # at an undecorated region with a correct-looking binding in front
      # of them.
      private def binding_list(args : JSON::Any) : String
        if region = arg_s?(args, "region")
          found = @bindings.find(region)
          bindings = found ? [found] : [] of Binding
        else
          bindings = @bindings.all
        end

        JSON.build do |json|
          json.object do
            json.field "count", bindings.size
            json.field "bindings" do
              json.array do
                bindings.each { |binding| json.object { write_binding(json, binding) } }
              end
            end
          end
        end
      end

      # Bind a region to a shader. Create-or-replace, and the result says
      # which it was.
      #
      # Replacing rather than refusing an already-bound region, for
      # `burl_shader_set`'s reason sharpened by the primary key: a region
      # wears one shader, so "bind this region to that shader" has one
      # outcome whatever was there before, and a refusal would make the
      # only spelling delete-then-set — two writes, two saves, and a
      # window in between where the region is unbound while burl may be
      # drawing it.
      #
      # **The shader must be in this file, and that refusal is the one
      # guard these tools can offer.** A region name cannot be checked
      # here at all (see this file's header), so a caller gets no signal
      # from a typo in it; a shader name can be, and a typo there is at
      # least as likely. The refusal names the shaders that are here,
      # because "no shader named grian" and a list of one called `grain`
      # is a different message from "no shader named grian" alone.
      #
      # It is a guard on this path and **not** a constraint on the table.
      # `Burl::Bindings#set` will store a dangling binding and
      # schema.sql's comment argues at length for why it must: deleting a
      # shader leaves its bindings behind, and writing the source back
      # under the same name brings the decoration back with it. A foreign
      # key would make that undo incomplete. So a file can hold a binding
      # this tool would not have created, arriving there by exactly the
      # route the design intends.
      private def binding_set(args : JSON::Any) : String
        region = arg_s(args, "region")
        shader = arg_s(args, "shader")

        #
        # **The `exists?` is outside the write transaction, so it is a
        # TOCTOU and is tolerated as one.** A second writer deleting that
        # shader between this check and the insert leaves a dangling
        # binding, which is a state the table admits by design and which
        # `burl_binding_list` reports as `shader_missing`. Widening the
        # transaction to cover the check would buy nothing: the shader
        # can be deleted the instant after the commit just as easily, and
        # the binding is meant to survive that.
        unless @shaders.exists?(shader)
          have = @shaders.all.map(&.name)
          raise ToolFailure.new(
            "No shader named #{shader.inspect} in this file. " \
            "#{have.empty? ? "It carries no shaders at all" : "It carries: #{have.join(", ")}"}. " \
            "Write the shader with burl_shader_set first, then bind it.")
        end

        binding, created = @bindings.set(region, shader)

        JSON.build do |json|
          json.object do
            json.field "created", created
            write_binding(json, binding)
          end
        end
      end

      # Unbind a region, and hand back what it was bound to.
      #
      # This is #250's AC 5 — "binding 'none' returns that region to
      # exactly its undecorated pixels" — spelled as a row disappearing
      # rather than as a flag, which is why there is no `enabled`
      # argument anywhere in these three tools.
      #
      # The returned `shader` is the undo, the same way
      # `burl_shader_delete`'s `source` is: passing it back to
      # `burl_binding_set` under the same region restores the
      # decoration. It is a weaker guarantee than the shader tool's and
      # for a good reason — the shader itself was never at risk here, so
      # there is nothing to lose beyond two names.
      #
      # Refuses an unbound region rather than reporting `deleted: false`.
      # A caller unbinding something it believes is bound has made a
      # different mistake from one unbinding something it knows is not,
      # and only the first of those is worth a round trip; the message
      # says how to see what is bound.
      private def binding_delete(args : JSON::Any) : String
        region = arg_s(args, "region")
        binding = @bindings.find(region) ||
                  raise ToolFailure.new(
                    "Nothing is bound to region #{region.inspect} -- it is already drawn " \
                    "undecorated. burl_binding_list shows every region that is bound.")
        @bindings.delete(region)

        JSON.build do |json|
          json.object do
            # `deleted: true` unconditionally, because the `#find` above
            # already refused the unbound case. A second writer unbinding
            # the same region in between makes this report a delete that
            # removed no row -- tolerated, and honest about the outcome the
            # caller asked for: the region is undecorated either way, and
            # the payload it is handed still restores the binding it named.
            json.field "deleted", true
            write_binding(json, binding)
          end
        end
      end

      # Fields only, into an object the caller has already opened —
      # `#write_shader`'s shape and for its reason, so `burl_binding_set`
      # can put `created` beside a binding's fields rather than nesting
      # them under a one-key object.
      private def write_binding(json : JSON::Builder, binding : Binding) : Nil
        json.field "region", binding.region
        json.field "shader", binding.shader
        # Whether that shader is actually in this file. False is not an
        # error and not a corruption: it is what a deleted-and-not-yet-
        # restored shader leaves behind, and the region draws
        # undecorated until it is back.
        json.field "shader_missing", !@shaders.exists?(binding.shader)
        json.field "created_at", binding.created_at
        json.field "updated_at", binding.updated_at
      end
    end
  end
end
