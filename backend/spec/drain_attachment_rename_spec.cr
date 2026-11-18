require "./spec_helper"

# A renamed attachment drained from a copy (plan 430 backlog (g); burl-support's
# D1, measured 2026-11-18). It first RECORDED a sync divergence: a large
# (tier-2) file's name was in no note's hash, so a drain never carried the
# rename. ADR-0056 hashes the name, and the first example is flipped: the
# rename arrives. drain_namehash_spec covers a large file two notes share.
#
# Predicted before the first run, before ADR-0056: tier 2 keeps "talk.pdf" at home; tier 1
# arrives as "keynote.pdf", and so does a link (a shortcut), whose
# filename `attached_of` hashes (read by burl-support, measured here). Both bodies are unchanged at home: no link
# names the file, so the rename rewrites nothing.

private def dar_drained_name(tier : String) : {Array(String), String}
  with_test_db do |home|
    notes = Burl::Notes.new(home.db)
    trip = notes.create(nil, "Trip", format: "markdown", body: "No links here.")
    a = notes.attachments
    case tier
    when "large" then a.add_chunked(trip.id, "talk.pdf", "pdf bytes".to_slice)
    when "small" then a.add_sqlar(trip.id, "talk.pdf", "pdf bytes".to_slice)
    else              a.add_shortcut(trip.id, "/tmp/burl-spec-elsewhere.pdf", "talk.pdf")
    end
    home.save
    result = nil.as({Array(String), String}?)
    with_scratch_path do |copy_path|
      home.publish_copy_to(copy_path)
      copy = Burl::Database.open(copy_path)
      begin
        Burl::Verbs.find("attachment.rename").not_nil!.call(Burl::Notes.new(copy.db),
          Burl::Verbs::Args.new(JSON.parse(%({"note":#{trip.id},"file":"talk.pdf","name":"keynote.pdf"}))))
      ensure
        copy.save
        copy.close
      end
      home.import_from!(copy_path)
      after = Burl::Notes.new(home.db)
      result = {after.attachments.list(trip.id).map(&.filename), after.find(trip.id).not_nil!.body}
    end
    result.not_nil!
  end
end

describe "an attachment renamed in a copy, then drained home" do
  it "brings a large file's new name home, now its name is hashed (ADR-0056; was the recorded divergence)" do
    dar_drained_name("large").should eq({["keynote.pdf"], "No links here."})
  end

  it "brings a small file's new name home (the control)" do
    dar_drained_name("small").should eq({["keynote.pdf"], "No links here."})
  end

  it "brings a link's (shortcut's) new name home: its filename is hashed too" do
    dar_drained_name("link").should eq({["keynote.pdf"], "No links here."})
  end
end
