require "json"
require "burl-backend/burl/identity"
require "burl-backend/burl/identity_words"
require "burl-backend/burl/router/control"
require "burl-backend/burl/router/settings"
require "burl-backend/burl/router/wire"
require "burl-backend/burl/router/accept"
require "./router_state"

module Burl
  module UI
    module RouterWindow
      # The confirmation to remove one key's link from one notebook (plan 1629, ROUTER-8; frame router-7): the
      # notebook and the key it is about, and what the service said when it did not allow it. Plain Crystal
      # with no raylib, as `DetachDialog` is.
      class RemoveLinkDialog
        getter notebook : String
        getter key_name : String
        getter fingerprint : String
        getter error : String?

        def initialize(@notebook : String, @key_name : String, @fingerprint : String, @error : String? = nil)
        end

        def fail!(message : String) : Nil
          @error = message
        end
      end

      # One waiting request as the page draws it: who asked, from where, and the five words that person
      # checks against the other screen before pressing Accept.
      struct WaitingRequest
        getter id : String
        getter fingerprint : String
        getter name : String
        getter address : String
        getter words : String
        getter seconds_left : Int32

        def initialize(@id : String, @fingerprint : String, @name : String, @address : String, @words : String,
                       @seconds_left : Int32)
        end
      end

      # One key linked in this notebook: its name, whether this notebook's Stop list stops it, and when the
      # service last saw it sign in (Unix seconds; nil when it has not since the service started).
      struct PairedKey
        getter fingerprint : String
        getter name : String
        getter stopped : Bool
        getter last_synced : Int64?

        def initialize(@fingerprint : String, @name : String, @stopped : Bool, @last_synced : Int64? = nil)
        end

        # What the row says under the name (frame router-4s): "linked . last synced 14:22 today", or only "linked"
        # when this service has not seen the key sign in since it started; "stopped" comes first for a stopped key.
        def detail(now : Time = Time.local, zone : Time::Location = Time::Location.local) : String
          parts = [] of String
          parts << "stopped" if @stopped
          parts << "linked"
          @last_synced.try do |seen|
            at = Time.unix(seen).in(zone)
            today = now.in(zone)
            parts << (at.date == today.date ? "last synced #{at.to_s("%H:%M")} today" : "last synced #{at.to_s("%b %-d %H:%M")}")
          end
          parts.join(" . ")
        end
      end

      # One notebook's pairings page (plan 1629, ROUTER-5; frame router-4s on REVIEW 1696): its code, the
      # requests waiting on it, the keys linked in it, and what the buttons do. Plain Crystal over the
      # control socket and no raylib, so what each button does with the service's answer is a `crystal
      # spec` and the drawing is a render scenario.
      #
      # A press that the service does not allow, or that cannot be made, keeps the service's own sentence in
      # `error` (or in the remove dialog, which is open over the page) and changes nothing else; a press that
      # goes clears the sentence about the last one.
      class PairsPage
        getter name : String
        getter address : String
        getter path : String
        getter state : String
        getter code : String
        getter code_left : Int32
        getter requests : Array(WaitingRequest)
        getter keys : Array(PairedKey)
        getter error : String?
        getter removing : RemoveLinkDialog?
        # Whether `error` is about reading the service, which the next reading replaces, and not about a press,
        # which it must not (the window reads again every couple of seconds).
        @read_error : Bool = false

        def initialize(@name : String, @address : String, @path : String, @state : String, @code : String = "",
                       @code_left : Int32 = 0, @requests : Array(WaitingRequest) = [] of WaitingRequest,
                       @keys : Array(PairedKey) = [] of PairedKey, @error : String? = nil,
                       @removing : RemoveLinkDialog? = nil)
          @pending = {} of String => Burl::Router::Pending
          @read_error = !@error.nil?
        end

        # The page a scenario's fixture states: {"notebook", "code", "code_left", "error", "requests": [{id,
        # fingerprint, name, address, seconds_left}], "keys": [{fingerprint, name, stopped, last_synced}],
        # "remove": the fingerprint of the key whose confirmation is open}.
        def self.from_fixture(spec : JSON::Any, entry : Entry) : PairsPage
          requests = (spec["requests"]?.try(&.as_a) || [] of JSON::Any).map do |each|
            fingerprint = each["fingerprint"].as_s
            WaitingRequest.new(each["id"].as_s, fingerprint, each["name"].as_s, each["address"]?.try(&.as_s?) || "",
              Burl::Identity::Words.for(fingerprint) || fingerprint, each["seconds_left"]?.try(&.as_i?) || 0)
          end
          keys = (spec["keys"]?.try(&.as_a) || [] of JSON::Any).map do |each|
            PairedKey.new(each["fingerprint"].as_s, each["name"].as_s, each["stopped"]?.try(&.as_bool?) || false,
              each["last_synced"]?.try(&.as_i64?))
          end
          page = new(entry.name, entry.address, entry.path, entry.state, spec["code"]?.try(&.as_s?) || "",
            spec["code_left"]?.try(&.as_i?) || 0, requests, keys, spec["error"]?.try(&.as_s?))
          spec["remove"]?.try(&.as_s?).try { |fingerprint| page.ask_remove(fingerprint) }
          spec["remove_error"]?.try(&.as_s?).try { |message| page.removing.try(&.fail!(message)) }
          page
        end

        # The page for `entry`, as the service answers it. A service that does not answer gives the page with
        # its sentence and nothing to act on.
        def self.read(entry : Entry, client : Burl::Router::Control::Client) : PairsPage
          page = new(entry.name, entry.address, entry.path, entry.state)
          page.reload!(client)
          page
        end

        # Reads the code, the waiting requests and the linked keys again.
        def reload!(client : Burl::Router::Control::Client) : Nil
          arg = {"name" => @name}
          code = client.call("code", arg)
          @code = code["code"].as_s
          @code_left = code["seconds_left"].as_i
          @pending.clear
          @requests = Array(Burl::Router::Pending).from_json(client.call("pairs").to_json)
            .select { |request| request.notebook == @name }
            .map do |request|
              @pending[request.id] = request
              WaitingRequest.new(request.id, request.asker, request.asker_name, request.address, words_for(request.asker),
                request.seconds_left)
            end
          @keys = Array(Burl::Router::LinkRow).from_json(client.call("links", arg).to_json).map do |link|
            PairedKey.new(link.fingerprint, link.name, link.stopped, link.last_synced)
          end
          @error = nil if @read_error
          @read_error = false
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          @error = ex.message.to_s
          @read_error = true
        end

        # Allow: signs home's half with the caller's own agent (`Burl::Router::Accept`, which the command
        # line shares) and sends it. A request that cannot be signed for stays waiting, with the reason.
        def allow!(id : String, identity : Burl::Identity::Store, client : Burl::Router::Control::Client) : Bool
          request = @pending[id]? || return fail("That request is gone: it expired, or was answered.")
          Burl::Router::Accept.run(request, identity, client)
          @requests = @requests.reject { |each| each.id == id }
          @pending.delete(id)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        # Reject: the phone reads "Pairing rejected".
        def reject!(id : String, client : Burl::Router::Control::Client) : Bool
          client.call("refuse", {"id" => id})
          @requests = @requests.reject { |each| each.id == id }
          @pending.delete(id)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        def stop!(fingerprint : String, client : Burl::Router::Control::Client) : Bool
          set_stopped(fingerprint, true, "stop-key", client)
        end

        def start!(fingerprint : String, client : Burl::Router::Control::Client) : Bool
          set_stopped(fingerprint, false, "start-key", client)
        end

        # Opens the confirmation for the listed key `fingerprint`; a key the page does not list opens nothing.
        def ask_remove(fingerprint : String) : Nil
          key = @keys.find { |each| each.fingerprint == fingerprint } || return
          @removing = RemoveLinkDialog.new(@name, key.name, key.fingerprint)
        end

        def cancel_remove : Nil
          @removing = nil
        end

        # The confirmation's "Remove link": sends it, and on success the key is gone from the page. A
        # sentence from the service stays in the dialog.
        def remove!(client : Burl::Router::Control::Client) : Bool
          dialog = @removing || return false
          client.call("remove-link", {"name" => dialog.notebook, "key" => dialog.fingerprint})
          @keys = @keys.reject { |key| key.fingerprint == dialog.fingerprint }
          @removing = nil
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          @removing.try(&.fail!(ex.message.to_s))
          false
        end

        # The five words, as the frame writes them: "village . auto . cover . used . bottom".
        private def words_for(fingerprint : String) : String
          Burl::Identity::Words.for(fingerprint) || fingerprint
        end

        private def set_stopped(fingerprint : String, stopped : Bool, command : String,
                                client : Burl::Router::Control::Client) : Bool
          client.call(command, {"name" => @name, "key" => fingerprint})
          @keys = @keys.map { |key| key.fingerprint == fingerprint ? PairedKey.new(key.fingerprint, key.name, stopped, key.last_synced) : key }
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        private def fail(message : String) : Bool
          @error = message
          @read_error = false
          false
        end
      end
    end
  end
end
