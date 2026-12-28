require "digest/sha256"
require "json"
require "../device_id"
require "../write_transaction"

module Burl
  module Recipe
    # Whether this machine has accepted a recipe's text to run (Paul,
    # 2026-10-11: "Yes, per machine, as guidance is"; an unaccepted
    # recipe "lints and can be read, but it neither runs nor appears in
    # the calendar"). Preview needs no acceptance: it writes nothing.
    #
    # What is accepted is the text with each [[link]] resolved to the
    # note it names, so a rename that only rewrites a recipe's links
    # keeps it accepted (Paul, 2026-10-15: "Stays accepted, for link-only
    # rewrites"), and any other edit does not.
    #
    # **It covers the verb notes the recipe reaches** (slice 4a). Each verb
    # note it calls, at any depth, is hashed the same way and stored with
    # the acceptance (`recipe_acceptance.reach`, v35), so an edit to one
    # un-accepts every recipe that reaches it (430's slice 4 AC), and
    # `#changed_verb` can say which verb and which of the recipe's lines
    # reaches it (Paul, REVIEW 1528 item 1). Per recipe, not per verb
    # (item 2, "Per recipe: accepted for the recipe you read it with"):
    # accepting one recipe accepts nothing for another that calls the
    # same verb.
    class Acceptance
      # Whether run and step through wait until the recipe is accepted. Off
      # for now (Paul, 2026-12-21: "Lets disable it for now"; plan 430,
      # ACCEPTOFF). Everything else here stays as it was, and a schedule
      # still runs only an accepted recipe. The window asks once before a run
      # by hand of a recipe that is not accepted as it reads, whatever this
      # says (REVIEW 3101); on, it brings back the bar's "not accepted" and
      # its dimmed buttons. A rename of a table's heading keeps the accept
      # (`#carrying`).
      class_property? gates_runs : Bool = false

      def initialize(@db : Merkle::Session, @notes : Notes, @device_id : String = DeviceId.current)
      end

      # Which todo.txt lines start a recipe by themselves on this computer.
      getter lines : TodoLines { TodoLines.new(@notes, @device_id) }

      # The reach entry that says the recipe, or a verb note it reaches, finds
      # across the notebook (note 3044). It is signed with the rest, so an
      # accept made without it, by an older burl included, does not cover such
      # a step. No note's stable id holds a colon.
      READS_NOTEBOOK = "reads:notebook"

      # Whether `reach`, as `#reach_of` gives it, has that entry.
      def self.reads_notebook?(reach : Hash(String, String)) : Bool
        reach.has_key?(READS_NOTEBOOK)
      end

      # The hash `body` is accepted under: SHA-256 over the text an
      # acceptance covers (`BurlRecipe::Accept.text`: the body without its
      # Example: and Background: blocks, ruling 11), with every link written
      # as the stable id of the note it resolves to, or its own text when it
      # resolves to nothing. A body with no example is hashed as written, as
      # 1.80.2 hashed it.
      #
      # A link in a `Doc:` line is written as its words, its hidden id left
      # out (plan 430 backlog (o); Paul, 2026-12-05: "Read a Doc line's
      # links as their words"). A Doc line does nothing, so a note it names
      # being made, or renamed to that title and bound, does not take the
      # acceptance back; editing its words still does. A recipe accepted
      # before this whose Doc line linked a note asks once to be accepted
      # again.
      #
      # `resolve` reads the links, the notebook's own reader by default.
      def hash_of(body : String, resolve : Proc(WikiLinks::Ref, Int64?)? = nil) : String
        body = BurlRecipe::Accept.text(body)
        docs = Acceptance.doc_spans(body)
        resolved = String.build do |io|
          at = 0
          WikiLinks.extract(body).each do |ref|
            io << body[at...ref.start]
            if docs.any? { |span| span.includes?(ref.start) }
              io << Acceptance.words(body, ref)
            else
              stable = (resolve ? resolve.call(ref) : @notes.resolve_ref(ref)).try { |id| @notes.find(id).try(&.stable_id) }
              io << (stable ? "[[##{stable}]]" : body[ref.start, ref.size])
            end
            at = ref.start + ref.size
          end
          io << body[at..]
        end
        Digest::SHA256.hexdigest(resolved)
      end

      # Each `Doc:` line of `body`, as the range of its characters.
      def self.doc_spans(body : String) : Array(Range(Int32, Int32))
        spans = [] of Range(Int32, Int32)
        at = 0
        body.split('\n').each do |line|
          spans << (at...(at + line.size)) if line.lstrip.starts_with?("Doc:")
          at += line.size + 1
        end
        spans
      end

      # A link as its words: as written, with a bound link's `::<id>` left
      # out, so binding it changes nothing.
      def self.words(body : String, ref : WikiLinks::Ref) : String
        whole = body[ref.start, ref.size]
        return whole unless ref.id
        from = ref.id_at - ref.start
        whole[0, from] + whole[(from + WikiLinks::ID_SUFFIX_SIZE)..]
      end

      # Whether the recipe's text, and every verb note it reaches as it
      # reads now, is what this machine accepted.
      def accepted?(note_id : Int64) : Bool
        note = @notes.find(note_id) || return false
        recipe_hash, reach = stored(note) || return false
        return false unless recipe_hash == hash_of(note.body)
        accepted_reach = reach || return false
        reach_of(note.body).all? { |stable, hash| accepted_reach[stable]? == hash }
      end

      # The same of texts already read: whether `note` as it is given, whose
      # hash is `hash`, and every verb note it reaches as `vocabulary` read it,
      # are what this machine accepted. Each verb note's text is `verbs`',
      # so what is compared is what will run (`DueRead`).
      def accepted_as_read?(note : Note, hash : String, vocabulary : Vocabulary, verbs : Hash(Int64, Note)) : Bool
        recipe_hash, reach = stored(note) || return false
        return false unless reach && recipe_hash == hash
        read = mark_reading!({} of String => String, note.body, vocabulary.library,
          BurlRecipe::Accept.calls(note.body, vocabulary.library).flat_map { |call| reached(vocabulary.library, call.callee) }
            .compact_map { |id| verbs[id]?.try(&.body) })
        return false unless read.all? { |key, value| reach[key]? == value }
        BurlRecipe::Accept.calls(note.body, vocabulary.library).all? do |call|
          reached(vocabulary.library, call.callee).all? do |id|
            # burl's own list verbs are part of the app and no note, so
            # there is nothing of theirs to accept.
            next true if BurlRecipe::Stdlib.own?(id)
            verb = verbs[id]?
            !verb.nil? && reach[verb.stable_id]? == hash_of(verb.body, vocabulary.resolve)
          end
        end
      end

      # The notes this computer holds an accept for, whether or not their
      # text is still the accepted one (`#accepted?`). A row that does not
      # verify (`#row`) is no accept, and its note is not listed.
      def accepted_ids : Array(Int64)
        rows = @db.query_all("SELECT n.id, n.stable_id FROM recipe_acceptance a " \
                             "JOIN notes n ON n.stable_id = a.note_stable_id " \
                             "WHERE a.device = ? ORDER BY n.id", @device_id, as: {Int64, String})
        rows.compact_map { |(id, stable_id)| id if row(stable_id) }
      end

      # When this machine accepted the recipe, as the wall-clock fields of
      # its local time (the form `Schedule` takes a clock in), or nil when
      # it never did. An occurrence from before this is not due.
      def accepted_at(note_id : Int64) : Time?
        note = @notes.find(note_id) || return nil
        raw = row(note.stable_id).try(&.[2]) || return nil
        utc = Time.parse_iso8601(raw) rescue return nil
        local = utc.to_local
        Time.utc(local.year, local.month, local.day, local.hour, local.minute)
      end

      # When the recipe's own text is as accepted but a verb note it
      # reaches is not, that verb note's id and the recipe line whose call
      # reaches it (the first such line); nil otherwise -- accepted, never
      # accepted, or the recipe itself edited.
      def changed_verb(note_id : Int64) : {Int64, Int32}?
        note = @notes.find(note_id) || return nil
        recipe_hash, reach = stored(note) || return nil
        return nil unless recipe_hash == hash_of(note.body)
        accepted_reach = reach || {} of String => String
        library = Vocabulary.of(@notes).library
        BurlRecipe::Accept.calls(note.body, library).each do |call|
          reached(library, call.callee).each do |verb|
            found = @notes.find(verb) || next
            return {verb, call.line} unless accepted_reach[found.stable_id]? == hash_of(found.body)
          end
        end
        nil
      end

      # What accepting `body` now would record: its own hash, and each verb
      # note it reaches, stable id to hash.
      def fingerprint(body : String) : {String, Hash(String, String)}
        {hash_of(body), reach_of(body)}
      end

      # Accepts the note's text, and every verb note it reaches, as they
      # are now, on this machine. With `shown`, only when that is what it
      # would record (`#fingerprint`): what a person read before clicking
      # accept, so a verb note another process wrote in between is not
      # accepted unseen (plan 430, V3). Read inside the write lock, so
      # nothing lands between the check and the write. True when it wrote.
      #
      # The row is signed with this computer's key, which is seen to, and
      # made when there is none, before the write window opens. Raises
      # `AcceptSignature::NoKey`, and records nothing, when there is no key
      # and none can be made.
      def accept!(note_id : Int64, shown : {String, Hash(String, String)}? = nil) : Bool
        wrote = false
        AcceptSignature.ready!
        WriteTransaction.open(@db) do |conn|
          # The reads go through the transaction's own connection: a notebook
          # that was never saved has no other (note 2945).
          found = @notes.on_connection(conn) do
            note = @notes.find(note_id) || next
            {note, fingerprint(note.body)}
          end
          note, now = found || next
          next if shown && shown != now
          notebook = conn.query_one("SELECT id FROM notebook_identity", as: String)
          hash = Merkle.bin(now[0])
          reach = now[1].to_json
          at = AcceptSignature.now
          signature = AcceptSignature.sign(Acceptance.claim(notebook, note.stable_id, hash, reach, @device_id, at))
          wrote = true
          conn.exec(<<-SQL, note.stable_id, @device_id, hash, reach, at, signature)
            INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach, accepted_at, signature)
            VALUES (?, ?, ?, ?, ?, ?)
            ON CONFLICT(note_stable_id, device)
              DO UPDATE SET recipe_hash = excluded.recipe_hash,
                            reach = excluded.reach,
                            accepted_at = excluded.accepted_at,
                            signature = excluded.signature
            SQL
        end
        wrote
      end

      # Runs the block, the window's save of what a person typed into note
      # `note_id`, which now reads `typed`, and accepts it as read and accept
      # would (note 2979). Only for that save, inside its write window, so the
      # text and the accept land together, or neither.
      #
      # It vouches only when the note held nothing but white space, or what
      # was accepted, and reads as `typed` afterwards: a save that merged
      # another writer's lines vouches for nothing. Every verb note it reaches
      # has to be accepted or typed here already. The time of the first accept
      # stays, since a schedule counts from it.
      #
      # A verb note that was accepted only as part of a recipe has no row of
      # its own (REVIEW 3101). A typed save of it, built on the exact text
      # such a recipe reaches, renews those recipes and no other, and makes
      # no row for the verb note itself.
      def vouching(note_id : Int64, typed : String, built_on : String, &) : Nil
        before = @notes.find(note_id)
        # A note changed under the buffer is merged by this save, and no
        # part of a merge is vouched for, whoever's lines win.
        same = !before.nil? && hash_of(before.body) == hash_of(built_on)
        stood = same && accepted?(note_id)
        own = same && !before.nil? && before.format == FORMAT && (stood || before.body.blank?)
        # The recipes accepted here as they stand that reach this note.
        held = same && before && before.format == FORMAT ? holding(Set{before.stable_id}) : [] of {Int64, Set(String)}
        may = own || !held.empty?
        yield
        return unless may
        note = @notes.find(note_id) || return
        # A stored link can carry its note's id, which the hash reads as the same text.
        return unless hash_of(note.body) == hash_of(typed)
        return if own && !record_typed(note)
        typed_here = {note.stable_id => hash_of(note.body)}
        held.each do |held_id, _|
          next if held_id == note_id
          @notes.find(held_id).try { |recipe| record_typed(recipe, typed_here) }
        end
      end

      # Writes the row for `note` as it stands, when every verb note it
      # reaches is one this computer accepted as it now is.
      #
      # `typed` is the note this save typed, stable id to hash: it is read
      # as typed here, whether it has a row of its own or not.
      private def record_typed(note : Note, typed : Hash(String, String) = {} of String => String) : Bool
        hash, reach = fingerprint(note.body)
        before = stored(note).try(&.[1])
        covered = reach.all? do |stable, verb_hash|
          # What was typed here is read, the find across included.
          next true if stable == READS_NOTEBOOK
          before.try(&.[stable]?) == verb_hash || own_hash(stable) == verb_hash || typed[stable]? == verb_hash
        end
        return false unless covered
        sign_typed(note, Merkle.bin(hash), reach.to_json)
      end

      # The signed row of a typed save, at the time of the accept this computer
      # already made of the note, else now. With no key to sign with there is
      # no row, and the save goes through: the recipe asks, as before.
      private def sign_typed(note : Note, hash : Bytes, reach : String) : Bool
        notebook = @db.query_one?("SELECT id FROM notebook_identity", as: String) || return false
        at = row(note.stable_id).try(&.[2]) || AcceptSignature.now
        signature = AcceptSignature.sign(Acceptance.claim(notebook, note.stable_id, hash, reach, @device_id, at,
          AcceptSignature::Kind::Typed))
        @db.exec(<<-SQL, note.stable_id, @device_id, hash, reach, at, signature)
          INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach, accepted_at, signature)
          VALUES (?, ?, ?, ?, ?, ?)
          ON CONFLICT(note_stable_id, device)
            DO UPDATE SET recipe_hash = excluded.recipe_hash,
                          reach = excluded.reach,
                          accepted_at = excluded.accepted_at,
                          signature = excluded.signature
          SQL
        true
      rescue AcceptSignature::NoKey
        false
      end

      # The hash this computer accepted for the note itself.
      private def own_hash(stable_id : String) : String?
        row(stable_id).try { |found| Merkle.hex(found[0]) }
      end

      # Runs the block, burl's own rewrite of the notes `changing`, and keeps the
      # accept of each recipe that it reaches, whether the step is the recipe's
      # or a verb's it calls (slice 3, note 2892). Only for the code that makes
      # the rewrite, inside its write window, so the texts and the accepts
      # land together.
      #
      # A recipe is judged by itself, against what stood before any note was
      # written: it and every verb it reaches were as accepted, each changed
      # note is the same but for what a rewrite may change (`Carry.same?`), it
      # reaches the same verbs, and no step of them has lost what it found. The
      # time stays, since a new one would change from when the schedule counts.
      def carrying(changing : Array(Int64), &) : Nil
        before = changing.compact_map { |id| @notes.find(id) }.to_h { |note| {note.stable_id, note} }
        held = holding(before.keys.to_set)
        yield
        return if held.empty?
        vocabulary = Vocabulary.of(@notes)
        held.each do |note_id, reach|
          note = @notes.find(note_id) || next
          now = fingerprint(note.body)
          next unless now[1].keys.to_set == reach
          covered = reach + Set{note.stable_id}
          covered.delete(READS_NOTEBOOK)
          next unless covered.all? { |stable| carries?(before[stable]?, stable, vocabulary) }
          # The accept goes on under the time it was given, signed again for
          # the text burl just wrote. Its row verified before the rewrite ran
          # (`#holding`) and is read once more here; with no key by now the
          # row stays as it was, which the new text no longer matches. That
          # read is what keeps a rewrite from ever making this computer's
          # key: it is false without one. `sign_again` cannot make one
          # either, as a second guard.
          found = signed_row(note.stable_id) || next
          at = found[2]
          notebook = @db.query_one?("SELECT id FROM notebook_identity", as: String) || next
          hash = Merkle.bin(now[0])
          carried = now[1].to_json
          signature = AcceptSignature.sign_again(Acceptance.claim(notebook, note.stable_id, hash, carried, @device_id, at,
            found[3])) || next
          @db.exec("UPDATE recipe_acceptance SET recipe_hash = ?, reach = ?, signature = ? WHERE note_stable_id = ? AND device = ?",
            hash, carried, signature, note.stable_id, @device_id)
        end
      end

      # The recipes accepted here as they stand that are one of `notes` or reach
      # one, each with the verbs it reaches.
      private def holding(notes : Set(String)) : Array({Int64, Set(String)})
        rows = @db.query_all(<<-SQL, @device_id, as: {Int64, String, String?})
          SELECT n.id, n.stable_id, a.reach FROM recipe_acceptance a
          JOIN notes n ON n.stable_id = a.note_stable_id WHERE a.device = ?
          SQL
        rows.compact_map do |(id, stable, raw)|
          reach = raw ? parse_reach(raw) || next : {} of String => String
          covered = reach.keys.to_set
          next unless notes.includes?(stable) || notes.intersects?(covered)
          {id, reach_of(@notes.find(id).not_nil!.body).keys.to_set} if accepted?(id)
        end
      end

      # Whether note `stable`, which was `was` when it is one of those changed,
      # still does what was accepted.
      private def carries?(was : Note?, stable : String, vocabulary : Vocabulary) : Bool
        id = was.try(&.id) || @db.query_one?("SELECT id FROM notes WHERE stable_id = ?", stable, as: Int64) || return false
        now = @notes.find(id) || return false
        return false unless was.nil? || was.body == now.body || Carry.same?(was.body, now.body, now.format, vocabulary, id)
        PlaceRefs.lost_marks(@notes, now.body, Recipe.step_reads(now.body, now.format, vocabulary, id), vocabulary).all?(&.info)
      end

      # The same as `#reach_of`, with each verb note's text as `vocabulary`
      # read it, which is what a run holding it runs.
      def reach_read(body : String, vocabulary : Vocabulary) : Hash(String, String)
        library = vocabulary.library
        reach = {} of String => String
        texts = [] of String
        BurlRecipe::Accept.calls(body, library).each do |call|
          reached(library, call.callee).each do |verb|
            found = @notes.find(verb) || next
            text = library.body(verb) || next
            texts << text
            reach[found.stable_id] = hash_of(text, vocabulary.resolve)
          end
        end
        mark_reading!(reach, body, library, texts)
      end

      # The verb notes `body` reaches at any depth, each stable id to its
      # hash now: through the recipe's steps and its own verbs', never an
      # example's (`BurlRecipe::Accept.calls`).
      def reach_of(body : String) : Hash(String, String)
        library = Vocabulary.of(@notes).library
        reach = {} of String => String
        texts = [] of String
        BurlRecipe::Accept.calls(body, library).each do |call|
          reached(library, call.callee).each do |verb|
            found = @notes.find(verb) || next
            texts << found.body
            reach[found.stable_id] = hash_of(found.body)
          end
        end
        mark_reading!(reach, body, library, texts)
      end

      # What "read and accept" shows (REVIEW 1528, frame
      # vn-accept-transitive): each verb note `note_id` reaches, once, in
      # the order a reader meets it -- the recipe's calls in line order,
      # each followed by what it calls -- with its depth (1 for one the
      # recipe calls) and whether it changed since this machine accepted the
      # recipe. A recipe never accepted here marks none changed: there is
      # no acceptance for anything to have changed since.
      def reach_report(note_id : Int64) : Array({Int64, Int32, Bool})
        note = @notes.find(note_id) || return [] of {Int64, Int32, Bool}
        row = stored(note)
        accepted_reach = row ? (row[1] || {} of String => String) : nil
        library = Vocabulary.of(@notes).library
        report = [] of {Int64, Int32, Bool}
        seen = Set(Int64).new
        BurlRecipe::Accept.calls(note.body, library).each do |call|
          report_walk(library, accepted_reach, call.callee, 1, seen, report)
        end
        report
      end

      private def report_walk(vocabulary : BurlRecipe::Vocabulary, accepted : Hash(String, String)?, verb : Int64,
                              depth : Int32, seen : Set(Int64), report : Array({Int64, Int32, Bool})) : Nil
        return if seen.includes?(verb)
        seen << verb
        found = @notes.find(verb) || return
        report << {verb, depth, accepted ? accepted[found.stable_id]? != hash_of(found.body) : false}
        vocabulary.calls[verb]?.try(&.each { |call| report_walk(vocabulary, accepted, call.callee, depth + 1, seen, report) })
      end

      # Puts `READS_NOTEBOOK` in `reach` when a step of the recipe `body`, or of
      # the verb notes' `texts`, finds across the notebook.
      private def mark_reading!(reach : Hash(String, String), body : String, library : BurlRecipe::Vocabulary,
                                texts : Array(String)) : Hash(String, String)
        across = ([BurlRecipe::Accept.text(body)] + texts).any? do |text|
          BurlRecipe::Calls.step_reads(text, library).any? { |read| BurlRecipe::Find.across?(read.signature) }
        end
        reach[READS_NOTEBOOK] = "1" if across
        reach
      end

      # `verb` and every verb note it calls, at any depth, each once.
      private def reached(vocabulary : BurlRecipe::Vocabulary, verb : Int64) : Array(Int64)
        seen = [] of Int64
        queue = [verb]
        while at = queue.shift?
          next if seen.includes?(at)
          seen << at
          vocabulary.calls[at]?.try(&.each { |call| queue << call.callee })
        end
        seen
      end

      # The stored row for `note` on this device: the recipe's hash, and
      # its reach. The reach is nil when it does not read as a JSON object
      # of strings, which `#accepted?` refuses: a reach that cannot be read
      # never accepts. A v34 row's NULL reads as `{}`, a reach of no verbs,
      # so a recipe that calls a verb note must be accepted again, and one
      # that calls none stays accepted.
      #
      # Only a row this computer's host key signed is one (`#row`).
      def stored(note : Note) : {String, Hash(String, String)?}?
        hash, raw, _ = row(note.stable_id) || return nil
        {Merkle.hex(hash), raw ? parse_reach(raw) : {} of String => String}
      end

      # The same reading on `conn`, for a caller inside its own write.
      def on(conn : DB::Connection) : Acceptance
        Acceptance.new(conn, @notes, @device_id)
      end

      # This computer's row under `stable_id`, as its hash, its reach as
      # stored and its time, when this computer's host key signed it as a
      # recipe's accept for this notebook, this note and exactly those three
      # (`AcceptSignature`). Any other row is none: one that came inside a
      # file, one from before format 46, one whose columns were changed
      # since, and a todo.txt line's record moved under a note's id. This is
      # the one read of a recipe's accept that decides anything.
      private def row(stable_id : String) : {Bytes, String?, String}?
        signed_row(stable_id).try { |(hash, reach, at, _)| {hash, reach, at} }
      end

      # How the recipe's row was accepted: `Kind::Recipe` by read and accept,
      # `Kind::Typed` by a typed save; nil when there is no accept.
      def accepted_how(note_id : Int64) : AcceptSignature::Kind?
        note = @notes.find(note_id) || return nil
        signed_row(note.stable_id).try(&.[3])
      end

      # Whether this computer accepted some text of the note before, whatever
      # the note reads now: it holds a row for it that it signed.
      def accepted_before?(note_id : Int64) : Bool
        note = @notes.find(note_id) || return false
        !signed_row(note.stable_id).nil?
      end

      # The row, and the way its signature says it was made.
      private def signed_row(stable_id : String) : {Bytes, String?, String, AcceptSignature::Kind}?
        found = @db.query_one?(<<-SQL, stable_id, @device_id, as: {Bytes, String?, String, Bytes?})
          SELECT recipe_hash, reach, accepted_at, signature FROM recipe_acceptance
           WHERE note_stable_id = ? AND device = ?
          SQL
        hash, raw, at, signature = found || return nil
        notebook = @db.query_one?("SELECT id FROM notebook_identity", as: String) || return nil
        kind = {AcceptSignature::Kind::Recipe, AcceptSignature::Kind::Typed}.find do |way|
          AcceptSignature.signed?(Acceptance.claim(notebook, stable_id, hash, raw, @device_id, at, way), signature)
        end
        kind ? {hash, raw, at, kind} : nil
      end

      # What a recipe's accept says, as its signature covers it. The reach
      # is the stored text itself, so a verb note added to it, taken from it
      # or given another hash is another accept.
      def self.claim(notebook : String, note_stable_id : String, hash : Bytes, reach : String?, device : String,
                     at : String, kind : AcceptSignature::Kind = AcceptSignature::Kind::Recipe) : AcceptSignature::Claim
        AcceptSignature::Claim.new(kind, notebook, note_stable_id, hash, reach || "", device, at)
      end

      private def parse_reach(raw : String) : Hash(String, String)?
        Hash(String, String).from_json(raw)
      rescue JSON::ParseException | TypeCastError
        nil
      end
    end
  end
end
