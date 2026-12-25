require "db"
require "./merkle"
require "./sync_exchange"
require "./write_transaction"

module Burl
  # The trees this notebook and each computer it syncs with exchanged (plan
  # 2622, OLDBASE), whichever of the two clicked. Each side files its records
  # under the key the other signs with, by its own clock. A merge between the
  # two starts from the newest of home's records about this computer whose
  # tree the computer still has (`Import.recorded_meeting`).
  #
  # Four pins for each computer, replaced at every sync and never added to:
  #
  # - `took`, the last tree of theirs merged here.
  # - `sent`, the last tree sent them that they merged.
  # - `offered`, the last tree they fetched, and `handed`, the one before it
  #   that they are known to hold, so a pull that breaks off half way leaves
  #   that one standing.
  #
  # A pin outlives the thinning of checkpoints, so the side that sent a tree
  # still has it when it wrote on since. They go with the link. Computers that
  # type a code cannot be told apart, so they share one set, which counts for
  # a computer that signs too, and never between those that only type codes.
  #
  # `/roots`, and so a sync's pull, shows a computer its own, as `met:took`
  # and so on, and nothing about any other. An older burl reads them as pins
  # like any other. A whole copy of the file (`/burl`) holds them all, as it
  # holds the keys.
  module Meetings
    PREFIX   = "met:"
    CONSUMED = /\Aimport:.*:consumed\z/im

    # The pins for a computer, as their names end.
    ROLES = {"took", "sent", "offered", "handed"}

    # Who a computer is that typed a code instead of signing.
    BY_CODE = "code"

    # The names a computer is shown the records about it by.
    SHOWN = ROLES.map { |role| PREFIX + role } + ROLES.map { |role| "#{PREFIX}#{BY_CODE}:#{role}" }

    # The pin in a pulled file that says whose notebook it is.
    PULLED_PREFIX = "pulled from:"

    # A tree the sender took in, among the rows it sends.
    TAKEN_PREFIX = "taken:"

    # What a `consumed` pin's reason says before the key it came from.
    FROM = "from "

    # How long a sync waits to write a record, in milliseconds. A window
    # answers and sends on its frame's thread.
    LOCK_WAIT_MS = 100

    # Whether `name` is one of the pins kept for a computer, any computer's.
    def self.record?(name : String) : Bool
      name.starts_with?(PREFIX)
    end

    # Whether `name` says which tree one computer had from another. A copy
    # carries such a row with the rest of the file, so holding it says nothing
    # about where the copy was taken.
    def self.meeting?(name : String) : Bool
      record?(name) || name.matches?(CONSUMED)
    end

    # Whether the tree `name` names is this file's own, not another computer's.
    def self.own_tree?(name : String) : Bool
      name.ends_with?(":sent") || handed_over?(name) || name.ends_with?(":merged")
    end

    def self.exchange?(name : String) : Bool
      SHOWN.includes?(name)
    end

    # A sender's own pin, as it goes up: that it has the tree, or took it in,
    # and not whose it was.
    def self.sent_up(name : String, i : Int32) : String
      return name unless record?(name)
      name.ends_with?(":took") ? "#{TAKEN_PREFIX}#{i}" : "kept:#{i}" # rule:senttaken
    end

    # Whether `name`, a row a computer sent, says that it took the tree in.
    def self.taken?(name : String) : Bool
      name.starts_with?(TAKEN_PREFIX) || name.matches?(CONSUMED)
    end

    # Whether `name` records a tree the computer fetched. It has it only once
    # it took it in: a pull can end before its merge.
    def self.handed_over?(name : String) : Bool
      name.ends_with?(":offered") || name.ends_with?(":handed")
    end

    # The key of the computer whose notebook a pulled file is, from its rows.
    def self.pulled_from(rows : Array({String, String, String})) : String?
      rows.each { |row| return row[0].lchop(PULLED_PREFIX) if row[0].starts_with?(PULLED_PREFIX) }
    end

    # Home handed `tree` to `peer`, which said it names the trees `held`.
    # What was offered before is `handed` once `peer` holds it.
    def self.offered!(db : Database, peer : String?, tree : String, held : Enumerable(String)) : Nil
      peer ||= BY_CODE
      best_effort(db) do |merkle|
        was = merkle.root_named(name(peer, "offered"))
        if was && held.includes?(was.hash)
          merkle.unpin!(name(peer, "handed"))
          merkle.adopt_root!(name(peer, "handed"), was.hash, "pin", was.created_at, "sync")
        end
        merkle.pin_newest!(name(peer, "offered"), tree, "sync")
      end
    end

    # `tree` was sent to `peer`, which merged it. A notebook opened only for
    # reading keeps no name on it.
    def self.sent!(db : Database, peer : String, tree : String) : Nil
      best_effort(db, &.pin_newest!(name(peer, "sent"), tree, "sync"))
    end

    # `tree` of `peer`'s has nothing this file lacks, so no merge ran.
    def self.met!(db : Database, peer : String, tree : String) : Nil
      best_effort(db, &.pin_newest!(name(peer, "took"), tree, "sync"))
    end

    # `tree` of `peer`'s was merged here, in the caller's transaction.
    def self.took!(conn : DB::Connection, peer : String, tree : String) : Nil
      Merkle.new(conn).pin_newest!(name(peer, "took"), tree, "sync")
    end

    # A revert took back a merge of `tree`: whoever sent it has not been
    # merged that far any more.
    def self.untook!(conn : DB::Connection, tree : String) : Nil
      merkle = Merkle.new(conn)
      merkle.root_names_for(tree).each do |held|
        merkle.unpin!(held) if record?(held) && held.ends_with?(":took")
      end
    end

    # The link with `peer` ended.
    def self.forget!(conn : DB::Connection, peer : String) : Nil
      ROLES.each { |role| Merkle.new(conn).unpin!(name(peer, role)) }
    end

    # `roots` as home shows them to `peer`, nil for one that typed a code and
    # gets no pins: the pins about it under the names without its key, none
    # about another, and a tree taken in from another under a name that does
    # not say so.
    def self.shown_to(roots : Array(Merkle::Root), peer : String?) : Array(SyncExchange::RootRow)
      own = {} of String => String
      ROLES.each do |role|
        next unless peer # rule:codesunshown
        own[name(BY_CODE, role)] = name(BY_CODE, role)
        own[name(peer, role)] = PREFIX + role
      end
      roots.compact_map do |root|
        shown = root.name
        if record?(shown)
          shown = own[shown]? || next # rule:ownmeetings
        elsif anothers?(root, peer)   # rule:anothers
          shown = "kept:#{shown.lchop("import:").rchop(":consumed")}"
        end
        SyncExchange::RootRow.new(shown, root.hash, root.kind, root.created_at)
      end
    end

    # Whether `root` names a tree taken in from a computer other than `peer`.
    def self.anothers?(root : Merkle::Root, peer : String?) : Bool
      return false unless root.name.matches?(CONSUMED)
      root.reason.try { |reason| reason.starts_with?(FROM) && reason != "#{FROM}#{peer || BY_CODE}" } || false
    end

    private def self.best_effort(db : Database, & : Merkle ->) : Nil
      WriteTransaction.with_busy_timeout(LOCK_WAIT_MS) do
        WriteTransaction.open(db.db) { |conn| yield Merkle.new(conn) }
      end
    rescue WriteRefused | SQLite3::Exception
      # The sync goes on. The next merge starts from an older exchange.
    end

    private def self.name(peer : String, role : String) : String
      "#{PREFIX}#{peer}:#{role}"
    end
  end
end
