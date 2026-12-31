require "./spec_helper"
require "../src/burl/mcp"

# MCPSELFUPGRADE (plan 284, design note 2461): a running burl-mcp hands its
# session to a newer installed build between requests. These drive the
# decision, the carry and the server loop in-process, with the exec
# replaced; `spec/mcp_selfupgrade.sh` (check burl-mcp-selfupgrade) runs
# the real exec between two real builds.

# Raised by the spec's exec in place of `Process.exec`, which never returns
# when it succeeds: it carries what the successor would have been given.
class MswExecuted < Exception
  getter path : String
  getter args : Array(String)
  getter carry : Burl::MCP::Carry?

  def initialize(@path, @args, @carry)
    super("exec #{@path}")
  end
end

# A forced outcome, for the server's rule that a request part of which
# committed is never run again.
class MswForcedOutcomeTools < Burl::MCP::Tools
  property forced : Burl::MCP::Tools::NewerOutcome? = nil

  def take_newer_outcome : Burl::MCP::Tools::NewerOutcome?
    forced
  end
end

# A tool that meets a newer notebook after committing a note, when
# `commit_first`, or before committing anything: the two sides of the
# rule that a newer build may run a request again only when nothing of it
# landed here.
class MswRefusingTools < Burl::MCP::Tools
  property commit_first = false

  private def dispatch_annotations(name : String, arguments : JSON::Any) : String?
    Burl::Notes.new(@db.db).create(nil, "landed before the refusal") if commit_first
    raise Burl::NewerFormatRefused.new(Burl::Migrate::CURRENT_VERSION + 1)
  end
end

# The paths and versions a swap sees. `launches` is what the launch path
# resolves to on each ask; its last value sticks.
private class MswRig
  property launches : Array(String?) = ["/run/A"] of String?
  property on_path : String? = nil
  property versions = {"/run/A" => "1.0.0"} of String => String?
  property exec_fails = false
  property probes = 0
  getter log = IO::Memory.new

  def launch : String?
    launches.size > 1 ? launches.shift : launches.first?
  end

  def swap(protocol : Burl::MCP::Protocol, tools : Burl::MCP::Tools, db : Burl::Database,
           running : String = "1.0.0", compactor : Burl::MCP::IdleCompactor? = nil) : Burl::MCP::Swap
    Burl::MCP::Swap.new(running, ["/abs/notes.burl", "--as", "lane"], protocol, tools, db, compactor,
      launch_path: -> { launch },
      path_lookup: -> { on_path },
      running_path: -> { "/run/A".as(String?) },
      prober: ->(path : String) { @probes += 1; versions[path]? },
      execer: ->(path : String, args : Array(String)) {
        raise IO::Error.new("Permission denied: #{path}") if exec_fails
        raise MswExecuted.new(path, args, Burl::MCP::Carry.take(IO::Memory.new))
      },
      log: log)
  end
end

private def msw_line(id : Int32, method : String, params : String = "{}") : String
  %({"jsonrpc":"2.0","id":#{id},"method":#{method.to_json},"params":#{params}})
end

private def msw_call(id : Int32, tool : String, arguments : String) : String
  msw_line(id, "tools/call", %({"name":#{tool.to_json},"arguments":#{arguments}}))
end

private def msw_init : String
  msw_line(1, "initialize", %({"protocolVersion":"2025-03-26","capabilities":{},"clientInfo":{"name":"spec-client","version":"0"}}))
end

private def msw_ids(output : IO::Memory) : Array(Int64)
  output.to_s.lines.compact_map { |l| JSON.parse(l)["id"]?.try(&.as_i64?) }
end

private def msw_setup(tools_class = Burl::MCP::Tools, &)
  with_test_db do |db|
    notes = Burl::Notes.new(db.db)
    tools = tools_class.new(notes, db)
    protocol = Burl::MCP::Protocol.new(tools, server_version: "1.0.0")
    yield db, notes, tools, protocol
  end
end

private def msw_newer_table(db : Burl::Database) : Nil
  DB.open("sqlite3://#{URI.encode_path(db.path)}") { |other| other.exec "CREATE TABLE from_a_newer_burl (x INTEGER)" }
end

private def msw_run(server : Burl::MCP::Server) : MswExecuted?
  server.run
  nil
rescue ex : MswExecuted
  ex
end

describe Burl::MCP::Swap do
  describe "trigger 1, the launch path" do
    it "does nothing, and runs nothing, while the launch path is unchanged" do
      msw_setup do |db, _notes, tools, protocol|
        rig = MswRig.new
        swap = rig.swap(protocol, tools, db)
        3.times { swap.before_request.should be_nil }
        rig.probes.should eq(0)
      end
    end

    it "hands over once the launch path resolves to a newer build, asking its version once" do
      msw_setup do |db, _notes, tools, protocol|
        rig = MswRig.new
        rig.launches = ["/run/A", "/run/B"] of String?
        rig.versions["/run/B"] = "1.1.0"
        swap = rig.swap(protocol, tools, db)
        found = swap.before_request.not_nil!
        found[0].path.should eq("/run/B")
        found[0].version.should eq("1.1.0")
        found[1].should eq(Burl::MCP::Swap::LAUNCH_PATH)
        rig.probes.should eq(1)
      end
    end

    it "never hands over to an older build, the same version, or a dev build" do
      {"0.9.0", "1.0.0", "1.0.0+other", "1.1.0-dev", nil}.each do |version|
        msw_setup do |db, _notes, tools, protocol|
          rig = MswRig.new
          rig.launches = ["/run/A", "/run/B"] of String?
          rig.versions["/run/B"] = version
          rig.swap(protocol, tools, db).before_request.should be_nil
        end
      end
    end

    it "never hands over from a dev build" do
      msw_setup do |db, _notes, tools, protocol|
        rig = MswRig.new
        rig.launches = ["/run/A", "/run/B"] of String?
        rig.versions["/run/B"] = "1.1.0"
        rig.swap(protocol, tools, db, running: "1.0.0-dev").before_request.should be_nil
      end
    end
  end

  describe "trigger 2, a notebook moved past this build" do
    it "hands over before the next request once another process stamps a newer format" do
      msw_setup do |db, _notes, tools, protocol|
        rig = MswRig.new
        rig.on_path = "/run/B"
        rig.versions["/run/B"] = "1.1.0"
        swap = rig.swap(protocol, tools, db)
        swap.before_request.should be_nil
        DB.open("sqlite3://#{URI.encode_path(db.path)}") { |o| o.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}" }
        found = swap.before_request.not_nil!
        found[0].path.should eq("/run/B")
        found[1].should eq(Burl::MCP::Swap::NEWER_FILE)
      end
    end

    # burl-coordinator, 2026-12-10: a dev build first on PATH is never a
    # target, and the release behind it is not looked for.
    it "does not hand over to a dev build first on PATH, and says no newer build was found" do
      msw_setup do |db, _notes, tools, protocol|
        rig = MswRig.new
        rig.on_path = "/run/D"
        rig.versions["/run/D"] = "1.2.0-dev"
        swap = rig.swap(protocol, tools, db)
        DB.open("sqlite3://#{URI.encode_path(db.path)}") { |o| o.exec "PRAGMA user_version = #{Burl::Migrate::CURRENT_VERSION + 1}" }
        swap.before_request.should be_nil
        sentence = swap.no_newer_sentence.not_nil!
        sentence.should contain("No newer burl-mcp was found")
        sentence.should contain("/run/D (1.2.0-dev)")
      end
    end
  end

  describe "the carry" do
    it "carries the client, its pending input and its open questions, and takes them back" do
      msw_setup do |db, notes, tools, protocol|
        note = notes.create(nil, "Asks", body: "## Ship it? {single}\n\n- [ ] yes\n- [ ] no")
        heading = notes.blocks.of(note.id).first
        tools.announcer.register(note.id, heading.stable_id)
        protocol.handle_line(msw_init)
        protocol.handle_line(msw_line(2, "tools/list"))
        compactor = Burl::MCP::IdleCompactor.new(db, Mutex.new)
        db.save
        rig = MswRig.new
        rig.launches = ["/run/A", "/run/B"] of String?
        rig.versions["/run/B"] = "1.1.0"
        swap = rig.swap(protocol, tools, db, compactor: compactor)
        found = swap.before_request.not_nil!
        executed = begin
          swap.swap!(found[0], found[1], "pending\n".to_slice)
          nil
        rescue ex : MswExecuted
          ex
        end.not_nil!

        executed.path.should eq("/run/B")
        executed.args.should eq(["/abs/notes.burl", "--as", "lane"])
        ENV[Burl::MCP::Carry::ENV_VAR]?.should be_nil
        carry = executed.carry.not_nil!
        carry.from_version.should eq("1.0.0")
        carry.trigger.should eq("launch_path")
        carry.client_name.should eq("spec-client")
        carry.protocol_version.should eq("2025-03-26")
        carry.tools_digest.should eq(protocol.tools_digest)
        carry.compaction_owed.should be_true
        String.new(carry.pending_bytes).should eq("pending\n")
        carry.asks.map { |a| {a.note_id, a.stable_id, a.heading} }.should eq([{note.id, heading.stable_id, "## Ship it? {single}"}])

        # AC (b): the successor still announces the answer.
        sent = [] of String
        announcer = Burl::MCP::Announcer.new(notes, db,
          resolver: -> { Burl::MCP::SessionSocket.new("/run/spec.sock", "spec", nil) },
          sender: ->(_path : String, line : String) { sent << line; nil },
          interval: 1.hour, log: IO::Memory.new)
        announcer.restore(carry.asks)
        announcer.outstanding.should eq(1)
        notes.set_body(note.id, "## Ship it? {single}\n\n- [x] yes\n- [ ] no")
        announcer.tick
        sent.size.should eq(1)
        sent.first.should contain("question answered in note #{note.id}")
      end
    end

    it "is read once, and a carry of another format is not taken" do
      carry = Burl::MCP::Carry.new("1.0.0", "launch_path", nil, nil, [] of Burl::MCP::Carry::Ask, false, nil, Bytes.empty)
      path = carry.write
      File.info(path).permissions.value.should eq(0o600)
      ENV[Burl::MCP::Carry::ENV_VAR] = path
      Burl::MCP::Carry.take(IO::Memory.new).not_nil!.from_version.should eq("1.0.0")
      File.exists?(path).should be_false
      Burl::MCP::Carry.take(IO::Memory.new).should be_nil

      path = carry.write
      File.write(path, File.read(path).sub(%("format":1), %("format":99)))
      ENV[Burl::MCP::Carry::ENV_VAR] = path
      log = IO::Memory.new
      Burl::MCP::Carry.take(log).should be_nil
      log.to_s.should contain("format 99")
      File.exists?(path).should be_false
    end
  end

  # AC (e): every decision that found a candidate says which trigger fired,
  # both versions, and what was carried.
  it "emits a burl.mcp.swap span for a handover and for a candidate it passed over" do
    msw_setup do |db, _notes, tools, protocol|
      spans = [] of Burl::OTel::Span
      tracer = Burl::OTel::Tracer.new(->(span : Burl::OTel::Span) { spans << span; nil })
      Burl::Trace.with_tracer(tracer) do
        rig = MswRig.new
        rig.launches = ["/run/A", "/run/O", "/run/B"] of String?
        rig.versions["/run/O"] = "0.9.0"
        rig.versions["/run/B"] = "1.1.0"
        swap = rig.swap(protocol, tools, db)
        swap.before_request.should be_nil
        found = swap.before_request.not_nil!
        begin
          swap.swap!(found[0], found[1], "x\n".to_slice)
        rescue MswExecuted
        end
      end
      swaps = spans.select { |s| s.name == "burl.mcp.swap" }
      swaps.map { |s| s.attributes["burl.mcp.swap.outcome"]? }.should eq(["not_newer", "swapped"])
      passed, handed = swaps
      passed.attributes["burl.mcp.swap.looked_at"]?.should eq("/run/O: not_newer 0.9.0")
      handed.attributes["burl.mcp.swap.trigger"]?.should eq("launch_path")
      handed.attributes["burl.mcp.swap.from.version"]?.should eq("1.0.0")
      handed.attributes["burl.mcp.swap.to.version"]?.should eq("1.1.0")
      handed.attributes["burl.mcp.swap.carried.pending_bytes"]?.should eq(2_i64)
      handed.attributes["burl.mcp.swap.carried.asks"]?.should eq(0_i64)
    end
  end

  describe "a failed exec" do
    it "leaves this build answering the request, and says why on stderr" do
      msw_setup do |db, _notes, tools, protocol|
        rig = MswRig.new
        rig.launches = ["/run/A", "/run/A", "/run/B"] of String?
        rig.versions["/run/B"] = "1.1.0"
        rig.exec_fails = true
        input = IO::Memory.new([msw_init, msw_call(2, "burl_note_create", %({"title":"once"}))].join("\n") + "\n")
        output = IO::Memory.new
        server = Burl::MCP::Server.new(protocol, input, output, swap: rig.swap(protocol, tools, db))
        msw_run(server).should be_nil
        msw_ids(output).should eq([1, 2])
        rig.log.to_s.should contain("could not hand over to /run/B")
        ENV[Burl::MCP::Carry::ENV_VAR]?.should be_nil
        Burl::Notes.new(db.db).all.count { |n| n.title == "once" }.should eq(1)
      end
    end
  end
end

describe Burl::MCP::Server do
  it "hands the request and everything read after it to the newer build, unanswered here" do
    msw_setup do |db, _notes, tools, protocol|
      rig = MswRig.new
      rig.launches = ["/run/A", "/run/A", "/run/B"] of String?
      rig.versions["/run/B"] = "1.1.0"
      second = msw_call(2, "burl_note_create", %({"title":"answered by B"}))
      third = msw_line(3, "ping")
      input = IO::Memory.new([msw_init, second, third].join("\n") + "\n")
      output = IO::Memory.new
      executed = msw_run(Burl::MCP::Server.new(protocol, input, output, swap: rig.swap(protocol, tools, db))).not_nil!
      msw_ids(output).should eq([1])
      String.new(executed.carry.not_nil!.pending_bytes).should eq("#{second}\n#{third}\n")
      Burl::Notes.new(db.db).all.any? { |n| n.title == "answered by B" }.should be_false
    end
  end

  it "runs a request refused before anything committed again on the newer build" do
    msw_setup do |db, notes, tools, protocol|
      note = notes.create(nil, "Alpha", body: "one")
      line = notes.blocks.of(note.id).first.stable_id
      rig = MswRig.new
      rig.on_path = "/run/B"
      rig.versions["/run/B"] = "1.1.0"
      swap = rig.swap(protocol, tools, db)
      msw_newer_table(db)
      remark = msw_call(2, "burl_annotation_add", %({"id":#{note.id},"line_stable_id":#{line.to_json},"text":"a remark"}))
      output = IO::Memory.new
      executed = msw_run(Burl::MCP::Server.new(protocol, IO::Memory.new(remark + "\n"), output, swap: swap)).not_nil!
      output.to_s.should be_empty
      String.new(executed.carry.not_nil!.pending_bytes).should eq("#{remark}\n")
      executed.carry.not_nil!.trigger.should eq("newer_file")
      DB.open("sqlite3://#{URI.encode_path(db.path)}") { |o| o.scalar("SELECT COUNT(*) FROM annotations").as(Int64) }.should eq(0)
    end
  end

  it "answers that refusal itself, naming what it looked at, when no newer build is installed" do
    msw_setup do |db, notes, tools, protocol|
      note = notes.create(nil, "Alpha", body: "one")
      line = notes.blocks.of(note.id).first.stable_id
      rig = MswRig.new
      swap = rig.swap(protocol, tools, db)
      msw_newer_table(db)
      remark = msw_call(2, "burl_annotation_add", %({"id":#{note.id},"line_stable_id":#{line.to_json},"text":"a remark"}))
      output = IO::Memory.new
      msw_run(Burl::MCP::Server.new(protocol, IO::Memory.new(remark + "\n"), output, swap: swap)).should be_nil
      result = JSON.parse(output.to_s.lines.first)["result"]
      result["isError"].as_bool.should be_true
      text = result["content"][0]["text"].as_s
      text.should contain("table from_a_newer_burl")
      text.should contain("No newer burl-mcp was found to take over (looked at: /run/A (1.0.0, this build)).")
    end
  end

  it "answers a write kept in the write log here, and hands over only what came after it" do
    msw_setup do |db, notes, tools, protocol|
      note = notes.create(nil, "Alpha", body: "one")
      rig = MswRig.new
      rig.on_path = "/run/B"
      rig.versions["/run/B"] = "1.1.0"
      swap = rig.swap(protocol, tools, db)
      msw_newer_table(db)
      append = msw_call(2, "burl_note_append", %({"id":#{note.id},"text":"two"}))
      after = msw_line(3, "ping")
      output = IO::Memory.new
      executed = msw_run(Burl::MCP::Server.new(protocol, IO::Memory.new("#{append}\n#{after}\n"), output, swap: swap)).not_nil!
      msw_ids(output).should eq([2])
      JSON.parse(JSON.parse(output.to_s.lines.first)["result"]["content"][0]["text"].as_s)["kept"]?.should_not be_nil
      String.new(executed.carry.not_nil!.pending_bytes).should eq("#{after}\n")
    end
  end

  # A request part of which landed here is answered here, and is never run
  # again on the newer build, which would land that part twice.
  it "never runs a request again on the newer build once part of it committed" do
    msw_setup(MswForcedOutcomeTools) do |db, _notes, tools, protocol|
      tools.as(MswForcedOutcomeTools).forced = Burl::MCP::Tools::NewerOutcome::Committed
      rig = MswRig.new
      rig.on_path = "/run/B"
      rig.versions["/run/B"] = "1.1.0"
      swap = rig.swap(protocol, tools, db)
      call = msw_call(2, "burl_tree", "{}")
      output = IO::Memory.new
      executed = msw_run(Burl::MCP::Server.new(protocol, IO::Memory.new(call + "\n"), output, swap: swap)).not_nil!
      msw_ids(output).should eq([2])
      executed.carry.not_nil!.pending_bytes.should be_empty
    end
  end

  it "tells the client its tool list changed, before anything else, when the old build's differed" do
    msw_setup do |_db, _notes, _tools, protocol|
      output = IO::Memory.new
      Burl::MCP::Server.new(protocol, IO::Memory.new(msw_line(5, "ping") + "\n"), output, list_changed: true).run
      lines = output.to_s.lines
      lines.first.should eq(Burl::MCP::Protocol::LIST_CHANGED)
      JSON.parse(lines[1])["id"].as_i64.should eq(5)
    end
  end
end

describe Burl::MCP::Tools do
  it "lets a refused request run again only when nothing of it committed" do
    {false => Burl::MCP::Tools::NewerOutcome::Clean, true => Burl::MCP::Tools::NewerOutcome::Committed}.each do |commit_first, outcome|
      msw_setup(MswRefusingTools) do |_db, _notes, tools, _protocol|
        tools.as(MswRefusingTools).commit_first = commit_first
        expect_raises(Burl::NewerFormatRefused) { tools.call("burl_annotation_add", JSON.parse(%({"id": 1}))) }
        tools.take_newer_outcome.should eq(outcome)
        tools.take_newer_outcome.should be_nil
      end
    end
  end
end

describe Burl::MCP::Protocol do
  it "says who took the session over on the first tool result after a swap, and only that one" do
    msw_setup do |_db, _notes, _tools, protocol|
      protocol.restore("2025-03-26", "spec-client", nil, "burl-mcp 1.1.0 took over this session from 1.0.0.")
      first = JSON.parse(protocol.handle_line(msw_call(2, "burl_tree", "{}")).not_nil!)["result"]["content"].as_a
      first.size.should eq(2)
      first[1]["text"].as_s.should eq("burl-mcp 1.1.0 took over this session from 1.0.0.")
      JSON.parse(first[0]["text"].as_s) # the tool's own answer is untouched
      second = JSON.parse(protocol.handle_line(msw_call(3, "burl_tree", "{}")).not_nil!)["result"]["content"].as_a
      second.size.should eq(1)
      protocol.client_name.should eq("spec-client")
    end
  end

  it "gives the same tool digest for the same tool table" do
    msw_setup do |db, notes, _tools, protocol|
      other = Burl::MCP::Protocol.new(Burl::MCP::Tools.new(notes, db))
      protocol.tools_digest.should eq(other.tools_digest)
    end
  end
end

describe Burl::MCP::IdleCompactor do
  it "owes a compaction the build before it owed, though this one has not saved" do
    with_test_db do |db|
      compactor = Burl::MCP::IdleCompactor.new(db, Mutex.new)
      compactor.owed?.should be_false
      compactor.owe!
      compactor.owed?.should be_true
    end
  end
end
