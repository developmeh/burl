require "file_utils"
require "burl-md"
require "./database"
require "./conflict_answers"
require "./notes"
require "./attribution"
require "./serve"
require "./fork_fresh"
require "./phone_kept_answers"
require "./identity_trust_changes"
require "./phone_trust_line"

lib LibSQLite3
  # The folder SQLite makes its temporary files in, read again each time it
  # makes one. Null lets it look in SQLITE_TMPDIR, TMPDIR and /tmp.
  $temp_directory = sqlite3_temp_directory : UInt8*
end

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
      db = Database.open(path)
      # Before anything else writes to it (`.set_aside`). A file that will not
      # take the move keeps its rows for the next open, and still opens.
      begin
        set_aside(db.db, db.path)
      rescue ex
        ::Log.for("burl.phone").warn(exception: ex) { "the write log was not set aside" }
      end
      new(db)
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
      sqlite_temp!(File.join(dir, "state", SQLITE_TEMP))
    end

    # The folder in the app's own `state` where SQLite makes its temporary
    # files. Android gives an app no other: without one, a write larger than
    # SQLite's page cache (about 2 MB) ends in "disk I/O error". It is not in
    # `cache`, which Android empties when it needs room.
    SQLITE_TEMP = "sqlite-temp"

    # Kept here because SQLite holds the pointer and Crystal's collector
    # does not look there.
    @@sqlite_temp : String? = nil

    # Has SQLite make its temporary files in `folder`, which only the app can
    # enter. Set by the variable SQLite reads each time and not by
    # SQLITE_TMPDIR, which it reads once, at the first open: `pending_at` can
    # open a copy before any call that names the app's folder. The first call
    # in a process empties the folder of what an app that was stopped left.
    # SQLite unlinks each file as soon as it has made it, so that is at most
    # an empty one.
    private def self.sqlite_temp!(folder : String) : Nil
      Dir.mkdir_p(folder, 0o700)
      return if @@sqlite_temp == folder
      Dir.each_child(folder) { |name| File.delete?(File.join(folder, name)) }
      @@sqlite_temp = folder
      LibSQLite3.temp_directory = folder.to_unsafe
    end

    # Publishes the whole copy into `directory`, writing only what differs
    # from what was there (`Database#update_html`), and returns the path of
    # its index page, headed with `#notebook_title`.
    def publish(directory : String) : String
      File.delete(directory) if File.file?(directory)
      forget_stamp(directory)
      @db.update_html(directory, notebook_title)
      @pages_dir = directory
      write_stamp(directory)
      File.join(directory, HtmlExport::INDEX_FILE)
    end

    # `#publish`, unless the pages in `directory` were published from the
    # copy as it stands: then nothing is written and the answer is nil.
    # Either way answers and remarks are taken from here on.
    def publish_if_changed(directory : String) : String?
      return publish(directory) unless published?(directory)
      @pages_dir = directory
      nil
    end

    # The pages and their list are there, and the record beside them names
    # this build and this copy. A record that cannot be read names neither.
    private def published?(directory : String) : Bool
      File.exists?(File.join(directory, HtmlExport::INDEX_FILE)) && File.exists?("#{directory}.kept") &&
        File.read("#{directory}.stamp") == drawn_from
    rescue IO::Error
      false
    end

    private def drawn_from : String
      "#{HtmlExport::RENDERER}\n#{notebook_title}\n#{@db.merkle.root_hash}"
    end

    private def forget_stamp(directory : String) : Nil
      File.delete?("#{directory}.stamp")
    rescue IO::Error
    end

    # A record that cannot be written costs the next switch a publish.
    private def write_stamp(directory : String) : Nil
      File.write("#{directory}.stamp", drawn_from)
    rescue IO::Error
    end

    # The notebook's name for the index page (Paul, REVIEW 1908 item 1, M1:
    # "each root says phone.burl"): the title of the note this copy is a
    # fork of, or of its one root note; nil, so the file's name, when there
    # is neither.
    def notebook_title : String?
      db = @db.db
      if top = FileSettings.value_on(db, "fork_of")
        title = Notes.title_by_stable_id(db, top)
        return title if title && !title.strip.empty?
      end
      roots = Notes.live_root_titles(db)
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
          # With the lines it read as its base, so an entry kept from here on
          # has one.
          notes.merge_body_lines(note_id, lines, blocks, Blocks::Side::Theirs)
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

    # How many answers the last `#sync` took home: 0 when only remarks went,
    # nil when nothing did. The answers go up before the pull, so a sync can
    # fail with them already home.
    getter sent_answers : Int32? = nil

    # Before a sync that may stop ahead of `#sync` itself, as a signed one can.
    def forget_sent! : Nil
      @sent_answers = nil
    end

    # What one sync did: what home said of the answers sent (nil when the
    # copy was the first pull and there was nothing to send), and the fork
    # brought back, or nil when home said the copy is still current
    # (F5-B) and nothing was pulled. `trust` is each person or agent whose
    # level the paired computer's key reads differently in the copy the
    # sync left than in the one it found (REVIEW 3088): empty when the
    # notebook is not paired or nothing was pulled, nil when the levels
    # could not be read.
    record Synced, sent : Serve::Client::Sent?, forked : Serve::Client::Forked?, answers : Int32 = 0,
      remarks : Int32 = 0,
      trust : Array(Identity::TrustChanges::Change)? = [] of Identity::TrustChanges::Change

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
    #
    # A computer met by code for the first time whose `/host` offers no new
    # key stops it before anything is pinned, in `ADD_NEEDS_UPDATE`'s words
    # (plan 2622, HK6c).
    def self.pull_first(base_url : String, code : Serve::Client::Credential, stable_id : String, path : String,
                        progress : Proc(Int64, Int64, Bool)? = nil, *, expect : String? = nil,
                        notebook_hint : String? = nil) : Serve::Client::Forked
      waiting = pending_at(path)
      raise Waiting.new(waiting) if waiting > 0
      identity, _ = reach(base_url) do
        in_phone_words(ADD_NEEDS_UPDATE) { Serve::Client.authenticate(base_url, code, expect, notebook_hint: notebook_hint) }
      end
      fresh = "#{path}.pulling"
      forked = Serve::Client.fork(base_url, code, stable_id, fresh, progress: progress, gzip: true, proved: identity)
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
        writes = if baseline = baseline_of(path)
                   Attribution.writes_after(db, baseline).to_i32
                 else
                   Attribution.writes_from(db, Attribution.host).to_i32
                 end
        # A write conflict answered here and not yet home's (plan 2052
        # PHONEQUEUE P3): a "keep mine" writes no line, so it is counted
        # on its own, and a pull waits for it as for any write.
        writes + WriteConflicts.unsent_count(db)
      end
    end

    # Whether `fingerprint` is the key this phone keeps for the computer at
    # `base_url`. Read from what is kept: nothing is connected to.
    def self.met?(base_url : String, fingerprint : String) : Bool
      host = Serve::KnownHosts.host_of(base_url) || return false
      kept = Serve::KnownHostKeys.entry_for(host).try(&.fingerprint) || Serve::KnownHosts.fingerprint_for(host)
      kept == fingerprint
    end

    # The id of the notebook the copy at `path` is, or "" for none: how the
    # app knows whether a link's notebook is on the phone.
    def self.notebook_at(path : String) : String
      return "" unless File.exists?(path)
      DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") do |db|
        Identity::Link.notebook_of(db) || ""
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
        Attribution.last_write(db)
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
      # The log of the fetched file is emptied, and what the old copy holds in
      # its own is set aside, before anything is deleted or moved.
      begin
        empty_log!(fresh)
        put_aside_closed(path)
      rescue ex
        File.delete?(fresh)
        drop_log_files(fresh)
        raise Refused.new("nothing was pulled, and the copy you had is kept: #{ex.message}")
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
        if baseline = remarks_baseline_of(path)
          Annotations.rows_after(db, baseline)
        else
          Annotations.rows_by(db, DeviceId.current)
        end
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
        Annotations.last_id(db)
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
          note_id = Notes.id_by_stable_id(db.db, sid)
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
    #
    # `words` is the host key's five words, the ones home's Serve panel
    # shows under `host`, so the phone's pick screen can show the same
    # (REVIEW 2026 item 4, Paul: A). Nil for a fingerprint `Words` cannot
    # read, and the phone then shows the shortened fingerprint.
    #
    # `key_fingerprint` is the fingerprint of the new key home's `/host`
    # offered, or nil when it offered none, for the pick line to show
    # (plan 2622, HK6c, F5d). `fingerprint` stays the old key's, which the
    # pin compares.
    record Offer, fingerprint : String, titles : Array(Serve::Client::Title), name : String? = nil,
      key_fingerprint : String? = nil do
      def words : String?
        Identity::Words.for(fingerprint)
      end
    end

    # What the phone says when it meets, by code and for the first time, a
    # computer whose `/host` offers no new key: an add, an offer or a first
    # pull (Paul, question 2; plan 2622, HK6c). The desk's "then pull
    # again." is never the phone's.
    ADD_NEEDS_UPDATE = "Update burl on <computer>, then add it again."

    def self.offer(base_url : String, code : Serve::Client::Credential, *, expect : String? = nil,
                   notebook_hint : String? = nil) : Offer
      identity, _ = reach(base_url) do
        in_phone_words(ADD_NEEDS_UPDATE) { Serve::Client.authenticate(base_url, code, expect, notebook_hint: notebook_hint) }
      end
      Offer.new(identity.fingerprint, Serve::Client.titles(base_url, code, identity), identity.name,
        identity.public_key.try { |offered| Serve::HostKeyPair.fingerprint_of(offered) })
    end

    # Runs a meeting with home, and says a stop at a computer that has not
    # updated (`Serve::Client::OlderHome`) in `sentence`, the phone's
    # words for what was being done.
    def self.in_phone_words(sentence : String, &)
      yield
    rescue ex : Serve::Client::OlderHome
      raise Serve::Client::OlderHome.new(ex.computer, sentence)
    end

    # Runs a call to home, and turns a socket that could not connect into
    # the client's own Unreachable, in `Client.send`'s words. The client's
    # `/host` request lets Socket::ConnectError through as it is, and the
    # phone needs one way to say "home did not answer" (measured in
    # phone_sync_spec, 2026-11-19).
    def self.reach(base_url : String, &)
      yield
    rescue ex : Socket::ConnectError | Socket::Addrinfo::Error | IO::TimeoutError
      raise Serve::Client::Unreachable.new(Serve::Client.unreachable_sentence(base_url), Serve::Client.waited_for(ex))
    end

    private def reach(base_url : String, &)
      PhoneEngine.reach(base_url) { yield }
    end

    # The copy id of the fork this copy is, or nil when it is not a fork.
    def held_copy_id : String?
      Copies.own_copy_id(@db.db)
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
    #
    # `home` is the root this copy is paired with, when it is: if this
    # notebook holds a revocation of that root's key, the sync stops with
    # `KeyEnded` before anything is asked of home.
    #
    # A code at an address never met, whose `/host` offers no new key, stops
    # before anything is sent, in `Serve::Client::SYNC_NEEDS_UPDATE`'s
    # words (plan 2622, HK6c, Q1).
    def sync(base_url : String, code : Serve::Client::Credential, stable_id : String,
             progress : Proc(Int64, Int64, Bool)? = nil,
             sending : Proc(Int64, Int64, Bool)? = nil, *, home : Identity::Root? = nil) : Synced
      forget_sent!
      held = held_copy_id || raise Refused.new("this copy did not come from home, so it cannot sync")
      if home && Identity::Link.revoked?(@db.db, home.fingerprint)
        raise Serve::Client::KeyEnded.new(Serve::Client.key_ended(home.name))
      end
      identity, _ = reach(base_url) do
        PhoneEngine.in_phone_words(Serve::Client::SYNC_NEEDS_UPDATE) { Serve::Client.authenticate(base_url, code) }
      end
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
      sent = send ? send_answers(base_url, code, path, asked, sending, identity) : nil
      @sent_answers = answers if sent # rule:sentanswers
      # F5-B (Paul on 1652: "why can't the home and phone just exchange
      # their hash tables"): with nothing sent, ask whether this copy is
      # still what a fresh fork would be. If it is, keep it: no fork built
      # at home, no download, and nothing to retire.
      if sent.nil? && (have = Fork::Fresh.of_copy(@db)) && Serve::Client.fresh?(base_url, code, stable_id, have, proved: identity) # rule:freshskip
        return Synced.new(nil, nil, answers, remarks)
      end
      fresh = "#{path}.pulling"
      # Retire the fork this copy replaced, never the one it is: home acts
      # on retire= before the new fork's body is delivered, so retiring the
      # held fork left a phone whose download broke holding a copy home no
      # longer shared a tree with (v1.76.0, 2026-11-22). The held fork is
      # retired by the pull after this one.
      previous = PhoneEngine.replaced(path)
      held_root = @db.merkle.root_hash
      levels = home.try { |root| PhoneEngine.trust_levels(@db, root.fingerprint) }
      # The diff sync first (plan 247 slice B): the file stays, home's
      # history of the note arrives, and only what this copy lacks travels.
      # A home without the route answers 404, and the whole fork follows.
      # The same guard and the same carry as a whole-fork pull (`.replace!`):
      # unsent writes stop the pull, and unsent remarks survive it, since
      # the checkout rewrites each note's remarks from home's tree.
      waiting = PhoneEngine.pending_at(path)
      raise Waiting.new(waiting) if waiting > 0 # rule:pullguard
      carried = PhoneEngine.unsent_remarks(path)
      if forked = diff_pull(base_url, code, stable_id, previous, held_root, progress, identity)
        PhoneEngine.replaced!(path, held, held_root)
        PhoneEngine.confirm!(path, PhoneEngine.last_write(path))
        PhoneEngine.confirm_remarks!(path, PhoneEngine.last_remark(path))
        carry_here!(carried) unless carried.empty? # rule:remarkcarry
      else
        forked = Serve::Client.fork(base_url, code, stable_id, fresh,
          retire: previous.try(&.[0]), root: previous.try(&.[1]), progress: progress, gzip: true, proved: identity) # rule:retireprevious
        @db.close
        begin
          PhoneEngine.replace!(fresh, path)
          PhoneEngine.replaced!(path, held, held_root)
        ensure
          @db = Database.open(path)
        end
      end
      if directory = @pages_dir
        publish(directory)
      end
      trust = home ? PhoneEngine.trust_changes(@db, home, levels) : [] of Identity::TrustChanges::Change
      Synced.new(sent, forked, answers, remarks, trust)
    end

    # What a phone sends home: a snapshot of `db` at `dest` without the
    # roots the diff sync brought from home (reason 'synced'), collected and
    # vacuumed (plan 247 slice B, B1-up-lean). The diff sync keeps home's
    # history in the phone's file, and sending it back would carry it home
    # again for nothing. The phone's own checkpoints and history roots stay,
    # as they were in every upload before: the drain looks for the root
    # home consumed at the last send among them, and without it merges
    # against the older fork root (phone_progress_spec's second sync went
    # from "No" to "Yes" and "No").
    #
    # Every list is rewritten in full before the collection, as a fork's
    # is (`Fork.keep_only_the_fork_tree`; ADR-0063, writer rule 6). The
    # history arrives as deltas of the versions before it, and a delta's
    # base is one of its edges, so the collection would keep home's
    # synced versions alive under the phone's own: 19 of them in
    # phone_diff_sync_spec's fixture, merged with slice C.
    def self.lean_copy(db : Database, dest : String) : Nil
      {"", "-wal", "-shm"}.each { |suffix| File.delete?("#{dest}#{suffix}") }
      db.publish_snapshot_to(dest)
      lean = Database.open(dest)
      begin
        WriteTransaction.open(lean.db) do |conn|
          Merkle.new(conn).drop_roots_with_reason!("synced")
          EdgeLists.flatten!(conn) # rule:leanflat
        end
        lean.compact!
      ensure
        lean.close
      end
    end

    # Compacts this copy when home's gate says it is worth it, the gate and
    # the compaction burl-mcp's idle compactor run (`Serve::Compaction.run`).
    # The diff sync keeps the phone's file and adds home's history to it at
    # every sync, so without this it only grows (plan 247 slice B2, design
    # note 1930). It thins by home's rules: home's history roots (reason
    # 'synced') and the phone's own share them. The phone's own roots must
    # still name the tree home consumed at the last send, or the next drain
    # merges against an older base (phone_compact_spec).
    #
    # Others are not deferred to: every engine call runs on the app's one
    # engine thread, and nothing else on the phone opens the file. A refusal
    # (the file busy, moved or replaced) is an outcome, and the app asks
    # again at its next idle point.
    def compact(force : Bool = false) : Serve::Compaction::Outcome
      Serve::Compaction.run(@db, force: force)
    end

    # `#compact` for a copy no engine holds open: a notebook a Sync all line
    # synced before the one the app holds. It opens the file on a handle of
    # its own, so it must not be the file this engine holds, which would wait
    # on that handle's lock.
    def self.compact_at(path : String) : Serve::Compaction::Outcome
      db = Database.open(path)
      begin
        Serve::Compaction.run(db)
      ensure
        db.close
      end
    end

    # `.carry!` on this engine's own handle: the diff sync keeps the file
    # open, and a second `Database` on it would wait on this one's lock.
    private def carry_here!(rows : Array(Annotations::Annotation)) : Nil
      @db.db.transaction do |tx|
        rows.each { |row| Annotations.write(tx.connection, row) }
      end
      rows.map(&.note_stable_id).uniq!.each do |sid|
        note_id = Notes.id_by_stable_id(@db.db, sid)
        @db.merkle.touch!(note_id) if note_id
      end
      @db.save
    end

    # Pulls `stable_id` through home's `/sync` and applies it in place: home's
    # history of the note, then the new live tree (`SyncExchange.switch!`),
    # with any attachment this copy lacks fetched by its hash. Then tells
    # home it is applied. Nil when home has no such route (an older home),
    # so the caller pulls the whole fork as before.
    private def diff_pull(base_url : String, code : Serve::Client::Credential, stable_id : String,
                          previous : {String, String}?, held_root : String,
                          progress : Proc(Int64, Int64, Bool)?, proved : Serve::Client::Identity? = nil) : Serve::Client::Forked?
      payload_path = "#{@db.path}.sync"
      forked = begin
        Serve::Client.fork(base_url, code, stable_id, payload_path,
          retire: previous.try(&.[0]), root: previous.try(&.[1]), progress: progress, gzip: true, proved: proved,
          route: Serve::Host::SYNC_ROUTE, have: held_root)
      rescue ex : Serve::Client::Refused
        return nil if ex.status == 404 # rule:syncfallback
        raise ex
      end
      payload = begin
        SyncExchange::Payload.from_json(File.read(payload_path))
      ensure
        File.delete?(payload_path)
      end
      live = payload.live || raise Refused.new("home's sync carried no live tree")
      SyncExchange.apply!(@db, payload)
      SyncExchange.switch!(@db, live) do |hash|
        Serve::Client.blob?(base_url, code, hash, proved) || raise Refused.new("home no longer holds attachment #{hash[0, 12]}...")
      end
      Serve::Client.sync_ack(base_url, code, stable_id, forked.copy_id, proved: proved)
      forked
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
                             asked : Serve::Client::Roots, sending : Proc(Int64, Int64, Bool)?,
                             proved : Serve::Client::Identity? = nil) : Serve::Client::Sent
      if asked.receive == false # rule:receiveask
        raise Serve::Client::Refused.new("#{base_url} is not taking changes back, so nothing was sent",
          refusal: Serve::Host::REFUSED_RECEIVE_OFF)
      end
      covered = PhoneEngine.last_write(path)
      covered_remarks = PhoneEngine.last_remark(path)
      covered_answers = WriteConflicts.last_answer(@db.db)
      watch = sending.try do |hook|
        ->(done : Int64, total : Int64) do
          raise Serve::Client::Cancelled.new(SEND_CANCELLED) unless hook.call(done, total) # rule:sendcancel
          nil
        end
      end
      # By diff first (design note 1930, "Up by diff"): the objects of this
      # file's live tree home's fork for it does not reach. An older home
      # (404) or a refused drain from objects (409) gets the lean copy, as
      # before.
      sent = Serve::Client.send_up(base_url, code, @db, fork_held, whole_identity: true, progress: watch, proved: proved) # rule:phoneup
      sent ||= begin
        lean = "#{path}.lean"
        begin
          PhoneEngine.lean_copy(@db, lean)
          Serve::Client.send(base_url, code, lean, progress: watch, proved: proved)
        ensure
          {"", "-wal", "-shm"}.each { |suffix| File.delete?("#{lean}#{suffix}") }
        end
      end
      PhoneEngine.confirm!(path, covered)
      PhoneEngine.confirm_remarks!(path, covered_remarks)
      WriteConflicts.confirm_answers!(@db.db, covered_answers)
      sent
    end

    # The fork home pinned for this file, which home holds whole: what an
    # upload by diff leaves out.
    private def fork_held : Array(String)
      Copies.own_roots(@db.db)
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
