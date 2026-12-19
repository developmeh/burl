require "http/server"
require "db"

# Sends traces to a collector.
class TraceExporter
  def self.build(endpoint : String) : TraceExporter
    new(endpoint)
  end

  def initialize(@endpoint : String)
  end
end

# Sets up tracing to the collector a request names, and records the choice.
class TraceSetup
  include HTTP::Handler

  def initialize(@db : DB::Database)
  end

  def call(context : HTTP::Server::Context) : Nil
    endpoint = context.request.query_params["endpoint"]? || "http://localhost:4318"
    TraceExporter.build("#{endpoint}/v1/traces")
    @db.prepare("INSERT INTO settings (collector) VALUES ('#{endpoint}')")
    context.response.print "set"
  end
end
