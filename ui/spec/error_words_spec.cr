require "./spec_helper"
require "../src/burl_ui/*"

# What a window says for an error burl has no sentence of its own for (plan
# 2985; Paul, REVIEW 2994). No window shows a class name. The class and the
# message go to burl's log, on stderr, without codes, keys or note text.
#
# The errors are real ones where one can be made without a second machine.

private alias Words = Burl::UI::ErrorWords

private EW_URL  = "http://192.168.1.50:8765"
private EW_HOST = "192.168.1.50:8765"

private def ew_raised(&) : Exception
  yield
  raise "nothing was raised"
rescue ex
  ex
end

private def ew_said(ex : Exception, doing : String = "Pull", url : String = EW_URL) : String
  Words.said(ex, url, doing, "/home/sam/notes.burl")
end

# A notebook with no room left. The statement is run again once there is
# room, or closing it would raise the same error again.
private def ew_full : Exception
  path = File.tempname("burl-ew", ".db")
  insert = "INSERT INTO t VALUES (zeroblob(100000))"
  begin
    DB.open("sqlite3://#{path}") do |db|
      db.using_connection do |conn|
        conn.exec("CREATE TABLE t (b BLOB)")
        conn.exec("PRAGMA max_page_count = 2")
        full = ew_raised { conn.exec(insert) }
        conn.exec("PRAGMA max_page_count = 100000")
        conn.exec(insert)
        full
      end
    end
  ensure
    File.delete?(path)
  end
end

private def ew_no_answer(outcome : String) : String
  "No answer from #{EW_URL}: nothing was #{outcome}. The host may not be serving."
end

describe "an error a window has no sentence for (plan 2985)" do
  it "says the disk is full, from a file or from the notebook" do
    disk = ew_raised do
      File.open("/dev/full", "w") do |full|
        full.sync = true
        full.print("x")
      end
    end
    ew_said(disk).should eq("The disk is full.")

    ew_said(ew_full).should eq("The disk is full.")
  end

  it "says another program is writing, and that a file cannot be written" do
    path = File.tempname("burl-ew", ".db")
    begin
      DB.open("sqlite3://#{path}?busy_timeout=0") do |one|
        one.exec("CREATE TABLE t (a)")
        one.using_connection do |held|
          held.exec("BEGIN IMMEDIATE")
          DB.open("sqlite3://#{path}?busy_timeout=0") do |two|
            two.using_connection do |waiting|
              insert = "INSERT INTO t VALUES (1)"
              busy = ew_raised { waiting.exec(insert) }
              ew_said(busy).should eq("Another program is writing to this file, so nothing was written. Try again.")
              held.exec("ROLLBACK")
              waiting.exec(insert) # or closing it raises the same error again
            end
          end
        end
      end
    ensure
      File.delete?(path)
    end

    dir = File.tempname("burl-ew")
    Dir.mkdir(dir, 0o500)
    begin
      denied = ew_raised { File.write(File.join(dir, "snapshot.part"), "x") }
      ew_said(denied).should eq("could not write snapshot.part: Permission denied")
    ensure
      Dir.delete(dir)
    end
  end

  it "says nothing answered, and what was not done: sent in Pair and Send, fetched in Pull and Sync" do
    refused = ew_raised { TCPSocket.new("127.0.0.1", 1) }
    unnamed = ew_raised { TCPSocket.new("nothing.invalid", 80) }
    client = Burl::Serve::Client::Unreachable.new(Burl::Serve::Client.unreachable_sentence(EW_URL))
    [refused, unnamed, IO::TimeoutError.new, client].each do |ex|
      ew_said(ex, "Pull").should eq(ew_no_answer("fetched"))
      ew_said(ex, "Sync").should eq(ew_no_answer("fetched"))
      ew_said(ex, "Pairing").should eq(ew_no_answer("sent"))
    end
  end

  it "says the connection was lost part way, except in Send" do
    cut = Burl::Serve::Client::Incomplete.new("4 of 8 bytes; the transfer stopped early")
    [cut, IO::EOFError.new, IO::Error.new("Connection reset by peer")].each do |ex|
      ["Pull", "Pairing", "Sync"].each { |doing| ew_said(ex, doing).should eq("The connection was lost part way.") }
      ew_said(ex, "Send").should eq("Send stopped on an error burl did not expect.")
    end
  end

  it "says what arrived was damaged, and keeps the sentences a damaged answer already has" do
    bad = Burl::Serve::Client::Corrupt.new("sha256 0123456789ab... does not match; the partial was discarded")
    ew_said(bad).should eq("What arrived from #{EW_HOST} was damaged, so none of it was kept. Try again.")
    long = Burl::Serve::Client::Corrupt.new("#{EW_HOST} sent more than it said it would. Nothing was kept.")
    ew_said(long).should eq(long.message)
    held = Burl::Serve::Client::NotCleared.new("The copy could not be checked.")
    ew_said(held).should eq(held.message)
  end

  it "says something answered that is not burl" do
    page = ew_raised { JSON.parse("<html>router</html>") }
    missing = ew_raised { JSON.parse("{}")["nothing_to_do"] }
    cast = ew_raised { JSON.parse("{}").as_s }
    keyless = Burl::Serve::Client::Unverified.new("#{EW_URL} answered /host with no key")
    [page, missing, cast, keyless].each do |ex|
      ew_said(ex).should eq("Something answered that is not burl.")
    end
    unproved = Burl::Serve::Client::Unverified.new("#{EW_URL} sent no proof, so it did not prove which machine it is")
    ew_said(unproved).should eq(unproved.message)
  end

  it "says a web server in front of the host has a bad certificate" do
    server = StandIn.on_channel { |context| context.response.status_code = 404 }
    port = server.bind_tcp("127.0.0.1", 0).port
    spawn { server.listen }
    Fiber.yield
    begin
      url = "https://127.0.0.1:#{port}"
      ex = ew_raised { Burl::Serve::Client.identify(url, "123456") }
      ew_said(ex, url: url).should eq("A web server in front of the host has a bad certificate.")
    ensure
      server.close
    end
  end

  it "keeps a sentence an error already is" do
    signing = Burl::Identity::AgentFailed.new("ssh-agent failed")
    changed = Burl::Serve::KnownHostKeys.changed("10.0.0.1", "v2:a", "v2:b", "known_hosts")
    snapshot = Burl::SnapshotChild::Refused.new("the snapshot could not be written")
    [signing, changed, snapshot].each { |ex| ew_said(ex).should eq(ex.message) }
  end

  it "says anything else stopped it, with no class name after" do
    odd = ArgumentError.new("Invalid Int32: \"\"")
    ["Pull", "Send", "Pairing", "Sync"].each do |doing|
      ew_said(odd, doing).should eq("#{doing} stopped on an error burl did not expect.")
    end
  end

  it "says Serve or pairing a person cannot start when the port is taken" do
    held = TCPServer.new("127.0.0.1", 0)
    begin
      taken = ew_raised { TCPServer.new("127.0.0.1", held.local_address.port) }
      Words.start(taken, "Serve").should eq("Serve cannot start because the port is taken.")
      Words.start(taken, "Pairing a person").should eq("Pairing a person cannot start because the port is taken.")
    ensure
      held.close
    end
    Words.start(ArgumentError.new("x"), "Serve").should eq("Serve stopped on an error burl did not expect.")
    Words.start(ArgumentError.new("x"), "Pairing a person").should eq("Pairing stopped on an error burl did not expect.")
    unreadable = Burl::Serve::HostKey::Error.new("the host key file is not readable")
    Words.start(unreadable, "Serve").should eq(unreadable.message)
  end

  it "logs the class and the message, without codes, keys or what a URL carries" do
    secret = "Ab3" * 16
    ex = ArgumentError.new("code 123456, key #{secret}, at http://sam:hunter2@host:1/n/x?t=abc#frag\nsecond line")
    line = Words.log_line(ex, "Pull", "http://sam:hunter2@192.168.1.50:8765/i/#{secret}")
    line.should start_with("burl: pull: #{EW_HOST}: ArgumentError: code ")
    ["123456", secret, "hunter2", "t=abc", "frag", "\n"].each { |held| line.should_not contain(held) }
    Words.log_line(ArgumentError.new("y" * 900), "Serve", nil).size.should be < 300
  end

  it "shows no class name anywhere these sentences go" do
    shown = /@(pull_failed|pull_error|send_failed|send_error|pair_error|serve_error|person_listen_error)\b.*ex\.class\}|^\s*(else\s+)?"#\{ex\.class\}: #\{ex\.message\}"/
    ["app_pull", "app_send", "refusal_words", "app_sync", "app_serve", "app_person_pair"].each do |name|
      source = File.read(File.join(__DIR__, "..", "src", "burl_ui", "#{name}.cr"))
      source.lines.select(&.matches?(shown)).should be_empty, name
    end
  end
end

# The download's own copy of a body into `sink`, which a UI spec cannot
# otherwise reach: `Pull`'s `fetch` empties its partial first, and `/dev/full`
# cannot be emptied, so the button itself cannot be driven into a full disk.
module Burl::Serve::Client
  def self.ew_copy_body(source : IO, sink : IO)
    stream_body(source, sink)
  end
end

class Burl::UI::App
  # What Pull's fetch says for an error its rescue has no branch of its own
  # for, and what it logs.
  def ew_pull_failed(url : String, ex : Exception, log : IO) : String
    @refusal_log = log
    error_line(url, ex, "Pull")
  end
end

describe "a download that cannot be written, as Pull says it (plan 2985)" do
  it "says the disk is full, and logs which write failed" do
    error = File.open("/dev/full", "w") do |full|
      full.sync = true
      ew_raised { Burl::Serve::Client.ew_copy_body(IO::Memory.new("x" * 100_000), full) }
    end
    error.should be_a(Burl::Serve::Client::NotWritten)
    with_test_db do |db|
      log = IO::Memory.new
      app = Burl::UI::App.new(Burl::Notes.new(db.db), db)
      app.ew_pull_failed(EW_URL, error, log).should eq("The disk is full.")
      log.to_s.should contain("Burl::Serve::Client::NotWritten: could not write /dev/full")
    end
  end
end
