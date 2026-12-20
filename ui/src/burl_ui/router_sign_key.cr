require "burl-backend/burl/identity"
require "burl-backend/burl/router/control"
require "burl-backend/burl/router/settings"
require "burl-backend/burl/router/statement"
require "./jobs"
require "./sign_key_words"

module Burl
  module UI
    module RouterWindow
      # "Sign this computer's key" on a notebook's page (plan 2745, HK6e;
      # frame F7b on 2746, approved by Paul). It is the window's counterpart
      # of the Serve panel's button (`app_serve_sign.cr`) and of
      # `burl-backend router sign-key NAME`, whose call it makes:
      # `Burl::Router::Statement.run` signs with the caller's own agent, and
      # the service checks the statement and keeps it for every notebook
      # under the same root.
      #
      # The press runs as a job (`Jobs`, ADR-0051; R2), so the window keeps
      # drawing while the agent waits on a confirm. The job's work reads only
      # the notebook's name and file, copied at the press, and makes its own
      # identity store and control client; its result reaches the page
      # through the proc the frame runs.
      #
      # The band shows Paul's four states, under the address line. Plain
      # Crystal with no raylib: `PairsDraw` draws what `#view` says.
      class KeySign
        JOB = "sign-key"

        enum Button
          None
          Press
          Busy
        end

        # What the band shows: the sentence, and the button under it.
        record View, line : String, button : Button

        # What a press came to: whether the notebook now serves a statement,
        # and the sentence to show.
        record Outcome, signed : Bool, line : String

        # The press's work, on the jobs thread: notebook name and file in,
        # outcome out.
        alias Work = Proc(String, String, Outcome)

        @outcome : Outcome? = nil
        # A render fixture's "waiting": drawn as a press still running.
        @pinned_busy = false

        def initialize(@jobs : Jobs, @work : Work = KeySign.default_work)
        end

        # The real work: this user's identity, and the service's socket.
        def self.default_work : Work
          ->(name : String, path : String) { KeySign.sign(name, path, Burl::Identity::Store.new, Burl::Router::Control::Client.new) }
        end

        def busy? : Bool
          @pinned_busy || @jobs.busy?(JOB)
        end

        # The press, for notebook `name` served from `path`. Returns at once:
        # the next frame draws the waiting state.
        def press!(name : String, path : String) : Nil
          return if busy? || @outcome.try(&.signed)
          @outcome = nil
          work = @work
          @jobs.submit(JOB) do
            outcome = work.call(name, path)
            -> { @outcome = outcome; nil }
          end
        end

        # Allow signed the statement too, or did not (F7b: no new line).
        # `key_line` is `Accept::Accepted#key_line`: nil when the notebook
        # already served one, NOT_SIGNED when it could not be signed, for any
        # reason, and the signed line otherwise. Only the last changes the
        # band: to state 3. The others leave it as the list says.
        def allowed!(key_line : String?, notebook : String) : Nil
          return unless key_line
          return if key_line == Burl::Router::Statement::NOT_SIGNED.call(notebook)
          @outcome = Outcome.new(true, SignKeyWords::SIGNED)
        end

        # A render fixture's state: "waiting", "signed" or "no", or a
        # refusal's own sentence with `refused`.
        def pin!(state : String?, refused : String? = nil) : Nil
          case state
          when nil
          when "waiting" then @pinned_busy = true
          when "signed"  then @outcome = Outcome.new(true, SignKeyWords::SIGNED)
          when "no"      then @outcome = Outcome.new(false, SignKeyWords::NO)
          else                raise "fixture sign is not waiting, signed or no: #{state.inspect}"
          end
          refused.try { |line| @outcome = Outcome.new(false, line) }
        end

        # What the band shows on a page whose list row says `key_signed`,
        # or nil for no band. A signing this page saw keeps its sentence
        # until the page is left, whatever the list says by then.
        def view(key_signed : Bool?) : View?
          outcome = @outcome
          return View.new(outcome.line, Button::None) if outcome && outcome.signed
          return nil unless key_signed == false
          return View.new(SignKeyWords::WAITING, Button::Busy) if busy?
          return View.new(outcome.line, Button::Press) if outcome
          View.new(SignKeyWords::NOT_SIGNED, Button::Press)
        end

        # Signs for notebook `name`, on the jobs thread. Already signed is
        # signed. A refusal is its sentence (`.refused_line`); `holds` asks
        # the agent whether it holds the key, after a refusal that cannot
        # say.
        def self.sign(name : String, path : String, identity : Burl::Identity::Store,
                      control : Burl::Router::Control::Client,
                      holds : Proc(Bool) = -> { KeySign.agent_holds?(identity, path) }) : Outcome
          Burl::Router::Statement.run(name, identity, control)
          Outcome.new(true, SignKeyWords::SIGNED)
        rescue ex : Burl::Router::Refused
          Outcome.new(false, refused_line(ex, holds))
        rescue ex : Burl::Router::Control::Slow | Burl::Router::Control::Down
          Outcome.new(false, ex.message.to_s)
        end

        # The sentence for a refusal, as the Serve panel says it when the
        # agent was the one that would not sign (`App.sign_key_work`), and
        # `Statement`'s own sentence otherwise: the router not running, no
        # owner key, another user's key, an older router, the service's
        # refusal to keep it.
        #
        # ssh-agent answers a declined confirm and a key it does not hold
        # the same way, so `holds` asks it which this was.
        def self.refused_line(ex : Burl::Router::Refused, holds : Proc(Bool)) : String
          case ex.cause
          when Burl::Identity::NoAgent       then SignKeyWords::NO_AGENT
          when Burl::Identity::AgentSilent   then SignKeyWords::SILENT
          when Burl::Identity::KeyNotInAgent then holds.call ? SignKeyWords::NO : ex.message.to_s
          else                                    ex.message.to_s
          end
        end

        # Whether ssh-agent holds the key this user's identity names for
        # `path`.
        def self.agent_holds?(identity : Burl::Identity::Store, path : String) : Bool
          mine = identity.for_file(path) || return false
          Burl::Identity.held_keys(identity.agent_socket).includes?(mine.public_key)
        end
      end
    end
  end
end
