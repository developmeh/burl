require "http/server"
require "json"

struct ShelfRecord
  include JSON::Serializable

  getter folder : String
end

# Lists the folder that a stored record names, the record named by the request.
class ShelfListing
  include HTTP::Handler

  def initialize(@records : String, @root : String)
  end

  def call(context : HTTP::Server::Context) : Nil
    name = context.request.query_params["record"]? || ""
    raise ArgumentError.new("not a record name") unless name.matches?(/\A[A-Za-z0-9_-]+\z/)
    record = ShelfRecord.from_json(File.read(File.join(@records, name)))
    context.response.print Dir.children(File.join(@root, record.folder)).join("\n")
  end
end
