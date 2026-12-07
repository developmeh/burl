require "./database"
require "./merkle_stored"
require "./write_transaction"

module Burl
  # The fork's objects and lists into home, for `Fork.adopt!` (fork.cr),
  # `ADOPT_CHUNK` rows to a transaction with a `Fiber.yield` between.
  # Plan 2184 FORK-OBJECTS (ADR-0069): read and written through `Merkle`'s
  # methods, so neither side names the other's object tables.
  module Fork
    # Every object first, then every list, so each list's rows find their
    # objects in home whichever chunk brought them. Two reads of the fork's
    # store, one object in memory at a time plus a chunk.
    private def self.copy_store(home : Database, fork : Database, chunk : Int32) : Nil
      batch = [] of Merkle::Stored
      fork.merkle.each_stored do |object|
        batch << object
        if batch.size >= chunk
          adopt_objects(home, batch)
          Fiber.yield
        end
      end
      adopt_objects(home, batch)
      copy_lists(home, fork, chunk)
    end

    # The fork's lists into home, a chunk of whole lists per transaction
    # with a `Fiber.yield` between, as `.copy_store` does for objects.
    #
    # **A list is copied only when home stores no rows for that hash**
    # (`Merkle#adopt_list!`). Two files can store one hash in different
    # forms (ADR-0063), and the fork's rows beside home's would make home's
    # object read as a broken delta. Home can write in any yield, so the
    # question is asked inside the transaction that writes, and no list is
    # split across two.
    private def self.copy_lists(home : Database, fork : Database, chunk : Int32) : Nil
      batch = [] of Merkle::Stored
      rows = 0
      fork.merkle.each_stored(copies: true) do |object|
        next if object.edges.empty? && object.copies.empty?
        batch << object
        rows += object.edges.size
        if rows >= chunk
          adopt_lists(home, batch)
          rows = 0
          Fiber.yield
        end
      end
      adopt_lists(home, batch)
    end

    private def self.adopt_objects(home : Database, batch : Array(Merkle::Stored)) : Nil
      return if batch.empty?
      WriteTransaction.open(home.db) do |conn|
        merkle = Merkle.new(conn)
        batch.each { |object| merkle.adopt!(object) }
      end
      batch.clear
    end

    private def self.adopt_lists(home : Database, batch : Array(Merkle::Stored)) : Nil
      return if batch.empty?
      WriteTransaction.open(home.db) do |conn|
        merkle = Merkle.new(conn)
        batch.each { |object| merkle.adopt_list!(object) }
      end
      batch.clear
    end
  end
end
