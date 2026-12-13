require "./spec_helper"

# `Burl::Sql.quote_identifier` and `.qualified` (plan 2542, follow-up E1):
# a name pasted into SQL goes through them, quoted SQLite's way.

private def with_quoting_scratch_db(&)
  with_scratch_path(".sqlite") do |path|
    DB.open("sqlite3://#{URI.encode_path(File.expand_path(path))}") { |db| yield db }
  end
end

describe "Burl::Sql.quote_identifier" do
  it "double-quotes a name and doubles a double quote inside it" do
    Burl::Sql.quote_identifier("notes").should eq(%("notes"))
    Burl::Sql.quote_identifier(%(odd "col)).should eq(%("odd ""col"))
  end

  it "refuses an empty name" do
    expect_raises(ArgumentError, "an SQL name cannot be empty") { Burl::Sql.quote_identifier("") }
  end

  it "refuses a name with a NUL in it" do
    expect_raises(ArgumentError, "an SQL name cannot hold a NUL") { Burl::Sql.quote_identifier("a\0b") }
  end

  it "names a table in a schema" do
    Burl::Sql.qualified("main", %(we"ird)).should eq(%("main"."we""ird"))
  end

  it "reads a column whose name holds a double quote and a space" do
    with_quoting_scratch_db do |db|
      db.exec(%(CREATE TABLE pinned ("odd ""col" TEXT, plain TEXT)))
      db.exec(%(INSERT INTO pinned VALUES ('a', 'b')))
      rows = [] of Array(DB::Any)
      Burl::Identity::Rows.each(db, "pinned", [%(odd "col), "plain"]) { |row| rows << row }
      rows.should eq([["a", "b"] of DB::Any])
      Burl::Identity::Rows.texts(db, "pinned", nil, [] of DB::Any).should eq([%('a') + "\u001F" + %('b')])
    end
  end

  it "reads a table whose name holds a double quote and a space, in a named schema too" do
    with_quoting_scratch_db do |db|
      db.exec(%(CREATE TABLE "odd ""tab" (v TEXT)))
      db.exec(%(INSERT INTO "odd ""tab" VALUES ('a')))
      rows = [] of Array(DB::Any)
      Burl::Identity::Rows.each(db, %(odd "tab), ["v"], schema: "main") { |row| rows << row }
      Burl::Identity::Rows.each(db, %(odd "tab), ["v"]) { |row| rows << row }
      rows.should eq([["a"] of DB::Any, ["a"] of DB::Any])
      Burl::Identity::Rows.texts(db, %(odd "tab), nil, [] of DB::Any).should eq([%('a')])
    end
  end

  it "gives the text a fork digest reads, unchanged, for ordinary columns" do
    with_quoting_scratch_db do |db|
      db.exec("CREATE TABLE plainpin (a TEXT, b INTEGER, c BLOB)")
      db.exec("INSERT INTO plainpin VALUES ('x''y', 7, x'00ff')")
      Burl::Identity::Rows.texts(db, "plainpin", nil, [] of DB::Any).should eq([%('x''y'\u001F7\u001FX'00FF')])
    end
  end
end
