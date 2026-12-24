require "json"
require "burl-backend/burl/router/control"
require "burl-backend/burl/router/settings"
require "./router_status"
require "burl-backend/burl/router/wire"
require "./router_form"
require "./router_start"

module Burl
  module UI
    module RouterWindow
      # One attached notebook as the router window shows it: the shape of
      # the service's `list` answer, read from its JSON. Defined here and
      # not taken from `router/service.cr`, which is the service's own
      # side and which this program must not require (ADR-0058).
      struct Entry
        include JSON::Serializable

        getter name : String
        getter path : String
        getter address : String
        getter state : String
        getter detail : String?
        # Whether this computer's key is signed for the notebook (plan 2622,
        # HK5b): false while its root holds no statement for this host key;
        # nil when it is not served, its file reads no root, or the service
        # is older and does not say.
        getter key_signed : Bool? = nil

        # The list's pill on a row that needs signing (Paul's, question 4 on 2746).
        KEY_NOT_SIGNED = "key not signed"

        def initialize(@name : String, @path : String, @address : String,
                       @state : String, @detail : String? = nil, *, @key_signed : Bool? = nil)
        end

        # Whether the row draws "key not signed" (frame F7a; plan 2745, HK6e),
        # as `router list` prints its line: only for a serving notebook whose
        # key is not signed.
        def needs_signing? : Bool
          @state == "serving" && @key_signed == false
        end
      end

      # What the list says under a notebook's name (frame router-3): how many keys are linked in it, how many
      # requests wait on it, and when this service last saw one of its keys sign in (Unix seconds; nil if it has
      # not since it started).
      struct Summary
        include JSON::Serializable

        getter keys : Int32
        getter waiting : Int32
        getter last_sync : Int64?

        def initialize(@keys : Int32, @waiting : Int32, @last_sync : Int64? = nil)
        end

        # One entry per notebook the service is serving, from its `links`, `pairs` and `sign-in-requests` answers: a
        # browser waiting for Allow needs the person as a device's request does (plan 2583, PF5). A service that
        # does not answer, or answers with something this cannot read, says nothing: the list then shows no
        # counts rather than wrong ones.
        def self.read(entries : Array(Entry), client : Burl::Router::Control::Client) : Hash(String, Summary)
          summaries = {} of String => Summary
          serving = entries.select { |entry| entry.state == "serving" }
          return summaries if serving.empty?
          waiting = Array(Burl::Router::Pending).from_json(client.call("pairs").to_json).map(&.notebook)
          waiting += Array(Burl::Router::SignInRequest).from_json(client.call("sign-in-requests").to_json).map(&.notebook)
          counts = waiting.tally
          serving.each do |entry|
            links = Array(Burl::Router::LinkRow).from_json(client.call("links", {"name" => entry.name}).to_json)
            summaries[entry.name] = new(links.size, counts[entry.name]? || 0, links.compact_map(&.last_synced).max?)
          end
          summaries
        rescue Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow | JSON::ParseException | JSON::SerializableError
          {} of String => Summary
        end
      end

      # Everything one frame draws, taken at one moment.
      struct State
        include JSON::Serializable

        # Whether a service answered. When it did not, `entries` is the
        # router's saved list.
        getter running : Bool
        getter entries : Array(Entry)
        # What a running service said when it refused the question.
        getter problem : String?
        # When a service was last seen, for the status line ("14:31").
        getter seen : String?
        # What `status` said, when the service answers it.
        getter status : ServiceStatus?
        # What each served notebook's row says about its keys and waiting requests.
        getter summaries : Hash(String, Summary) = {} of String => Summary

        def initialize(@running : Bool, @entries : Array(Entry),
                       @problem : String? = nil, @seen : String? = nil, @status : ServiceStatus? = nil,
                       @summaries : Hash(String, Summary) = {} of String => Summary)
        end
      end

      abstract class Source
        abstract def state : State
      end

      # The real thing: asks the service over its control socket, and
      # falls back to the router's own saved list when none answers, which
      # is what `burl-backend router list` does.
      class ServiceSource < Source
        def initialize(@client : Burl::Router::Control::Client = Burl::Router::Control::Client.new,
                       @settings : Burl::Router::Settings = Burl::Router::Settings.new)
        end

        def state : State
          reply = @client.call("list")
          entries = Array(Entry).from_json(reply.to_json)
          State.new(true, entries, status: service_status, summaries: Summary.read(entries, @client))
        rescue Burl::Router::Control::Down | Burl::Router::Control::Slow
          State.new(false, saved)
        rescue ex : Burl::Router::Refused
          State.new(true, [] of Entry, problem: ex.message)
        end

        # `status`, or nil from a service that does not know the command (one built before it).
        private def service_status : ServiceStatus?
          ServiceStatus.from_json(@client.call("status").to_json)
        rescue Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow | JSON::ParseException
          nil
        end

        private def saved : Array(Entry)
          @settings.notebooks.map do |notebook|
            state = if !File.file?(notebook.path)
                      "missing"
                    elsif notebook.paused
                      "paused"
                    else
                      "not serving"
                    end
            Entry.new(notebook.name, notebook.path, notebook.address_path, state)
          end
        end
      end

      # A state read from a JSON file, for a render scenario: the window
      # drawn from facts the scenario states, with no service and no
      # router settings in the way.
      class FixtureSource < Source
        # The attach form a scenario states, when its fixture has a "form"
        # object: {"path": ..., "name": ..., "error": ..., "focus": "path"|"name"}.
        getter form : AttachForm? = nil
        # The state of "Start the service now" a scenario states: {"state": "starting"} or {"error": "..."}.
        getter start : StartAttempt? = nil
        # Everything a scenario states about what is open over the list: the form, the start, the selected
        # row (`"selected": "Recipes"`) and the detach confirmation (`"detach": {"name": ..., "error": ...}`).
        getter panels : Panels = Panels.new

        def initialize(path : String)
          json = File.read(path)
          @state = State.from_json(json)
          if spec = JSON.parse(json)["start"]?
            @start = spec["error"]?.try(&.as_s?).try { |message| StartAttempt.failed(message) } || StartAttempt.starting
          end
          if spec = JSON.parse(json)["form"]?
            @form = AttachForm.new(spec["path"]?.try(&.as_s?) || "", spec["name"]?.try(&.as_s?),
              spec["error"]?.try(&.as_s?), spec["focus"]?.try(&.as_s?) == "name" ? AttachForm::FOCUS_NAME : AttachForm::FOCUS_PATH)
            # "browser": {"directory": a folder beside the fixture, "label": what to draw for it, "selected": N}
            # draws the file browser open over the form.
            if open = spec["browser"]?
              opened = @form.not_nil!
              opened.choose!(File.expand_path(open["directory"]?.try(&.as_s?) || ".", File.dirname(path)))
              opened.browser_label = open["label"]?.try(&.as_s?)
              Burl::JsonWhole.of(open["selected"]?).try { |index| opened.browser.not_nil!.select_index(index) }
            end
          end
          selected = JSON.parse(json)["selected"]?.try(&.as_s?)
          dialog = JSON.parse(json)["detach"]?.try do |detach_spec|
            name = detach_spec["name"]?.try(&.as_s?)
            entry = @state.entries.find { |candidate| candidate.name == name } || raise "fixture detach names no entry: #{name.inspect}"
            DetachDialog.for(entry, detach_spec["error"]?.try(&.as_s?))
          end
          pairs = JSON.parse(json)["pairs"]?.try do |pairs_spec|
            name = pairs_spec["notebook"]?.try(&.as_s?)
            entry = @state.entries.find { |candidate| candidate.name == name } || raise "fixture pairs names no entry: #{name.inspect}"
            PairsPage.from_fixture(pairs_spec, entry)
          end
          @panels = Panels.new(@form, dialog, selected, @start, nil, JSON.parse(json)["lan_error"]?.try(&.as_s?), pairs)
          # "scroll": pixels from the top of the notebook list, or "end".
          if scroll = JSON.parse(json)["scroll"]?
            @panels.scroll_list_to(scroll.as_s? == "end" ? Int32::MAX : (Burl::JsonWhole.of(scroll) || raise "fixture scroll is neither a number nor \"end\": #{scroll.inspect}"))
          end
        end

        def state : State
          @state
        end
      end
    end
  end
end

# After the module: `router_panels` (and `router_detach` under it) name `Entry`, which is defined above.
require "./router_panels"
