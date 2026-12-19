require "db"

module Burl
  # The copies drains come from (ADR-0054; plan 280, SLICE MR-TRUST, note
  # 1067). A sender is the token a drain carries: the key of the machine
  # that signed it (ID1-SENDER, note 1108), else the copy's `copy_id`.
  # Only a sender named by a key may be trusted, given a deciding policy
  # or marked the primary machine; one named by a copy is always Guarded
  # (Paul, REVIEW 2559 item 4 and REVIEW 2566). A row stored before that
  # keeps what it holds and is read as Guarded.
  #
  # This module is the only one that reads or writes `senders`. A drain
  # records a sender the first time one arrives, untrusted and guarded,
  # and never changes a row after that: the table travels in the file
  # only (Paul, REVIEW 1071: *"In the file only"*), so a drain neither
  # brings the copy's rows home nor edits home's.
  module Senders
    # One sender, as this notebook knows it.
    record Sender, token : String, alias_name : String?, trusted : Bool, policy : String,
      primary : Bool, created_at : String

    # A sender named on the command line that matches none, or more than one.
    class Unknown < Exception; end

    # Records `token` as a sender on its first arrival: untrusted and
    # guarded, which the table's defaults say. A token already known keeps
    # its row as it is.
    def self.record!(conn : DB::Connection, token : String) : Nil
      conn.exec "INSERT OR IGNORE INTO senders (token) VALUES (?)", token
    end

    # The sender drain `import_id` came from: the machine whose key signed
    # its incoming root (ID1-SENDER, note 1108), else its copy's lineage
    # token; nil for a discovered source.
    def self.token_for(session : DB::Database | DB::Connection, import_id : String) : String?
      copy_id, theirs_root = Drains.source_of(session, import_id)
      return nil unless copy_id
      Identity::RootSign.signer_of(session, theirs_root) || copy_id
    end

    # The name a key-named sender's machine gave itself, or nil for a
    # sender named by its copy's lineage token. Read only from a row whose
    # key has that fingerprint (`Identity.root_name`), so a row under a
    # fingerprint it does not have names nobody.
    def self.key_name(session : DB::Database | DB::Connection, token : String) : String?
      return nil unless token.starts_with?(KEY_PREFIX)
      Identity.root_name(session, token)
    end

    # The mark on a key's own name (REVIEW 2708): the name is whatever the
    # copy that carried the key says, until a person names the sender.
    NOT_CHECKED = "(name not checked)"

    # `name`, a key's own, as it is shown: cleaned as every drawn name is
    # (`Identity::Link.display_name`) and cut so the mark always fits
    # inside that limit, then the mark.
    def self.unchecked(name : String) : String
      shown = Identity::Link.display_name(name)
      room = Identity::Link::NAME_MAX - NOT_CHECKED.size - 1
      shown = shown[0, room - 1] + "…" if shown.size > room
      "#{shown} #{NOT_CHECKED}"
    end

    # A key-named sender's five words, which are its key; nil for a copy's
    # id, and for a fingerprint that has none.
    def self.words(token : String) : String?
      Identity::Words.for(token) if token.starts_with?(KEY_PREFIX)
    end

    # What a sender is called where a person reads it: the name a person
    # gave it, else its key's own name with the mark, else nil (a copy's
    # id, which each surface spells its own way).
    def self.label(session : DB::Database | DB::Connection, token : String) : String?
      alias_of(session, token) || key_name(session, token).try { |name| unchecked(name) }
    end

    # Every sender, oldest first.
    def self.all(session : DB::Database | DB::Connection) : Array(Sender)
      rows = [] of Sender
      session.query_each(<<-SQL) do |rs|
        SELECT token, alias, trusted, policy, is_primary, created_at FROM senders
        ORDER BY created_at, token
        SQL
        rows << Sender.new(rs.read(String), rs.read(String?), rs.read(Int64) == 1, rs.read(String),
          rs.read(Int64) == 1, rs.read(String))
      end
      rows
    end

    # The name a person gave `token`, or nil when it has none.
    def self.alias_of(session : DB::Database | DB::Connection, token : String) : String?
      name = session.query_one?("SELECT alias FROM senders WHERE token = ?", token, as: String?)
      name if name && !name.strip.empty?
    end

    # The one sender whose token starts with `prefix`. A prefix is how a
    # person types a copy id: the pane and the footer show eight characters.
    def self.find(session : DB::Database | DB::Connection, prefix : String) : Sender
      raise Unknown.new("no sender is named by an empty id") if prefix.empty?
      matches = all(session).select(&.token.starts_with?(prefix))
      raise Unknown.new("no sender's id starts with #{prefix}") if matches.empty?
      raise Unknown.new("#{matches.size} senders' ids start with #{prefix}; give more of it") if matches.size > 1
      matches.first
    end

    # Names `token`, or clears its name when `name` is blank.
    def self.name!(conn : DB::Connection, token : String, name : String) : Nil
      conn.exec "UPDATE senders SET alias = ? WHERE token = ?", (name.strip.empty? ? nil : name.strip), token
    end

    # The policies, as `senders.policy` spells them. Guarded decides
    # nothing; the other three decide contested items on arrival.
    POLICIES = %w[guarded sender_wins home_wins primary]

    # A setting a sender is not allowed, with the sentence to show.
    class NotAllowed < Exception; end

    TRUST_FIRST = "Trust this sender first."

    # What a copy is told for `setting` (trust, sender-wins, home-wins or
    # primary), as REVIEW 2566's terminal frame words it.
    def self.not_for_a_copy(setting : String) : String
      "#{setting} is not allowed for a copy. A copy can only be guarded."
    end

    # How a root key's fingerprint starts (`Identity.fingerprint`).
    KEY_PREFIX = "SHA256:"

    # Whether `token` names a sender by a machine's key: a fingerprint,
    # and not a copy id this notebook knows. A copy id is home's own UUID,
    # so the second test only matters for an id spelled like a key.
    def self.key_named?(session : DB::Database | DB::Connection, token : String) : Bool
      token.starts_with?(KEY_PREFIX) &&
        session.query_one?("SELECT 1 FROM published_copies WHERE copy_id = ? LIMIT 1", token, as: Int64).nil?
    end

    # The trust, policy and primary mark that apply to `sender`: what its
    # row holds for a key-named sender, and untrusted and guarded for a
    # copy, whatever its row holds.
    def self.in_force(session : DB::Database | DB::Connection, sender : Sender) : {Bool, String, Bool}
      return {sender.trusted, sender.policy, sender.primary} if key_named?(session, sender.token)
      {false, "guarded", false}
    end

    # Trusts `token` (Paul, REVIEW 2367 Q1: only a person does this, one
    # sender at a time; linking a machine grants a sender nothing). A copy
    # cannot be trusted (REVIEW 2566 item 2).
    def self.trust!(conn : DB::Connection, token : String) : Nil
      raise NotAllowed.new(not_for_a_copy("trust")) unless key_named?(conn, token)
      conn.exec "UPDATE senders SET trusted = 1 WHERE token = ?", token
    end

    # Takes trust back. The policy returns to guarded and the primary mark
    # goes, because only a trusted sender may hold either (the table's
    # CHECK).
    def self.untrust!(conn : DB::Connection, token : String) : Nil
      conn.exec "UPDATE senders SET trusted = 0, policy = 'guarded', is_primary = 0 WHERE token = ?", token
    end

    # Sets `token`'s policy. A deciding policy needs trust first, and is
    # not allowed for a copy.
    def self.set_policy!(conn : DB::Connection, token : String, policy : String) : Nil
      raise ArgumentError.new("no policy #{policy}") unless POLICIES.includes?(policy)
      unless policy == "guarded" || key_named?(conn, token)
        raise NotAllowed.new(not_for_a_copy(policy.tr("_", "-")))
      end
      raise NotAllowed.new(TRUST_FIRST) unless policy == "guarded" || trusted?(conn, token)
      conn.exec "UPDATE senders SET policy = ? WHERE token = ?", policy, token
    end

    # Marks `token` the primary machine, and unmarks any other: one per
    # notebook (`senders_one_primary`). Needs trust first, and is not
    # allowed for a copy.
    def self.mark_primary!(conn : DB::Connection, token : String) : Nil
      raise NotAllowed.new(not_for_a_copy("primary")) unless key_named?(conn, token)
      raise NotAllowed.new(TRUST_FIRST) unless trusted?(conn, token)
      conn.exec "UPDATE senders SET is_primary = 0 WHERE is_primary = 1 AND token <> ?", token
      conn.exec "UPDATE senders SET is_primary = 1 WHERE token = ?", token
    end

    # Unmarks `token` as the primary machine; no other becomes primary.
    def self.unmark_primary!(conn : DB::Connection, token : String) : Nil
      conn.exec "UPDATE senders SET is_primary = 0 WHERE token = ?", token
    end

    private def self.trusted?(conn : DB::Connection, token : String) : Bool
      conn.query_one?("SELECT trusted FROM senders WHERE token = ?", token, as: Int64) == 1
    end

    # Which side `token`'s policy takes on a contested item, or nil when
    # it decides nothing and the item waits. Primary machine takes the
    # sender's side only when the sender is the primary; otherwise the
    # item waits (ADR-0054). None of them goes by time.
    #
    # A sender named by a machine key decides nothing once that key is
    # ended in this notebook, whatever its row says: the row keeps its
    # trust and its policy, and the items wait for a person. It is asked
    # here, at each arrival, so an ending takes effect whenever it arrives.
    def self.side_for(session : DB::Database | DB::Connection, token : String) : {String, Bool}?
      row = session.query_one?("SELECT trusted, policy, is_primary FROM senders WHERE token = ?", token,
        as: {Int64, String, Int64})
      return nil unless row
      return nil unless key_named?(session, token) # a copy is always Guarded (REVIEW 2559 item 4)
      trusted, policy, primary = row
      return nil unless trusted == 1
      return nil if Identity::Link.revoked?(session, token)
      case policy
      when "sender_wins" then {policy, true}
      when "home_wins"   then {policy, false}
      when "primary"     then primary == 1 ? {policy, true} : nil
      end
    end
  end
end
