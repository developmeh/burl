require "db"
require "./device_id"
require "./write_transaction"
require "./merkle"

module Burl
  # The settings somebody pinned *for this file* (ADR-0040, ticket #49):
  # the top of the precedence chain `file > settings.json > default`.
  #
  # Beside `Dictionary` in shape -- a class holding a `DB::Database`,
  # every method a query, the only writer of its table -- and unlike it
  # in the one way ADR-0040 §5 spells out: **every write here ends in the
  # root being republished.** The pins are in the Merkle hash (they are
  # the settings object the root names), so a `#set!` that did not move
  # the root would be the "hashing was dropped from a save path" failure
  # `Merkle#consistent?` exists to prove, and `file_settings_spec.cr`
  # asserts it moves.
  #
  # ## What is a pin and what is not
  #
  # A pin is a statement a person makes about the file -- "this notebook
  # opens at 14" -- and nothing else lands here. `PORTABLE_KEYS` is the
  # set this build will write, and it is an allowlist in code rather
  # than a CHECK on the column because the two lists have different
  # jobs: the column has to accept a key a *newer* burl wrote (or the
  # file could not be opened here at all, `notes.view`'s reasoning), and
  # this list has to refuse a key that is not anybody's statement about
  # the file -- a pane width the app observed, a recent-files list, a
  # frame rate that belongs to this GPU. ADR-0040 §1's boundary clause
  # is the rule; this constant is where it is enforced.
  #
  # A key outside the list that is already in the table is preserved
  # through `#all`, `#pairs` and every drain, and never returned by
  # `#get` -- which is what "ignored by every reader" means.
  #
  # ## Values are the JSON scalar as text
  #
  # `"14"`, `"window"`, `"burl"`: exactly what `settings.json` holds
  # for the same key, so the UI's chain compares like with like and a
  # value that came out of the file is not a different type from one
  # that came out of the per-user file. Parsing is the reader's job,
  # and a value it cannot read degrades to the next step of the chain
  # rather than failing -- the same stance `Settings#wrap_columns`
  # already takes for a hand-edited `settings.json`.
  class FileSettings
    # Slice 1 (ADR-0040 §4). `theme` is pinnable by shipped id only; the
    # UI refuses to pin `custom`, whose seventeen colours live in
    # `settings.json` and would not travel with the name.
    # `guidance_enable` (#525) meets this file's own test for a pin: it
    # is a statement a person makes ABOUT THE FILE -- may this notebook
    # instruct an agent at all -- rather than something the app
    # observed. Paul chose per-file over per-device deliberately, and
    # the consequence is that a disagreement about it drains as an
    # ordinary file-setting conflict and is resolved by hand like any
    # other.
    #
    # Absent means ENABLED, which is what makes every notebook written
    # before this key behave as it did. The pin is how somebody turns
    # guidance OFF for a file they received, and
    # `Guidance#cascade` then reports it present-but-disabled rather
    # than absent -- see `BlockedKind::Disabled`.
    PORTABLE_KEYS = %w[font_size wrap_at tab_size theme ground_contrast guidance_enable changes_enable guidance_from_home fork_of home_ids decor_base]

    # Portable keys that are NOT settings values (#525).
    #
    # **`PORTABLE_KEYS` and `Burl::UI::Settings::PINNABLE` were equal by
    # coincidence, and `guidance_enable` is the first key that breaks
    # it.** `PINNABLE` is what the SETTINGS CHAIN honours from the file
    # -- the file's pin winning over the person's field, degrading one
    # step when unreadable -- so every member of it is a `Settings`
    # value: a font size, a wrap column, a theme id. `guidance_enable`
    # is a statement about the file that is not a rendering preference,
    # and nothing in the settings chain reads it;
    # `Guidance#guidance_enabled?` reads the row directly.
    #
    # Adding it to `PINNABLE` would have made that list a lie -- a key
    # among settings-chain members that the settings chain has no field
    # for -- and `settings_spec.cr` would have gone green over it.
    #
    # So the relation is named rather than the equality loosened to a
    # subset check: `PINNABLE + NON_SETTINGS_KEYS == PORTABLE_KEYS`
    # keeps the gate EXHAUSTIVE, and a new portable key has to be
    # classified on purpose rather than falling into whichever list
    # makes the spec pass.
    # **The test for membership, so a new key is classified by a
    # question rather than by which list clears the red:** a key
    # belongs here when it is portable -- a statement a person makes
    # about the file -- AND nothing in the settings chain reads it.
    # `guidance_enable` qualifies because `Guidance#guidance_enabled?`
    # reads the row directly and no `Settings` field backs it.
    # `changes_enable` (ADR-0053, "what changed since you looked") the
    # same way: `Seen#enabled?` reads the row, and absent is off.
    # `guidance_from_home` (plan 412) names the note in a fork whose
    # guidance was flattened from home. `ReadOnly.check!` reads the row
    # and refuses edits to that guidance; no `Settings` field backs it.
    # `fork_of` (plan 412, F2) names the note a fork was forked from, in
    # every fork, guidance or not. A drain reads it off theirs' tree to
    # title the preview and to place the forked note; no `Settings`
    # field backs it. `home_ids` (plan 1507, DROID-SCREENS) maps each note
    # a fork carries to its id at home, which the fork renumbers; the
    # phone's search by note id reads it (`Fork.home_ids`), and no
    # `Settings` field backs it. `decor_base` (plan 1857 FORKDECOR) is the
    # decoration a fork was written with, the base the drain home diffs its
    # shaders and bindings against (`DecorDrain`); no `Settings` field
    # backs it either.
    #
    # **The assertion is exhaustive AND disjoint by construction**, and
    # the second half is free: a key in both lists makes the
    # concatenation one longer, so the equality fails just as it does
    # for a key in neither. "Classified exactly once" comes out of the
    # same line. The instinct on a red will be to append to whichever
    # list clears it; that is what this paragraph is here to stop.
    NON_SETTINGS_KEYS = %w[guidance_enable changes_enable guidance_from_home fork_of home_ids decor_base]

    # Keys a fork sets about ITSELF, which a drain never merges (ADR-0040
    # §6, burl-coordinator 2026-11-18). Only `Fork.write!` sets them, in
    # the fork. Merged per key, a fork draining home reads as "theirs
    # added", so home would take them: `guidance_from_home` would name
    # one of home's own notes and `ReadOnly.check_from_home!` would
    # refuse edits to its guidance at home, and `fork_of` would make home
    # answer as a fork. The drain reads both off theirs' tree to shape
    # the fork (`Import.fork_shape`); they are its input, not its data.
    # `home_ids` would give home a map of its own ids to itself, stale the
    # moment either side renumbers (burl-coordinator, 2026-11-19).
    # A spec holds every key `Fork.write!` sets to this list, but for
    # the one below.
    COPY_LOCAL_KEYS = %w[fork_of guidance_from_home home_ids decor_base]

    # Keys a drain from a fork leaves as the receiving file has them, though
    # they are the notebook's own and a Save As copy carries them (ADR-0040
    # §6, burl-coordinator 2026-12-22). A fork's guidance is home's, and
    # `Fork.write!` gives it home's switch with it, so a phone's copy must
    # not turn guidance off or on at home.
    HOME_KEPT_KEYS = %w[guidance_enable]

    # The decoration a fork was written with (plan 1857 FORKDECOR,
    # `DecorDrain`). A fork carries it as `decor_base`, one of the keys
    # above. Once a drain has consumed the fork, home keeps the state it
    # consumed as `decor_base.<copy_id>`, one key per fork, which the next
    # drain of that fork reads first. Copy-local like the others: a drain
    # must neither carry the fork's home nor merge home's away. Paul chose
    # settings over a new table (fork decoration review, item 5 A), so
    # there is no format change; an older burl keeps the keys and reads
    # nothing into them.
    DECOR_BASE_PREFIX = "decor_base."

    # The window's queue mark (ADR-0074 section 3): `queue_applied.<queue
    # id>`, the `seq` of the last queued entry that landed, written in the
    # same commit as that entry (`Notes#land_queued!`). Copy-local, on
    # `decor_base.`'s precedent: it describes a queue file beside this one
    # file, so a drain neither carries it nor merges it.
    QUEUE_APPLIED_PREFIX = "queue_applied."

    def self.copy_local?(key : String) : Bool
      COPY_LOCAL_KEYS.includes?(key) || key.starts_with?(DECOR_BASE_PREFIX) ||
        key.starts_with?(QUEUE_APPLIED_PREFIX)
    end

    def self.decor_base_key(copy_id : String) : String
      "#{DECOR_BASE_PREFIX}#{copy_id}"
    end

    # How the import preview names each portable key (plan 285
    # SETTINGSCOUNT, REVIEW 1542). A key with no label here -- a newer
    # burl's, ADR-0057's `key:<mode>:<chord>` -- shows by its raw name,
    # the cost Paul accepted with the named form.
    PHRASE_LABELS = {
      "font_size"       => "font size",
      "wrap_at"         => "wrap width",
      "tab_size"        => "tab size",
      "theme"           => "theme",
      "guidance_enable" => "guidance",
      "changes_enable"  => "what changed",
      "ground_contrast" => "text contrast",
    }

    # Keys whose value is "true" or "false", named "on" or "off".
    PHRASE_SWITCHES = %w[guidance_enable changes_enable]

    # One change as the preview names it: `font size 23`, `guidance off`,
    # or `wrap width unpinned` when the drain removes the pin (`value` nil).
    def self.phrase(key : String, value : String?) : String
      label = PHRASE_LABELS[key]? || key
      return "#{label} unpinned" unless value
      return "#{label} #{value == "true" ? "on" : "off"}" if PHRASE_SWITCHES.includes?(key)
      "#{label} #{value}"
    end

    # The one `theme` value `#set!` refuses. Spelled here rather than
    # read from `ui/`'s `Settings::THEME_OPTIONS` because this shard
    # cannot see that one, on the same terms `settings.cr` spells
    # `Theme::ALL`'s ids for itself; a spec on the UI side holds the two
    # spellings together.
    CUSTOM_THEME = "custom"

    # One row, evidence included. `updated_at` and `device` are outside
    # the hash and are what a drain reads when both sides changed one
    # key from the same base to different values (ADR-0040 §6).
    record Pin,
      key : String,
      value : String,
      updated_at : String,
      device : String

    def initialize(@db : Merkle::Session, @merkle : Merkle, @device : String = DeviceId.current)
    end

    def self.portable?(key : String) : Bool
      PORTABLE_KEYS.includes?(key) ||
        (key.starts_with?(REACH_PREFIX) && key.size > REACH_PREFIX.size) ||
        (key.starts_with?(DECOR_BASE_PREFIX) && key.size > DECOR_BASE_PREFIX.size)
    end

    # A binding's own reach, one key per bound region (plan 1857 G5): a
    # statement about the file's decoration, so portable, and outside both
    # `PINNABLE` and `NON_SETTINGS_KEYS` because its names are open-ended.
    # No format bump: an older burl ignores the key and draws the shader's
    # `// burl: reach N`. `Bindings` forgets it when its region is unbound
    # or bound to another shader.
    REACH_PREFIX = "decor.reach."

    def self.reach_key(region : String) : String
      "#{REACH_PREFIX}#{region}"
    end

    # Every region's reach, as the integer each key holds. A value that is
    # not an integer is left out, so its region draws the shader's own
    # reach. The range is the reader's to clamp, against the same limit as
    # the shader's own line (`ShaderPragmas::REACH_MAX`, in ui/).
    def self.reaches(db : DB::Database) : Hash(String, Int32)
      reaches = {} of String => Int32
      db.query("SELECT key, value FROM file_settings WHERE substr(key, 1, ?) = ?",
        REACH_PREFIX.size, REACH_PREFIX) do |rs|
        rs.each do
          key, value = rs.read(String), rs.read(String)
          value.to_i?.try { |reach| reaches[key.lchop(REACH_PREFIX)] = reach }
        end
      end
      reaches
    end

    # The pinned value, or nil -- both for a key nobody pinned and for a
    # key this build does not read, so the caller falls back one step
    # either way.
    def get(key : String) : String?
      return nil unless FileSettings.portable?(key)
      @db.query_one?("SELECT value FROM file_settings WHERE key = :key", key, as: String)
    end

    # Every row, known keys and unknown alike, in key order.
    def all : Array(Pin)
      pins = [] of Pin
      @db.query("SELECT key, value, updated_at, device FROM file_settings ORDER BY key") do |rs|
        rs.each do
          pins << Pin.new(rs.read(String), rs.read(String), rs.read(String), rs.read(String))
        end
      end
      pins
    end

    # The hashed projection: `(key, value)` in key order, which is what
    # `Merkle.serialize_settings` is handed and what two files compare.
    def pairs : Array({String, String})
      all.map { |pin| {pin.key, pin.value} }
    end

    def size : Int32
      @db.scalar("SELECT COUNT(*) FROM file_settings").as(Int64).to_i
    end

    # Pin `key` to `value` for this file. Returns whether the row
    # changed: pinning the value that is already pinned writes nothing
    # and moves no hash, for `Dictionary#learn`'s reason -- the caller is
    # deciding whether the file is dirty, and a `true` that read as a
    # change would cost a whole-file save per repeated click.
    #
    # Raises for a key outside `PORTABLE_KEYS`: an observed value
    # reaching this method is a bug in the caller, not a preference.
    # Raises likewise for `theme = custom` (ADR-0040 §4): the name of a
    # palette that lives in `settings.json` and does not travel with it
    # would pin nothing on the next machine, and a key that half-works
    # is worse than one that is absent.
    #
    # `on:` a connection writes inside a transaction the caller already
    # holds -- `Seen#enable!`'s, so the switch and its snapshot land
    # together or not at all.
    def set!(key : String, value : String, on session : DB::Database | DB::Connection = @db) : Bool
      unless FileSettings.portable?(key)
        raise ArgumentError.new("#{key.inspect} is not a portable setting; " \
                                "only #{PORTABLE_KEYS.join(", ")} may be pinned for a file (ADR-0040 §1)")
      end
      if key == "theme" && value == CUSTOM_THEME
        raise ArgumentError.new("the custom theme cannot be pinned for a file: its colours live in " \
                                "settings.json and would not travel with the name (ADR-0040 §4)")
      end
      WriteTransaction.open(session) do |conn|
        current = conn.query_one?("SELECT value FROM file_settings WHERE key = :key", key, as: String)
        next false if current == value
        conn.exec(<<-SQL, key, value, @device)
          INSERT INTO file_settings (key, value, device)
          VALUES (:key, :value, :device)
          ON CONFLICT(key) DO UPDATE
            SET value = excluded.value,
                device = excluded.device,
                updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
          SQL
        republish(conn)
        true
      end
    end

    # Remove the pin, so the key falls back to `settings.json` or the
    # built-in default. Says whether a row went; nothing to remove is
    # not an error, for `#set!`'s reason in reverse. Any key, known or
    # not: a person may unpin what a newer burl pinned. `on:` as `#set!`.
    def unset!(key : String, on session : DB::Database | DB::Connection = @db) : Bool
      WriteTransaction.open(session) do |conn|
        went = conn.exec("DELETE FROM file_settings WHERE key = :key", key).rows_affected > 0
        republish(conn) if went
        went
      end
    end

    # Every row on `conn`, evidence included, keyed by key. `schema` is
    # `main` for home or `theirs` for the copy a drain has attached.
    def self.rows_on(conn : DB::Connection, schema : String = "main") : Hash(String, Pin)
      rows = {} of String => Pin
      conn.query("SELECT key, value, updated_at, device FROM #{Sql.quote_identifier(schema)}.file_settings") do |rs|
        rs.each do
          pin = Pin.new(rs.read(String), rs.read(String), rs.read(String), rs.read(String))
          rows[pin.key] = pin
        end
      end
      rows
    end

    # The value `key` holds on `session`, or nil when no row holds it
    # (plan 2184 RECORDS-1, ADR-0069 R1). Unlike `#get` it reads any key:
    # the copy-local keys (`fork_of`, `guidance_from_home`,
    # `decor_base.<copy_id>`) are read here by the code that keeps them,
    # and `guidance_enable`'s reader applies `.portable?` itself. For a
    # caller that holds a connection and no `Merkle`: a fork read back, a
    # drain's pass, the phone.
    def self.value_on(session : DB::Database | DB::Connection, key : String) : String?
      session.query_one?("SELECT value FROM file_settings WHERE key = ?", key, as: String)
    end

    # Whether `key` holds exactly `value` on `session`.
    def self.holds_on?(session : DB::Database | DB::Connection, key : String, value : String) : Bool
      !session.query_one?("SELECT 1 FROM file_settings WHERE key = ? AND value = ?", key, value, as: Int64).nil?
    end

    # Pins `key` to `value` on `conn`, stamped `device` and now, even when
    # the value is unchanged. Nothing else: no `PORTABLE_KEYS` check and
    # no republish, for a pass that writes raw rows and then rebuilds or
    # republishes the root itself. The drain records the decoration it
    # consumed this way (`Import.apply_decoration!`).
    def self.put_on!(conn : DB::Connection, key : String, value : String, device : String) : Nil
      conn.exec(<<-SQL, key, value, device)
        INSERT INTO file_settings (key, value, device) VALUES (?, ?, ?)
        ON CONFLICT(key) DO UPDATE
          SET value = excluded.value, device = excluded.device,
              updated_at = strftime('%Y-%m-%dT%H:%M:%fZ', 'now')
        SQL
    end

    # Deletes every row on `conn` whose key starts with `prefix`, and
    # answers how many went: the window's queue marks once its queue file
    # is empty (ADR-0074 section 3). No republish, as `.put_on!`.
    def self.delete_prefix_on!(conn : DB::Connection, prefix : String) : Int64
      escaped = prefix.gsub('\\', "\\\\").gsub('%', "\\%").gsub('_', "\\_")
      conn.exec("DELETE FROM file_settings WHERE key LIKE ? ESCAPE '\\'", "#{escaped}%").rows_affected
    end

    # Replaces every row on `conn` with `pairs`, each stamped `device` and
    # now (ADR-0040 §7, `Checkout.restore_settings`). Known and unknown
    # keys alike, since every row was in the hash. No republish: the
    # revert rebuilds the tree after.
    def self.restore_on!(conn : DB::Connection, pairs : Array({String, String}), device : String) : Nil
      conn.exec "DELETE FROM file_settings"
      pairs.each do |(key, value)|
        conn.exec "INSERT INTO file_settings (key, value, device) VALUES (?, ?, ?)", key, value, device
      end
    end

    # What a drain's settings merge produced: every row home will hold,
    # and the keys whose value or presence differs from mine's -- the
    # pins the drain carries, which `Import.report` counts.
    record Merged, rows : Hash(String, Pin), carried : Array(String)

    # ADR-0040 §6: merge per key against the common base. `base` is the
    # base root's hashed pairs, which carry no evidence; `mine` and
    # `theirs` are rows with `updated_at` and `device`, read only where
    # both sides changed one key to different values.
    #
    # A key one side deleted and the other changed keeps the change, as
    # the drain keeps a note one side deleted and the other edited: a
    # deletion leaves no row, so it has no `updated_at` to compare.
    #
    # `COPY_LOCAL_KEYS` stay exactly as mine has them. Every other key,
    # one this build does not know included, merges (§3: a key outside
    # `PORTABLE_KEYS` is preserved through every drain).
    #
    # `from_fork`: theirs is a fork, so `HOME_KEPT_KEYS` stay mine's too.
    def self.merge(base : Hash(String, String), mine : Hash(String, Pin),
                   theirs : Hash(String, Pin), *, from_fork : Bool = false) : Merged
      rows = {} of String => Pin
      carried = [] of String
      (base.keys + mine.keys + theirs.keys).uniq.sort!.each do |key|
        own = mine[key]?
        kept = copy_local?(key) || (from_fork && HOME_KEPT_KEYS.includes?(key)) # rule:forkswitch
        won = kept ? own : merge_key(base[key]?, own, theirs[key]?)
        rows[key] = won if won
        carried << key unless won.try(&.value) == own.try(&.value)
      end
      Merged.new(rows, carried)
    end

    private def self.merge_key(base : String?, own : Pin?, other : Pin?) : Pin?
      return own if other.try(&.value) == base
      return other if own.try(&.value) == base
      return own || other if own.nil? || other.nil?
      return own if own.value == other.value
      later?(other, own) ? other : own
    end

    # Whether `a` was written after `b`: the later `updated_at`, and on
    # equal times the greater `device`, so every copy picks the same row.
    private def self.later?(a : Pin, b : Pin) : Bool
      {a.updated_at, a.device} > {b.updated_at, b.device}
    end

    # The one place a layer above repairs what a per-key merge left,
    # inside the drain's transaction and its dry run alike: ADR-0057 §3's
    # strand repair for notebook keys (key bindings plan, slice 4), given
    # the build's own key table, which none of the three versions records
    # (the 2026-11-18 amendment). `Strands` (file_settings_strands.cr).
    def self.after_merge(base : Hash(String, String), mine : Hash(String, Pin),
                         theirs : Hash(String, Pin), merged : Merged, own : Keys::Keymap) : Merged
      Strands.repair(base, mine, theirs, merged, own) # rule:strandrepair
    end

    # Replace home's rows with `rows`, evidence and all, on the drain's
    # connection. No `republish`: the drain rebuilds the whole tree after.
    def self.write_all!(conn : DB::Connection, rows : Hash(String, Pin)) : Nil
      conn.exec "DELETE FROM main.file_settings"
      rows.each_value do |pin|
        conn.exec "INSERT INTO main.file_settings (key, value, updated_at, device) VALUES (?, ?, ?, ?)",
          pin.key, pin.value, pin.updated_at, pin.device
      end
    end

    # The write-path obligation `Notes` carries and `Dictionary` does
    # not: end in the root. On the window's own connection, for
    # `Notes#publishing`'s reason -- `Merkle#update_root!` opening its
    # own transaction inside this one would wait on the lock this one
    # holds.
    private def republish(conn : DB::Connection) : Nil
      @merkle.on_connection(conn) { @merkle.update_root! }
    end
  end
end
