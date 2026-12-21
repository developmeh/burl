module Burl
  module WriteLog
    # **What a replay did not move, until the window takes it** (WLOG-7,
    # Paul, REVIEW 2781 item 2, 2026-12-21: "The waiting move's line, word
    # for word, until your next change"). `.replay!` runs before burl-ui
    # makes its window and again after another program's change, on the
    # window's own pool; the window asks once a replay is done
    # (`App#say_kept_not_moved!`), and hears each move once.
    #
    # By the pool, so a second notebook's window never hears the first's.
    # burl-mcp replays too, and never asks: whichever process replays an
    # entry first takes it out of the log, so a move burl-mcp replayed is
    # not made and not said, as it has no footer to say it in. What it
    # keeps here is one record per kept move it could not make.
    @@not_moved = {} of UInt64 => Array(WriteQueue::NotMoved)
    @@not_moved_lock = Mutex.new

    # The moves the last replays on `session` did not make, once.
    def self.take_not_moved(session : DB::Database) : Array(WriteQueue::NotMoved)
      @@not_moved_lock.synchronize { @@not_moved.delete(session.object_id) } || [] of WriteQueue::NotMoved
    end

    # Keeps `moves`, titled as the notebook has them now, for
    # `.take_not_moved`.
    private def self.not_moved!(session : DB::Database, moves : Array(WriteQueue::NotMoved)) : Nil
      return if moves.empty?
      titled = moves.map do |move|
        move.copy_with(title: title_of(session, move.note), parent_title: move.parent.try { |sid| title_of(session, sid) })
      end
      @@not_moved_lock.synchronize { (@@not_moved[session.object_id] ||= [] of WriteQueue::NotMoved).concat(titled) }
    end

    private def self.title_of(session : DB::Database, stable_id : String) : String?
      session.query_one?("SELECT title FROM notes WHERE stable_id = ?", stable_id, as: String)
    end
  end
end
