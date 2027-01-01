require "./spec_helper"
require "../src/burl/cli"

# `burl-backend senders PATH VERB` writes in the write transaction, as every
# other write does: a file this build may not write is left as it was, and a
# verb's statements land together or not at all.

private BWS_OLD = "SHA256:oldprimarymachine"
private BWS_NEW = "SHA256:newprimarymachine"
private BWS_TWO = "SHA256:secondtrustedmachine"

private BWS_VERBS = [
  ["name", BWS_NEW, "my laptop"],
  ["trust", BWS_NEW],
  ["untrust", BWS_OLD],
  ["primary", BWS_TWO],
  ["policy", BWS_OLD, "home-wins"],
]

private BWS_CHANGES = {
  "another program added a table"            => "CREATE TABLE mystery_table (x)",
  "a newer burl wrote its notes in its form" => "UPDATE objects SET body = '13:burl-note-v99,' || " \
                                                "substr(body, instr(body, ',') + 1) WHERE kind = 'note'",
}

private def bws_run(db : Burl::Database, sql : String) : Nil
  other = DB.open("sqlite3://#{URI.encode_path(File.expand_path(db.path))}")
  other.exec sql
  other.close
end

private def bws_rows(db : Burl::Database) : Array(String)
  db.db.query_all(<<-SQL, as: String)
    SELECT quote(token) || '|' || quote(alias) || '|' || quote(trusted) || '|' || quote(policy)
           || '|' || quote(is_primary)
    FROM senders ORDER BY token
    SQL
end

# A file with a trusted primary machine, an untrusted one, and a trusted one
# that is not primary.
private def bws_file(&)
  with_test_db do |db|
    Burl::Notes.new(db.db).create(nil, "Note", body: "one")
    {BWS_OLD => {1, 1}, BWS_NEW => {0, 0}, BWS_TWO => {1, 0}}.each do |token, (trusted, primary)|
      db.db.exec "INSERT INTO senders (token, alias, trusted, policy, is_primary) VALUES (?, NULL, ?, 'guarded', ?)",
        token, trusted, primary
    end
    db.save
    yield db
  end
end

private def bws_verb(db : Burl::Database, args : Array(String)) : {Int32, String}
  err = IO::Memory.new
  code = Burl::CLI.run(["senders", db.path] + args, IO::Memory.new, err)
  {code, err.to_s}
end

describe "burl-backend senders and the write transaction" do
  it "writes nothing to the senders table outside it" do
    BWS_VERBS.each do |args|
      bws_file do |db|
        code = nil
        violations = Burl::WriteAudit.watching { code = bws_verb(db, args) }
        code.should eq({Burl::CLI::OK, ""})
        violations.map(&.table).select("senders").should eq([] of String)
      end
    end
  end

  BWS_CHANGES.each do |name, sql|
    it "leaves the senders as they were where #{name}" do
      BWS_VERBS.each do |args|
        bws_file do |db|
          before = bws_rows(db)
          bws_run(db, sql)
          code, said = bws_verb(db, args)
          {args[0], bws_rows(db)}.should eq({args[0], before})
          code.should eq(Burl::CLI::REFUSED)
          said.should start_with("burl-backend: ")
        end
      end
    end
  end

  it "keeps the primary machine when marking another is stopped after its first statement" do
    bws_file do |db|
      db.db.exec "UPDATE senders SET trusted = 1 WHERE token = ?", BWS_NEW
      db.save
      before = bws_rows(db)
      bws_run(db, "CREATE TRIGGER stop_the_second BEFORE UPDATE OF is_primary ON senders " \
                  "WHEN NEW.is_primary = 1 BEGIN SELECT RAISE(ABORT, 'stopped'); END")
      begin
        bws_verb(db, ["primary", BWS_NEW])
      rescue SQLite3::Exception
        # What the verb says is the refusal's matter; the rows are this one's.
      end
      bws_rows(db).should eq(before)
    end
  end
end
