# The last step in naming an attachment's file in either export, and a code
# note's in the raw one.
module Burl::ExportName
  # A program that opens a database also reads files beside it that are
  # named after it: burl's are the notebook's name with `-` or `.` and more
  # after it, SQLite's end in one of these.
  SQLITE_SIDE = /-(journal|wal|shm)\z/i

  # `.burl` with a `-` or a `.` after it.
  BURL_SIDE = /\.(burl)(?=[-.])/i

  # `name`, changed when it is the name of a database's side file: the dot
  # of each `.burl` that goes on becomes `_`, which leaves a picture its
  # extension, and an SQLite ending gets `.txt` after it. Run on the whole
  # name, last, since cleaning, an extension or a `-2` can make one.
  def self.final(name : String) : String
    name = name.gsub(BURL_SIDE) { |_, match| "_#{match[1]}" }
    name.matches?(SQLITE_SIDE) ? "#{name}.txt" : name
  end

  # `stem` + `extension`, or with `-2`, `-3`... after the stem, whichever
  # `taken`, a set of `HtmlExport.name_key`s, does not hold. Each is as
  # `.final` leaves it, unless `side_rule` is false.
  def self.unique(stem : String, extension : String, taken : Set(String), side_rule : Bool = true) : String
    n = 1
    loop do
      name = n == 1 ? "#{stem}#{extension}" : "#{stem}-#{n}#{extension}"
      name = final(name) if side_rule
      return name unless taken.includes?(HtmlExport.name_key(name))
      n += 1
    end
  end
end
