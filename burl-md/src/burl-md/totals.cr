require "./question"
require "./table"

module BurlMd
  # What a column's total shows (plan 1009, TABLE-TOTALS): how many of
  # its cells are not empty, or the sum of the ones that are numbers.
  enum TotalKind
    Count
    Sum

    # The word the totals comment spells this kind with.
    def word : String
      count? ? "count" : "sum"
    end
  end

  # One entry of a totals comment: a column, by its header name, and its
  # kind.
  record Total, column : String, kind : TotalKind

  # The line that removes line *line*, which read *before* when it was
  # computed. `Edit` replaces a line and `Insertion` adds one; neither
  # can say this.
  record Removal, line : Int32, before : String

  # Which of a table's columns show a total, read off the totals comment
  # on the line right after the table (Paul, 2026-11-18, review 1459
  # item 3: "Drawn; which totals are on is one HTML comment under the
  # table, the number never written"):
  #
  #     | Task | Hours |
  #     | --- | ---: |
  #     | parser | 3 |
  #     <!-- totals: Task count; Hours sum -->
  #
  # burl and other markdown viewers draw the comment as nothing, so the
  # numbers are only ever drawn, and a merge can never carry a stale one.
  struct TableTotals
    # 0-based line of the comment, and that line as the body had it;
    # both nil when the line after the table is not a totals comment.
    getter line : Int32?
    getter raw : String?
    # Every entry the comment holds that reads as a name and a kind, in
    # its order, including ones that name no column of the table.
    getter entries : Array(Total)

    def initialize(@line : Int32?, @raw : String?, @entries : Array(Total))
    end

    # What column *column* of *table* shows, or nil for none. An entry
    # belongs to the first column of its name (burl-coordinator,
    # 2026-11-20, ruling (c) on plan 1009), so a later column sharing
    # that name shows nothing.
    def kind(table : Table, column : Int32) : TotalKind?
      name = table.header[column]?
      return nil unless name && table.header.index(name) == column
      @entries.find { |entry| entry.column == name }.try(&.kind)
    end
  end

  module Totals
    # The comment's form: `<!-- totals: ` then entries split by `;`, then
    # ` -->`. Spaces inside it are not significant.
    PATTERN = /\A<!--\s*totals:(.*?)-->\s*\z/

    def self.read(body : String, table : Table) : TableTotals
      line = table.last_line + 1
      raw = body.split('\n')[line]?
      text = raw.try(&.rchop('\r'))
      match = text.try { |t| PATTERN.match(t) }
      return TableTotals.new(nil, nil, [] of Total) unless raw && match
      TableTotals.new(line, raw, entries(match[1]))
    end

    # An entry is a column name and a kind, split at its last space, so a
    # name may hold spaces and a kind's own word ("Sum count" counts the
    # column named "Sum"). One that does not read so is left out.
    private def self.entries(text : String) : Array(Total)
      text.split(';').compact_map do |part|
        entry = part.strip
        cut = entry.rindex(' ') || next
        name = entry[0...cut].strip
        kind = TotalKind.parse?(entry[cut + 1..]) || next
        name.empty? ? nil : Total.new(name, kind)
      end
    end

    # Whether column *column*'s name can be stored in the comment: not
    # empty, holding neither `;` (which splits entries) nor `-->` (which
    # ends the comment), and the first column of that name, since an
    # entry belongs to the first (burl-coordinator, 2026-11-20, rulings
    # (c) and (d) on plan 1009). Never escaped: such a column cannot be
    # totalled, and the reading view says why.
    def self.storable?(header : Array(String), column : Int32) : Bool
      name = header[column]?
      return false unless name
      !name.empty? && !name.includes?(';') && !name.includes?("-->") && header.index(name) == column
    end

    # The edit that makes column *column* show *kind*, or show nothing
    # for nil: the comment rewritten, added right after the table, or
    # removed with its last entry. Entries naming no column are dropped,
    # since the comment is being written anyway (burl-coordinator,
    # 2026-11-20, ruling (c)). Nil when the column already shows that.
    def self.set(body : String, table : Table, column : Int32, kind : TotalKind?) : Edit | Insertion | Removal | Nil
      unless 0 <= column < table.columns
        raise Error.new("the table has #{table.columns} columns, so no column #{column}")
      end
      unless storable?(table.header, column)
        raise Error.new("column #{column}'s name can't be stored in the totals line")
      end
      totals = read(body, table)
      return nil if totals.kind(table, column) == kind
      kinds = (0...table.columns).map { |k| k == column ? kind : totals.kind(table, k) }
      write(body, table, totals, kinds, table.header)
    end

    # The edit that follows column *column*'s rename to *name*: its
    # entry under the new name, or dropped when the new name cannot be
    # stored. Nil when the column shows no total.
    def self.rename(body : String, table : Table, column : Int32, name : String) : Edit | Removal | Nil
      totals = read(body, table)
      return nil unless totals.kind(table, column)
      header = table.header.dup
      header[column] = name.strip
      kinds = (0...table.columns).map do |k|
        k == column && !storable?(header, k) ? nil : totals.kind(table, k)
      end
      write(body, table, totals, kinds, header).as(Edit | Removal | Nil)
    end

    private def self.write(body : String, table : Table, totals : TableTotals, kinds : Array(TotalKind?),
                           header : Array(String)) : Edit | Insertion | Removal | Nil
      lines = body.split('\n')
      last = table.last_line
      raise Stale.new("line #{last} has changed since the table was read") unless lines[last]? == table.last_raw
      ending = table.last_raw.ends_with?('\r') ? "\r" : ""
      entries = kinds.each_with_index.compact_map { |(kind, k)| kind ? "#{header[k]} #{kind.word}" : nil }.to_a
      text = entries.empty? ? nil : "<!-- totals: #{entries.join("; ")} -->#{ending}"
      if (line = totals.line) && (raw = totals.raw)
        return Removal.new(line, raw) unless text
        return text == raw ? nil : Edit.new(line, raw, text)
      end
      text ? Insertion.new(last, table.last_raw, text) : nil
    end
  end

  # The totals comment under *table* (plan 1009, TABLE-TOTALS).
  def self.totals(body : String, table : Table) : TableTotals
    Totals.read(body, table)
  end

  # Whether column *column* of *table* can be totalled: its name fits
  # the totals comment.
  def self.storable_total?(table : Table, column : Int32) : Bool
    Totals.storable?(table.header, column)
  end

  # The edit that makes column *column* of *table* show *kind*, or no
  # total for nil. Raises `Error` for a column that cannot be totalled
  # and `Stale` when the lines it rewrites changed since *table* was read.
  def self.set_total(body : String, table : Table, column : Int32, kind : TotalKind?) : Edit | Insertion | Removal | Nil
    Totals.set(body, table, column, kind)
  end

  # The edit that follows column *column* of *table* being renamed to
  # *name*, or nil when it shows no total.
  def self.rename_total(body : String, table : Table, column : Int32, name : String) : Edit | Removal | Nil
    Totals.rename(body, table, column, name)
  end

  # *body* without *removal*'s line. Raises `Stale` when that line no
  # longer reads as it did.
  def self.apply(body : String, removal : Removal) : String
    lines = body.split('\n')
    unless lines[removal.line]? == removal.before
      raise Stale.new("line #{removal.line} has changed since the removal was computed")
    end
    lines.delete_at(removal.line)
    lines.join('\n')
  end
end
