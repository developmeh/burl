module Burl
  module UI
    # Where the nav tree puts the selection when another writer deletes the
    # note it was on (plan 285 BUG TREEJUMP, REVIEW note 1505; Paul,
    # 2026-11-18: *"The nearest surviving note (next sibling, else previous,
    # else the parent), told in the footer, scrolled to only if it was on
    # screen"*).
    #
    # Before this the tree left the selection on the same row NUMBER, which
    # after a delete is the note that used to be after it, with no word: the
    # open note changed to a stranger. A pure function of the rows, so a spec
    # drives it with no window.
    module TreeKeepPlace
      # `before` is every note the tree held, `fresh` every note it holds
      # now, `gone_id` the selected note that is not in `fresh`. Siblings are
      # read from `fresh`, so a note another writer added beside it counts.
      # The id of the note to select, or nil when none of its siblings or
      # its parent survived.
      def self.nearest_survivor(before : Array(T), fresh : Array(T), gone_id : Int64) : Int64? forall T
        gone = before.find { |note| note.id == gone_id } || return nil
        siblings = fresh.select { |note| note.parent_id == gone.parent_id }
        siblings.sort_by!(&.sort_key)
        if following = siblings.find { |note| note.sort_key > gone.sort_key }
          return following.id
        end
        if preceding = siblings.reverse.find { |note| note.sort_key < gone.sort_key }
          return preceding.id
        end
        parent_id = gone.parent_id
        parent_id if parent_id && fresh.any? { |note| note.id == parent_id }
      end

      # The same rule, answered with the note itself rather than its id, for
      # a caller that wants to select it and name it (REVIEW note 1505 for
      # the tree after another writer's delete; plan 1503's N3, a merge
      # preview applied over a note that no longer exists). `gone_id` must be
      # in `before` and absent from `fresh`; nil when nothing near it survived.
      def self.nearest_surviving_note(before : Array(T), fresh : Array(T), gone_id : Int64) : T? forall T
        id = nearest_survivor(before, fresh, gone_id) || return nil
        fresh.find { |note| note.id == id }
      end
    end
  end
end
