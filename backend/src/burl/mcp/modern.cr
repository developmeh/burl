require "digest/sha256"
require "json"

module Burl
  module MCP
    # Protocol 2026-07-28, spoken only with `--recipes`, beside the old
    # handshake (note 2955, slice 3). There is no `initialize`: each request
    # names the revision in its `_meta`. It is here for the one thing the old
    # revision cannot do, serve a skill.
    class Protocol
      MODERN = "2026-07-28"

      UNSUPPORTED_VERSION = -32022

      META_VERSION      = "io.modelcontextprotocol/protocolVersion"
      META_CAPABILITIES = "io.modelcontextprotocol/clientCapabilities"
      META_CLIENT       = "io.modelcontextprotocol/clientInfo"
      META_SERVER       = "io.modelcontextprotocol/serverInfo"
      META_SUBSCRIPTION = "io.modelcontextprotocol/subscriptionId"

      # The one skill: fixed text compiled in, so nothing from a notebook is
      # ever put in it (security-coordinator, 2026-12-23).
      SKILL_NAME = "writing-burl-recipes"
      SKILL_URI  = "skill://writing-burl-recipes/SKILL.md"
      SKILL_TEXT = {{ read_file("#{__DIR__}/skill/writing-burl-recipes/SKILL.md") }}

      # Listeners held at once, and the longest id one is kept by.
      LISTENERS =   4
      LISTEN_ID = 200

      # How long a client may keep what a skill method answered.
      SKILL_TTL_MS = 300_000

      # Each listener's id, and whether it asked for tool changes.
      @listening = {} of JSON::Any => Bool

      # The listeners a build that takes the session over must still tell.
      def listens : Array(JSON::Any)
        @listening.compact_map { |id, tools| id if tools }
      end

      # What tells this session's client that the tool list changed.
      def list_changed_lines : Array(String)
        return [LIST_CHANGED] unless @negotiated_version == MODERN
        listens.map do |id|
          notification("notifications/tools/list_changed") do |json|
            json.field("_meta") { json.object { json.field(META_SUBSCRIPTION) { id.to_json(json) } } }
          end
        end
      end

      private def restore_listens(ids : Array(JSON::Any)) : Nil
        return if ids.empty?
        @negotiated_version = MODERN
        ids.select { |id| keepable?(id) }.first(LISTENERS).each { |id| @listening[id] = true }
      end

      # The request's `_meta` when it names a revision, which is what makes
      # it one of 2026-07-28's: an old client's `_meta` holds only its own.
      private def modern_meta(object : Hash(String, JSON::Any)) : Hash(String, JSON::Any)?
        return nil unless @tools.recipes?
        meta = object["params"]?.try(&.as_h?).try(&.["_meta"]?).try(&.as_h?) || return nil
        meta.has_key?(META_VERSION) ? meta : nil
      end

      private def modern(id : JSON::Any, method : String, params : JSON::Any?,
                         meta : Hash(String, JSON::Any)) : String
        requested = meta[META_VERSION].as_s?
        return error_response(id, INVALID_PARAMS, "#{META_VERSION} is not a string") unless requested
        return unsupported(id, requested) unless requested == MODERN
        unless meta[META_CAPABILITIES]?.try(&.as_h?)
          return error_response(id, INVALID_PARAMS, "_meta lacks #{META_CAPABILITIES}")
        end
        modern_client(meta)
        modern_answer(id, method, params)
      end

      private def modern_answer(id : JSON::Any, method : String, params : JSON::Any?) : String
        case method
        when "server/discover" then discover(id)
        when "tools/list"
          @listed_digest = tools_digest
          complete(tools_list_response(id), ttl_ms: 0)
        when "tools/call"           then complete(tools_call_response(id, params))
        when "subscriptions/listen" then listen(id, params)
        when "skills/list", "skills/get", "resources/list", "resources/read"
          skill_answer(id, method, params)
        else
          error_response(id, METHOD_NOT_FOUND, "Unknown method: #{method}")
        end
      end

      # The client's name, for the write log only: scrubbed, capped, and
      # never the writer, which stays the key and `--as`.
      private def modern_client(meta : Hash(String, JSON::Any)) : Nil
        @negotiated_version = MODERN
        name = meta[META_CLIENT]?.try(&.as_h?).try(&.["name"]?).try(&.as_s?) || return
        name = Burl::OTel::Transport.scrub(name, 200)
        return if name.empty?
        @client_name = name
        Burl::NoteLog.by = "mcp:#{name}" if Burl::NoteLog.by
      end

      private def unsupported(id : JSON::Any, requested : String) : String
        JSON.build do |json|
          json.object do
            json.field "jsonrpc", "2.0"
            json.field("id") { id.to_json(json) }
            json.field "error" do
              json.object do
                json.field "code", UNSUPPORTED_VERSION
                json.field "message", "Unsupported protocol version"
                json.field "data", {"supported" => [MODERN], "requested" => requested}
              end
            end
          end
        end
      end

      # A response of the old shape with what 2026-07-28 adds to a result.
      # An error is left as it is.
      private def complete(response : String, ttl_ms : Int32? = nil) : String
        answer = JSON.parse(response).as_h
        result = answer["result"]?.try(&.as_h?) || return response
        result["resultType"] = JSON::Any.new("complete")
        if ttl_ms
          result["ttlMs"] = JSON::Any.new(ttl_ms.to_i64)
          result["cacheScope"] = JSON::Any.new("private")
        end
        answer.to_json
      end

      private def cacheable(json : JSON::Builder, ttl_ms : Int32) : Nil
        json.field "resultType", "complete"
        json.field "ttlMs", ttl_ms
        json.field "cacheScope", "private"
      end

      private def discover(id : JSON::Any) : String
        result_response(id) do |json|
          json.object do
            json.field "supportedVersions", [MODERN]
            json.field "capabilities" do
              json.object do
                json.field("tools") { json.object { json.field "listChanged", true } }
                json.field("resources") { json.object { } }
                json.field("extensions") do
                  json.object { json.field("io.modelcontextprotocol/skills") { json.object { } } }
                end
              end
            end
            json.field "_meta" do
              json.object do
                json.field META_SERVER, {"name" => @server_name, "version" => @server_version}
              end
            end
            json.field "instructions", INSTRUCTIONS + RECIPE_INSTRUCTIONS
            cacheable(json, 0)
          end
        end
      end

      # The skill's four methods. The one address is compared as sent: no
      # path is made from it.
      private def skill_answer(id : JSON::Any, method : String, params : JSON::Any?) : String
        if method.in?("skills/get", "resources/read")
          uri = params.try(&.as_h?).try(&.["uri"]?).try(&.as_s?)
          return error_response(id, INVALID_PARAMS, "Resource not found") unless uri == SKILL_URI
        end
        result_response(id) do |json|
          json.object do
            case method
            when "skills/list"    then json.field("skills") { json.array { skill_entry(json) } }
            when "skills/get"     then json.field("skill") { skill_entry(json) }
            when "resources/list" then json.field("resources") { json.array { skill_resource(json) } }
            else                       json.field("contents") { json.array { skill_contents(json) } }
            end
            cacheable(json, SKILL_TTL_MS)
          end
        end
      end

      private def skill_entry(json : JSON::Builder) : Nil
        json.object do
          json.field "uri", SKILL_URI
          json.field "frontmatter", {"name" => SKILL_NAME, "description" => skill_description}
          json.field "resources" do
            json.array do
              json.object do
                json.field "uri", SKILL_URI
                json.field "digest", "sha256:#{Digest::SHA256.hexdigest(SKILL_TEXT)}"
                json.field "size", SKILL_TEXT.bytesize
              end
            end
          end
        end
      end

      # The frontmatter's own line, so the two cannot differ.
      private def skill_description : String
        SKILL_TEXT.each_line.find!(&.starts_with?("description: ")).lchop("description: ")
      end

      private def skill_resource(json : JSON::Builder) : Nil
        json.object do
          json.field "uri", SKILL_URI
          json.field "name", SKILL_NAME
          json.field "mimeType", "text/markdown"
        end
      end

      private def skill_contents(json : JSON::Builder) : Nil
        json.object do
          json.field "uri", SKILL_URI
          json.field "mimeType", "text/markdown"
          json.field "text", SKILL_TEXT
        end
      end

      # Answers with the acknowledgement; the request itself is answered only
      # by the stream ending, which here is the process ending.
      private def listen(id : JSON::Any, params : JSON::Any?) : String
        unless keepable?(id)
          return error_response(id, INVALID_REQUEST, "A listen id is a string or integer of at most #{LISTEN_ID} bytes")
        end
        unless @listening.has_key?(id) || @listening.size < LISTENERS
          return error_response(id, INVALID_REQUEST, "At most #{LISTENERS} subscriptions at once")
        end
        asked = params.try(&.as_h?).try(&.["notifications"]?).try(&.as_h?)
        tools = asked.try(&.["toolsListChanged"]?).try(&.as_bool?) || false
        @listening[id] = tools
        notification("notifications/subscriptions/acknowledged") do |json|
          json.field("_meta") { json.object { json.field(META_SUBSCRIPTION) { id.to_json(json) } } }
          json.field("notifications") { json.object { json.field "toolsListChanged", true if tools } }
        end
      end

      private def keepable?(id : JSON::Any) : Bool
        case raw = id.raw
        when String then raw.bytesize <= LISTEN_ID
        when Int64  then true
        else             false
        end
      end

      # `notifications/cancelled` ends a subscription. A notification, so it
      # is never answered.
      private def cancelled(object : Hash(String, JSON::Any)) : Nil
        id = object["params"]?.try(&.as_h?).try(&.["requestId"]?) || return
        @listening.delete(id)
      end

      private def notification(method : String, & : JSON::Builder ->) : String
        JSON.build do |json|
          json.object do
            json.field "jsonrpc", "2.0"
            json.field "method", method
            json.field("params") { json.object { yield json } }
          end
        end
      end
    end
  end
end
