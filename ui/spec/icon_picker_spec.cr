require "./spec_helper"
require "../src/burl_ui/icon_picker"

# What the icon picker offers (ADR-0023 §4, ticket #123).
#
# Against a real `.burl` with a real `shaders` table, because the list is
# a question about a database and the interesting rows are the ones that
# only exist for some databases. Nothing here compiles a shader or
# touches raylib -- see `IconPicker`'s module comment for why the compile
# state arrives through a block instead.
#
# **`offer_shaders: true`, which is not the default.** ADR-0023 ships
# dormant (`shader_feature.cr`), so a `.build` taking the default offers
# neither the file's own shaders nor burl's library, and every example
# below about either row would pass just as well against a picker that
# had had those two sections deleted. These specs are what the feature
# gets switched back on against, so they ask for it explicitly; the
# describe block at the bottom of this file is what asserts the default.
private def entries(db, icon : String? = nil,
                    status : Burl::UI::IconPicker::Status = Burl::UI::IconPicker::Status::Unknown)
  Burl::UI::IconPicker.build(db, icon, offer_shaders: true) { |_| status }
end

private def labels(list)
  list.map(&.label)
end

describe Burl::UI::IconPicker do
  it "offers None and the built-ins for a file with no shaders" do
    with_test_db do |db|
      list = entries(db)
      # ...and burl's own library on the end, since #133: a file with no
      # shaders is exactly the file that has never been offered one.
      labels(list).should eq(
        ["None"] + Burl::UI::Icon::BUILTINS.map(&.label) +
        Burl::UI::IconShaders::LIBRARY.map(&.label))
      # Exactly one row is ever current, and for a note with no icon it
      # is None -- which is the state every note in existence was in
      # before this ticket shipped a writer.
      list.count(&.current).should eq(1)
      list.first.current.should be_true
      list.first.value.should be_nil
    end
  end

  it "offers the file's shaders after the built-ins, in name order" do
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.create("ring", "// ring")
      shaders.create("diamond", "// diamond")

      list = entries(db)
      # `Shaders#all` is `ORDER BY name`, the primary key's own order, so
      # this is stable across rebuilds of the file -- which matters
      # because the picker addresses rows by index.
      labels(list).last(2).should eq(["diamond", "ring"])
      list.last(2).map(&.value).should eq(["shader:diamond", "shader:ring"])
      list.last(2).map(&.kind).uniq.should eq([Burl::UI::IconPicker::Kind::Shader])
    end
  end

  it "marks the shader a note is wearing, and nothing else" do
    with_test_db do |db|
      Burl::Shaders.new(db.db).create("diamond", "// diamond")

      list = entries(db, "shader:diamond")
      list.count(&.current).should eq(1)
      current = list.find!(&.current)
      current.label.should eq("diamond")
      current.kind.should eq(Burl::UI::IconPicker::Kind::Shader)
      # ...and None is *not* marked, which is the whole point: a note
      # with an icon is not a note without one, to the user or to the
      # content hash.
      list.first.current.should be_false
    end
  end

  it "marks the built-in a note is wearing and previews its glyph" do
    with_test_db do |db|
      list = entries(db, "marker:star")
      current = list.find!(&.current)
      current.label.should eq("Star")
      current.preview.should eq("*")
      current.value.should eq("marker:star")
    end
  end

  # **The case `Kind` exists for.** Without a row of its own an icon that
  # resolves to nothing would show the `[x]` on None -- a straight lie,
  # since the column is not empty, the note is genuinely different from a
  # note with no icon, and it syncs as different.
  it "lists an icon naming a shader this file does not have" do
    with_test_db do |db|
      list = entries(db, "shader:gone")
      list.first.current.should be_false
      unresolved = list.find!(&.current)
      unresolved.kind.should eq(Burl::UI::IconPicker::Kind::Unresolved)
      # Named by the stored string itself, because it is the only true
      # thing available and it is what somebody would go looking for the
      # missing shader by.
      unresolved.label.should eq("shader:gone")
      unresolved.value.should eq("shader:gone")
      # The remedy is a shader, so say which kind of missing this is.
      unresolved.detail.should eq("not in this file")
      # Last, so it never pushes the ordinary choices down the list.
      list.last.should eq(unresolved)
    end
  end

  it "lists an icon whose scheme this build has never heard of" do
    with_test_db do |db|
      # What a `.burl` written by a newer burl looks like. The remedy is
      # a newer burl rather than a shader, and the row says so.
      unresolved = entries(db, "emoji:sparkle").find!(&.current)
      unresolved.kind.should eq(Burl::UI::IconPicker::Kind::Unresolved)
      unresolved.detail.should eq("unknown icon")
    end
  end

  it "stops listing the unresolved row once the shader is put back" do
    with_test_db do |db|
      entries(db, "shader:diamond").last.kind.should eq(Burl::UI::IconPicker::Kind::Unresolved)

      Burl::Shaders.new(db.db).create("diamond", "// diamond")

      list = entries(db, "shader:diamond")
      list.none? { |e| e.kind.unresolved? }.should be_true
      # And the note is wearing it again with no edit to the note at all
      # -- the property `Shaders#delete` leaving `notes.icon` alone buys,
      # and the reason there is no foreign key.
      list.find!(&.current).label.should eq("diamond")
    end
  end

  # Ticket #133: burl's own shader library, offered so that a `.burl`
  # can be given the diamond from inside burl rather than through an
  # `INSERT` against a file burl does not have open.
  describe "burl's built-in library" do
    it "offers the library after the file's own shaders" do
      with_test_db do |db|
        Burl::Shaders.new(db.db).create("ring", "// ring")

        list = entries(db)
        shipped = list.select { |e| e.kind.library? }
        shipped.map(&.label).should eq(Burl::UI::IconShaders::LIBRARY.map(&.label))
        # After the file's own, because what a `.burl` carries is the
        # answer to "what icons does this notebook have" and these are
        # the rows that are not in it yet.
        list.index { |e| e.kind.shader? }.not_nil!
          .should be < list.index { |e| e.kind.library? }.not_nil!
      end
    end

    it "carries the source to install and the `shader:` the note will wear" do
      with_test_db do |db|
        diamond = entries(db).find! { |e| e.kind.library? }
        diamond.value.should eq("shader:diamond")
        # The bytes go in the file: ADR-0023 §1 gives a shader exactly
        # one home, and a row that named the library instead of carrying
        # it would be an icon that lived outside the `.burl`.
        diamond.install.should eq(Burl::UI::IconShaders::DIAMOND)
        diamond.detail.should eq(Burl::UI::IconPicker::LIBRARY_DETAIL)
        # It cannot be what the note is wearing: a library row exists
        # only where the file has no shader under that name.
        diamond.current.should be_false
      end
    end

    it "stops offering a library shader the file already carries" do
      with_test_db do |db|
        # Somebody's own `diamond`, which is emphatically not burl's.
        # Offering to install over it would be the picker editing a
        # document to satisfy a menu.
        Burl::Shaders.new(db.db).create("diamond", "// mine")

        list = entries(db)
        list.none? { |e| e.kind.library? }.should be_true
        list.find! { |e| e.value == "shader:diamond" }.kind
          .should eq(Burl::UI::IconPicker::Kind::Shader)
      end
    end

    it "installs nothing from any other row" do
      with_test_db do |db|
        Burl::Shaders.new(db.db).create("ring", "// ring")
        # The `install` field is the whole difference between a row that
        # writes one table and a row that writes two, so nothing else in
        # the list may carry one.
        entries(db).reject(&.kind.library?).map(&.install).uniq.should eq([nil])
      end
    end

    it "offers the diamond alongside the unresolved row for a file that lost it" do
      with_test_db do |db|
        # The note wears `shader:diamond` and this file has no diamond.
        # Both facts get a row, and they are different rows: what it is
        # wearing, and the thing that would put it back.
        list = entries(db, "shader:diamond")
        list.find!(&.current).kind.should eq(Burl::UI::IconPicker::Kind::Unresolved)
        list.find! { |e| e.kind.library? }.value.should eq("shader:diamond")
      end
    end
  end

  # The seam #121 wires up (`App#shader_status`). What is asserted here
  # is the *display* contract, which is this ticket's half: four states,
  # two of which draw a badge.
  describe "the compile-failure seam" do
    it "shows a compile failure and a link failure differently" do
      with_test_db do |db|
        Burl::Shaders.new(db.db).create("diamond", "// diamond")

        entries(db, status: Burl::UI::IconPicker::Status::CompileFailed)
          .last.detail.should eq("did not compile")
        # Named separately because it is the more useful of the two: a
        # fragment-only icon reaches it by declaring an `in` the default
        # vertex shader does not emit, and it is exactly the case a
        # naive `IsShaderValid` check passes (ADR-0023 §2).
        entries(db, status: Burl::UI::IconPicker::Status::LinkFailed)
          .last.detail.should eq("did not link")
      end
    end

    it "says nothing at all for Ok and for Unknown" do
      with_test_db do |db|
        Burl::Shaders.new(db.db).create("diamond", "// diamond")
        # Two different silences, kept apart in the enum: "compiled
        # fine" and "nothing has tried" are different facts, and
        # collapsing them would make an untrusted file's every shader
        # look freshly verified. Neither draws a badge, because neither
        # is something to report.
        entries(db, status: Burl::UI::IconPicker::Status::Ok).last.detail.should eq("")
        entries(db, status: Burl::UI::IconPicker::Status::Unknown).last.detail.should eq("")
      end
    end

    it "still offers a shader that will not compile" do
      with_test_db do |db|
        Burl::Shaders.new(db.db).create("broken", "not glsl")
        # By kind rather than by position: since #133 the library rows
        # sit after the file's own, so the last row of this list is
        # burl's diamond and not this file's broken shader.
        broken = entries(db, status: Burl::UI::IconPicker::Status::CompileFailed)
          .find! { |e| e.kind.shader? }
        broken.value.should eq("shader:broken")
        # Picking one is not an error: `notes.icon` records the choice,
        # the row falls back to its text marker, and a corrected source
        # makes the icon appear with no further edit to the note.
        Burl::UI::IconPicker::Status::CompileFailed.selectable?.should be_true
      end
    end
  end
end

# The seam #123 left for #121, wired once both had landed. A class
# method precisely so this arm is reachable without a GL context: every
# other path into `App#shader_status` needs a window, which is how a
# two-line translation stays silently wrong in the arm nobody can run.
describe "Burl::UI::IconPicker::Status.for_failure" do
  it "maps a compile failure to the badge that names it" do
    Burl::UI::IconPicker::Status.for_failure(Burl::UI::ShaderFailure::Compile)
      .should eq(Burl::UI::IconPicker::Status::CompileFailed)
  end

  it "maps a link failure to its own badge, not to the compile one" do
    # The distinction is the whole reason #121 classifies rather than
    # reporting a bare failure: `Link` names the mistake an author is
    # most likely to have made against a vertex stage they do not
    # control, and collapsing the two would throw that away.
    Burl::UI::IconPicker::Status.for_failure(Burl::UI::ShaderFailure::Link)
      .should eq(Burl::UI::IconPicker::Status::LinkFailed)
  end
end

# **The dormancy assertion**, and the reason it is a describe block of
# its own rather than a line inside one above.
#
# `entries` passes `offer_shaders: true` so that the feature stays
# under spec while it is switched off. That is the right trade and it
# has one cost: nothing above this point would notice if the default
# changed. These two examples take the default and nothing else, so
# they fail the day it moves -- which is the day somebody is turning
# ADR-0023 back on, and the day the settings row, the goldens and
# #324's repaint gate all need looking at (`shader_feature.cr` lists
# them).
describe "ADR-0023 is dormant" do
  it "offers no shader rows for a file that carries two" do
    with_test_db do |db|
      shaders = Burl::Shaders.new(db.db)
      shaders.create("diamond", "#version 330\n// diamond")
      shaders.create("flame", "#version 330\n// flame")

      list = Burl::UI::IconPicker.build(db, nil) { |_| Burl::UI::IconPicker::Status::Unknown }
      list.map(&.kind).uniq.should eq [
        Burl::UI::IconPicker::Kind::Default,
        Burl::UI::IconPicker::Kind::Builtin,
      ]
      labels(list).should_not contain "diamond"
      labels(list).should_not contain "flame"
    end
  end

  it "offers no library row, which is the half a shader-free file would still see" do
    # The one that matters. A file's own shaders are empty in a dormant
    # build anyway; `IconShaders::LIBRARY` is compiled into the binary
    # and would still offer to install itself into any `.burl` at all.
    with_test_db do |db|
      list = Burl::UI::IconPicker.build(db, nil) { |_| Burl::UI::IconPicker::Status::Unknown }
      list.any? { |e| e.kind.library? }.should be_false
      list.compact_map(&.install).should be_empty
    end
  end
end
