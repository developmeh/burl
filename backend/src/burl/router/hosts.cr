require "http/server"
require "../database"
require "../identity"
require "../migrate"
require "../serve"
require "../serve/code_show_trace"
require "../code_words"
require "./settings"
require "./service"
require "../terminal_text"

module Burl
  module Router
    # The `Hosting` that answers each attached notebook's requests: one
    # `Serve::Host` per notebook, mounted at `/n/<name>`, each with its own
    # code, its own waiting pair requests and its own nonces (plan 1629,
    # D5). It is the router's only place that constructs a `Host`, so
    # ADR-0034 §6 names this file beside `cli.cr` and `serve_spec.cr`
    # fails when another file does.
    #
    # A `Host` is never bound here. The router owns the one server and
    # hands each request to the `Host` its path names, untouched, because
    # a signed request signs its path as sent.
    class Hosts < Hosting
      private struct Entry
        getter host : Serve::Host
        getter database : Database
        getter gate : Serve::Gate

        def initialize(@host : Serve::Host, @database : Database, @gate : Serve::Gate)
        end
      end

      # `host_key`, `identity` and `stopped` are given, never defaulted: a
      # default that read the config directory would make constructing this
      # a side effect on the machine, which is how a spec suite ends up
      # rewriting somebody's real `~/.config/burl` (`Serve::Host`'s own
      # reason for its unsaved default key).
      def initialize(@host_key : Serve::HostKey, @identity : Identity::Store, @stopped : Serve::Stopped,
                     @log : IO? = TerminalText::ERROR,
                     # How each notebook finds the address it advertises,
                     # and builds its responder: `Serve::Host`'s own two
                     # seams, which a spec replaces.
                     @interfaces : Proc(Discovery::Interfaces::Choice) = -> { Discovery::Interfaces.current },
                     @responder_for : Proc(Discovery::Advert, Discovery::Responder)? = nil,
                     # The `burl-backend` that builds a phone's fork in a child process, as the
                     # app's panel finds it (`Hosts.fork_exe`); nil builds it in this process.
                     @fork_exe : String? = nil,
                     # What a count of held forks reads off its own handle, which a spec replaces.
                     @count_forks : Proc(Database, Array(Fork::Held)) = ->(home : Database) { Fork.held_forks(home) },
                     # The clock each notebook's code gate reads, which a spec moves.
                     @clock : Proc(Time) = -> { Time.utc })
        @entries = {} of String => Entry
        # A notebook no longer served => the showings phones started there, so
        # that pausing and resuming it gives no more of them (PHONECODE).
        @phone_starts = {} of String => Array(Time)
        # A notebook => the count of its held forks that is running, one at a time.
        @counts = {} of String => Fork::Count
        # Each notebook's file and the uses of its code, kept here because a new
        # host is made whenever the notebook is served again, its Receiving
        # tick included. Another file under the same name starts a new one.
        @code_uses = {} of String => {String, Serve::CodeUses}
        @bound = nil.as(Socket::IPAddress?)
      end

      # The router is bound to `bound`: each notebook now served, and each
      # one served later, advertises itself on the LAN at its own path
      # (plan 1629, ROUTER-6). A loopback bind advertises nothing.
      def announce(bound : Socket::IPAddress) : Nil
        @bound = bound
        @entries.each_value(&.host.announce(bound))
      end

      # The adverts in force, one per notebook that has one.
      def adverts : Array(Discovery::Advert)
        @entries.values.compact_map(&.host.advert)
      end

      def refusal(notebook : Notebook) : String?
        Migrate.no_migrate_refusal(notebook.path, "burl-backend router upgrade #{notebook.name}")
      end

      def locked?(notebook : Notebook) : Bool
        DB.open("sqlite3://#{URI.encode_path(File.expand_path(notebook.path))}?busy_timeout=0") do |raw|
          raw.using_connection do |conn|
            conn.exec "BEGIN IMMEDIATE"
            conn.exec "ROLLBACK"
          end
        end
        false
      rescue ex : SQLite3::Exception
        ex.code == Database::SQLITE_BUSY
      end

      # Opens `notebook` and starts answering it. A notebook in another
      # format than this build's is refused before it is opened, because
      # opening migrates it (`Migrate.no_migrate_refusal`).
      def serve(notebook : Notebook) : Nil
        unserve(notebook.name)
        if why = refusal(notebook)
          raise OtherFormat.new(why)
        end
        database = Database.open(notebook.path)
        begin
          notebook_id = Identity::Link.notebook_of(database.db)
          # A code here works only while someone has asked to see it (plan 2583, PF1).
          gate = Serve::Gate.new(on_demand: true, clock: @clock, who: "router")
          Serve::CodeShowTrace.watch(gate)
          @phone_starts.delete(notebook.name).try { |starts| gate.phone_starts = starts }
          host = Serve::Host.new(database, gate, log: @log, host_key: @host_key,
            # A pair request waits here until `router accept` (or the
            # window) answers it over the control socket, which is where
            # the router's Accept happens (plan 1629, ROUTER-3).
            pairing: true,
            router: true,
            # Whether a phone's changes come back in is this notebook's own tick
            # (plan 1702). A phone's fork request is always allowed, as in the app
            # (plan 1507, FIX F3): both routes admit only a caller the gate admits.
            receive_enabled: notebook.receive,
            forks_enabled: true,
            fork_exe: @fork_exe,
            home_root: -> { @identity.for_file(database.path) },
            # Stop is per notebook: the proc is closed over this one
            # notebook's id, so `Host` itself knows nothing of it.
            stopped: ->(fingerprint : String) { @stopped.stopped?(fingerprint, notebook_id) },
            mount: "#{PREFIX}#{notebook.name}",
            interfaces: @interfaces, responder_for: @responder_for)
          # Home's root's statement for this host key, read and never signed:
          # this service holds no key (plan 2622, HK5). So a restart, a
          # resume, an attach or an upgrade serves the one stored for the
          # root this file reads.
          host.host_statement = stored_statement(database.path)
          host.code_uses = uses_kept(notebook) # rule:useskept
          @entries[notebook.name] = Entry.new(host, database, gate)
          if bound = @bound
            host.announce(bound)
          end
        rescue ex
          database.close
          raise ex
        end
      end

      # The `burl-backend` that builds a served fork in a child process (plan 1507,
      # BUG syncfreeze), found as the app's panel finds it: `BURL_BACKEND` when it
      # is set, and then only that; otherwise one beside this executable, then
      # `PATH`. nil when none is found, and the host builds in this process.
      def self.fork_exe : String?
        if named = ENV["BURL_BACKEND"]?.presence
          return File.executable?(named) ? named : nil
        end
        beside = Process.executable_path.try { |exe| File.join(File.dirname(exe), "burl-backend") }
        return beside if beside && File.executable?(beside)
        Process.find_executable("burl-backend")
      end

      # The host key every notebook is served under.
      getter host_key : Serve::HostKey

      # The statement stored for the root the file at `path` reads, when it
      # verifies for this host key; nil for none, or a file that reads no
      # root.
      private def stored_statement(path : String) : Serve::HostStatement::Held?
        root = @identity.for_file(path) || return nil
        sent = Serve::HostStatement.stored(root, @host_key.pair) || return nil
        Serve::HostStatement::Held.new(root.fingerprint, sent)
      end

      # Whether notebook `name` serves a statement by the root its file reads
      # for this host key.
      def statement_held?(name : String) : Bool
        entry = entry!(name, "this computer's key cannot be signed for it")
        root = @identity.for_file(entry.database.path) || return false
        held = entry.host.host_statement || return false
        held.root == root.fingerprint && Serve::HostStatement.verify?(root, @host_key.pair.public_key, held.sent)
      end

      # What notebook `name`'s row says about this computer's key (plan
      # 2622, HK5b): `statement_held?`, or nil when it is not being served or
      # its file reads no root, so there is nothing to sign.
      def key_signed(name : String) : Bool?
        entry = @entries[name]? || return nil
        return nil unless @identity.for_file(entry.database.path)
        statement_held?(name)
      end

      # What a caller needs to sign home's root's statement for notebook
      # `name` (plan 2622, HK5): the root its file reads, this host key's
      # fingerprint, whether the notebook serves one, and when the stored one
      # was made. Read only.
      def statement_ask(name : String) : StatementAsk
        entry = entry!(name, "this computer's key cannot be signed for it")
        root = @identity.for_file(entry.database.path)
        after = root.try { |r| Serve::HostStatement.read(Serve::HostStatement.path(r.fingerprint)).try(&.sent.made_at) }
        StatementAsk.new(root.try(&.fingerprint), @host_key.pair.fingerprint, statement_held?(name), after)
      end

      # Keeps a statement the caller signed for notebook `name`: checked
      # against the root this service reads for that file and the key pair
      # it serves with, stored, and served by every notebook whose file
      # reads that root, whose names it returns in sorted order. Nothing is
      # written when it does not check, or when the file reads no root.
      def keep_statement(name : String, made_at : Int64, signature : Bytes) : Array(String)
        entry = entry!(name, "this computer's key cannot be signed for it")
        path = entry.database.path
        root = @identity.for_file(path) || raise Refused.new(
          "the router service reads no identity for #{path}, so it has no root to keep a statement for; " \
          "set identity up for that file as the user the service runs as, then try again")
        kept = begin
          Serve::HostStatement.keep(root, @host_key.pair, Serve::HostStatement::Sent.new(made_at, signature))
        rescue ex : ArgumentError
          raise Refused.new(ex.message.to_s)
        end
        held = Serve::HostStatement::Held.new(root.fingerprint, kept)
        @entries.compact_map do |each_name, each|
          next unless @identity.for_file(each.database.path).try(&.fingerprint) == root.fingerprint
          each.host.host_statement = held
          each_name
        end.sort!
      end

      # The asker names itself and the caller prints or draws the name, so it
      # is listed in `display_name`'s cut and cleaned form (L1).
      # The pair requests waiting in any served notebook, with what the
      # caller needs to answer each: the notebook's id, and the root this
      # service reads as home for its file (nil when it reads none).
      def pairs : Array(Pending)
        @entries.flat_map do |name, entry|
          notebook = Identity::Link.notebook_of(entry.database.db)
          home = @identity.for_file(entry.database.path)
          entry.host.pair_requests.map do |request|
            left = (Serve::PairRequests::LIFETIME - (Time.utc - request.at)).total_seconds.to_i.clamp(0, Int32::MAX)
            Pending.new(name, entry.database.path, notebook, request.id, request.root.fingerprint, Identity::Link.display_name(request.root.name),
              request.address, home.try(&.fingerprint), left)
          end
        end
      end

      # Accepts the waiting request `id` with `half`, home's half signed by
      # the caller; the notebook it was in. The `Host` checks the half
      # against home's root before it writes anything.
      def accept_pair(id : String, half : Bytes) : String
        name, entry = holder_of(id)
        begin
          entry.host.accept_pair_half!(id, half)
        rescue ex : ArgumentError
          raise Refused.new(ex.message.to_s)
        end
        name
      end

      # The keys linked in notebook `name`, for the window's page (plan 1629,
      # ROUTER-5): each with whether this notebook's Stop list stops it and,
      # when this service has seen it sign in since it started, when.
      def links(name : String) : Array(LinkRow)
        entry = @entries[name]? || raise Refused.new("#{name} is not being served, so its links cannot be listed")
        id = Identity::Link.notebook_of(entry.database.db)
        home = @identity.for_file(entry.database.path).try(&.fingerprint)
        Identity::Link.machines(entry.database.db, home).select(&.state.linked?).map do |machine|
          LinkRow.new(machine.fingerprint, machine.name, @stopped.stopped?(machine.fingerprint, id),
            entry.host.signed_seen(machine.fingerprint).try(&.to_unix), entry.host.asked_code_at(machine.fingerprint).try(&.to_unix))
        end
      end

      # The Stop list entry for `key` in notebook `name`, set or cleared; the
      # window's Stop and Start. Only this notebook's list moves.
      def stop_key(name : String, key : String, stop : Bool) : Bool
        entry = @entries[name]? || raise Refused.new("#{name} is not being served, so its Stop list cannot be changed")
        id = Identity::Link.notebook_of(entry.database.db)
        begin
          stop ? @stopped.stop!(key, id) : @stopped.start!(key, id)
        rescue ex : Serve::Stopped::Unreadable
          raise Refused.new(ex.message.to_s)
        end
        entry.host.end_stopped_phones
        stop
      end

      # Notebook `name`'s code and the seconds it has left, while one shows;
      # an empty code and 0 while none shows, and never starting one. A
      # window from before PF1 reads this first on every reload and gives up
      # the whole page on a refusal, so it answers rather than refuses, and
      # that window still lists requests and keys (plan 2583, PF1).
      # `#code_state` is the answer that says whether a code shows.
      def code(name : String) : {String, Int32}
        entry = @entries[name]? || raise Refused.new("#{name} is not being served, so it has no code")
        return {"", 0} unless entry.gate.showing?
        {entry.gate.code, entry.gate.seconds_remaining}
      end

      # Whether notebook `name`'s code shows (plan 2583, PF1). Reading it
      # never starts one: only `#show_code` does.
      def code_state(name : String) : CodeState
        state_of(name, entry!(name, "it has no code"))
      end

      # Starts `name`'s code showing for `Serve::Gate::SHOW_FOR`, or starts
      # that span over.
      def show_code(name : String) : CodeState
        entry = entry!(name, "it has no code")
        entry.gate.show!
        state_of(name, entry)
      end

      def hide_code(name : String) : CodeState
        entry = entry!(name, "it has no code")
        entry.gate.hide!
        state_of(name, entry)
      end

      private def state_of(name : String, entry : Entry) : CodeState
        entry.host.end_stopped_phones
        home = @identity.for_file(entry.database.path).try(&.fingerprint)
        left = entry.gate.showing_seconds_left
        return CodeState.new(false, nil, nil, nil, home) unless left
        CodeState.new(true, entry.gate.code, entry.gate.seconds_remaining, left, home, entry.host.phone_asked_sentence("it"))
      end

      # Notebook `name`: whether a phone's changes come back into it, the changes waiting in it for the
      # person (what `serve` says it carries), and the forks it holds for a phone.
      def receiving(name : String) : Receiving
        entry = entry!(name, "it has nothing to receive")
        Receiving.new(entry.host.receive_enabled?, Serve.carry_counts(entry.database)[0], held_fork_ids(entry).size)
      end

      # The forks notebook `name` holds for a phone, newest first. Without
      # `sized` their bytes are not read, and the answer is quick.
      def held_forks(name : String, sized : Bool = true) : Array(HeldFork)
        entry = entry!(name, "it holds no forks")
        unless sized
          return Fork.listed_forks(entry.database).map { |fork| HeldFork.new(fork.copy_id, fork.note, fork.created_at, fork.consumed_at, nil) }
        end
        count = @counts[name]? || (@counts[name] = Fork::Count.new(entry.database.path, @count_forks))
        found = begin
          count.wait
        rescue ex
          ex
        end
        @counts.delete(name) if @counts[name]?.same?(count)
        # Another file may stand at the path by now, under a new entry.
        raise Refused.new("#{name} is not being served, so it holds no forks") if @entries[name]?.try(&.database) != entry.database
        if found.is_a?(Exception)
          why = count.stopped? ? "the count was stopped to compact it; ask again" : found.message
          raise Refused.new("what #{name}'s forks hold could not be counted: #{why}")
        end
        found.map { |held| HeldFork.new(held.copy_id, held.note, held.created_at, held.consumed_at, held.bytes) }
      end

      # Forgets one of them; false when it was already gone, or is not one a phone was served.
      def forget_fork(name : String, copy_id : String) : Bool
        entry = entry!(name, "it holds no forks")
        return false unless held_fork_ids(entry).includes?(copy_id)
        entry.database.forget_copy!(copy_id)
      end

      private def entry!(name : String, why : String) : Entry
        @entries[name]? || raise Refused.new("#{name} is not being served, so #{why}")
      end

      private def held_fork_ids(entry : Entry) : Array(String)
        served = Fork.served_ids(entry.database)
        entry.database.published_copies.map(&.copy_id).select { |id| served.includes?(id) }
      end

      # Ends `key`'s key in notebook `name` with `signature`, home's (see
      # `Host#revoke_key!`); the rows written, 0 for a revocation already
      # there. A key that is not a complete link there is refused, so a typo
      # in a fingerprint reads as one.
      def revoke_key(name : String, key : String, signature : Bytes) : Int32
        entry = @entries[name]? || raise Refused.new("#{name} is not being served, so its keys cannot be ended")
        begin
          entry.host.revoke_key!(key, signature)
        rescue ex : ArgumentError
          raise Refused.new(ex.message.to_s)
        end
      end

      # Refuses the waiting request `id`; the notebook it was in.
      def refuse_pair(id : String) : String
        name, entry = holder_of(id)
        entry.host.refuse_pair!(id)
        name
      end

      private def holder_of(id : String) : {String, Entry}
        @entries.each do |name, entry|
          return {name, entry} if entry.host.pair_requests.any? { |request| request.id == id }
        end
        raise Refused.new("no pair request #{id} is waiting: it expired, or was answered")
      end

      def unserve(name : String) : Nil
        if entry = @entries.delete(name)
          @phone_starts[name] = entry.gate.phone_starts
          count = @counts.delete(name)
          # The host first, so its advert says goodbye before the notebook
          # closes.
          entry.host.close
          # The count lets go of the file first, so the close below is the last.
          count.try(&.stop)
          entry.database.close
        end
      end

      def state(name : String) : String?
        @entries.has_key?(name) ? "serving" : nil
      end

      # Compacts the notebook named NAME, or every one being served, one
      # after the other. The process stands still for each (see
      # `Serve::Compaction`).
      def compact(name : String?, force : Bool) : Array(Compacted)
        names = name ? [name] : @entries.keys
        names.map do |each|
          # A compaction waits for no count: each is stopped, one asked meanwhile too.
          while count = @counts.delete(each)
            count.stop
          end
          entry = @entries[each]? || raise Refused.new("#{each} is not being served, so there is nothing open to compact")
          outcome = Serve::Compaction.run(entry.database, force)
          Compacted.new(each, outcome.state, outcome.bytes_before, outcome.bytes_after, outcome.seconds)
        end
      end

      # Stops answering every notebook, and closes them. With `compact`,
      # each notebook that needs it is compacted first (Paul, 2026-11-22:
      # "Only when serve stops"), so a unit's stop is when a router that
      # runs all the time gives its garbage back.
      def close(compact : Bool = false) : Array(Compacted)
        done = compact ? compact(nil, false) : [] of Compacted
        @entries.keys.each { |name| unserve(name) }
        done
      end

      # Each notebook being served, with its code state, for the terminal.
      def code_states : Array({String, CodeState})
        @entries.map { |name, entry| {name, state_of(name, entry)} }
      end

      # One request on the router's port: to the notebook its path names,
      # or a 404 that says what a router answers and names no notebook.
      def call(context : HTTP::Server::Context) : Nil
        if entry = entry_for(context.request.path)
          entry.host.call(context)
        else
          context.response.status_code = 404
          context.response.content_type = "text/plain"
          context.response.headers[Serve::Host::REFUSAL_HEADER] = Serve::Host::REFUSED_NOT_SERVED
          context.response.print("no notebook is served at this address; a router answers #{PREFIX}<name>/\n")
        end
      end

      private def entry_for(path : String) : Entry?
        return nil unless path.starts_with?(PREFIX)
        name = path[PREFIX.size..].partition('/')[0]
        @entries[name]?
      end
    end
  end
end

require "./hosts_sign_in"
require "./hosts_code_uses"
