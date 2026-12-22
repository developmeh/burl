module BurlRecipe
  # `Rows from pages taking .link and "h2[Hi *]" as hits` (SPEC 2, *Rows
  # from a list*; Paul, 2026-12-21, REVIEW 2867): one row for each match,
  # with a cell for each thing taken. A field gives one cell. A query gives
  # one for each thing it finds in a note, so an item with no match gives no
  # row, and `count` before it gives how many, 0 too. The rows' cells have a
  # place and no name, as `Declare`'s have.
  module RowsFrom
    NAME = "rows.from"
    # The slot that says what to take, and the list it is taken from.
    TAKING = "k"
    LIST   = "x"

    # Once for each kind of list, notes first, whose words the step list
    # shows, and for one note.
    def self.signatures : Array(Signature)
      ([Kind::Notes, Kind::Note] + Kind.values.select(&.set?)).uniq.map do |kind|
        Signature.new("Rows from {#{LIST}: #{kind.to_s.downcase}} taking {#{TAKING}: text}", NAME, Kind::Rows, Origin::BuiltIn,
          shapes: {TAKING => Shape::Taking})
      end
    end

    DOC = %(Makes a row for each match: a field, as .link, and what a query finds in each note, as "h2", joined by and. ) +
          %(Put count in front of a query for how many it finds.)

    # Why a query cannot fill a cell, or nil when it can: a cell is one line
    # of text.
    def self.problem(kind : Kind) : String?
      thing = case kind
              when .rows?          then "A table"
              when .code?, .codes? then "A code block"
              else                      return nil
              end
      "#{thing} does not fit in a cell. Write count before the query for how many there are."
    end
  end
end
