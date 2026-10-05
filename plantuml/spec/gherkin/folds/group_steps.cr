require "../steps"

# Step definitions for the group and note folds' lines of
# `../../../features/README.md`'s *Then, for the renderer*, run against
# `PlantUML::GroupFold` after `When it is laid out`.
#
# Numbering is the README's, as in `steps.cr`: `element <n>` counts
# every element and `message <n>` counts `Message` elements only, both
# 1-based.
module FeatureSteps
  # A number slot. Each pattern takes the whole slot, as README.md
  # writes it (`<n>` is `.*`), so a typo in one fails here, naming it,
  # rather than missing the pattern and reading as "no definition yet".
  def self.group_fold_int(m : Regex::MatchData, i : Int32) : Int32
    text = m[i]
    return text.to_i if text.matches?(/\A\d+\z/)
    raise Failure.new("#{text.inspect} is not a number, in `#{m[0]}`")
  end

  def self.group_fold(w : World) : PlantUML::GroupFold::Result
    PlantUML::GroupFold.group_fold(w.diagram!.elements)
  end

  def self.group_fold_group(w : World, fold, n : Int32) : PlantUML::GroupFold::Group
    element(w, n, PlantUML::GroupStart)
    fold.group_at?(n - 1).not_nil!
  end

  # The 1-based message numbers of the messages a group encloses.
  def self.group_fold_messages(w : World, group) : Array(Int32)
    ordinals = [] of Int32
    count = 0
    w.diagram!.elements.each_with_index do |el, i|
      next unless el.is_a?(PlantUML::Message)
      count += 1
      ordinals << count if group.encloses?(i)
    end
    ordinals
  end

  renderer_step(/\Athe group at element (.*) encloses messages (.*) to (.*)\z/) do |w, m|
    group = group_fold_group(w, group_fold(w), group_fold_int(m, 1))
    eq("messages the group at element #{m[1]} encloses",
      group_fold_messages(w, group), (group_fold_int(m, 2)..group_fold_int(m, 3)).to_a)
  end

  renderer_step(/\Athe group at element (.*) is nested in the group at element (.*)\z/) do |w, m|
    fold = group_fold(w)
    inner = group_fold_group(w, fold, group_fold_int(m, 1))
    outer = group_fold_group(w, fold, group_fold_int(m, 2))
    next if inner.nested_in?(outer)
    raise Failure.new("the group at element #{m[1]} is at depth #{inner.depth}, " +
                      "its parent starts at element #{inner.parent.try(&.start_index.+(1)).inspect}")
  end

  renderer_step(/\Athe group at element (.*) is not closed\z/) do |w, m|
    group = group_fold_group(w, group_fold(w), group_fold_int(m, 1))
    next unless group.closed?
    raise Failure.new("the group at element #{m[1]} is closed at element #{group.end_index.not_nil! + 1}")
  end

  renderer_step(/\Athe else at element (.*) belongs to the group at element (.*)\z/) do |w, m|
    element(w, group_fold_int(m, 1), PlantUML::GroupElse)
    fold = group_fold(w)
    group = group_fold_group(w, fold, group_fold_int(m, 2))
    owner = fold.else_owner[group_fold_int(m, 1) - 1]?
    next if owner.same?(group)
    raise Failure.new("the else at element #{m[1]} belongs to the group at element " +
                      "#{owner.try(&.start_index.+(1)).inspect}")
  end

  renderer_step(/\Athe note at element (.*) is attached to element (.*)\z/) do |w, m|
    element(w, group_fold_int(m, 1), PlantUML::Note)
    fold = group_fold(w)
    unless fold.note_anchor.has_key?(group_fold_int(m, 1) - 1)
      raise Failure.new("the note at element #{m[1]} is not an arrow note (#{listing(w.diagram!)})")
    end
    anchor = fold.note_anchor[group_fold_int(m, 1) - 1]
    eq("the element the note at element #{m[1]} is attached to", anchor.try(&.+(1)), group_fold_int(m, 2))
  end

  renderer_step(/\Athe note at element (.*) is attached to nothing\z/) do |w, m|
    element(w, group_fold_int(m, 1), PlantUML::Note)
    fold = group_fold(w)
    unless fold.note_anchor.has_key?(group_fold_int(m, 1) - 1)
      raise Failure.new("the note at element #{m[1]} is not an arrow note (#{listing(w.diagram!)})")
    end
    anchor = fold.note_anchor[group_fold_int(m, 1) - 1]
    eq("the element the note at element #{m[1]} is attached to", anchor.try(&.+(1)), nil)
  end

  renderer_step(/\Athe note at element (.*) spans columns "(.*)" to "(.*)"\z/) do |w, m|
    note = element(w, group_fold_int(m, 1), PlantUML::Note)
    eq("the columns the note at element #{m[1]} spans",
      PlantUML::GroupFold.note_columns(w.diagram!, note), {m[2], m[3]})
  end
end
