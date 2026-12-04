require "./spec_helper"
require "../src/burl/mcp"
require "../src/burl/phone_engine"

# Plan 309, slice 2: an answered question is announced to the session
# that asked it.
#
# The person answers on a SECOND handle on the same file, which is what
# burl-ui is: `data_version` moves only for another connection's commit,
# so an answer written on the announcer's own handle would not exercise
# the signal it watches (`concurrency_spec.cr`, "seeing the other
# writer's work").

# What the fake session, socket and clock hold; the announcer's procs
# capture this, not the rig.
private class Fakes
  property socket = Burl::MCP::SessionSocket.new("/run/fake/42.sock", "42 (claude) owns /run/fake/42.sock", nil)
  property refuse = false
  property now = Time.instant
  getter sent = [] of {String, String}
end

private class Rig
  getter announcer : Burl::MCP::Announcer
  getter notes : Burl::Notes
  getter theirs : Burl::Notes
  getter log = IO::Memory.new
  @fakes = Fakes.new

  def initialize(db : Burl::Database, other : Burl::Database)
    @notes = Burl::Notes.new(db.db)
    @theirs = Burl::Notes.new(other.db)
    fakes = @fakes
    @announcer = Burl::MCP::Announcer.new(
      @notes, db,
      resolver: -> { fakes.socket },
      sender: ->(path : String, line : String) {
        raise IO::Error.new("Connection refused") if fakes.refuse
        fakes.sent << {path, line}
        nil
      },
      # The fiber is not what these examples drive: they call #tick.
      interval: 1.hour,
      clock: -> { fakes.now },
      log: @log)
  end

  def sent : Array({String, String})
    @fakes.sent
  end

  def socket=(socket : Burl::MCP::SessionSocket) : Nil
    @fakes.socket = socket
  end

  def refuse=(refuse : Bool) : Nil
    @fakes.refuse = refuse
  end

  def advance(by : Time::Span) : Nil
    @fakes.now += by
  end

  # The server's tools, sharing this rig's announcer, as burl-mcp has.
  def tools : Burl::MCP::Tools
    @tools ||= Burl::MCP::Tools.new(@notes, @db_for_tools.not_nil!, @announcer)
  end

  # Asks through the tool, as an agent does.
  def ask(note_id : Int64, kind : String = "single", options = %w(Yes No), other = false) : String
    args = {note_id: note_id, title: "Ship it?", kind: kind, options: options, other: other}
    JSON.parse(tools.call("burl_question_ask", JSON.parse(args.to_json)))["ask"]["stable_id"].as_s
  end

  setter db_for_tools : Burl::Database?

  # The second handle on the same file, "burl-ui" or a serving home.
  property other_db : Burl::Database?
  @tools : Burl::MCP::Tools?

  # The person's answer, written by "burl-ui": the other handle.
  def choose(note_id : Int64, item : Int32, question : Int32 = 0) : Nil
    body = @theirs.find(note_id).not_nil!.body
    q = BurlMd.questions(body)[question]
    @theirs.set_body(note_id, BurlMd.apply(body, BurlMd.answer(body, q, item)))
  end

  def fill(note_id : Int64, item : Int32, text : String) : Nil
    body = @theirs.find(note_id).not_nil!.body
    q = BurlMd.questions(body)[0]
    @theirs.set_body(note_id, BurlMd.apply(body, BurlMd.answer(body, q, item, text)))
  end

  def content(i : Int32 = 0) : String
    JSON.parse(sent[i][1])["message"]["content"].as_s
  end
end

private def with_rig(&)
  with_test_db do |db|
    other = Burl::Database.open(db.path)
    begin
      rig = Rig.new(db, other)
      rig.db_for_tools = db
      rig.other_db = other
      yield rig
    ensure
      other.close
    end
  end
end

describe Burl::MCP::Announcer do
  it "announces a {single} once the person answers it in burl, once" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Release plan", body: "Context.")
      stable_id = rig.ask(note.id)
      rig.announcer.outstanding.should eq(1)

      rig.announcer.tick
      rig.sent.should be_empty

      rig.choose(note.id, 0)
      rig.announcer.tick
      rig.sent.size.should eq(1)
      rig.sent[0][0].should eq("/run/fake/42.sock")
      rig.content.should eq(
        %(burl: question answered in note #{note.id}\n) +
        %[(ask stable_id #{stable_id}; read the answer with burl_question_answers note_id #{note.id})])
      rig.announcer.outstanding.should eq(0)
      rig.log.to_s.should contain("announce: sent, note #{note.id} #{stable_id}")

      # Edited after the announce: not announced again (plan 309).
      rig.choose(note.id, 1)
      rig.advance(1.hour)
      rig.announcer.tick
      rig.sent.size.should eq(1)
    end
  end

  it "sends nothing while the question stands unanswered" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      rig.ask(note.id)
      # Somebody else writes to the note, but not an answer.
      rig.theirs.append_body(note.id, "A later paragraph.")
      3.times { rig.advance(1.minute); rig.announcer.tick }
      rig.sent.should be_empty
      rig.announcer.outstanding.should eq(1)
    end
  end

  it "waits for a {multi} to settle, and restarts the wait when the ticks change" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      rig.ask(note.id, kind: "multi", options: %w(Red Green Blue))
      settle = rig.announcer.settle
      settle.should eq(10.seconds)

      rig.choose(note.id, 0)
      rig.announcer.tick
      rig.advance(settle - 1.second)
      rig.announcer.tick
      rig.sent.should be_empty

      # A second tick before it settled: the wait starts over from here.
      rig.choose(note.id, 2)
      rig.advance(1.second)
      rig.announcer.tick
      rig.advance(settle - 1.second)
      rig.announcer.tick
      rig.sent.should be_empty

      rig.advance(1.second)
      rig.announcer.tick
      rig.sent.size.should eq(1)
      rig.content.should_not contain("Red")
    end
  end

  it "stops a {multi}'s wait when it goes back to unanswered" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      rig.ask(note.id, kind: "multi", options: %w(Red Green))
      rig.choose(note.id, 0)
      rig.announcer.tick
      rig.choose(note.id, 0) # untick
      rig.advance(1.minute)
      rig.announcer.tick
      rig.sent.should be_empty
      rig.announcer.outstanding.should eq(1)

      # Ticked again, the same box: the wait starts from now, not from the
      # first tick a minute ago.
      rig.choose(note.id, 0)
      rig.announcer.tick
      rig.sent.should be_empty
      rig.advance(rig.announcer.settle)
      rig.announcer.tick
      rig.sent.size.should eq(1)
    end
  end

  it "drops an ask whose heading line is gone, announcing nothing" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan", body: "Keep this.")
      rig.ask(note.id)
      rig.theirs.set_body(note.id, "Keep this.")
      rig.announcer.tick
      rig.announcer.outstanding.should eq(0)
      rig.sent.should be_empty
      rig.log.to_s.should contain("heading")
      rig.log.to_s.should contain("is gone")
    end
  end

  # Plan 309 backlog (burl-ff): a whole-body write re-mints every line id
  # below a line it inserts (`Notes#set_body`'s index rule), so the asked
  # heading's id is gone while the question is still there. The ask finds
  # the heading again by its exact text and announces the answer.
  it "re-finds a heading a whole-body write re-minted, by its exact text, and announces" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan", body: "Keep this.")
      asked = rig.ask(note.id)
      body = rig.theirs.find(note.id).not_nil!.body
      rig.theirs.set_body(note.id, "A line above.\n" + body)
      # The fixture fired: no line carries the asked id now.
      rig.notes.blocks.of(note.id).map(&.stable_id).should_not contain(asked)
      rig.announcer.tick
      rig.announcer.outstanding.should eq(1)
      rig.choose(note.id, 0)
      rig.announcer.tick
      rig.sent.size.should eq(1)
      rig.content.should contain("burl: question answered in note #{note.id}")
      rig.content.should_not contain("Yes")
    end
  end

  # The text has to name one heading. Two questions spelling the same
  # heading line cannot be told apart, and announcing either could be the
  # wrong one, so the ask is dropped as before.
  it "drops a re-minted ask when two headings spell its text" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan", body: "Keep this.")
      asked = rig.ask(note.id)
      body = rig.theirs.find(note.id).not_nil!.body
      rig.theirs.set_body(note.id, "A line above.\n" + body + "\n\n" + body.lines.reject(&.==("Keep this.")).join("\n"))
      BurlMd.questions(rig.theirs.find(note.id).not_nil!.body).size.should eq(2) # the fixture fired
      rig.notes.blocks.of(note.id).map(&.stable_id).should_not contain(asked)
      rig.announcer.tick
      rig.announcer.outstanding.should eq(0)
      rig.log.to_s.should contain("is gone")
    end
  end

  # Plan 1303, slice 2b: archiving closes an unanswered question as stale,
  # so its asker is told that, once, as for any stale question.
  it "tells an asker its question was closed when its note is archived" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      stable_id = rig.ask(note.id)
      Burl::Archive.archive!(rig.theirs, note.id)
      rig.notes.find(note.id).not_nil!.archived?.should be_true # the fixture fired
      rig.announcer.tick
      rig.announcer.outstanding.should eq(0)
      rig.sent.size.should eq(1)
      # A pointer only, as the answered announce is (security pass 5, L2):
      # no question title and no note title, which others can write.
      rig.content.lines.first.should eq("burl: question closed as stale in note #{note.id}")
      rig.content.should_not contain("Ship it?")
      rig.content.should_not contain("Plan")
      rig.content.should contain("ask stable_id #{stable_id}")
    end
  end

  # burl-ff, 2026-10-05: an archived note is read-only, so an unanswered
  # question in it never will be, and the ask polled forever. A build older
  # than plan 1303 archives without the stale mark; this is that note.
  it "drops an unanswered ask when its note was archived without a stale mark" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      stable_id = rig.ask(note.id)
      section = rig.theirs.archive_section!
      rig.theirs.atomically { rig.theirs.archive_into!(note.id, section.id, rig.theirs.next_sort_key(section.id)) }
      rig.notes.find(note.id).not_nil!.archived?.should be_true # the fixture fired
      rig.announcer.tick
      rig.announcer.outstanding.should eq(0)
      rig.sent.should be_empty
      rig.log.to_s.should contain("dropped, note #{note.id} is archived")
      rig.log.to_s.should_not contain(stable_id + ") is gone")
    end
  end

  # The other half: answered before the archive, it is still news, and
  # with no settle -- the ticks cannot move again.
  it "announces a {multi} answered before its note was archived, without waiting to settle" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      rig.ask(note.id, kind: "multi", options: %w(Red Green))
      rig.choose(note.id, 1)
      Burl::Archive.archive!(rig.theirs, note.id)
      rig.announcer.tick
      rig.sent.size.should eq(1)
      rig.content.should_not contain("Green")
    end
  end

  it "sends nothing anywhere when the session has ended by the time it is answered" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      stable_id = rig.ask(note.id)
      rig.socket = Burl::MCP::SessionSocket.new(nil, nil, "1 (systemd): /run/fake/1.sock is absent")
      rig.choose(note.id, 0)
      rig.announcer.tick
      rig.sent.should be_empty
      rig.announcer.outstanding.should eq(0)
      rig.log.to_s.should contain(
        "announce: not sent, note #{note.id} #{stable_id}: none: 1 (systemd): /run/fake/1.sock is absent")
    end
  end

  it "logs a socket that refuses, and does not try it again" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      rig.ask(note.id)
      rig.refuse = true
      rig.choose(note.id, 0)
      rig.announcer.tick
      rig.log.to_s.should contain("announce: rejected, not retried")
      rig.log.to_s.should contain("Connection refused")
      rig.announcer.outstanding.should eq(0)

      rig.refuse = false
      rig.advance(1.hour)
      rig.announcer.tick
      rig.sent.should be_empty
    end
  end

  # Plan 1507, DROID-ENGINE, measuring what REVIEW 1512 left open: an
  # answer typed on the phone reaches home by a drain, not a local write.
  # The phone's copy is answered through `PhoneEngine`, as the app does,
  # and comes home through the second handle's import, as a serving
  # home's `/receive` writes it.
  it "announces an answer that arrives by a drain from the phone" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Release plan", body: "Context.")
      stable_id = rig.ask(note.id)
      home = rig.other_db.not_nil!
      home.save
      with_scratch_path do |copy_path|
        home.publish_copy_to(copy_path)
        previous_process = Burl::Attribution.process
        previous_host = ENV[Burl::Attribution::HOST_ENV_VAR]?
        with_scratch_path(".pages") do |pages|
          phone = Burl::PhoneEngine.open(copy_path, "SM-S921U")
          begin
            phone.publish(pages)
            phone.answer(note.id, 0, 0)
          ensure
            phone.close
            Burl::Attribution.process = previous_process
            previous_host ? (ENV[Burl::Attribution::HOST_ENV_VAR] = previous_host) : ENV.delete(Burl::Attribution::HOST_ENV_VAR)
          end
        end
        # The answer is in the phone's copy and not yet home: nothing to say.
        rig.announcer.tick
        rig.sent.should be_empty

        home.import_from!(copy_path).conflict_count.should eq(0)
        rig.announcer.tick
        rig.sent.size.should eq(1)
        rig.content.should contain("burl: question answered in note #{note.id}")
        rig.content.should_not contain("Yes")
        rig.content.should contain(stable_id)
      end
    end
  end

  it "rereads only when the counter moves, and the backstop catches a write it cannot see" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      rig.ask(note.id)
      rig.announcer.tick # the first look, which sets the counter seen

      # Answered on the announcer's OWN handle: data_version does not move
      # for a connection's own commits, so this is the write the counter
      # cannot see -- the shape a second pooled connection would give.
      body = rig.notes.find(note.id).not_nil!.body
      q = BurlMd.questions(body)[0]
      rig.notes.set_body(note.id, BurlMd.apply(body, BurlMd.answer(body, q, 0)))

      rig.advance(Burl::MCP::Announcer::BACKSTOP - 1.second)
      rig.announcer.tick
      rig.sent.should be_empty

      rig.advance(1.second)
      rig.announcer.tick
      rig.sent.size.should eq(1)
    end
  end

  # burl-ff, 2026-10-05: an answer written through this same server is a
  # commit on its own connection, which data_version never shows it.
  it "rereads after a write through this server, without waiting for the backstop" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      rig.ask(note.id)
      rig.announcer.tick # the first look; the backstop is now a full period away

      body = rig.notes.find(note.id).not_nil!.body
      item = BurlMd.questions(body)[0].items[0]
      line_id = rig.notes.blocks.of(note.id)[item.line].stable_id
      base = JSON.parse(rig.tools.call("burl_note_read", JSON.parse({id: note.id}.to_json)))["hash"].as_s
      rig.tools.call("burl_note_set_line",
        JSON.parse({id: note.id, stable_id: line_id, text: "- [x] Yes", base: base}.to_json))

      rig.announcer.tick
      rig.sent.size.should eq(1)
      rig.content.should_not contain("Yes")
    end
  end

  # burl-ff, 2026-10-05: two identical asks. Matching the appended text
  # keyed both on the later heading; each must hold its own.
  it "keys two identical asks on their own headings, and announces each for its own answer" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      first = rig.ask(note.id)
      second = rig.ask(note.id)
      first.should_not eq(second)
      rig.announcer.outstanding.should eq(2)

      rig.choose(note.id, 1, question: 0) # the FIRST question: "No"
      rig.announcer.tick
      rig.sent.size.should eq(1)
      rig.content.should contain("ask stable_id #{first};")
      rig.content.should_not contain("No")
      rig.announcer.outstanding.should eq(1)
    end
  end

  # Security pass 5, L2: the line lands in the session as a user message,
  # so the notebook's words (an answer, a title) are not in it at all.
  it "carries a pointer only: none of the answer's words, however long" do
    with_rig do |rig|
      note = rig.notes.create(nil, "Plan")
      rig.ask(note.id, options: [] of String, other: true)
      rig.fill(note.id, 0, "x" * 1000)
      rig.announcer.tick
      rig.content.should_not contain("xxx")
      rig.content.size.should be < 200
    end
  end

  it "polls only while an ask is outstanding" do
    with_test_db do |db|
      other = Burl::Database.open(db.path)
      begin
        notes = Burl::Notes.new(db.db)
        sent = [] of String
        announcer = Burl::MCP::Announcer.new(notes, db,
          resolver: -> { Burl::MCP::SessionSocket.new("/run/fake/7.sock", "7 owns it", nil) },
          sender: ->(_path : String, line : String) { sent << line; nil },
          interval: 10.milliseconds, log: IO::Memory.new)
        tools = Burl::MCP::Tools.new(notes, db, announcer)
        note = notes.create(nil, "Plan")
        announcer.polling?.should be_false

        tools.call("burl_question_ask", JSON.parse(%({"note_id":#{note.id},"title":"Q","kind":"single","options":["A","B"]})))
        announcer.polling?.should be_true

        theirs = Burl::Notes.new(other.db)
        body = theirs.find(note.id).not_nil!.body
        theirs.set_body(note.id, BurlMd.apply(body, BurlMd.answer(body, BurlMd.questions(body)[0], 0)))

        deadline = Time.instant + 5.seconds
        while announcer.polling? && Time.instant < deadline
          sleep 10.milliseconds
        end
        sent.size.should eq(1)
        announcer.polling?.should be_false
      ensure
        other.close
      end
    end
  end

  # One fiber however often #register is called while it runs: a second
  # would read the asked notes as often again, for as long as the ask
  # stands (RESULTS 2083, announcer.cr:167). The clock is read once per
  # tick, so the fibers that read it are the fibers polling.
  it "polls in one fiber, however many times an ask is registered while it runs" do
    with_test_db do |db|
      other = Burl::Database.open(db.path)
      begin
        notes = Burl::Notes.new(db.db)
        tickers = Set(UInt64).new
        ticks = 0
        announcer = Burl::MCP::Announcer.new(notes, db,
          resolver: -> { Burl::MCP::SessionSocket.new("/run/fake/7.sock", "7 owns it", nil) },
          sender: ->(_path : String, _line : String) { nil },
          interval: 5.milliseconds, log: IO::Memory.new,
          clock: -> { tickers << Fiber.current.object_id; ticks += 1; Time.instant })
        tools = Burl::MCP::Tools.new(notes, db, announcer)
        note = notes.create(nil, "Plan")
        asked = JSON.parse(tools.call("burl_question_ask",
          JSON.parse(%({"note_id":#{note.id},"title":"Q","kind":"single","options":["A","B"]}))))
        stable_id = asked["ask"]["stable_id"].as_s
        2.times { announcer.register(note.id, stable_id) }
        announcer.outstanding.should eq(1)

        deadline = Time.instant + 5.seconds
        while ticks < 20 && Time.instant < deadline
          sleep 5.milliseconds
        end
        ticks.should be >= 20
        tickers.size.should eq(1)

        # Answered, so the fiber ends before the database closes.
        theirs = Burl::Notes.new(other.db)
        body = theirs.find(note.id).not_nil!.body
        theirs.set_body(note.id, BurlMd.apply(body, BurlMd.answer(body, BurlMd.questions(body)[0], 0)))
        while announcer.polling? && Time.instant < deadline + 5.seconds
          sleep 5.milliseconds
        end
        announcer.polling?.should be_false
      ensure
        other.close
      end
    end
  end

  describe ".deliver" do
    it "writes one newline-delimited JSON line to the socket, then closes" do
      dir = File.tempname("burl-spec-socks")
      Dir.mkdir(dir)
      path = File.join(dir, "99.sock")
      server = UNIXServer.new(path)
      begin
        received = Channel(Array(String)).new
        spawn do
          client = server.accept
          lines = [] of String
          while line = client.gets(chomp: false)
            lines << line
          end
          client.close
          received.send(lines)
        end
        line = Burl::MCP::Announcer.line("first line\nsecond \"quoted\"")
        Burl::MCP::Announcer.deliver(path, line)
        lines = received.receive
        # One line, ended by its newline, and EOF after it: the close.
        lines.size.should eq(1)
        lines[0].should end_with("\n")
        lines[0].count('\n').should eq(1)
        JSON.parse(lines[0]).should eq(JSON.parse(
          %({"type":"user","message":{"role":"user","content":"first line\\nsecond \\"quoted\\""}})))
      ensure
        server.close
        FileUtils.rm_rf(dir)
      end
    end

    it "raises on a socket nobody is listening on" do
      dir = File.tempname("burl-spec-socks")
      Dir.mkdir(dir)
      begin
        expect_raises(Socket::ConnectError) do
          Burl::MCP::Announcer.deliver(File.join(dir, "gone.sock"), "{}\n")
        end
      ensure
        FileUtils.rm_rf(dir)
      end
    end
  end
end
