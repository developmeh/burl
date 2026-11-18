require "./spec_helper"

# BUG CODEBIND (plan 285): binding leaves a code note's text alone. Its
# `[[...]]` is as often the language's syntax as a link, and a Cargo.toml's
# `[[bin]]` became `[[bin::<id>]]` the moment a note was titled "bin".

private def cb_cargo(notes : Burl::Notes) : Burl::Note
  notes.create(nil, "Cargo", body: "[[bin]]\nname = \"x\"", format: "code")
end

describe "Burl::Notes binding a code note (BUG CODEBIND)" do
  it "leaves a Cargo.toml's [[bin]] as written when a note titled bin is created" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      cargo = cb_cargo(notes)
      bin = notes.create(nil, "bin", body: "b")
      notes.find(cargo.id).not_nil!.body.should eq("[[bin]]\nname = \"x\"")
      # Still a link to burl: it resolves by title, as an unbound one does.
      notes.links_out(cargo.id).map(&.id).should eq([bin.id])
    end
  end

  it "leaves it as written when another note is renamed to bin" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      cargo = cb_cargo(notes)
      other = notes.create(nil, "Other", body: "o")
      notes.rename(other.id, "bin")
      notes.find(cargo.id).not_nil!.body.should eq("[[bin]]\nname = \"x\"")
    end
  end

  it "leaves the code note out of a create preview" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      cargo = cb_cargo(notes)
      notes.create_preview("bin", "0" * 32).has_key?(cargo.id).should be_false
    end
  end

  it "still binds a todo.txt and a plain note's [[bin]] (the control)" do
    with_test_db do |db|
      notes = Burl::Notes.new(db.db)
      todo = notes.create(nil, "Todo", body: "see [[bin]]", format: "todotxt")
      plain = notes.create(nil, "Plain", body: "see [[bin]]", format: "plain")
      bin = notes.create(nil, "bin", body: "b")
      notes.find(todo.id).not_nil!.body.should eq("see [[bin::#{bin.stable_id}]]")
      notes.find(plain.id).not_nil!.body.should eq("see [[bin::#{bin.stable_id}]]")
    end
  end
end
