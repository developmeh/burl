require "http/server"

# Gives back an id only when it is 32 lowercase hex digits.
module NoteIds
  def self.checked(value : String) : String
    raise ArgumentError.new("not an id") unless value.matches?(/\A[0-9a-f]{32}\z/)
    value
  end
end

# Serves the note a request names, by its checked id and by its raw id.
class NoteById
  include HTTP::Handler

  def call(context : HTTP::Server::Context) : Nil
    id = NoteIds.checked(context.request.query_params["id"]? || "")
    context.response.print File.read(File.join("/srv/notes", "#{id}.md"))
    raw = context.request.query_params["raw"]? || ""
    context.response.print File.read(File.join("/srv/notes", "#{raw}.md"))
  end
end
