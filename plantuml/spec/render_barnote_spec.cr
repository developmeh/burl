require "./spec_helper"
require "../src/plantuml/render"

# Plan 318, lane-puml-barnote (08 A10, T169, T170): two bar ends 1.2026.8
# draws otherwise than the shard did, found by burl-3a's notefar sweep and
# measured against the jar, 2026-10-16. F1 has no bar ref, so these read
# the bars, as {x, y, h}, every one the jar draws and no other.
describe "bars closed past a note's row, and bars reopened at once (08 A10, T169, T170)" do
  bars = ->(body : String) do
    layout = PlantUML::Render::Layout.compute(PlantUML.parse("@startuml\n!pragma teoz true\n#{body}\n@enduml"))
    PlantUML::Render::ActivationGeometry.bars(layout).map { |b| {b.rect.x.round(3), b.rect.y.round(3), b.rect.h.round(3)} }
  end

  # T169. A `deactivate` after a note on the message that opened the bar
  # closes it 5 below the message's whole row, the note's included, not
  # below the arrow's own tile: 19 tall under a one-line note, where the
  # shard drew 14 (k01m, k06m), and taller with the note. With no note
  # (c0), with no deactivate (knd), or closed at a later message (k01x),
  # the bar was already drawn as the jar draws it.
  {
    "A -> B ++ : m\nnote left : n\ndeactivate B"                              => [{85.189, 75.774, 19.0}],
    "A -> B ++ : m\nnote right : n\ndeactivate B"                             => [{57.628, 75.774, 19.0}],
    "A -> B ++ : m\nnote left\nn1\nn2\nend note\ndeactivate B"                => [{92.625, 75.774, 36.706}],
    "A -> B ++ : m\nnote right\nn1\nn2\nn3\nend note\ndeactivate B"           => [{57.628, 75.774, 54.412}],
    "A -> B ++ : m\nnote left : l\nnote right : r\ndeactivate B"              => [{80.509, 75.774, 19.0}],
    "A -> B ++ : m\nB -> C ++ : n\nnote left : x\ndeactivate C\ndeactivate B" => [{57.628, 75.774, 31.706}, {94.662, 107.48, 19.0}],
    "A -> B ++ : m\ndeactivate B"                                             => [{57.628, 75.774, 13.0}],
    "A -> B ++ : m\nnote left : n"                                            => [{85.189, 75.774, 24.0}],
    "A -> B ++ : m\nnote left : n\nA -> B : x\ndeactivate B"                  => [{85.189, 75.774, 37.706}],
  }.each do |body, want|
    it "draws the bar of #{body.inspect} as 1.2026.8 does (T169)" do
      bars.call(body).should eq(want)
    end
  end

  # T170. A detached `deactivate` an `activate` of the same participant
  # follows with nothing but life-event lines between: the bar ends 5 below
  # the close, and the reopening draws no bar, whatever closes it or if
  # nothing does. The shard drew the first 5 short and drew the second.
  # With a message, a note or a divider between, both are drawn, as before.
  # burl-3a's u6f/u10p f369 without its note is this shape.
  head = "participant A\nparticipant B\nactivate A\nB -> B : x\ndeactivate A\n"
  {
    "activate A\nA -> A -- : m3"                  => [{16.473, 52.068, 49.706}],
    "activate A"                                  => [{16.473, 52.068, 49.706}],
    "activate A\nB -> A : y\ndeactivate A"        => [{16.473, 52.068, 49.706}],
    "activate A\nB -> B : z\nA -> A -- : m3"      => [{16.473, 52.068, 49.706}],
    "activate A\nA -> A : m3\ndeactivate A"       => [{16.473, 52.068, 49.706}],
    "activate A\nA -> B -- : m3"                  => [{16.473, 52.068, 49.706}],
    "activate B\nactivate A\nA -> A -- : m3"      => [{16.473, 52.068, 49.706}, {71.473, 88.774, 62.706}],
    "B -> B : z\nactivate A\nA -> A -- : m3"      => [{16.473, 52.068, 44.706}, {16.473, 141.48, 23.706}],
    "note over B : n\nactivate A\nA -> A -- : m3" => [{16.473, 52.068, 44.706}, {16.473, 134.48, 23.706}],
    "== d ==\nactivate A\nA -> A -- : m3"         => [{16.473, 52.068, 44.706}, {16.473, 142.48, 23.706}],
  }.each do |tail, want|
    it "draws the bars of #{tail.inspect} after a deactivate as 1.2026.8 does (T170)" do
      bars.call(head + tail).should eq(want)
    end
  end

  it "draws burl-3a's f369 without its note as 1.2026.8 does (T170, d1)" do
    body = "participant A\nparticipant Bob\nactivate A\ncreate New\nBob -> New ++ : new\nNew --> New -- : m5\n" \
           "deactivate A\nactivate A\nA -> A -- : m3\nnote over New : over"
    bars.call(body).should eq([{16.473, 52.068, 83.774}, {147.827, 75.774, 34.068}])
  end

  # T170, the run: a `deactivate` line in a run of life-event lines that
  # carries another `activate` or `deactivate` of the same participant
  # closes its bar 5 below its step, whether detached or anchored to the
  # opening message past other tiles (burl-ff's barnote pass: `note over B`
  # on the opening message, then two `deactivate`s, 50.706 against 45.706;
  # t3, with no note, was wrong on master too). One close, a message
  # between, or the other event another participant's, as before.
  abc = "participant A\nparticipant B\nparticipant C\n"
  {
    "A -> B ++ : open\nnote over B : n\ndeactivate B\ndeactivate B"                           => [{76.699, 75.774, 50.706}],
    "activate B\nA -> B ++ : open\nnote over B : n\ndeactivate B\ndeactivate B"               => [{76.699, 52.068, 74.412}, {81.699, 75.774, 50.706}],
    "activate B\nA -> B ++ : open\nnote over B : n\ndeactivate B\ndeactivate B\ndeactivate B" => [{76.699, 52.068, 74.412}, {81.699, 75.774, 50.706}],
    "A -> B ++ : open\nnote over B : n\ndeactivate B\nactivate C\ndeactivate B"               => [{76.699, 75.774, 50.706}, {109.673, 121.48, 10.0}],
    "activate B\nactivate B\nA -> C : x\ndeactivate B\ndeactivate B"                          => [{49.496, 52.068, 36.706}, {54.496, 52.068, 36.706}],
    "activate B\nA -> C : x\ndeactivate B\ndeactivate B"                                      => [{49.496, 52.068, 36.706}],
    "A -> B ++ : open\nnote over B : n\ndeactivate B"                                         => [{76.699, 75.774, 45.706}],
    "activate B\nA -> C : x\ndeactivate B"                                                    => [{49.496, 52.068, 31.706}],
    "activate B\nactivate B\nA -> C : x\ndeactivate B\nA -> C : y\ndeactivate B"              => [{49.496, 52.068, 63.412}, {54.496, 52.068, 31.706}],
    "activate B\nA -> C : x\ndeactivate B\nactivate C"                                        => [{49.496, 52.068, 31.706}, {82.47, 75.774, 18.0}],
    "activate B\nactivate C\nA -> B : x\nnote over B : n\ndeactivate B\ndeactivate C"         => [{52.35, 52.068, 23.706}, {85.324, 52.068, 69.412}],
  }.each do |body, want|
    it "draws the bars of #{body.inspect} as 1.2026.8 does (T170, the run)" do
      bars.call(abc + body).should eq(want)
    end
  end

  # T170, the edges (burl-ff's 432-source re-check, 2026-10-16). A detached
  # `destroy` between the pair draws its own row and parts it: 1.2026.8 draws
  # the first bar with no + 5 and the reopening's bar, as before. After
  # `B -> C`, the destroy is anchored, draws no row, and the rule holds. A
  # self-message of A, or a return whose message is not A's, does not meet
  # the reopening: 1.2026.8 draws no bar for it (burl-ff's 960-source
  # boundary re-check: 42 `A -> A : y`, 30 `B -> C ++` / `return r`, both
  # drawn right on ff7a1284 and refused on 8288ab0f).
  {
    "activate A\nB -> B : x\ndeactivate A\ndestroy C\nactivate A\ndeactivate A" => [{16.473, 52.068, 44.706}, {16.473, 114.774, 5.0}],
    "activate A\nB -> B : x\ndeactivate A\ndestroy C\nactivate A"               => [{16.473, 52.068, 44.706}, {16.473, 114.774, 10.0}],
    "activate A\nB -> C : x\ndeactivate A\ndestroy C\nactivate A\ndeactivate A" => [{16.473, 52.068, 36.706}],
    "activate A\nB -> B : x\ndeactivate A\nactivate A\nA -> A : y"              => [{16.473, 52.068, 49.706}],
    "activate A\nB -> B : x\ndeactivate A\nactivate A\nB -> C ++ : q\nreturn r" => [{16.473, 52.068, 49.706}, {99.496, 120.48, 31.706}],
  }.each do |body, want|
    it "draws the bars of #{body.inspect} as 1.2026.8 does (T170, a destroy between)" do
      bars.call(abc + body).should eq(want)
    end
  end

  # A reopening a later message meets before a `deactivate` or a `--` closes
  # it is drawn 18 tall by 1.2026.8 (`... activate A` / `A -> B : y`: 16.473,
  # 120.48, 18), unmeasured as a rule: refused by name.
  # So does a return that answers a self `++` of A (`A -> A ++ : s` /
  # `return r`: 1.2026.8 draws the reopening 31 tall), burl-ff's 216-source
  # attack on b924664c, 10 sources, each drawn wrong there.
  pp = "B -> A ++ : p\nB -> B : x\ndeactivate A\n"
  {"activate A\nB -> B : x\ndeactivate A\nactivate A\nA -> B : y",
   "activate A\nB -> B : x\ndeactivate A\nactivate A\nC -> A ++ : q\nreturn r",
   "activate A\nB -> B : x\ndeactivate A\nactivate A\nA -> A ++ : s\nreturn r",
   "activate A\nB -> B : x\ndeactivate A\nC++\nactivate A\nA -> A ++ : s\nreturn r",
   "activate A\nB -> C : x\ndeactivate A\nactivate A\nA -> A ++ : s\nreturn r",
   "activate A\nB -> C : x\ndeactivate A\nC++\nactivate A\nA -> A ++ : s\nreturn r",
   "activate A\nB -> C : x\ndeactivate A\ndestroy C\nactivate A\nA -> A ++ : s\nreturn r",
   pp + "activate A\nA -> A ++ : s\nreturn r",
   pp + "C++\nactivate A\nA -> A ++ : s\nreturn r",
   "B -> A ++ : p\nB -> C : x\ndeactivate A\nactivate A\nA -> A ++ : s\nreturn r",
   "B -> A ++ : p\nB -> C : x\ndeactivate A\nC++\nactivate A\nA -> A ++ : s\nreturn r",
   "B -> A ++ : p\nB -> C : x\ndeactivate A\ndestroy C\nactivate A\nA -> A ++ : s\nreturn r"}.each do |body|
    it "refuses #{body.inspect} by name (T170)" do
      expect_raises(PlantUML::Render::Refused, /a bar reopened straight after its deactivate, then met by a message/) { bars.call(abc + body) }
    end
  end

  # A return that closes the reopening itself, with nothing meeting the bar
  # first, leaves no reopened bar, as a `--` does; nor does a return whose
  # answer is no message (a return of a return). burl-ff's 216-source attack,
  # 10 sources ff7a1284 drew right and b924664c refused.
  {
    pp + "C++\nactivate A\nB -> C ++ : q\ndeactivate C\nreturn r"                                => [{16.473, 75.774, 57.706}, {103.468, 128.48, 73.412}, {108.468, 152.186, 13.0}],
    pp + "C++\nactivate A\nB -> C : q\nreturn r"                                                 => [{16.473, 75.774, 57.706}, {103.468, 128.48, 73.412}],
    pp + "C++\nactivate A\nB -> C ++ : q\nreturn r\nreturn r2"                                   => [{16.473, 75.774, 57.706}, {103.468, 128.48, 105.118}, {108.468, 152.186, 31.706}],
    pp + "activate A\nB -> C ++ : q\ndeactivate C\nreturn r"                                     => [{16.473, 75.774, 57.706}, {103.468, 152.186, 13.0}],
    pp + "activate A\nB -> C : q\nreturn r"                                                      => [{16.473, 75.774, 57.706}],
    pp + "activate A\nB -> C ++ : q\nreturn r\nreturn r2"                                        => [{16.473, 75.774, 57.706}, {103.468, 152.186, 31.706}],
    "B -> A ++ : p\nB -> C : x\ndeactivate A\ndestroy C\nactivate A\nB -> C : q\nreturn r"       => [{16.473, 75.774, 44.706}],
    "B -> A ++ : p\nB -> C : x\ndeactivate A\nactivate A\nB -> C ++ : q\ndeactivate C\nreturn r" => [{16.473, 75.774, 44.706}, {90.463, 139.186, 13.0}],
    "B -> A ++ : p\nB -> C : x\ndeactivate A\nactivate A\nB -> C : q\nreturn r"                  => [{16.473, 75.774, 44.706}],
    "B -> A ++ : p\nB -> C : x\ndeactivate A\nactivate A\nB -> C ++ : q\nreturn r\nreturn r2"    => [{16.473, 75.774, 44.706}, {90.463, 139.186, 31.706}],
  }.each do |body, want|
    it "draws the bars of #{body.inspect} as 1.2026.8 does (T170, a return)" do
      bars.call(abc + body).should eq(want)
    end
  end
end
