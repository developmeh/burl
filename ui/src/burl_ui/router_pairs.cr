require "json"
require "burl-backend/burl/identity"
require "burl-backend/burl/identity_words"
require "burl-backend/burl/router/control"
require "burl-backend/burl/router/settings"
require "burl-backend/burl/router/wire"
require "burl-backend/burl/router/accept"
require "burl-backend/burl/router/revoke"
require "./router_state"
require "./router_sign_ins"
require "./router_sign_key"

module Burl
  module UI
    module RouterWindow
      # The confirmation to end one key in one notebook (plan 411, SLICE F4b; frames f4b-r2r and f4b-r3, which
      # replaced plan 1629's router-7): the notebook and the key it is about, the name of the machine whose key signs
      # the revocation, and what the service or the agent said when it did not allow it. Plain Crystal with no
      # raylib, as `DetachDialog` is.
      class RevokeKeyDialog
        getter notebook : String
        getter key_name : String
        getter fingerprint : String
        getter signer : String
        getter error : String?

        def initialize(@notebook : String, @key_name : String, @fingerprint : String, @signer : String = "this machine", @error : String? = nil)
        end

        def fail!(message : String) : Nil
          @error = message
        end
      end

      # One fork a notebook holds for a phone, as a card of the Held forks page words it (the app's own panel, `app_held_forks.cr`):
      # the note's own title, when it was served and whether it drained, and what forgetting it frees.
      struct HeldCard
        getter copy_id : String
        getter title : String
        getter served_line : String
        getter bytes : Int64

        def initialize(@copy_id : String, @title : String, @served_line : String, @bytes : Int64)
        end

        # The separator is " . ", as the rest of this window writes one: the window's font draws the app's middle dot as a hyphen.
        def self.of(fork : Burl::Router::HeldFork) : HeldCard
          drained = fork.consumed_at.try { |at| "drained #{stamp(at)}" } || "never drained"
          new(fork.copy_id, title_of(fork.note), "served #{stamp(fork.created_at)} . #{drained}", fork.bytes)
        end

        # The note's own title, without the quotes `Fork.note_of` puts round it and without its "(not in this
        # notebook now)" tail. A fork whose note cannot be read is "a fork".
        def self.title_of(note : String?) : String
          return "a fork" unless note
          return note unless note.starts_with?('"')
          close = note.rindex('"')
          close && close > 0 ? note[1...close] : note
        end

        # "2026-11-19 20:31" from the stored stamp.
        def self.stamp(at : String) : String
          at[0, 16].tr("T", " ")
        end

        def holds_line(newest : Bool) : String
          line = "holds #{HeldForksPage.size_text(@bytes)}"
          newest ? "#{line} . #{HeldForksPage::NEWEST}" : line
        end
      end

      # The Held forks page of one notebook (plan 1702; frames router-9d to router-9f): the forks it holds for a
      # phone, newest first, each with Forget, and the question Forget asks first. It is `burl-backend forks` and
      # `forget` without the command line, as the app's panel is, over the control socket. Plain Crystal with no
      # raylib.
      class HeldForksPage
        TITLE = "Forks held for"
        INTRO = "Forks served to a phone, newest first. Each keeps its notes from being freed here until it is " \
                "forgotten. A phone's next Sync retires the fork it holds; one a phone lost stays until you forget it."
        EMPTY      = "No forks are held for a phone."
        EMPTY_HINT = "A phone's pull makes one; its next Sync retires it."
        NEWEST     = "the newest: a phone likely holds it"

        getter notebook : String
        getter cards : Array(HeldCard)
        # The card a Forget is being asked about, by index.
        getter confirming : Int32?
        # What the service said when it did not allow a press; and a plain notice that one went but changed nothing.
        getter error : String?
        getter notice : String?

        def initialize(@notebook : String, @cards : Array(HeldCard) = [] of HeldCard, @confirming : Int32? = nil,
                       @error : String? = nil)
        end

        def self.read(notebook : String, client : Burl::Router::Control::Client) : HeldForksPage
          page = new(notebook)
          page.reload!(client)
          page
        end

        # The list again, from the service; raises what the service raises.
        def reload!(client : Burl::Router::Control::Client) : Nil
          @cards = Array(Burl::Router::HeldFork).from_json(client.call("forks", {"name" => @notebook}).to_json).map { |fork| HeldCard.of(fork) }
        end

        def ask(index : Int32) : Nil
          @confirming = index if @cards[index]?
        end

        def cancel : Nil
          @confirming = nil
        end

        def question : String
          "Forget the fork of “#{confirmed.try(&.title)}”?"
        end

        def question_body : String
          size = HeldForksPage.size_text(confirmed.try(&.bytes) || 0_i64)
          "It frees #{size} here. If a phone still holds this copy, its next Sync still sends its answers home " \
          "and pulls a new fork. Forgetting cannot be undone."
        end

        # Forgets the fork asked about, and reads the list again. A fork already gone says so; a sentence from the
        # service stays on the page and changes nothing.
        def forget!(client : Burl::Router::Control::Client) : Bool
          card = confirmed || return false
          @confirming = nil
          @error = nil
          @notice = nil
          answer = client.call("forget-fork", {"name" => @notebook, "copy" => card.copy_id})
          @notice = "That fork is already gone" unless answer["forgot"].as_bool
          reload!(client)
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          @error = ex.message.to_s
          false
        end

        # "293 B", "5 KB", "5.2 MB": what the app's panel says a fork holds.
        def self.size_text(bytes : Int64) : String
          if bytes < 1024
            "#{bytes} B"
          elsif bytes < 1024 * 1024
            "#{(bytes / 1024.0).round.to_i} KB"
          else
            "#{(bytes / (1024.0 * 1024)).round(1)} MB"
          end
        end

        private def confirmed : HeldCard?
          @confirming.try { |index| @cards[index]? }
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
        getter asked_code : Int64?

        def initialize(@fingerprint : String, @name : String, @stopped : Bool, @last_synced : Int64? = nil, @asked_code : Int64? = nil)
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
          @asked_code.try do |asked|
            at = Time.unix(asked).in(zone)
            day = at.date == now.in(zone).date ? "#{at.to_s("%H:%M")} today" : at.to_s("%b %-d %H:%M")
            parts << "asked for a code at #{day}"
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
        getter removing : RevokeKeyDialog?
        # Plan 1702: whether this notebook takes changes back from phones (the Receiving tick), how many changes wait in
        # it for the person to decide in burl, how many forks it holds for a phone, and the Held forks page when open.
        getter receive : Bool = false
        getter waiting_changes : Int32 = 0
        getter forks_held : Int32 = 0
        getter held : HeldForksPage? = nil
        # Whether `error` is about reading the service, which the next reading replaces, and not about a press,
        # which it must not (the window reads again every couple of seconds).
        @read_error : Bool = false
        # Plan 2583, PF3 (frames f1-router-no-code-showing, f1-router-code-showing,
        # f1-router-code-ended-request-still-waits and f3-router-code-with-words): whether the code shows, the seconds
        # it goes on showing, the root the service reads as home for the file (its words go under the code), and
        # whether the last showing ran out rather than being hidden. Only Show a code starts one: a reading never does.
        getter showing_left : Int32 = 0
        getter home : String? = nil
        # Which phone asked for the code that shows, as the service says it.
        getter asked : String? = nil
        @showing : Bool = false
        @ran_out : Bool = false
        @code_read_at : Time::Instant = Time.instant
        # "Sign this computer's key" under the address line (plan 2745, HK6e; frame F7b). One per visit to the page, so a
        # signing this page saw keeps its sentence until the page is left.
        getter sign_key : KeySign

        NO_CODE      = "No code showing"
        NO_CODE_HINT = "Devices pair only while one shows."
        # The service's span is Serve::Gate::SHOW_FOR, 5 minutes.
        CODE_RAN_OUT = "Stopped after 5 minutes."
        WORDS_LABEL  = "This router's words"

        def initialize(@name : String, @address : String, @path : String, @state : String, @code : String = "",
                       @code_left : Int32 = 0, @requests : Array(WaitingRequest) = [] of WaitingRequest,
                       @keys : Array(PairedKey) = [] of PairedKey, @error : String? = nil,
                       @removing : RevokeKeyDialog? = nil, *, jobs : Jobs = Jobs.new,
                       sign_work : KeySign::Work = KeySign.default_work)
          @pending = {} of String => Burl::Router::Pending
          @sign_key = KeySign.new(jobs, sign_work)
          @read_error = !@error.nil?
          @sign_ins = BrowserSignIns.new(@name)
        end

        # Plan 2583, PF5: the browsers waiting for Allow on this notebook, and the ones signed in to it.
        def browser_requests : Array(BrowserRequest)
          @sign_ins.requests
        end

        def browsers : Array(SignedInBrowser)
          @sign_ins.signed
        end

        # A device's requests and a browser's on one list of cards, the one dropped soonest first.
        def cards : Array(WaitingRequest | BrowserRequest)
          all = @requests.map(&.as(WaitingRequest | BrowserRequest)) + browser_requests.map(&.as(WaitingRequest | BrowserRequest))
          all.sort_by { |card| {card.seconds_left, card.is_a?(WaitingRequest) ? 0 : 1} }
        end

        def browsers_from_fixture(spec : JSON::Any) : Nil
          @sign_ins.from_fixture!(spec)
        end

        # Allow and Reject on a browser's card, and Sign out on a browser signed in. A press the service does not
        # allow keeps its sentence, and the card or the row.
        def allow_browser!(id : String, client : Burl::Router::Control::Client) : Bool
          @sign_ins.allow!(id, client)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        def reject_browser!(id : String, client : Burl::Router::Control::Client) : Bool
          @sign_ins.reject!(id, client)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        def sign_out_browser!(id : String, client : Burl::Router::Control::Client) : Bool
          @sign_ins.sign_out!(id, client)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        # The page a scenario's fixture states: {"notebook", "code", "code_left", "showing_left" (the code shows
        # only when this is given), "home", "code_ended", "error", "requests": [{id, fingerprint, name, address,
        # seconds_left}], "keys": [{fingerprint, name, stopped, last_synced}], "remove": the fingerprint of the key
        # whose confirmation is open}.
        def self.from_fixture(spec : JSON::Any, entry : Entry) : PairsPage
          requests = (spec["requests"]?.try(&.as_a) || [] of JSON::Any).map do |each|
            fingerprint = each["fingerprint"].as_s
            WaitingRequest.new(each["id"].as_s, fingerprint, each["name"].as_s, each["address"]?.try(&.as_s?) || "",
              Burl::Identity::Words.for(fingerprint) || fingerprint, Burl::JsonWhole.of(each["seconds_left"]?) || 0)
          end
          keys = (spec["keys"]?.try(&.as_a) || [] of JSON::Any).map do |each|
            PairedKey.new(each["fingerprint"].as_s, each["name"].as_s, each["stopped"]?.try(&.as_bool?) || false,
              each["last_synced"]?.try(&.as_i64?), each["asked_code"]?.try(&.as_i64?))
          end
          page = new(entry.name, entry.address, entry.path, entry.state, spec["code"]?.try(&.as_s?) || "",
            Burl::JsonWhole.of(spec["code_left"]?) || 0, requests, keys, spec["error"]?.try(&.as_s?))
          page.code_from_fixture(Burl::JsonWhole.of(spec["showing_left"]?), spec["home"]?.try(&.as_s?),
            spec["code_ended"]?.try(&.as_bool?) || false)
          page.asked_from_fixture(spec["asked"]?.try(&.as_s?))
          page.browsers_from_fixture(spec)
          spec["held"]?.try { |held| page.held_from_fixture(held) }
          spec["remove"]?.try(&.as_s?).try { |fingerprint| page.ask_remove(fingerprint, spec["signer"]?.try(&.as_s?) || "this machine") }
          spec["receive"]?.try(&.as_bool?).try { |on| page.receiving_from_fixture(on, Burl::JsonWhole.of(spec["waiting_changes"]?) || 0, Burl::JsonWhole.of(spec["forks_held"]?) || 0) }
          spec["remove_error"]?.try(&.as_s?).try { |message| page.removing.try(&.fail!(message)) }
          page.sign_key.pin!(spec["sign"]?.try(&.as_s?), spec["sign_refused"]?.try(&.as_s?))
          page
        end

        # The Held forks page a scenario states: {"forks": [{copy_id, note, created_at, consumed_at, bytes}], "confirm": index}.
        def held_from_fixture(spec : JSON::Any) : Nil
          forks = Array(Burl::Router::HeldFork).from_json((spec["forks"]? || JSON.parse("[]")).to_json)
          held = HeldForksPage.new(@name, forks.map { |fork| HeldCard.of(fork) })
          Burl::JsonWhole.of(spec["confirm"]?).try { |index| held.ask(index) }
          @held = held
        end

        # What a scenario states about the code (plan 2583, PF3): showing for `showing_left` seconds more, or not
        # showing, and then whether it ran out; and home's root, for the words.
        def code_from_fixture(showing_left : Int32?, home : String?, ran_out : Bool) : Nil
          @showing = !showing_left.nil?
          @showing_left = showing_left || 0
          unless @showing
            @code = ""
            @code_left = 0
          end
          @ran_out = ran_out && !@showing
          @home = home
        end

        def asked_from_fixture(asked : String?) : Nil
          @asked = @showing ? asked : nil
        end

        def showing? : Bool
          @showing
        end

        # "shows 4 min 38 s more", under the code.
        def showing_line : String
          PairsPage.showing_text(@showing_left)
        end

        def self.showing_text(seconds : Int32) : String
          minutes, rest = seconds.divmod(60)
          return "shows #{rest} s more" if minutes == 0
          rest == 0 ? "shows #{minutes} min more" : "shows #{minutes} min #{rest} s more"
        end

        # Under "No code showing": why the box is empty.
        def no_code_line : String
          @ran_out ? CODE_RAN_OUT : NO_CODE_HINT
        end

        # This router's five words, under the code while it shows: the root that signs Allow for this file, which an
        # asker checks before it sends anything. Nil with no code showing, or when the service reads no root.
        def words : String?
          return nil unless @showing
          @home.try { |fingerprint| words_for(fingerprint) }
        end

        # Show a code: the service shows this notebook's code for 5 minutes, or starts them over.
        def show_code!(client : Burl::Router::Control::Client) : Bool
          take_code(client.call("show-code", {"name" => @name}), hidden: false)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        # Hide: the service ends the code at once.
        def hide_code!(client : Burl::Router::Control::Client) : Bool
          take_code(client.call("hide-code", {"name" => @name}), hidden: true)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        # What the service said about the code. A showing that stops between two readings with no more than the time
        # between them left ran out; one that stops with time to spare was hidden, here or from a terminal.
        private def take_code(answer : JSON::Any, hidden : Bool) : Nil
          state = Burl::Router::CodeState.from_json(answer.to_json)
          now = Time.instant
          if state.showing
            @ran_out = false
          elsif @showing
            @ran_out = !hidden && (now - @code_read_at).total_seconds + 1 >= @showing_left
          elsif hidden
            @ran_out = false
          end
          @code_read_at = now
          @showing = state.showing
          @code = state.code || ""
          @code_left = state.seconds_left || 0
          @showing_left = state.showing_left || 0
          @home = state.home
          @asked = state.asked
        end

        # What a scenario states about Receiving (plan 1702): the tick, the waiting changes and the forks held.
        def receiving_from_fixture(on : Bool, waiting : Int32, forks : Int32) : Nil
          @receive = on
          @waiting_changes = waiting
          @forks_held = forks
        end

        # The page for `entry`, as the service answers it. A service that does not answer gives the page with
        # its sentence and nothing to act on.
        def self.read(entry : Entry, client : Burl::Router::Control::Client, jobs : Jobs = Jobs.new) : PairsPage
          page = new(entry.name, entry.address, entry.path, entry.state, jobs: jobs)
          page.reload!(client)
          page
        end

        # Reads whether the code shows, the waiting requests and the linked keys again. `code-state` only reads: the
        # window asks every couple of seconds, and that must never show a code.
        def reload!(client : Burl::Router::Control::Client) : Nil
          arg = {"name" => @name}
          take_code(client.call("code-state", arg), hidden: false)
          @pending.clear
          @requests = Array(Burl::Router::Pending).from_json(client.call("pairs").to_json)
            .select { |request| request.notebook == @name }
            .map do |request|
              @pending[request.id] = request
              WaitingRequest.new(request.id, request.asker, request.asker_name, request.address, words_for(request.asker),
                request.seconds_left)
            end
          @keys = Array(Burl::Router::LinkRow).from_json(client.call("links", arg).to_json).map do |link|
            PairedKey.new(link.fingerprint, link.name, link.stopped, link.last_synced, link.asked_code)
          end
          receiving = Burl::Router::Receiving.from_json(client.call("receiving", arg).to_json)
          @receive = receiving.receive
          @waiting_changes = receiving.waiting
          @forks_held = receiving.forks
          @sign_ins.reload!(client)
          @held.try { |held| held.reload!(client) if held.confirming.nil? }
          @error = nil if @read_error
          @read_error = false
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          @error = ex.message.to_s
          @read_error = true
        end

        # Allow: signs home's half with the caller's own agent (`Burl::Router::Accept`, which the command
        # line shares) and sends it. A request that cannot be signed for stays waiting, with the reason. Accept also
        # signs this computer's key when the notebook serves no statement; that adds no line, and turns the Sign band
        # to signed only when it signed (frame F7b).
        def allow!(id : String, identity : Burl::Identity::Store, client : Burl::Router::Control::Client) : Bool
          request = @pending[id]? || return fail("That request is gone: it expired, or was answered.")
          accepted = Burl::Router::Accept.run(request, identity, client)
          @sign_key.allowed!(accepted.key_line, accepted.notebook)
          @requests = @requests.reject { |each| each.id == id }
          @pending.delete(id)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        # Sign this computer's key, for this notebook and the file the service serves it from (the page's, from its list
        # row). Returns at once; the signing runs as a job.
        def sign_key! : Nil
          @sign_key.press!(@name, @path)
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

        # The Receiving tick: saves the choice for this notebook, and shows what the service answers. The notebook is
        # served again by the service, so the next reading is the new choice.
        def set_receive!(on : Bool, client : Burl::Router::Control::Client) : Bool
          answer = client.call("set-receive", {"name" => @name, "on" => on.to_s})
          @receive = answer["receive"].as_bool
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        # "Held forks...": the page of the forks this notebook holds for a phone, in place of this one.
        def open_forks!(client : Burl::Router::Control::Client) : Bool
          @held = HeldForksPage.read(@name, client)
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          fail(ex.message.to_s)
        end

        def close_forks : Nil
          @held = nil
        end

        # Opens the confirmation for the listed key `fingerprint`; a key the page does not list opens nothing.
        def ask_remove(fingerprint : String, signer : String? = nil) : Nil
          key = @keys.find { |each| each.fingerprint == fingerprint } || return
          @removing = RevokeKeyDialog.new(@name, key.name, key.fingerprint, signer || signer_name)
        end

        def cancel_remove : Nil
          @removing = nil
        end

        # The confirmation's "Revoke key": signs home's revocation with the caller's own agent and sends it
        # (`Burl::Router::Revoke`, which the command line shares), and on success the key is gone from the page. A
        # sentence from the service or the agent stays in the dialog, and the button stays live to retry.
        def remove!(identity : Burl::Identity::Store, client : Burl::Router::Control::Client) : Bool
          dialog = @removing || return false
          Burl::Router::Revoke.run(dialog.notebook, dialog.fingerprint, identity, client)
          @keys = @keys.reject { |key| key.fingerprint == dialog.fingerprint }
          @removing = nil
          @error = nil
          true
        rescue ex : Burl::Router::Refused | Burl::Router::Control::Down | Burl::Router::Control::Slow
          @removing.try(&.fail!(ex.message.to_s))
          false
        end

        # The name of the machine whose key signs a revocation here, for the confirmation's first line (frame
        # f4b-r2r: "signed with nixos's key"): the root this user's identity names for the notebook's file.
        private def signer_name : String
          Burl::Identity::Store.new.for_file(@path).try(&.name) || "this machine"
        end

        # The five words, as the frame writes them: "village . auto . cover . used . bottom".
        private def words_for(fingerprint : String) : String
          Burl::Identity::Words.for(fingerprint) || fingerprint
        end

        private def set_stopped(fingerprint : String, stopped : Bool, command : String,
                                client : Burl::Router::Control::Client) : Bool
          client.call(command, {"name" => @name, "key" => fingerprint})
          @keys = @keys.map { |key| key.fingerprint == fingerprint ? PairedKey.new(key.fingerprint, key.name, stopped, key.last_synced, key.asked_code) : key }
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
