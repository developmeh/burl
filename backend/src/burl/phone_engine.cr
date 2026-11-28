require "file_utils"
require "burl-md"
require "./database"
require "./notes"
require "./attribution"
require "./serve"
require "./fork_fresh"

module Burl
  # What burl's Android app asks of the engine (plan 1507, SLICE
  # DROID-ENGINE): open the phone's copy of a notebook, publish it as pages
  # the app's WebView shows, and answer a question on one of those pages.
  # The JNI glue in `android/src/libburl.cr` is a thin wrapper over this
  # class, which lives here so it is specced on the desktop like the rest
  # of the engine.
  #
  # Nothing here is a second write path. A page is `Database#export_html`
  # with `answerable` set, so it draws what the desktop's publish draws.
  # An answer is `BurlMd.answer`, the edits burl-ui makes for the same tap,
  # written through `Notes#set_body_lines`, the body writer that keeps the
  # rows, links, hash and attribution together. So an answer typed on the
  # phone drains home like any other write.
  class PhoneEngine
    # Why an answer was not written, in words the app can show.
    class Refused < Exception
    end

    # A pull was refused because answers on this phone have not reached
    # home (plan 1507, SLICE DROID-QUEUE). Replacing the copy would lose
    # them, so nothing is pulled until a sync has sent them and home has
    # said it merged them.
    class Waiting < Refused
      getter count : Int32

      def initialize(@count : Int32)
        super("#{count} #{count == 1 ? "answer waits" : "answers wait"} on this phone, " \
              "so nothing was pulled: Sync sends #{count == 1 ? "it" : "them"} home first")
      end
    end

    # What a sync stopped during its send says (FIX F1): home merged
    # nothing, and the answers still wait here.
    SEND_CANCELLED = "the sync was cancelled while it was sending, so home merged nothing; " \
                     "your answers still wait on this phone"

    # The file beside a copy that says which of its answers home has
    # confirmed: the highest `attribution_writes` rowid that home holds.
    # It is written when a copy is pulled (everything in it came from home)
    # and when home confirms a send (everything up to the send). Every
    # answer the phone writes is a new row above it, so the rows above it
    # are the answers waiting. It sits beside the copy, not in it, so
    # nothing the phone keeps for itself is sent home.
    QUEUE_SUFFIX = ".queue"

    # The copy a pull replaced, and its root, as `COPY_ID<tab>ROOT` beside
    # the copy: the fork the NEXT pull asks home to retire. Never the copy
    # the phone holds (released v1.76.0, Paul's home log, 2026-11-22: a
    # sync retired the held fork before the new one's body arrived, the
    # download broke, and the copy it kept shared no tree with home).
    RETIRE_SUFFIX = ".retire"

    # The file beside a copy that says which of its remarks home holds:
    # the highest `annotations.id` that home has (slice REMARKS, REVIEW
    # 1908). `QUEUE_SUFFIX`'s rule for answers, kept apart because a remark
    # writes no `attribution_writes` row (NOTE 1906, measured), and because
    # remarks wait differently: Paul ruled that a remark never blocks a
    # pull (1908 item 8), so unsent remarks are carried into the fresh
    # copy (`.replace!`) where waiting answers refuse it.
    REMARKS_SUFFIX = ".remarks"

    getter db : Database

    # The directory the pages were last published into.
    getter pages_dir : String? = nil

    def initialize(@db : Database)
    end

    # Opens the copy at `path`, recording every write it makes as a
    # person's from burl-ui (`client ui`) on a machine called `host`. The
    # phone has to name itself: Android's hostname is `localhost`, which a
    # phone-written file measured on Paul's S24 recorded on 2026-11-18.
    # Unsigned until the phone holds its own key (SLICE DROID-KEY).
    #
    # The copy is migrated to this engine's format if it is older, as any
    # burl does; a newer one is refused by `Database.open`.
    #
    # `app_dir`, when given, is the app's own data directory, and `HOME`
    # and the XDG directories `Paths` reads are pointed inside it. An
    # Android app has no usable `HOME`: on Paul's S24 the first answer was
    # refused with "Unable to create directory: '/data/.cache'", because
    # `Database#save` takes its locks in `Paths.cache_dir` (2026-11-18).
    def self.open(path : String, host : String, app_dir : String? = nil) : PhoneEngine
      name = host.strip
      raise ArgumentError.new("the phone needs a name for its writes") if name.empty?
      app_dir.try { |dir| home!(dir) }
      ENV[Attribution::HOST_ENV_VAR] = name
      Attribution.process = Attribution.person("ui")
      new(Database.open(path))
    end

    # The environment `Paths` reads, all inside `dir`.
    def self.home!(dir : String) : Nil
      ENV["HOME"] = dir
      {"XDG_CONFIG_HOME" => "config", "XDG_CACHE_HOME" => "cache",
       "XDG_STATE_HOME" => "state", "XDG_DATA_HOME" => "data"}.each do |var, sub|
        full = File.join(dir, sub)
        Dir.mkdir_p(full)
        ENV[var] = full
      end
    end

    # Publishes the whole copy into `directory`, replacing what was there,
    # and returns the path of its index page, headed with `#notebook_title`.
    def publish(directory : String) : String
      FileUtils.rm_rf(directory)
      @db.export_html(directory, answerable: true, title: notebook_title)
      @pages_dir = directory
      File.join(directory, HtmlExport::INDEX_FILE)
    end

    # The notebook's name for the index page (Paul, REVIEW 1908 item 1, M1:
    # "each root says phone.burl"): the title of the note this copy is a
    # fork of, or of its one root note; nil, so the file's name, when there
    # is neither.
    def notebook_title : String?
      db = @db.db
      if top = db.query_one?("SELECT value FROM file_settings WHERE key = 'fork_of'", as: String)
        title = db.query_one?("SELECT title FROM notes WHERE stable_id = ?", top, as: String)
        return title if title && !title.strip.empty?
      end
      roots = db.query_all("SELECT title FROM notes WHERE parent_id IS NULL AND archived = 0 LIMIT 2", as: String)
      roots.size == 1 && !roots[0].strip.empty? ? roots[0] : nil
    end

    # Answers option `option` of question `question` (its place among the
    # note's questions, as the card names it) on note `note_id`, then
    # writes that note's page again. Returns the page's path. A stale
    # question, a missing note or question, or an open field (answered with
    # text, not a tap) is refused with `Refused`, and nothing is written.
    #
    # `want` is the state the tap asks for: true to choose the option,
    # false to take it back. When the option already has it, nothing is
    # written. So a tap delivered twice cannot undo itself, as a bare
    # toggle would: `BurlMd.answer` toggles a `{multi}` option (burl-support2's
    # break pass, 2026-11-19). A `{single}` choice is never taken back by a
    # tap, here as in burl-ui: `BurlMd.answer` makes no edit for a tap on
    # the chosen option, and another option is how the choice changes.
    def answer(note_id : Int64, question : Int32, option : Int32, want : Bool = true,
               signer : Identity::Signs? = nil) : String
      write_answer(note_id, question, option, signer) do |body, found, item|
        next [] of BurlMd::Edit if item.checked? == want
        begin
          BurlMd.answer(body, found, option)
        rescue ex : BurlMd::Error
          raise Refused.new(ex.message || "that option cannot be chosen with a tap")
        end
      end
    end

    # Fills short-answer field `option` ("Other: ___") of question
    # `question` with `text`, the answer sheet's Other field (plan 1507,
    # DROID-SCREENS; REVIEW 1588 §4 B). Under `{single}` the other options
    # are unticked, as on the desktop. Text the field cannot hold (empty,
    # two lines, or one that would read back as a different question) is
    # refused in `BurlMd`'s words, and nothing is written. Returns the
    # page's path, as `#answer` does.
    def answer_text(note_id : Int64, question : Int32, option : Int32, text : String,
                    signer : Identity::Signs? = nil) : String
      write_answer(note_id, question, option, signer) do |body, found, _item|
        begin
          BurlMd.answer(body, found, option, text)
        rescue ex : BurlMd::Error
          raise Refused.new(ex.message || "that answer cannot be written there")
        end
      end
    end

    # Writes a remark (a margin comment, ADR-0052) against line
    # `line_stable_id` of note `note_id`, authored by this phone's device
    # id (Paul, REVIEW 1908 item 7), and writes the note's page again.
    # Returns the page's path, as `#answer` does. Saved at once, for
    # `#write_answer`'s reason. It waits here until a sync sends it
    # (`.remarks_waiting_at`). An empty text, an archived note or a line
    # that is gone is refused with `Refused`, and nothing is written.
    def remark(note_id : Int64, line_stable_id : String, text : String) : String
      published_dir
      notes = Notes.new(@db.db)
      notes.find(note_id) || raise Refused.new("note #{note_id} is not in this copy")
      begin
        notes.annotate(note_id, line_stable_id, text)
      rescue ex : Annotations::Error
        raise Refused.new(ex.message || "the remark was not written")
      end
      @db.save
      page(note_id)
    end

    # Note `note_id`'s remarks in reading order (`Annotations#of`),
    # removed ones left out.
    def remarks(note_id : Int64) : Array(Annotations::Annotation)
      Notes.new(@db.db).annotations(note_id)
    end

    # Note `note_id`'s lines in order, `{stable_id, text}`: line `i` here is
    # source line `i + 1` of its page (`data-sourcepos`), which is how the
    # phone finds the line a remark is written on or marked against.
    def lines(note_id : Int64) : Array({String, String})
      # Every line keeps its place, so the index stays the source line; a
      # line with no id (none is written so) reads "" and cannot be remarked.
      Notes.new(@db.db).blocks.of(note_id).map { |block| {block.stable_id || "", block.text} }
    end

    # `#answer` and `#answer_text`'s one write: finds the note, the
    # question and the option, refuses a stale question, applies the edits
    # the block returns against the lines as stored, saves, and writes the
    # note's page again. `signer`, when given, is the phone's own key
    # (plan 1507, SLICE DROID-KEY AC 3): the write is signed by it, and it
    # is set for this write only, since on the phone it reaches the
    # Keystore through a JNI call that ends with this one.
    private def write_answer(note_id : Int64, question : Int32, option : Int32, signer : Identity::Signs?,
                             & : String, BurlMd::Question, BurlMd::Item -> Array(BurlMd::Edit)) : String
      published_dir
      notes = Notes.new(@db.db)
      note = notes.find(note_id) || raise Refused.new("note #{note_id} is not in this copy")
      body = note.body
      found = BurlMd.questions(body)[question]? || raise Refused.new("that question is no longer on this note")
      raise Refused.new("this question is closed") if found.state.stale?
      item = found.items[option]? || raise Refused.new("that option is no longer on this question")
      edits = yield body, found, item
      unless edits.empty?
        blocks = notes.blocks.of(note_id)
        lines = blocks.map { |b| {b.stable_id.as(String?), b.text} }
        edits.each do |edit|
          raise Refused.new("the note changed under the answer") unless lines[edit.line]?.try(&.[1]) == edit.before
          lines[edit.line] = {lines[edit.line][0], edit.after}
        end
        previous = Attribution.device_signer
        Attribution.device_signer = signer
        begin
          notes.set_body_lines(note_id, lines)
        ensure
          Attribution.device_signer = previous
        end
        # Saved at once (`Database#save` checkpoints the WAL into the
        # file): Android can kill the app at any moment after a tap, and
        # a copy taken off the phone must already hold the answer.
        @db.save
      end
      page(note_id)
    end

    # The page for `note_id`, written again into the published tree.
    def page(note_id : Int64) : String
      directory = published_dir
      @db.republish_html_page(directory, note_id)
      notes = Notes.new(@db.db)
      note = notes.find(note_id) || raise Refused.new("note #{note_id} is not in this copy")
      File.join(directory, HtmlExport::NOTES_DIR, HtmlExport.filename_for(note))
    end

    # The published tree, or `Refused` when nothing is published yet.
    # `#write_answer` and `#remark` call it before they write, because the
    # page they end on needs it: refused after the save, an answer stayed in
    # the copy while the app said it was refused (device run (e), plan 1507).
    private def published_dir : String
      @pages_dir || raise Refused.new("nothing is published yet")
    end

    # What one sync did: what home said of the answers sent (nil when the
    # copy was the first pull and there was nothing to send), and the fork
    # brought back, or nil when home said the copy is still current
    # (F5-B) and nothing was pulled.
    record Synced, sent : Serve::Client::Sent?, forked : Serve::Client::Forked?, answers : Int32 = 0,
      remarks : Int32 = 0

    # The phone's first pull, before it holds any copy: home's fork of the
    # note `stable_id` and its subtree, written to `path` (plan 1507,
    # DROID-PULL). Home is identified first and pinned on first use, so
    # every later sync is refused if a different machine answers.
    #
    # A copy already at `path` is replaced only when no answer in it is
    # waiting (`Waiting` otherwise, before anything is fetched). The fork
    # is written beside it and moved into place, so a pull that fails
    # leaves the copy as it was.
    #
    # `progress` is Client.fork's listener: a pull it stops leaves the copy
    # at `path` as it was.
    def self.pull_first(base_url : String, code : Serve::Client::Credential, stable_id : String, path : String,
                        progress : Proc(Int64, Int64, Bool)? = nil) : Serve::Client::Forked
      waiting = pending_at(path)
      raise Waiting.new(waiting) if waiting > 0
      reach(base_url) { Serve::Client.authenticate(base_url, code) }
      fresh = "#{path}.pulling"
      forked = Serve::Client.fork(base_url, code, stable_id, fresh, progress: progress, gzip: true)
      replace!(fresh, path)
      forked
    end

    # How many answers in the copy at `path` home has not confirmed: the
    # phone's write rows above the baseline in `path` + QUEUE_SUFFIX. With
    # no baseline (a copy pulled before DROID-QUEUE, or one pushed for a
    # test), every row this phone wrote counts, by its host name: a copy
    # that cannot say what home holds keeps its answers rather than risk
    # them. Read on a connection of its own, so it works whether or not an
    # engine has the copy open.
    def self.pending_at(path : String) : Int32
      return 0 unless File.exists?(path)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
        if baseline = baseline_of(path)
          db.query_one("SELECT count(*) FROM attribution_writes WHERE rowid > ?", baseline, as: Int64).to_i32
        else
          db.query_one("SELECT count(*) FROM attribution_writes WHERE host = ?", Attribution.host, as: Int64).to_i32
        end
      end
    end

    # The baseline recorded beside `path`, or nil when there is none or it
    # cannot be read.
    def self.baseline_of(path : String) : Int64?
      File.read("#{path}#{QUEUE_SUFFIX}").strip.to_i64?
    rescue File::Error
      nil
    end

    # Records `rowid` as what home holds of the copy at `path`, replacing
    # the file whole so a crash leaves the old baseline or the new one.
    def self.confirm!(path : String, rowid : Int64) : Nil
      temp = "#{path}#{QUEUE_SUFFIX}.part"
      File.write(temp, "#{rowid}\n")
      File.rename(temp, "#{path}#{QUEUE_SUFFIX}")
    end

    # The fork the copy at `path` replaced, `{copy id, its root}`, or nil
    # when none waits to be retired.
    def self.replaced(path : String) : {String, String}?
      file = "#{path}#{RETIRE_SUFFIX}"
      return nil unless File.exists?(file)
      copy_id, _, root = File.read(file).strip.partition('\t')
      copy_id.empty? || root.empty? ? nil : {copy_id, root}
    end

    # Records that the copy at `path` replaced the fork `copy_id`, whose
    # root was `root`, written whole as `.confirm!` writes its file.
    def self.replaced!(path : String, copy_id : String, root : String) : Nil
      temp = "#{path}#{RETIRE_SUFFIX}.part"
      File.write(temp, "#{copy_id}\t#{root}\n")
      File.rename(temp, "#{path}#{RETIRE_SUFFIX}")
    end

    # The highest write rowid in the database at `path`.
    def self.last_write(path : String) : Int64
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
        db.query_one("SELECT coalesce(max(rowid), 0) FROM attribution_writes", as: Int64)
      end
    end

    # Moves the fork at `fresh` into `path`, the one way a copy is
    # replaced, and records that home holds all of it. Refused while an
    # answer in the copy at `path` waits: this is the guard DROID-QUEUE's
    # rule rests on ("a pull never replaces the copy while an answer is
    # unconfirmed", Paul, REVIEW 1512 item 4), so no caller can skip it.
    # The copy must be closed.
    #
    # Unsent remarks do not refuse it (REVIEW 1908 item 8): they are read
    # out of the old copy first and written into the new one after it, so
    # they still wait there and go home on the next sync. Home's copy of a
    # remark it already holds is the same row (`Annotations.write` upserts
    # by stable_id), and a remark whose line home deleted lands retired,
    # bringing no line back.
    def self.replace!(fresh : String, path : String) : Nil
      waiting = pending_at(path)
      if waiting > 0 # rule:pullguard
        File.delete?(fresh)
        raise Waiting.new(waiting)
      end
      carried = unsent_remarks(path)
      {path, "#{path}-wal", "#{path}-shm"}.each { |old| File.delete?(old) }
      File.rename(fresh, path)
      confirm!(path, last_write(path))
      confirm_remarks!(path, last_remark(path))
      carry!(path, carried) unless carried.empty? # rule:remarkcarry
    end

    # How many remarks in the copy at `path` home does not hold: the rows
    # above the baseline in `path` + REMARKS_SUFFIX. With no baseline (a
    # copy pulled before slice REMARKS), every remark this phone wrote
    # counts, by its device id: the phone never wrote one before then.
    def self.remarks_waiting_at(path : String) : Int32
      unsent_remarks(path).size
    end

    # The remarks `.remarks_waiting_at` counts, as stored.
    def self.unsent_remarks(path : String) : Array(Annotations::Annotation)
      return [] of Annotations::Annotation unless File.exists?(path)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
        next [] of Annotations::Annotation unless db.query_one?(
                                                    "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'annotations'", as: Int32)
        rows = [] of Annotations::Annotation
        sql, arg = if baseline = remarks_baseline_of(path)
                     {"SELECT #{Annotations::COLUMNS} FROM annotations WHERE id > ? ORDER BY id", baseline.as(Int64 | String)}
                   else
                     {"SELECT #{Annotations::COLUMNS} FROM annotations WHERE author = ? ORDER BY id", DeviceId.current.as(Int64 | String)}
                   end
        db.query(sql, arg) { |rs| rs.each { rows << Annotations.read_row(rs) } }
        rows
      end
    end

    # The remarks baseline recorded beside `path`, or nil.
    def self.remarks_baseline_of(path : String) : Int64?
      File.read("#{path}#{REMARKS_SUFFIX}").strip.to_i64?
    rescue File::Error
      nil
    end

    # Records `id` as the highest remark home holds of the copy at `path`,
    # written whole as `.confirm!` writes its file.
    def self.confirm_remarks!(path : String, id : Int64) : Nil
      temp = "#{path}#{REMARKS_SUFFIX}.part"
      File.write(temp, "#{id}\n")
      File.rename(temp, "#{path}#{REMARKS_SUFFIX}")
    end

    # The highest remark id in the database at `path`, 0 with none.
    def self.last_remark(path : String) : Int64
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
        next 0_i64 unless db.query_one?("SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = 'annotations'", as: Int32)
        db.query_one("SELECT coalesce(max(id), 0) FROM annotations", as: Int64)
      end
    end

    # Writes `rows`, this phone's unsent remarks, into the copy at `path`
    # and rehashes each note they belong to, as `Annotations#annotate`
    # does. They land above the baseline `.replace!` just recorded, so
    # they still wait; a row the copy already holds keeps its id and does
    # not. A note the copy no longer holds has nothing to rehash.
    private def self.carry!(path : String, rows : Array(Annotations::Annotation)) : Nil
      db = Database.open(path)
      begin
        db.db.transaction do |tx|
          rows.each { |row| Annotations.write(tx.connection, row) }
        end
        rows.map(&.note_stable_id).uniq!.each do |sid|
          note_id = db.db.query_one?("SELECT id FROM notes WHERE stable_id = ?", sid, as: Int64)
          db.merkle.touch!(note_id) if note_id
        end
        db.save
      ensure
        db.close
      end
    end

    # The answers in this copy that home has not confirmed.
    def pending : Int32
      PhoneEngine.pending_at(@db.path)
    end

    # What the picker offers, before the first pull: home is identified
    # and pinned as `pull_first` does, then asked for its titles, each
    # answer proved to come from the key just pinned (REVIEW 1578 Q4).
    # `name` is the name home says it has, for display only (nil from a
    # home older than 2026-11-19).
    record Offer, fingerprint : String, titles : Array(Serve::Client::Title), name : String? = nil

    def self.offer(base_url : String, code : Serve::Client::Credential) : Offer
      identity, _ = reach(base_url) { Serve::Client.authenticate(base_url, code) }
      Offer.new(identity.fingerprint, Serve::Client.titles(base_url, code, identity), identity.name)
    end

    # Runs a call to home, and turns a socket that could not connect into
    # the client's own Unreachable, in `Client.send`'s words. The client's
    # `/host` request lets Socket::ConnectError through as it is, and the
    # phone needs one way to say "home did not answer" (measured in
    # phone_sync_spec, 2026-11-19).
    def self.reach(base_url : String, &)
      yield
    rescue Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
      raise Serve::Client::Unreachable.new(Serve::Client.unreachable_sentence(base_url))
    end

    private def reach(base_url : String, &)
      PhoneEngine.reach(base_url) { yield }
    end

    # The copy id of the fork this copy is, or nil when it is not a fork.
    def held_copy_id : String?
      @db.db.query_one?("SELECT copy_id FROM published_copies WHERE is_copy = 1 LIMIT 1", as: String)
    end

    # One sync: send this copy home, then pull a fresh fork of `stable_id`
    # that retires the fork the PREVIOUS pull replaced (`RETIRE_SUFFIX`), so
    # home holds at most two forks per phone, and never forgets the one the
    # phone is holding while a pull is still under way. Sending comes first,
    # so answers typed here reach home before the copy is replaced (REVIEW
    # 1512, item 4).
    # If the send fails, nothing is pulled and the copy is left as it is.
    # On success the file at the copy's path is the new fork, opened and,
    # if pages were published, published again.
    #
    # `progress` watches the pull, the half that takes the time. A pull it
    # stops raises Client::Cancelled after the send: the answers are home
    # and confirmed, and the copy here is the one the sync started with.
    #
    # `sending` watches the send the same way (plan 1507, FIX F1, desk test
    # 1639: a sync spent 27 s sending an 83 MB copy, and Cancel waited for
    # a pull that never came). Answering false stops the send where it is:
    # the socket closes, home merges nothing from a body that never arrived
    # whole, the answers are not confirmed and still wait, and
    # Client::Cancelled is raised before any pull starts.
    #
    # It asks first (plan 1507, F5-A; Paul on 1643: "A now, then B once
    # measured"). Home's `/roots` comes before any upload, so a copy that
    # shares no history with home is refused in about a second, with
    # `no-common-root`, as `burl-backend pull` and `related` already ask
    # (`cli.cr`, "the free refusal first"), and not after the whole copy
    # went up (83 MB and 27 s at the desk, 1639). A copy with no answer
    # waiting sends nothing: home would find nothing to do. The fork it
    # retires is named with its root, which home checks against its own
    # record (`Fork.retire!`), so empty syncs no longer leave a fork pin
    # each at home (F8, folded in here). With answers waiting and home
    # saying it takes none (`receive` false), it is refused as
    # `receive-off` before any upload.
    def sync(base_url : String, code : Serve::Client::Credential, stable_id : String,
             progress : Proc(Int64, Int64, Bool)? = nil,
             sending : Proc(Int64, Int64, Bool)? = nil) : Synced
      held = held_copy_id || raise Refused.new("this copy did not come from home, so it cannot sync")
      identity, _ = reach(base_url) { Serve::Client.authenticate(base_url, code) }
      path = @db.path
      @db.save
      asked = Serve::Client.roots(base_url, code, identity)
      related!(asked)
      answers = pending
      remarks = PhoneEngine.remarks_waiting_at(path)
      # Remarks alone are sent only to a home that takes changes back: they
      # never block a pull (REVIEW 1908 item 8), so to a home that takes
      # none they ride the pull instead, carried by `.replace!`.
      send = answers > 0 || (remarks > 0 && asked.receive != false) # rule:remarksend
      sent = send ? send_answers(base_url, code, path, asked, sending) : nil
      # F5-B (Paul on 1652: "why can't the home and phone just exchange
      # their hash tables"): with nothing sent, ask whether this copy is
      # still what a fresh fork would be. If it is, keep it: no fork built
      # at home, no download, and nothing to retire.
      if sent.nil? && (have = Fork::Fresh.of_copy(@db)) && Serve::Client.fresh?(base_url, code, stable_id, have) # rule:freshskip
        return Synced.new(nil, nil, answers, remarks)
      end
      fresh = "#{path}.pulling"
      # Retire the fork this copy replaced, never the one it is: home acts
      # on retire= before the new fork's body is delivered, so retiring the
      # held fork left a phone whose download broke holding a copy home no
      # longer shared a tree with (v1.76.0, 2026-11-22). The held fork is
      # retired by the pull after this one.
      previous = PhoneEngine.replaced(path)
      forked = Serve::Client.fork(base_url, code, stable_id, fresh,
        retire: previous.try(&.[0]), root: previous.try(&.[1]), progress: progress, gzip: true) # rule:retireprevious
      held_root = @db.merkle.root_hash
      @db.close
      begin
        PhoneEngine.replace!(fresh, path)
        PhoneEngine.replaced!(path, held, held_root)
      ensure
        @db = Database.open(path)
      end
      if directory = @pages_dir
        publish(directory)
      end
      Synced.new(sent, forked, answers, remarks)
    end

    # ADR-0034 §2, asked locally of home's `/roots`, before anything is
    # sent: the refusal the drain would give, as `no-common-root`, so the
    # phone offers a fresh copy. Nothing was sent, and the answers wait.
    private def related!(asked : Serve::Client::Roots) : Nil
      Import.shared_base(@db, asked.roots.map(&.hash), outcome: "Nothing was sent") # rule:askfirst
    rescue ex : Import::Refused
      raise Serve::Client::Refused.new(ex.message || "no shared root", refusal: Serve::Host::REFUSED_NO_COMMON_ROOT)
    end

    # The send, only with answers waiting. A home that said it takes none
    # refuses here, before any upload; one that did not say is asked, as
    # before. On success the answers up to `covered` are confirmed; a send
    # that failed raises and they still wait.
    private def send_answers(base_url : String, code : Serve::Client::Credential, path : String,
                             asked : Serve::Client::Roots, sending : Proc(Int64, Int64, Bool)?) : Serve::Client::Sent
      if asked.receive == false # rule:receiveask
        raise Serve::Client::Refused.new("#{base_url} is not taking changes back, so nothing was sent",
          refusal: Serve::Host::REFUSED_RECEIVE_OFF)
      end
      covered = PhoneEngine.last_write(path)
      covered_remarks = PhoneEngine.last_remark(path)
      watch = sending.try do |hook|
        ->(done : Int64, total : Int64) do
          raise Serve::Client::Cancelled.new(SEND_CANCELLED) unless hook.call(done, total) # rule:sendcancel
          nil
        end
      end
      sent = Serve::Client.send(base_url, code, path, progress: watch)
      PhoneEngine.confirm!(path, covered)
      PhoneEngine.confirm_remarks!(path, covered_remarks)
      sent
    end

    # Closes the copy. Calling it twice is harmless: the app closes on
    # every pause, and a pause can follow a close.
    def close : Nil
      return if @closed
      @closed = true
      @db.close
    end

    @closed = false

    def closed? : Bool
      @closed
    end
  end
end
