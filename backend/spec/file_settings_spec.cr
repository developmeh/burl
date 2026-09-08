require "./spec_helper"

# Portable per-file settings (ADR-0040, ticket #49, slice 1).
#
# What this suite will hold still is the part that is a *decision*
# rather than a table -- ADR-0040 §1 through §7 -- and every example
# below names the section it holds. They are `pending` rather than
# written because the class they drive does not exist until `#to_v18`
# creates the table it owns, and the migration is gated separately
# from this file: a spec that compiled against a table nobody has
# reviewed would be the migration being written by the back door.
#
# The examples are here now, and not in a comment on the ticket, for
# #205's reason: a spec with no examples is invisible to
# `checks.burl-backend-spec`, and a list of intended assertions that
# lives outside the suite is the list that never gets written. Each
# `pending` prints, so "registered but never written" is visible in
# every run rather than only to whoever reads this file.
describe Burl::FileSettings do
  # §4 -- the chain, and the opt-in that keeps today's behaviour for
  # every key nobody pinned.
  pending "answers nil for a key nobody pinned, so the caller falls back one step"
  pending "pins a key for this file, and says whether the row changed"
  pending "unpins with a DELETE, and the key falls back to the per-user value"
  pending "refuses a key outside PORTABLE_KEYS, so an observed value cannot be pinned"
  pending "preserves a key it does not know through a read and a rewrite"

  # §3 -- what is hashed and what is evidence.
  pending "moves the live root when a pin is written, and not when the same value is written again"
  pending "hashes key and value only: two files whose pins agree have equal settings objects whatever their updated_at and device"
  pending "stamps updated_at and this device on every write, as the evidence LWW will read"

  # §5 -- a field of the root, not a child.
  pending "a file with no pins carries an empty settings field and no settings object"
  pending "root_children still returns note hashes only when a settings object is present"
  pending "the settings object is reachable from the live root through object_edges, so gc! keeps it"
  pending "Merkle#consistent? is false when file_settings changes behind Merkle's back"

  # §6 -- the drain, per key.
  pending "a drain carries a pin theirs added and mine never touched"
  pending "a drain keeps a pin mine changed and theirs never touched"
  pending "a drain unpins a key theirs unpinned, with no tombstone row anywhere"
  pending "both sides pinning the same key to the same value is not a conflict and consults no timestamp"
  pending "both sides pinning the same key to different values takes the later updated_at, and the greater device on a tie"
  pending "a settings-only difference between two copies is not nothing_to_do"
  pending "a drain queues no merge_conflicts row for a settings difference"
  pending "Import.report counts the pins a drain would carry, and report and apply! agree"

  # §7 -- revert.
  pending "revert! restores the target root's pins so consistent? holds after a checkout"

  # §8 -- the migration, and the claim it corrects.
  pending "to_v18 on a v17 file creates file_settings, admits 'settings' in objects.kind, and rehashes to a burl-tree-v2 root"
  pending "a file whose live root is burl-tree-v1 is rebuilt on open even though its first note carries the current note tag"
end
