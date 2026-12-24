require "./spec_helper"

# Plan 430 RL3b, burl-coordinator's condition 1: what an upgrade does to a
# recipe accepted under 1.80.2. Measured, not argued. The notes and rows
# below are copied from Paul's own recipes demo (~/burl-recipe-demo,
# copied with `sqlite3 .backup` on 2026-12-04): five recipes he accepted
# in the app on 2026-11-27, the two verb notes two of them reach, and
# every note their links name, each with its stable id, its body and the
# acceptance row as stored. Nothing here was recomputed.
#
# On the file itself four are accepted. "Plan tomorrow" is not: its verb
# "Open a page for" was edited at 00:44, after the acceptance at 23:55.

private UPGRADE_DEVICE = "01a21f54775075368c9bfc8dabab9850"

# title, stable id, format, body; the order they are created in.
private UPGRADE_NOTES = [
  {"Journal", "01a21f574baf7cf08d3790883be75d99", "markdown", ""},
  {"Inbox", "01a21f574bba731284446b98e17b0f5b", "todotxt", ""},
  {"Screenshots", "01a21f574bcf7b688551ee946ca5489a", "markdown", ""},
  {"Old ideas", "01a21f574bd570e18ec6c906c0198f0f", "markdown", ""},
  {"Day template", "01a21f574bde78768a86a3d34cbe60dd", "todotxt", ""},
  {"Open a page for", "01a21f574c2771d683b2125ce7f241ee", "recipe",
   "Verb: Open a page for {day: date}\n  Doc: Makes the journal note for one day from the Day template.\n" \
   "  day: The day, such as \"{tomorrow}\" or \"2026-12-01\"\n" \
   "  Make note \"{day}\" under [[Journal]] from template [[Day template]]"},
  {"File screenshot", "01a21f574c2275d3823218b285c496f3", "recipe",
   "Verb: File screenshot {shot: attachment} from {from: note} named {name: text}\n" \
   "  Doc: Gives a screenshot a real name and moves it to Screenshots.\n" \
   "  shot: The file name the screenshot has now.\n  from: The note it is attached to.\n" \
   "  name: The name it should have.\n  Rename attachment shot of from to name as renamed\n" \
   "  Move attachment renamed of from to [[Screenshots]]"},
  {"Start the day", "01a21f574bed77018be9d08b61ec0067", "recipe",
   "Recipe: Start the day\n  Make note \"{today}\" under [[Journal]] from template [[Day template]] as today_note\n" \
   "  Move open tasks of \"home\" from [[Inbox]] to today_note"},
  {"Plan tomorrow", "01a21f574bf5701183961a9e453ef497", "recipe",
   "Recipe: Plan tomorrow\n  Open a page for \"{tomorrow}\""},
  {"Fails on purpose", "01a21f574c017f27844f6208b13aafd5", "recipe",
   "Recipe: Fails on purpose\n  Make note \"Scratch {today}\" under [[Journal]] from template [[Day template]] as scratch\n" \
   "  Move open tasks of \"work\" from [[Inbox]] to scratch\n  Move open tasks of \"home\" from [[Inbox]] to [[Journal]]"},
  {"Tidy old ideas", "01a21f574bf978d58e546fe9b2e2837e", "recipe",
   "Recipe: Tidy old ideas\n  Rename [[Old ideas]] to \"Ideas from November\" as ideas\n  Archive ideas"},
  {"Tidy the inbox", "01a21f574bf17a2c87a9efde1a9be74a", "recipe",
   "Recipe: Tidy the inbox\n" \
   "  File screenshot \"Screenshot 2026-11-27 at 09.14.png\" from [[Inbox]] named \"Kitchen shelf sketch.png\"\n" \
   "  File screenshot \"Screenshot 2026-11-27 at 11.02.png\" from [[Inbox]] named \"Radiator shelf idea.png\""},
]

# recipe stable id, stored hash, stored reach: the rows as the file holds them.
private UPGRADE_ROWS = [
  {"01a21f574bed77018be9d08b61ec0067", "ce490c86b3dba17464a8c11861cd56db6feaa2689e937fc27e8857e1c13015cc", "{}"},
  {"01a21f574bf5701183961a9e453ef497", "1ed350d66c273ceb2c9367480cfea885067f6c927f4c17f415d83fbecdab93ed",
   %({"01a21f574c2771d683b2125ce7f241ee":"188a3b2e949b23ad2bafb42c8e15e04539cf1dcd67ef52a691714c51d71a254d"})},
  {"01a21f574c017f27844f6208b13aafd5", "19b767913b927c97653c1afd475be40a256ab9ad03a57c80378dd81afbcb1d23", "{}"},
  {"01a21f574bf978d58e546fe9b2e2837e", "dfb41e8120c2b70d00ff2aec7112a956efd63a3d89ff9b2e75fae6e35210fe64", "{}"},
  {"01a21f574bf17a2c87a9efde1a9be74a", "8b12d3a06e7083f1c117852a950ce0cd2d34251646bf940d40c3e995392a16ea",
   %({"01a21f574c2275d3823218b285c496f3":"25ddb386643a28f78c485124af89b3a781d24654fff4bd86290760b1806db4e8"})},
]

private def upgrade_world(db) : {Burl::Notes, Hash(String, Int64)}
  notes = Burl::Notes.new(db.db)
  ids = {} of String => Int64
  UPGRADE_NOTES.each do |title, stable, format, body|
    note = notes.create(nil, title, body, format: format)
    db.db.exec("UPDATE notes SET stable_id = ? WHERE id = ?", stable, note.id)
    ids[title] = note.id
  end
  UPGRADE_ROWS.each do |stable, hash, reach|
    db.db.exec("INSERT INTO recipe_acceptance (note_stable_id, device, recipe_hash, reach, accepted_at) " \
               "VALUES (?, ?, ?, ?, '2026-11-27T23:53:03.275Z')", stable, UPGRADE_DEVICE, hash.hexbytes, reach)
  end
  # Since format 46 a row counts only under this computer's signature, so
  # these are signed as they stand: what is held here is that the hashes
  # 1.80.2 stored are still the ones this build computes.
  spec_sign_recipe_accepts!(db, UPGRADE_DEVICE)
  {notes, ids}
end

describe "RL3b: recipes Paul accepted under 1.80.2, after the upgrade" do
  it "keeps every recipe accepted that the file has accepted, and only those" do
    with_test_db do |db|
      notes, ids = upgrade_world(db)
      acceptance = Burl::Recipe::Acceptance.new(db.db, notes, UPGRADE_DEVICE)
      {"Start the day", "Fails on purpose", "Tidy old ideas", "Tidy the inbox"}.each do |title|
        {title, acceptance.accepted?(ids[title])}.should eq({title, true})
      end
      acceptance.accepted?(ids["Plan tomorrow"]).should be_false
      acceptance.changed_verb(ids["Plan tomorrow"]).should eq({ids["Open a page for"], 2})
    end
  end
end
