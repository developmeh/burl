require "./spec_helper"
require "http/server"

# MCPTERM-SPANS (plan 411). A client closes burl-mcp's stdin to end a
# session, and escalates to SIGTERM, then SIGKILL, when the process does
# not leave promptly. EOF ends the server through `src/mcp.cr`'s `ensure`,
# which flushes the exporter and closes the database. SIGTERM used to take
# the default action, so a session ended that way lost its last batch of
# spans. Now it ends the way EOF does: the trap only signals, and the
# serving loop stops at the next request boundary.
#
# These run the real `burl-mcp` (`src/mcp.cr`), built on first use, as
# `mcp_spec.cr` builds its probe: the property is about a real process's
# signal and exit.
private module McpTermBinary
  @@binary : String?

  def self.binary : String
    @@binary ||= begin
      binary = File.tempname("burl-mcp-term")
      source = File.join(__DIR__, "..", "src", "mcp.cr")
      status = Process.run("crystal", ["build", "--no-debug", "-o", binary, source])
      raise "could not build #{source}" unless status.success?
      binary
    end
  end
end

# A collector that keeps every POST body it is sent.
private class McpTermCollector
  getter bodies = Channel(String).new(64)
  getter port : Int32

  def initialize
    @server = HTTP::Server.new do |context|
      @bodies.send(context.request.body.try(&.gets_to_end) || "")
      context.response.status_code = 200
      context.response.content_type = "application/json"
      context.response.print("{}")
    end
    @port = @server.bind_tcp("127.0.0.1", 0).port
    spawn { @server.listen }
    Fiber.yield
  end

  # Every body received within `wait`, joined.
  def received(wait : Time::Span) : String
    seen = [] of String
    deadline = Time.instant + wait
    loop do
      left = deadline - Time.instant
      break if left <= Time::Span.zero
      select
      when body = @bodies.receive
        seen << body
      when timeout(left)
        break
      end
    end
    seen.join("\n")
  end

  def close : Nil
    @server.close
  end
end

private MCP_TERM_HELLO = %({"jsonrpc":"2.0","id":1,"method":"initialize","params":{}}\n) +
                         %({"jsonrpc":"2.0","method":"notifications/initialized"}\n)

private def mcp_term_call(id : Int32, name : String, arguments : Hash(String, String)) : String
  %({"jsonrpc":"2.0","id":#{id},"method":"tools/call","params":{"name":#{name.to_json},"arguments":#{arguments.to_json}}}\n)
end

# Starts burl-mcp on `path`, tracing to `endpoint`, with stdin left open.
private def mcp_term_start(path : String, endpoint : String, home : String) : Process
  env = {"HOME" => home, "XDG_CONFIG_HOME" => File.join(home, "config"),
         "BURL_TRACE" => "1", "BURL_TRACE_ENDPOINT" => endpoint}
  Process.new(McpTermBinary.binary, [path], env: env, input: :pipe, output: :pipe, error: :pipe)
end

# Reads stdout lines until the response with `id` arrives.
private def mcp_term_await(process : Process, id : Int32) : JSON::Any
  while line = process.output.gets
    message = JSON.parse(line)
    return message if message["id"]?.try(&.as_i?) == id
  end
  raise "burl-mcp closed stdout before answering #{id}"
end

# Waits up to `limit` for the process to end; nil if it did not.
private def mcp_term_wait(process : Process, limit : Time::Span) : Process::Status?
  done = Channel(Process::Status).new(1)
  spawn { done.send(process.wait) }
  select
  when status = done.receive
    status
  when timeout(limit)
    nil
  end
end

private def with_mcp_term_notebook(&)
  path = File.tempname("burl-mcp-term", ".burl")
  home = File.tempname("burl-mcp-term-home")
  Dir.mkdir_p(home)
  Burl::Database.create(path).close
  collector = McpTermCollector.new
  begin
    yield path, home, collector
  ensure
    collector.close
    FileUtils.rm_rf(home)
    {path, "#{path}-wal", "#{path}-shm"}.each { |f| File.delete(f) if File.exists?(f) }
  end
end

describe "burl-mcp on SIGTERM (MCPTERM-SPANS)" do
  it "ends as EOF does: exit 0, and the last tool call's spans reach the collector" do
    with_mcp_term_notebook do |path, home, collector|
      process = mcp_term_start(path, "http://127.0.0.1:#{collector.port}", home)
      begin
        process.input.print(MCP_TERM_HELLO)
        process.input.print(mcp_term_call(2, "burl_search", {"query" => "x"}))
        process.input.flush
        mcp_term_await(process, 2)
        # Inside the exporter's batch window: only the stop's flush sends it.
        process.signal(Signal::TERM)
        status = mcp_term_wait(process, 10.seconds)
        status.should_not be_nil
        status.not_nil!.success?.should be_true
        collector.received(5.seconds).should contain("burl.mcp.tool")
      ensure
        process.terminate rescue nil
      end
    end
  end

  it "leaves every write whole or absent when SIGTERM lands among them" do
    with_mcp_term_notebook do |path, home, collector|
      process = mcp_term_start(path, "http://127.0.0.1:#{collector.port}", home)
      bodies = (1..40).map { |i| "write #{i} " + ("x" * 20_000) }
      begin
        process.input.print(MCP_TERM_HELLO)
        bodies.each_with_index do |body, i|
          process.input.print(mcp_term_call(100 + i, "burl_note_create", {"title" => "term-#{i}", "body" => body}))
        end
        process.input.flush
        # The first write answered, the rest queued or under way.
        mcp_term_await(process, 100)
        process.signal(Signal::TERM)
        mcp_term_wait(process, 30.seconds).should_not be_nil
      ensure
        process.terminate rescue nil
      end
      db = Burl::Database.open(path)
      begin
        db.db.scalar("PRAGMA integrity_check").should eq("ok")
        by_title = Burl::Notes.new(db.db).all.to_h { |note| {note.title, note.body} }
        found = 0
        bodies.each_with_index do |body, i|
          stored = by_title["term-#{i}"]? || next
          stored.should eq(body)
          found += 1
        end
        found.should be >= 1
      ensure
        db.close
      end
    end
  end
end

describe Burl::MCP::Server do
  # The trap's half, in process: `#stop` ends a `#run` that is blocked
  # reading a pipe nobody closes, as EOF would.
  it "returns from run on stop, with stdin still open" do
    with_test_db do |db|
      reader, writer = IO.pipe
      output = IO::Memory.new
      protocol = Burl::MCP::Protocol.new(Burl::MCP::Tools.new(Burl::Notes.new(db.db), db), server_version: "spec")
      server = Burl::MCP::Server.new(protocol, reader, output)
      done = Channel(Nil).new(1)
      spawn do
        server.run
        done.send(nil)
      end
      writer.puts(%({"jsonrpc":"2.0","id":1,"method":"ping"}))
      writer.flush
      sleep 50.milliseconds
      server.stop
      select
      when done.receive
      when timeout(2.seconds)
        fail "run did not return after stop"
      end
      output.to_s.should contain(%("id":1))
      writer.close
      reader.close
    end
  end
end
