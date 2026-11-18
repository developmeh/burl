require "./spec_helper"

describe RaylibCompose::ActionTable do
  it "dispatches a registered verb by name" do
    table = RaylibCompose::ActionTable.new
    ran = [] of String
    table.register("open", -> { ran << "open"; nil })
    table["open"].call
    table["open"]?.try &.call
    ran.should eq ["open", "open"]
  end

  it "refuses a second registration under a name already taken" do
    table = RaylibCompose::ActionTable.new
    table.register("open", -> { nil })
    expect_raises(RaylibCompose::ActionTable::DuplicateAction, /"open" is registered twice/) do
      table.register("open", -> { nil })
    end
  end

  it "refuses a duplicate arriving through merge! or []= too" do
    table = RaylibCompose::ActionTable.new
    table.merge!({"a" => -> { nil }})
    expect_raises(RaylibCompose::ActionTable::DuplicateAction) { table.merge!({"a" => -> { nil }}) }
    expect_raises(RaylibCompose::ActionTable::DuplicateAction) { table["a"] = -> { nil } }
  end

  it "names an unknown verb, as a KeyError a Hash caller already rescues" do
    table = RaylibCompose::ActionTable.new
    expect_raises(RaylibCompose::ActionTable::UnknownAction, /"nope"/) { table["nope"] }
    expect_raises(KeyError) { table["nope"] }
    table["nope"]?.should be_nil
  end

  # The point of the observer: whichever way a verb is reached, the same
  # entry runs and is seen, once per dispatch, before the verb.
  it "passes every dispatch through the observer, by [] and []? alike, before the verb runs" do
    table = RaylibCompose::ActionTable.new
    log = [] of String
    table.register("find", -> { log << "ran find"; nil })
    table.observe { |name| log << "dispatch #{name}" }
    table["find"].call
    table["find"]?.try &.call
    log.should eq ["dispatch find", "ran find", "dispatch find", "ran find"]
  end

  # The observer is read at dispatch, so either order works: this one is
  # set BEFORE the verb is registered, the example above sets it after.
  it "passes dispatches to an observer set before the verbs were registered" do
    table = RaylibCompose::ActionTable.new
    log = [] of String
    table.observe { |name| log << "dispatch #{name}" }
    table.register("find", -> { log << "ran find"; nil })
    table["find"].call
    log.should eq ["dispatch find", "ran find"]
  end

  # BUG ACTIONLOG (plan 285, 2026-11-18): a second `observe` used to
  # replace the first in silence, which is how burl's action log died on
  # 2026-11-05. Now it raises, and the first observer keeps seeing every
  # dispatch.
  it "refuses a second observer, and the first keeps observing" do
    table = RaylibCompose::ActionTable.new
    log = [] of String
    table.observe { |name| log << "first #{name}" }
    expect_raises(RaylibCompose::ActionTable::ObserverAlreadySet, /compose/) do
      table.observe { |name| log << "second #{name}" }
    end
    table.register("find", -> { nil })
    table["find"].call
    log.should eq ["first find"]
  end

  it "counts and lists what it holds" do
    table = RaylibCompose::ActionTable.new
    table.merge!({"a" => -> { nil }, "b" => -> { nil }})
    table.size.should eq 2
    names = [] of String
    table.each_key { |n| names << n }
    names.sort.should eq ["a", "b"]
    table.has_key?("a").should be_true
  end

  # The guard (plan 285, rescue per action): every dispatch runs through
  # it, in place of the verb, so one rescue covers every way a verb is
  # reached. Read at dispatch, like the observer.
  it "hands every dispatch to the guard, which decides whether the verb runs" do
    table = RaylibCompose::ActionTable.new
    log = [] of String
    table.register("find", -> { log << "ran find"; nil })
    table.register("quit", -> { log << "ran quit"; nil })
    table.guard do |name, verb|
      log << "guard #{name}"
      verb.call unless name == "quit"
    end
    table["find"].call
    table["quit"]?.try &.call
    log.should eq ["guard find", "ran find", "guard quit"]
  end

  it "lets the guard rescue what the verb raises" do
    table = RaylibCompose::ActionTable.new
    rescued = [] of String
    table.guard do |name, verb|
      begin
        verb.call
      rescue ex
        rescued << "#{name}: #{ex.message}"
      end
    end
    table.register("boom", -> { raise "kaboom"; nil })
    table["boom"].call
    rescued.should eq ["boom: kaboom"]
  end
end
