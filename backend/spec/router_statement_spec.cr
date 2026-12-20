require "./spec_helper"
require "../src/burl/router"
require "./support/router_pair_rig"

# Plan 2622, HK5a: the router service holds no key, so it never signs home's
# root's statement for this computer's host key. It reads the one stored for
# each notebook's root whenever it serves that notebook, answers
# `statement-ask` with what a caller needs to sign one, and keeps one sent
# over `keep-statement` once it verifies for the root it reads for that
# notebook's file and the key pair it serves with. One host key serves every
# notebook; a notebook carries only the statement for the root its own file
# reads.

private def rst_ask(rig : PairRig, name : String) : Burl::Router::StatementAsk
  Burl::Router::StatementAsk.from_json(rig.control.call("statement-ask", {"name" => name}).to_json)
end

# `root`'s signature, through the rig's agent, over the statement for the
# host key `host` made at `made_at`.
private def rst_sign(rig : PairRig, root : Burl::Identity::Root, host : String, made_at : Int64) : Bytes
  rig.agent.store.signer(root).sign(Burl::Serve::HostStatement.statement(root.fingerprint, host, made_at))
end

private def rst_keep(rig : PairRig, name : String, made_at : Int64, signature : Bytes) : Array(String)
  answer = rig.control.call("keep-statement",
    {"name" => name, "made_at" => made_at.to_s, "signature" => Base64.strict_encode(signature)})
  answer["notebooks"].as_a.map(&.as_s)
end

# What notebook `name`'s /host carries, as an asker reads it with its code.
private def rst_host(rig : PairRig, name : String) : Burl::Serve::Client::Identity
  Burl::Serve::Client.identify(rig.url(name), rig.code(name))
end

# A second key in the rig's agent, and notebook `name`'s file pinned to it.
private def rst_pin_other(rig : PairRig, name : String) : Burl::Identity::Root
  key = rig.agent.keygen("ed25519", "other_ed25519")
  rig.agent.add(key)
  other = rig.agent.root(key, "laptop")
  config = Burl::Identity::Config.load
  config.pin!(rig.paths[name], other)
  config.save!
  other
end

private def rst_statement_files : Array(String)
  Dir.glob(File.join(Burl::Paths.config_dir, "serve_host_statement_*"))
end

private def rst_notebook(name : String) : Burl::Router::Notebook
  Burl::Router::Settings.new.find(name).not_nil!
end

describe "the router and home's statement for its host key (plan 2622, HK5a)" do
  it "answers statement-ask with the root it reads for the file and the key it serves with, and none held" do
    with_pair_rig do |rig|
      ask = rst_ask(rig, "a")
      ask.root.should eq(rig.home.fingerprint)
      ask.host.should eq(rig.hosts.host_key.pair.fingerprint)
      ask.held.should be_false
      ask.after.should be_nil
      rst_host(rig, "a").statement.should be_nil
      rst_statement_files.should be_empty
    end
  end

  it "keeps a statement the file's root signed, stores it once, and every notebook under that root serves it" do
    with_pair_rig do |rig|
      ask = rst_ask(rig, "a")
      made_at = Time.utc.to_unix
      rst_keep(rig, "a", made_at, rst_sign(rig, rig.home, ask.host, made_at)).should eq(["a", "b"])

      rst_statement_files.should eq([Burl::Serve::HostStatement.path(rig.home.fingerprint)])
      {"a", "b"}.each do |name|
        identity = rst_host(rig, name)
        sent = identity.statement.not_nil!
        sent.made_at.should eq(made_at)
        Burl::Serve::HostStatement.verify?(rig.home, identity.public_key.not_nil!, sent).should be_true
        after = rst_ask(rig, name)
        after.held.should be_true
        after.after.should eq(made_at)
      end
    end
  end

  it "keeps one root's statement only for the notebooks whose file reads that root" do
    with_pair_rig do |rig|
      other = rst_pin_other(rig, "b")
      rst_ask(rig, "b").root.should eq(other.fingerprint)
      host = rst_ask(rig, "a").host

      # b's own root signs for b first.
      first = Time.utc.to_unix
      rst_keep(rig, "b", first, rst_sign(rig, other, host, first)).should eq(["b"])

      # Then a's: b keeps its own and is not named.
      made_at = first + 5
      rst_keep(rig, "a", made_at, rst_sign(rig, rig.home, host, made_at)).should eq(["a"])

      rst_host(rig, "a").statement.not_nil!.made_at.should eq(made_at)
      b = rst_host(rig, "b")
      b.statement.not_nil!.made_at.should eq(first)
      Burl::Serve::HostStatement.verify?(other, b.public_key.not_nil!, b.statement.not_nil!).should be_true
      rst_statement_files.sort.should eq([Burl::Serve::HostStatement.path(rig.home.fingerprint),
                                          Burl::Serve::HostStatement.path(other.fingerprint)].sort)
    end
  end

  it "keeps nothing signed by another key than the root it reads for the file, or for another host key" do
    with_pair_rig do |rig|
      host = rst_ask(rig, "a").host
      made_at = Time.utc.to_unix

      by_phone = rst_sign(rig, rig.phone, host, made_at)
      expect_raises(Burl::Router::Refused, /nothing was kept/) { rst_keep(rig, "a", made_at, by_phone) }

      # The file's root, over another host key's fingerprint.
      elsewhere = rst_sign(rig, rig.home, Burl::Serve::HostKeyPair.generate.fingerprint, made_at)
      expect_raises(Burl::Router::Refused, /nothing was kept/) { rst_keep(rig, "a", made_at, elsewhere) }

      rst_statement_files.should be_empty
      rst_ask(rig, "a").held.should be_false
      rst_host(rig, "a").statement.should be_nil

      # Control: the root's own signature over this key is kept.
      rst_keep(rig, "a", made_at, rst_sign(rig, rig.home, host, made_at)).should eq(["a", "b"])
    end
  end

  it "keeps a later statement over a stored one, and nothing made at the stored time or before" do
    with_pair_rig do |rig|
      host = rst_ask(rig, "a").host
      made_at = Time.utc.to_unix
      rst_keep(rig, "a", made_at, rst_sign(rig, rig.home, host, made_at))

      {made_at, made_at - 1}.each do |earlier|
        expect_raises(Burl::Router::Refused, /nothing was kept/) do
          rst_keep(rig, "a", earlier, rst_sign(rig, rig.home, host, earlier))
        end
        rst_ask(rig, "a").after.should eq(made_at)
        rst_host(rig, "a").statement.not_nil!.made_at.should eq(made_at)
      end

      rst_keep(rig, "a", made_at + 1, rst_sign(rig, rig.home, host, made_at + 1)).should eq(["a", "b"])
      rst_ask(rig, "a").after.should eq(made_at + 1)
      rst_host(rig, "b").statement.not_nil!.made_at.should eq(made_at + 1)
    end
  end

  it "serves no statement stored for another key pair, and keeps a new one only when it is later than that one" do
    with_pair_rig do |rig|
      host = rst_ask(rig, "a").host
      # The root's statement for a key pair this computer no longer serves
      # with, as when the pair file was replaced.
      replaced = Burl::Serve::HostKeyPair.generate
      old = Burl::Serve::HostStatement.load(rig.agent.store.signer(rig.home), replaced)
      rig.control.call("pause", {"name" => "a"})
      rig.control.call("resume", {"name" => "a"})

      rst_host(rig, "a").statement.should be_nil
      ask = rst_ask(rig, "a")
      ask.held.should be_false
      ask.after.should eq(old.made_at)

      expect_raises(Burl::Router::Refused, /nothing was kept/) do
        rst_keep(rig, "a", old.made_at, rst_sign(rig, rig.home, host, old.made_at))
      end
      rst_host(rig, "a").statement.should be_nil

      later = old.made_at + 1
      rst_keep(rig, "a", later, rst_sign(rig, rig.home, host, later)).should eq(["a", "b"])
      rst_host(rig, "a").statement.not_nil!.made_at.should eq(later)
      Burl::Serve::HostStatement.read(Burl::Serve::HostStatement.path(rig.home.fingerprint)).not_nil!.host.should eq(host)
    end
  end

  it "serves the stored statement again when a notebook is served again: resumed, attached, or by a new service" do
    with_pair_rig do |rig|
      host = rst_ask(rig, "a").host
      made_at = Time.utc.to_unix
      rst_keep(rig, "a", made_at, rst_sign(rig, rig.home, host, made_at))

      rig.control.call("pause", {"name" => "a"})
      rig.control.call("resume", {"name" => "a"})
      rst_host(rig, "a").statement.not_nil!.made_at.should eq(made_at)

      path = rig.paths["b"]
      rig.control.call("detach", {"name" => "b"})
      rig.control.call("attach", {"path" => path, "name" => "b"})
      rst_host(rig, "b").statement.not_nil!.made_at.should eq(made_at)

      # A new Hosts with the same host key, reading identity with no agent,
      # as a service started at login does.
      rig.hosts.unserve("a")
      restarted = Burl::Router::Hosts.new(host_key: rig.hosts.host_key,
        identity: Burl::Identity::Store.new(Burl::Paths.config_dir, nil),
        stopped: Burl::Serve::Stopped.new, log: nil)
      begin
        restarted.serve(rst_notebook("a"))
        restarted.statement_held?("a").should be_true
      ensure
        restarted.close
      end
    end
  end

  it "signs nothing when it serves a notebook, even with an agent that holds the root's key" do
    with_pair_rig do |rig|
      rig.hosts.unserve("a")
      with_agent = Burl::Router::Hosts.new(host_key: rig.hosts.host_key,
        identity: Burl::Identity::Store.new(Burl::Paths.config_dir, rig.agent.socket, file_fallback: false),
        stopped: Burl::Serve::Stopped.new, log: nil)
      begin
        with_agent.serve(rst_notebook("a"))
        with_agent.statement_held?("a").should be_false
      ensure
        with_agent.close
      end
      rst_statement_files.should be_empty
    end
  end

  it "keeps nothing for a notebook whose file reads no root" do
    with_pair_rig do |rig|
      Burl::Identity::Config.new(nil, {Burl::Identity.file_key(rig.paths["b"]) => rig.home}).save!
      ask = rst_ask(rig, "a")
      ask.root.should be_nil
      ask.held.should be_false

      made_at = Time.utc.to_unix
      expect_raises(Burl::Router::Refused, /reads no identity for #{Regex.escape(rst_notebook("a").path)}/) do
        rst_keep(rig, "a", made_at, rst_sign(rig, rig.home, ask.host, made_at))
      end
      rst_statement_files.should be_empty
      rst_host(rig, "b").statement.should be_nil
    end
  end

  it "changes nothing for a name that is not attached" do
    with_pair_rig do |rig|
      host = rst_ask(rig, "a").host
      made_at = Time.utc.to_unix
      expect_raises(Burl::Router::Refused, %(no notebook is attached as "nope")) { rst_ask(rig, "nope") }
      expect_raises(Burl::Router::Refused, %(no notebook is attached as "nope")) do
        rst_keep(rig, "nope", made_at, rst_sign(rig, rig.home, host, made_at))
      end
      rst_statement_files.should be_empty
      {"a", "b"}.each { |name| rst_host(rig, name).statement.should be_nil }
    end
  end
end
