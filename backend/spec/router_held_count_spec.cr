require "./spec_helper"
require "../src/burl/router"

# The router's count of what a notebook's held forks take: one at a time,
# on a handle of its own, ended when the notebook is closed or compacted,
# and answered with a sentence when it fails. A count here is held open by
# a query of minutes, which only the stop cuts short; it ends by itself,
# so a lost stop fails these examples and does not hang the suite.

private ENDLESS = "WITH RECURSIVE c(x) AS (SELECT 1 UNION ALL SELECT x + 1 FROM c LIMIT 200000000) SELECT count(*) FROM c"

private alias CountAnswer = Array(Burl::Router::HeldFork) | Exception

private def with_counted_notebook(count : Proc(Burl::Database, Array(Burl::Fork::Held)), &)
  dir = File.tempname("burl-held-count")
  Dir.mkdir_p(dir)
  path = File.join(dir, "alpha.burl")
  db = Burl::Database.create(path)
  Burl::Notes.new(db.db).create(nil, "Alpha", body: "Alpha")
  db.save
  db.close
  settings = Burl::Router::Settings.new(File.join(dir, "config"))
  hosts = Burl::Router::Hosts.new(
    host_key: Burl::Serve::HostKey.generate,
    identity: Burl::Identity::Store.new(File.join(dir, "identity")),
    stopped: Burl::Serve::Stopped.new(File.join(dir, "stopped")),
    log: nil,
    count_forks: count)
  begin
    hosts.serve(settings.attach(path))
    yield hosts, path
  ensure
    hosts.close
    FileUtils.rm_rf(dir)
  end
end

# A count that says it has begun and then reads until it is stopped.
private def endless(begun : Channel(Nil)) : Proc(Burl::Database, Array(Burl::Fork::Held))
  ->(home : Burl::Database) do
    home.db.scalar("SELECT count(*) FROM notes")
    begun.send(nil)
    home.db.scalar(ENDLESS)
    [] of Burl::Fork::Held
  end
end

private def ask(hosts : Burl::Router::Hosts) : Channel(CountAnswer)
  answer = Channel(CountAnswer).new(1)
  spawn do
    answer.send(hosts.held_forks("alpha"))
  rescue ex
    answer.send(ex)
  end
  answer
end

private def answered(answer : Channel(CountAnswer)) : String
  select
  when got = answer.receive
    got.should be_a(Burl::Router::Refused)
    got.as(Exception).message.to_s
  when timeout(10.seconds)
    fail "the count did not end"
  end
end

describe "the router's count of held forks" do
  it "ends when the notebook is no longer served, says so, and leaves no side file" do
    begun = Channel(Nil).new(8)
    with_counted_notebook(endless(begun)) do |hosts, path|
      answer = ask(hosts)
      begun.receive

      hosts.unserve("alpha")

      File.exists?("#{path}-wal").should be_false
      answered(answer).should eq("alpha is not being served, so it holds no forks")
    end
  end

  it "is one for a notebook, which everyone who asks meanwhile waits for" do
    begun = Channel(Nil).new(8)
    with_counted_notebook(endless(begun)) do |hosts, _path|
      first = ask(hosts)
      begun.receive
      second = ask(hosts)
      Fiber.yield

      hosts.unserve("alpha")

      answered(first).should eq(answered(second))
      select
      when begun.receive
        fail "a second count began"
      else
      end
    end
  end

  it "is stopped by a compaction, which does not wait for it" do
    begun = Channel(Nil).new(8)
    with_counted_notebook(endless(begun)) do |hosts, _path|
      answer = ask(hosts)
      begun.receive

      hosts.compact("alpha", true).map(&.name).should eq(["alpha"])

      answered(answer).should eq("what alpha's forks hold could not be counted: the count was stopped to compact it; ask again")
    end
  end

  it "answers a sentence when it fails" do
    broken = ->(home : Burl::Database) do
      home.db.scalar("SELECT count(*) FROM no_such_table")
      [] of Burl::Fork::Held
    end
    with_counted_notebook(broken) do |hosts, _path|
      expect_raises(Burl::Router::Refused, /\Awhat alpha's forks hold could not be counted: .*no_such_table/) do
        hosts.held_forks("alpha")
      end
    end
  end
end
