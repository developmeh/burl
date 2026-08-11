module Burl
  struct Note
    getter id : Int64
    getter parent_id : Int64?
    getter sort_key : Float64
    getter title : String
    getter body : String
    getter icon : String?
    getter created_at : String
    getter updated_at : String
    # How `body` is meant to be read: "plain", "markdown", "todotxt" or
    # "richtext" (the schema's CHECK constraint is the authority). Last,
    # not next to `body`, because `notes` appends it last — see below.
    getter format : String

    def initialize(@id, @parent_id, @sort_key, @title, @body, @icon, @created_at, @updated_at,
                   @format = "markdown")
    end

    # Reads one row in `notes`' own column order (`id, parent_id,
    # sort_key, title, body, icon, created_at, updated_at, format`) — every
    # query in `Notes` that returns full rows does `SELECT n.*` against
    # exactly that order (see backend/db/queries.sql), and
    # `Notes::RETURNING_NOTE` spells the same order out by hand. All three
    # move together or none of them do.
    def self.from_result_set(rs : DB::ResultSet) : Note
      Note.new(
        id: rs.read(Int64),
        parent_id: rs.read(Int64?),
        sort_key: rs.read(Float64),
        title: rs.read(String),
        body: rs.read(String),
        icon: rs.read(String?),
        created_at: rs.read(String),
        updated_at: rs.read(String),
        format: rs.read(String),
      )
    end
  end
end
