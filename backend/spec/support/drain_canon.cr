# A notebook's rows as a digest that two runs of one example agree on,
# for `drain_by_verbs_spec.cr`'s recorded baseline (plan 2184 STORE-1b).
#
# Every run mints fresh ids: stable ids, copy ids, import ids, and the
# hashes over them. So each id, a 32- or 64-digit hex token in any value,
# is replaced by a label the rows themselves decide, never by its value:
# color refinement (Weisfeiler-Lehman). Every id starts with one label;
# each round, an id's next label is a digest of its label and of every
# row it appears in, written with the other ids' labels and with its own
# place in that row. Rounds stop when the partition stops changing, or
# after `ROUNDS`. Equal ids keep equal labels and ids the rows tell apart
# get different ones, so a drain that swaps which id goes where changes
# the digest. One that swaps two ids no row tells apart does not: such
# ids are symmetric, and no labelling can see the swap.
#
# A key that a repair of shared sort keys wrote ends in a suffix of the
# note's own stable id (`SortTwins`), so it differs from run to run though
# no id token shows it. It is written `<repair>`.
#
# Clock times and the device names are blanked, since the rows give them
# no structure to label. A clock column is written as `<time>` when it is
# set and `<null>` when it is not, and never left out (plan 2184
# CANON-NULLS): whether a remark is retired, a conflict answered or a drain
# finished is the column being set at all.
module DrainCanon
  ROUNDS = 6

  ID   = /\b(?:[0-9a-f]{64}|[0-9a-f]{32})\b/
  TIME = /\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d(?:\.\d+)?Z?/

  # A spec's scratch file name (`File.tempname`: prefix, date, pid and a
  # random tail), which a drain records as where it came from
  # (`imports.source_name`, MR-PANE).
  SCRATCH = /burl-[a-z-]+-\d{8}-\d+-[0-9a-z]+/

  # A column filled from a clock, which `TIME` cannot see in every form.
  CLOCK_COLUMN = /(^|_)at$|^mtime$/

  # The tables whose `signature` is made by this computer's host key
  # (`Burl::AcceptSignature`). A spec's key differs each run, so the column
  # is written `<signed>` or `<null>`, as a clock is.
  HOST_SIGNED = {"guidance_acceptance", "recipe_acceptance"}

  # One row of one table: its cells' text with each id cut out, and the
  # ids in the order they appear.
  record Row, table : String, parts : Array(String), ids : Array(String)

  # Every row of every table of `db`, each clock column as `<time>` or
  # `<null>`.
  def self.rows(db : Burl::Database, prefix : String = "") : Array(Row)
    out = [] of Row
    repaired = repair_suffixes(db)
    db.db.query_all("SELECT name FROM sqlite_schema WHERE type = 'table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
      as: String).each do |table|
      columns = db.db.query_all("SELECT name FROM pragma_table_info(?) ORDER BY cid", table, as: String)
      next if columns.empty?
      selected = columns.map do |c|
        if c.matches?(CLOCK_COLUMN)
          %(CASE WHEN "#{c}" IS NULL THEN '<null>' ELSE '<time>' END)
        elsif c == "signature" && HOST_SIGNED.includes?(table)
          %(CASE WHEN "#{c}" IS NULL THEN '<null>' ELSE '<signed>' END)
        else
          %("#{c}")
        end
      end
      db.db.query("SELECT #{selected.join(", ")} FROM \"#{table}\"") do |rs|
        rs.each do
          text = columns.map { (v = rs.read).is_a?(Bytes) ? v.hexstring : v.to_s }.join("|")
          # An arrival's pins hold trees and are part of no record.
          next if table == "merkle_roots" && columns.first == "name" && text.starts_with?("arrival-pin:")
          repaired.each { |suffix| text = text.gsub(suffix, "<repair>") }
          out << row("#{prefix}#{table}", text)
        end
      end
    end
    out
  end

  private def self.repair_suffixes(db : Burl::Database) : Array(String)
    db.db.query_all("SELECT stable_id, sort_key FROM notes", as: {String, String}).compact_map do |(id, key)|
      suffix = Burl::SortKey.suffix_for(id)
      suffix if key.ends_with?(suffix)
    end
  end

  # `text` as a row of `table`, for a value that is not a table's: a
  # drain's outcome, a dry run's report.
  def self.row(table : String, text : String) : Row
    blanked = blank(text)
    parts = [] of String
    ids = [] of String
    last = 0
    blanked.scan(ID) do |m|
      parts << blanked[last...m.begin(0)]
      ids << m[0]
      last = m.end(0)
    end
    parts << blanked[last..]
    Row.new(table, parts, ids)
  end

  def self.blank(text : String) : String
    out = text.gsub(TIME, "<time>").gsub(SCRATCH, "<scratch>")
    devices.each { |d| out = out.gsub(d, "<device>") }
    out
  end

  # The names a run's device and host put in rows.
  def self.devices : Array(String)
    [Burl::DeviceId.current, System.hostname].reject(&.empty?).uniq!.sort_by! { |s| -s.size }
  end

  # Each table's row count and digest, the ids labelled.
  def self.digest(rows : Array(Row)) : Hash(String, String)
    labels = refine(rows)
    by_table = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
    rows.each { |r| by_table[r.table] << write(r, labels) }
    by_table.to_h { |table, texts| {table, "#{texts.size} #{sha(texts.sort!.join("\n"))}"} }
  end

  # The labels refinement settles on.
  def self.refine(rows : Array(Row)) : Hash(String, String)
    labels = {} of String => String
    rows.each { |r| r.ids.each { |id| labels[id] = "0" } }
    classes = 1
    ROUNDS.times do
      seen = Hash(String, Array(String)).new { |h, k| h[k] = [] of String }
      rows.each do |r|
        text = write(r, labels)
        r.ids.each_with_index { |id, at| seen[id] << "#{text}@#{at}" }
      end
      labels = labels.to_h { |id, label| {id, sha("#{label}\n#{seen[id].sort!.join("\n")}")} }
      now = labels.values.uniq.size
      break if now == classes
      classes = now
    end
    labels
  end

  # A row as text, each id written as its label.
  def self.write(r : Row, labels : Hash(String, String)) : String
    String.build do |io|
      io << r.table << '|'
      r.parts.each_with_index do |part, i|
        io << part
        io << '#' << labels[r.ids[i]][0, 16] if i < r.ids.size
      end
    end
  end

  def self.sha(text : String) : String
    Digest::SHA256.hexdigest(text)[0, 16]
  end
end
