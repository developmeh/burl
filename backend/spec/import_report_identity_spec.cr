require "./spec_helper"

# Plan 412, slice F4a: what the drain preview says about the identity
# statements a fork carries. `Import.report` names the link halves home
# lacks (`Report#identity_links`), from the same list the real drain
# applies, so the panel and Apply cannot disagree.
#
# Only link halves are named. Keys, alias certificates and attributions
# also travel, but a person reads none of them as a change to who counts
# as them, so they stay out of the preview (REVIEW 1817, item 5).

private def root_key(seed : UInt8) : {String, Bytes}
  key = Bytes.new(32, seed)
  {Burl::Identity.fingerprint(key), key}
end

private def add_root(db : Burl::Database, fingerprint : String, key : Bytes, name : String) : Nil
  db.db.exec("INSERT INTO identity_keys (fingerprint, public_key, name, kind) VALUES (?, ?, ?, 'root')",
    fingerprint, key, name)
end

private def add_half(db : Burl::Database, signer : String, signed : String) : Nil
  db.db.exec("INSERT INTO cross_signatures (signer_fingerprint, signed_fingerprint, signature) VALUES (?, ?, ?)",
    signer, signed, Bytes.new(64, 9_u8))
end

# Home with one note and this machine's root, a fork of that note, and the
# fork edited so there is something to drain. `yield`s home, the fork's
# path, and the two roots as {fingerprint, key}.
private def with_fork_and_roots(&)
  with_test_db do |home|
    mine = root_key(1_u8)
    mac = root_key(2_u8)
    add_root(home, mine[0], mine[1], "this-machine")
    notes = Burl::Notes.new(home.db)
    plan = notes.create(nil, "Plan", body: "plan line")
    home.save
    with_scratch_path do |fork_path|
      Burl::Fork.write!(home, plan.id, fork_path)
      fork = Burl::Database.open(fork_path)
      begin
        blocks = Burl::Blocks.new(fork.db)
        note = Burl::Notes.new(fork.db).all.find! { |n| n.title == "Plan" }
        blocks.set_text(blocks.of(note.id)[0].stable_id, "edited in the fork")
        fork.save
      ensure
        fork.close
      end
      yield home, fork_path, mine, mac
    end
  end
end

private def in_fork(path : String, &)
  fork = Burl::Database.open(path)
  begin
    yield fork
    fork.save
  ensure
    fork.close
  end
end

describe "the drain report's identity statements (plan 412 F4a)" do
  it "names a link half the fork carries and home lacks, and counts it" do
    with_fork_and_roots do |home, fork_path, mine, mac|
      in_fork(fork_path) do |fork|
        add_root(fork, mac[0], mac[1], "studio-mac")
        add_half(fork, mac[0], mine[0])
      end

      report = Burl::Import.report(home, fork_path)
      report.identity_links.map(&.name).should eq(["studio-mac"])
      report.identity_links.map(&.completes).should eq([false])
      report.identity_links.map(&.row_text).should eq(["half arrived, yours not signed"])
      report.link_statement_count.should eq(1)
      report.identity_line.should eq("1 link statement(s)")
      report.empty?.should be_false
    end
  end

  it "reads a half that completes the link as it reads any other when home already holds the reciprocal half" do
    with_fork_and_roots do |home, fork_path, mine, mac|
      add_root(home, mac[0], mac[1], "studio-mac")
      add_half(home, mine[0], mac[0])
      home.save
      in_fork(fork_path) do |fork|
        add_half(fork, mac[0], mine[0])
      end

      report = Burl::Import.report(home, fork_path)
      report.identity_links.map(&.name).should eq(["studio-mac"])
      report.identity_links.map(&.completes).should eq([true])
      report.identity_links.map(&.row_text).should eq(["half arrived, yours not signed"])
    end
  end

  # The absence control: a fork with nothing new draws nothing new.
  it "reports nothing for a fork that carries no link half home lacks" do
    with_fork_and_roots do |home, fork_path, _, _|
      report = Burl::Import.report(home, fork_path)
      report.identity_links.should be_empty
      report.link_statement_count.should eq(0)
      report.identity_line.should be_nil
    end
  end

  # What the preview counts is what the drain lands: the same rows, from
  # the same pass.
  it "predicts exactly the cross_signatures rows the drain adds" do
    with_fork_and_roots do |home, fork_path, mine, mac|
      in_fork(fork_path) do |fork|
        add_root(fork, mac[0], mac[1], "studio-mac")
        add_half(fork, mac[0], mine[0])
      end

      before = home.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64)
      report = Burl::Import.report(home, fork_path)
      home.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64).should eq(before)

      home.import_from!(fork_path)
      after = home.db.scalar("SELECT count(*) FROM cross_signatures").as(Int64)
      (after - before).should eq(report.link_statement_count.to_i64)
    end
  end
end
