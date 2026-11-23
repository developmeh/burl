require "json"
require "burl-backend/burl/router/control"
require "burl-backend/burl/router/settings"
require "./router_status"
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

        def initialize(@name : String, @path : String, @address : String,
                       @state : String, @detail : String? = nil)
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

        def initialize(@running : Bool, @entries : Array(Entry),
                       @problem : String? = nil, @seen : String? = nil, @status : ServiceStatus? = nil)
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
          State.new(true, Array(Entry).from_json(reply.to_json), status: service_status)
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
          end
          selected = JSON.parse(json)["selected"]?.try(&.as_s?)
          dialog = JSON.parse(json)["detach"]?.try do |detach_spec|
            name = detach_spec["name"]?.try(&.as_s?)
            entry = @state.entries.find { |candidate| candidate.name == name } || raise "fixture detach names no entry: #{name.inspect}"
            DetachDialog.for(entry, detach_spec["error"]?.try(&.as_s?))
          end
          @panels = Panels.new(@form, dialog, selected, @start, nil, JSON.parse(json)["lan_error"]?.try(&.as_s?))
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
