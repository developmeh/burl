require "http/server"
require "json"
require "db"

struct TitleChange
  include JSON::Serializable

  getter id : Int64
  getter title : String
end

# Gives a note the title a JSON body sets.
class NoteRetitle
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    body = context.request.body.try(&.gets_to_end) || "{}"
    change = TitleChange.from_json(body)
    @db.exec("UPDATE notes SET title = '#{change.title}' WHERE id = #{change.id}")
    context.response.print "saved"
  end
end
