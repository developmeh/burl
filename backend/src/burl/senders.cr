require "db"

module Burl
  # The copies drains come from (ADR-0054; plan 280, SLICE MR-TRUST, note
  # 1067). A sender is the token a drain carries, the copy's `copy_id`, and
  # it is not security: anyone holding the copy holds the token.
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
  end
end
