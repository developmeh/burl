module Burl
  module UI
    # A copy signs its live root with this machine's key, so the drain
    # that takes it home names this machine as its sender (plan 411, SLICE
    # ID1-SENDER, note 1108; `Burl::Identity::RootSign`).
    #
    # Never on every save (burl-coordinator, 2026-12-08: an ssh-agent round
    # trip per autosave goes against the agent-write budgets, and can stall
    # the frame). A save asks for a signature `ROOT_SIGN_IDLE` later; a save
    # inside that window moves it on; when it comes due the signature is
    # made in a fiber, whose agent round trip is socket I/O that yields, so
    # the frame keeps drawing. Closing the notebook, and a send home, sign
    # straight away. Every way it can fail is a root left unsigned, and the
    # copy then comes home under its lineage token, as before.
    @[Part("window")]
    class App
      ROOT_SIGN_IDLE = 4.seconds

      # When the root is next due a signature, after the last save.
      @root_sign_due : Time::Instant? = nil

      # After a save: a signature once the copy has been idle a while.
      private def root_sign_after_save! : Nil
        @root_sign_due = Time.instant + ROOT_SIGN_IDLE
      end

      # Each frame: makes the signature when it has come due.
      private def tend_root_sign! : Nil
        due = @root_sign_due || return
        return if Time.instant < due
        @root_sign_due = nil
        db = @db
        spawn(name: "burl-root-sign") { root_sign_quietly(db) }
      end

      # At close and before a send home: now, on the caller's own time.
      private def root_sign_now! : Nil
        @root_sign_due = nil
        root_sign_quietly(@db)
      end

      private def root_sign_quietly(db : Burl::Database) : Nil
        Burl::Identity::RootSign.sign_live!(db)
      rescue Exception
        # Best-effort, and a fiber may outlive the notebook it was given:
        # any failure leaves the root unsigned, and the copy is then named
        # by its lineage token.
      end
    end
  end
end
