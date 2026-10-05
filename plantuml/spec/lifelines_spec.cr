require "./spec_helper"

# Area 04 (formal-spec/04-lifelines-and-activation.md): one example per
# row of its *Where burl differs* table that was fixed. Each asserts the
# oracle's answer (PlantUML 1.2026.3), and names the row (B<n>) and the
# transcript (T<n>) it came from.

private def parse(source : String)
  PlantUML.parse(source)
end

private def lifelines(d)
  d.elements.compact_map(&.as?(PlantUML::Lifeline))
end

private def ids(d)
  d.participants.map(&.id)
end

describe "lifelines and activation (04)" do
  describe "lifeline commands (G1)" do
    it "reads a second colour on activate as the bar's border, not as part of the target (B4, T17)" do
      d = parse("A -> B: one\nB -> B: self\nactivate B #DarkSalmon #blue")
      l = lifelines(d).last
      {l.action, l.target, l.color, l.line_color}.should eq(
        {PlantUML::Lifeline::Action::Activate, "B", "#DarkSalmon", "#blue"})
      ids(d).should eq ["A", "B"]
      d.renderable?.should be_true
    end

    it "reads a colour touching the name, and the keyword in any case (B5, T40)" do
      d = parse("A -> B : one\nACTIVATE B#red\nB -> A : two\nDEACTIVATE \"B\"")
      l = lifelines(d)
      {l[0].action, l[0].target, l[0].color}.should eq(
        {PlantUML::Lifeline::Action::Activate, "B", "#red"})
      {l[1].action, l[1].target}.should eq({PlantUML::Lifeline::Action::Deactivate, "B"})
      ids(d).should eq ["A", "B"]
      d.renderable?.should be_true
    end

    it "refuses a hyphen in an unquoted lifeline target (B9, T53)" do
      d = parse("A -> B : x\nactivate B-C")
      d.renderable?.should be_false
      u = d.elements[1].as(PlantUML::Unsupported)
      {u.line_number, u.construct, u.reason}.should eq(
        {2, "activate", PlantUML::Unsupported::Reason::OutOfScope})
      ids(d).should eq ["A", "B"]
    end

    it "refuses a colour that is not #word (G3)" do
      d = parse("A -> B : x\nactivate B #red/blue")
      d.elements[1].as(PlantUML::Unsupported).construct.should eq "activate"
      ids(d).should eq ["A", "B"]
    end
  end

  describe "create (G1, G10)" do
    it "reads create participant C as a declaration of C that also creates it (B8, T21)" do
      d = parse("A -> B: one\ncreate participant C\nB -> C: new")
      l = d.elements[1].as(PlantUML::Lifeline)
      {l.action, l.target}.should eq({PlantUML::Lifeline::Action::Create, "C"})
      l.declaration.not_nil!.declared?.should be_true
      ids(d).should eq ["A", "B", "C"]
      d.participant?("C").not_nil!.declared?.should be_true
      d.renderable?.should be_true
    end

    it "reads create with a kind and an alias as that declaration (G10)" do
      d = parse("A -> B: one\ncreate actor \"Long name\" as C\nB -> C: new")
      l = d.elements[1].as(PlantUML::Lifeline)
      {l.action, l.target}.should eq({PlantUML::Lifeline::Action::Create, "C"})
      c = d.participant?("C").not_nil!
      {c.kind, c.name}.should eq({PlantUML::ParticipantKind::Actor, "Long name"})
      d.renderable?.should be_true
    end

    it "reads create C with a bare name as the lifeline command, undeclared (G10)" do
      d = parse("A -> B: one\ncreate C\nB -> C: new")
      l = d.elements[1].as(PlantUML::Lifeline)
      {l.action, l.target, l.declaration}.should eq({PlantUML::Lifeline::Action::Create, "C", nil})
      d.participant?("C").not_nil!.declared?.should be_false
    end

    it "reads the declaration form of create on an existing participant as a re-declaration that creates nothing (G10; 02 D12)" do
      d = parse("A -> B : x\ncreate B <<S>>\nA -> C : y")
      d.elements[1].should be_a PlantUML::ParticipantDecl
      d.renderable?.should be_true
    end

    it "refuses two spaces between create and the kind, as a syntax error (G10)" do
      d = parse("A -> B : x\ncreate  actor C\nB -> C : y")
      d.elements[1].as(PlantUML::Unsupported).construct.should eq "create"
      ids(d).should eq ["A", "B", "C"]
    end
  end

  describe "return (G6)" do
    it "reads a colour straight after return as the arrow's, not the label's (B6, T36)" do
      d = parse("A -> B ++ : call\nreturn #red failed")
      r = d.elements[1].as(PlantUML::Return)
      {r.color, r.label, r.parallel?}.should eq({"#red", "failed", false})
    end

    it "reads a lone #word after return as the label, because the colour needs a space after it (G6)" do
      d = parse("A -> B ++ : call\nreturn #red")
      r = d.elements[1].as(PlantUML::Return)
      {r.color, r.label}.should eq({nil, "#red"})
    end

    it "reads & return as a parallel return (B7, T37)" do
      d = parse("A -> B ++ : call\nA -> C ++ : call2\nreturn c-back\n& return b-back")
      r = d.elements[3].as(PlantUML::Return)
      {r.parallel?, r.label}.should eq({true, "b-back"})
      d.elements[2].as(PlantUML::Return).parallel?.should be_false
      d.renderable?.should be_true
    end
  end

  describe "the forms with no participant-naming keyword" do
    it "reads autoactivate on and off as mode switches (B1, T14)" do
      d = parse("autoactivate on\nA -> B: call\nreturn inner\nautoactivate off\nA -> B: plain")
      d.elements[0].as(PlantUML::Autoactivate).on?.should be_true
      d.elements[3].as(PlantUML::Autoactivate).on?.should be_false
      d.renderable?.should be_true
    end

    it "refuses autoactivate with no on or off, as a syntax error" do
      d = parse("A -> B: call\nautoactivate\nA -> B: y")
      d.elements[1].as(PlantUML::Unsupported).reason.should eq PlantUML::Unsupported::Reason::OutOfScope
    end

    it "reads a standalone B++ and B-- as activate B and deactivate B (B2, T15)" do
      d = parse("A -> B: call\nB++\nB -> C: two\nB-- #red")
      l = lifelines(d)
      {l[0].action, l[0].target}.should eq({PlantUML::Lifeline::Action::Activate, "B"})
      {l[1].action, l[1].target, l[1].color}.should eq(
        {PlantUML::Lifeline::Action::Deactivate, "B", "#red"})
      ids(d).should eq ["A", "B", "C"]
      d.renderable?.should be_true
    end

    it "reads a bare deactivate as its own element (B3, T16)" do
      d = parse("A -> B ++ : call\nB -> C ++ : two\ndeactivate\ndeactivate")
      d.elements[2].should be_a PlantUML::BareDeactivate
      d.elements[3].should be_a PlantUML::BareDeactivate
      d.renderable?.should be_true
    end
  end

  # B12: every refusal in the spec's *What is refused*, read by the
  # parser's own pass over the activation fold's refusal conditions.
  describe "the oracle's refusals (B12)" do
    it "refuses a return with nothing to return to (T7)" do
      d = parse("participant A\nreturn")
      u = d.elements[1].as(PlantUML::Unsupported)
      {u.line_number, u.construct}.should eq({2, "return"})
      u.detail.not_nil!.should contain "Nowhere to return to."
      d.renderable?.should be_false
    end

    it "refuses a return whose previous anchor is a group end (T49)" do
      d = parse("alt x\n  A -> B : in\nend\nreturn")
      d.elements[3].as(PlantUML::Unsupported).construct.should eq "return"
    end

    it "refuses a return whose previous anchor is a found message (T50)" do
      d = parse("[-> A : found\nreturn")
      d.elements[1].as(PlantUML::Unsupported).construct.should eq "return"
    end

    it "refuses deactivate and destroy before any message of a participant never activated (T8)" do
      parse("participant A\ndeactivate A").elements[1].as(PlantUML::Unsupported).construct.should eq "deactivate"
      parse("participant A\ndestroy A").elements[1].as(PlantUML::Unsupported).construct.should eq "destroy"
    end

    it "accepts deactivate before any message of a participant activated there (T43)" do
      parse("activate A #gold\nactivate A\nA -> B : first\ndeactivate A\ndeactivate A").renderable?.should be_true
      parse("activate A\ndeactivate A\nA -> B : x").renderable?.should be_true
    end

    it "accepts deactivate of an inactive participant after a message (T4)" do
      parse("A -> B: hello\ndeactivate B").renderable?.should be_true
    end

    it "accepts deactivate of a participant never activated straight after a group end (T60)" do
      parse("participant A\nparticipant B\nalt x\nend\ndeactivate A").renderable?.should be_true
    end

    # Row B13 of 04's *Where burl differs*: a divider is an anchor at
    # 87fe16c, so nothing refuses this; 1.2026.3 exits 200 with
    # "You cannot deactivate here".
    it "follows 87fe16c, not the 1.2026.3 oracle, on a deactivate straight after a divider with no message before it (T60)" do
      parse("participant A\nparticipant B\n== d ==\ndeactivate A").renderable?.should be_true
    end

    it "refuses a bare deactivate with nothing on the stack (T54)" do
      d = parse("A -> B : one\ndeactivate")
      u = d.elements[1].as(PlantUML::Unsupported)
      {u.construct, u.detail.not_nil!.includes?("Nothing to deactivate.")}.should eq({"deactivate", true})
    end

    it "refuses a lifeline command straight after a delay (T30)" do
      d = parse("A -> B: one\n...\nactivate B")
      u = d.elements[2].as(PlantUML::Unsupported)
      {u.construct, u.detail.not_nil!.includes?("just after a ...")}.should eq({"activate", true})
      parse("A -> B: one\n...\ncreate C\nB -> C: y").elements[2].as(PlantUML::Unsupported).construct.should eq "create"
      parse("A -> B: one\n... later ...\nB++\nA -> B: y").elements[2].should be_a PlantUML::Unsupported
    end

    it "accepts ** straight after a delay, and a lifeline command once a message follows it" do
      parse("A -> B: one\n...\nA -> C ** : y").renderable?.should be_true
      parse("A -> B: one\n...\nA -> B: two\nactivate B").renderable?.should be_true
    end

    it "refuses activate after a deactivate of the same participant on the same message (T29)" do
      d = parse("A -> B ++ : one\ndeactivate B\nactivate B")
      u = d.elements[2].as(PlantUML::Unsupported)
      {u.construct, u.detail.not_nil!.includes?("already done on B")}.should eq({"activate", true})
    end

    it "refuses activate after a destroy, or after a -- on its sender, on the same message" do
      parse("A -> B !! : x\nactivate B\nA -> B : y").elements[1].should be_a PlantUML::Unsupported
      parse("A -> B -- : x\nactivate A\nA -> B : y").elements[1].should be_a PlantUML::Unsupported
    end

    it "follows 1.2026.8, not 1.2026.3, on an activate after a detached deactivate or destroy (T63)" do
      # r4-r6: the participant is not in the last message, so the event is
      # detached (87fe16c, 1.2026.8) and nothing is done twice; 1.2026.3
      # refuses them, which the text art does itself (04 B15).
      parse("X1 ->x X1 : z\nBo -> X1 : z\nBo ->x Bo ++--\nBo ->x Dave : x\ndeactivate Cat\nactivate Cat\nCat --> Cat : ok").renderable?.should be_true
      parse("A -> A : ok\nA --> X1 !!\nX1 --> X1 ++ : a longer label here\nactivate Cat\nX1 --> Cat : do it\ndeactivate A\nactivate A").renderable?.should be_true
      parse("Bo ->x Q : a longer label here\nBo <- Q --++ : z\nactivate X1\ndestroy X1\nactivate X1\nQ ->x Q !! : a longer label here\nX1 <- Q ++\nX1 --> Q : a longer label here\nnote right : n").renderable?.should be_true
      # r1, r2: the participant is in it, and both versions refuse.
      parse("A -> B ++ : m\ndeactivate B\nactivate B").renderable?.should be_false
      parse("A -> B : m\ndestroy B\nactivate B").renderable?.should be_false
    end

    it "refuses activate straight after a return that deactivated the same participant (T56)" do
      d = parse("A -> B ++ : call\nreturn done\nactivate B")
      d.elements[2].as(PlantUML::Unsupported).construct.should eq "activate"
    end

    it "refuses a message after create that is not to the created participant (T19)" do
      d = parse("A -> B: one\ncreate C\nA -> B: not to C")
      u = d.elements[2].as(PlantUML::Unsupported)
      {u.line_number, u.construct}.should eq({3, "create"})
      u.detail.not_nil!.should contain %(you have to send a message to "C")
    end

    it "accepts the create forms that are answered by a message to the created participant (T18, T20, T21)" do
      parse("A -> B: one\ncreate C\nB -> C: new\nC -> A: hi").renderable?.should be_true
      parse("A -> B: one\nB -> C ** : new\nC -> A: hi").renderable?.should be_true
      parse("A -> B: one\ncreate participant C\nB -> C: new").renderable?.should be_true
    end

    it "accepts every shape the spec says is not an error (T3, T5, T10, T12, T13, T31-T34, T38, T41, T52)" do
      [
        "A -> B ++ : call\nB -> C ++ : nested\nreturn inner\nreturn outer",
        "A -> B: hello\nreturn",
        "A -> B ++ : one\nB -> C ++ : two\ndeactivate B\nreturn which",
        "autoactivate on\nA -> B: call\nB -> C: nested\nC --> B: done\nB --> A: back",
        "A -> B ++ : call\nalt ok\n  B -> C ++ : inner\n  return fine\nelse bad\n  B -> C : other\nend\nreturn done",
        "A -> B : call\nalt ok\n  B -> C : inner\nend\nactivate B\nB -> A : later\ndeactivate B",
        "A -> B ++ : call\nC -> D : unrelated\ndeactivate B\nreturn which",
        "A -> B ++ : call\nreturn one\nreturn two\nreturn three",
        "[-> A ++ : found\nA -> B ++ : call\nreturn inner\nreturn outer",
        "autoactivate on\nA -> B : sync\nB ->> C : async\nC ->x D : lost\nC -\\ D : half\nB -> B : self\nA -> E -- : explicit",
        "autoactivate on\nA -> B : call\nB --> A : back\nreturn extra",
        "A -> B ++ : call\nB -> A -- : answer",
        "A -> A : x\nA -> A --++ : y",
        "A -> B ++ : x\nB -> C : y\ndeactivate B\nreturn z",
      ].each do |source|
        d = parse(source)
        {source, d.unsupported.map(&.message)}.should eq({source, [] of String})
      end
    end

    # Open question 1 of the spec: 87fe16c detaches a deactivate whose
    # anchor does not name its participant, so it pops nothing and the
    # return finds B's entry. The 1.2026.3 oracle pops, and refuses.
    it "follows 87fe16c, not the 1.2026.3 oracle, on a deactivate straight after end (T55)" do
      parse("A -> B ++ : one\nalt x\nA -> C : two\nend\ndeactivate B\nreturn r").renderable?.should be_true
    end
  end
end
