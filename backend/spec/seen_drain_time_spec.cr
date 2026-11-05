require "./spec_helper"

# Plan 369 slice 2 (BELL), "Offline": a change that arrives by drain
# counts as changed since you looked the moment it lands, and the slice
# asks which time the popup's row shows for it -- the writer's
# `updated_at`, carried across, or the moment it arrived. Measured here
# rather than read off `import.cr`, and kept as a spec so a drain that
# starts carrying the writer's time turns it red and the popup's caption
# is re-read.
#
# Read off the source first (master 5d19ef97): a drain creates a note with
# the schema's defaults (`Import#create`) and updates one column at a time
# (`UPDATE notes SET <column>`), which fires `notes_set_updated_at`. So
# both are stamped on arrival, and these examples hold that.

private def sdt_family(&)
  with_test_db do |home|
    with_scratch_path do |copy_path|
      notes = Burl::Notes.new(home.db)
      notes.create(nil, "Alpha", body: "a")
      home.save
      home.publish_copy_to(copy_path)
      yield home, notes, copy_path
    end
  end
end

private def sdt_in_copy(copy_path : String, &)
  copy = Burl::Database.open(copy_path)
  begin
    yield copy, Burl::Notes.new(copy.db)
  ensure
    copy.save
    copy.close
  end
end

private def sdt_titled(notes : Burl::Notes, title : String) : Burl::Note
  notes.all.find { |n| n.title == title } || raise "no note titled #{title.inspect}"
end

describe "BELL: a drain stamps a note with the time it arrived" do
  it "gives a changed note the arrival time, not the writer's updated_at" do
    sdt_family do |home, notes, copy_path|
      written = ""
      sdt_in_copy(copy_path) do |_, cn|
        alpha = sdt_titled(cn, "Alpha")
        cn.set_body(alpha.id, "a\nb")
        written = sdt_titled(cn, "Alpha").updated_at
      end
      # The two stamps are millisecond strings; a gap well past one
      # millisecond keeps "different" from being luck.
      sleep 50.milliseconds
      before = Time.utc.to_s("%Y-%m-%dT%H:%M:%S.%3NZ")
      home.import_from!(copy_path).conflict_count.should eq(0)

      alpha = sdt_titled(notes, "Alpha")
      alpha.body.should eq("a\nb") # the drain landed the change
      alpha.updated_at.should_not eq(written)
      (alpha.updated_at >= before).should be_true
    end
  end

  it "gives a note created in the copy the arrival time as created_at and updated_at" do
    sdt_family do |home, notes, copy_path|
      created = ""
      updated = ""
      sdt_in_copy(copy_path) do |_, cn|
        cn.create(nil, "Gamma", body: "g")
        found = sdt_titled(cn, "Gamma")
        created = found.created_at
        updated = found.updated_at
      end
      sleep 50.milliseconds
      before = Time.utc.to_s("%Y-%m-%dT%H:%M:%S.%3NZ")
      home.import_from!(copy_path).conflict_count.should eq(0)

      gamma = sdt_titled(notes, "Gamma")
      gamma.created_at.should_not eq(created)
      gamma.updated_at.should_not eq(updated)
      (gamma.created_at >= before).should be_true
    end
  end
end
