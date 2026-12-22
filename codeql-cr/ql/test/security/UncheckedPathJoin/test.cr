# Controls for security/UncheckedPathJoin.ql. Every join in `flagged` must
# be a row of UncheckedPathJoin.expected, and none in `tested` or
# `passed_over` may be. `missed` holds what the query is known not to see.

def flagged(root : String, name : String, user)
  # A local value after the base directory.
  File.join(root, name)
  Path.new(root, name)
  Path[root, name]
  # The result of a call.
  File.join(root, "notes", user.handle)
  # Pasted into a part.
  File.join(root, "#{name}.txt")
  # A path written as one string, handed to File.
  File.read("#{root}/#{name}")
end

def tested(root : String, name : String)
  raise ArgumentError.new("not a file name") if name.includes?("/")
  File.join(root, name)
end

def passed_over(root : String, name : String)
  # Nothing but the base and text written in the source.
  File.join(root, "notes.txt")
  # A bare basename can still be "..": a row, unlike the rest here.
  File.join(root, File.basename(name))
  # A constant and an instance variable.
  File.join(root, NOTES_DIR)
  File.join(root, @sub)
  # The value is the first part: the base directory.
  File.join(name, "notes.txt")
  # A pasted string with no `/` in it: the value names part of a file.
  File.read("#{root}.bak")
  File.read("notes-#{name}.bak")
  # The text to write, which is not a path.
  File.write(root, "#{root}/#{name}")
end

def missed(root : String, name : String, other : String)
  # The test is of another kind, and still counts.
  return if name.includes?("draft")
  File.join(root, name)
end

def missed_again(root : String, name : String)
  # Joined by Array#join, and with `/` on a Path: read since fix step 3a, and never used, so table rows and no alert.
  [root, name].join("/")
  Path[root] / name
end

def joined_and_used(root : String, name : String)
  # The joined path is read later: the alert query reports it.
  path = File.join(root, name)
  File.read(path)
  # Opened where it is joined.
  File.open(File.join(root, name), "w") { |f| f << "x" }
end

def joined_not_used(root : String, name : String)
  # Built and handed on, never opened here: no alert.
  path = File.join(root, name)
  log(path)
  Path.new(root, name).to_s
end

def digest_names(root : String, identity : String)
  # A hex digest, and a local assigned only a slice of one: no alert.
  File.read(File.join(root, Digest::SHA256.hexdigest(identity)))
  key = Digest::SHA256.hexdigest(identity)[0, 32]
  File.read(File.join(root, "#{key}.sock"))
  # A local assigned a digest and then something else: still an alert.
  other = Digest::SHA256.hexdigest(identity)
  other = identity
  File.read(File.join(root, other))
end

def basenames(root : String, name : String)
  # A basename between literal text on both sides cannot be "..", "." or
  # empty: no alert.
  File.read(File.join(root, ".#{File.basename(name)}.lock"))
  # A bare basename joined can be "..": an alert.
  File.read(File.join(root, File.basename(name)))
end

def temp_names(root : String, prefix : String)
  # The process id and random text from Random::Secure hold no "/" and
  # cannot be "..": no alert.
  File.write(File.join(root, "x-#{Process.pid}-#{Random::Secure.hex(6)}.tmp"), "")
  File.write(File.join(root, "y-#{Random::Secure.urlsafe_base64(9)}"), "")
  # Base64 can hold "/": an alert.
  File.write(File.join(root, "z-#{Random::Secure.base64(9)}"), "")
  # A value beside them is still an alert of its own.
  File.write(File.join(root, "#{prefix}-#{Process.pid}"), "")
end

def numbered(root : String, pid : Int64, name : String)
  # A number parameter, a counter given only numbers, and a local given
  # only literal text: no alert.
  File.read(File.join(root, pid.to_s, "stat"))
  n = 2
  n += 1
  File.read(File.join(root, "notes-#{n}.md"))
  sub = "notes"
  File.read(File.join(root, sub))
  # to_s of a value that is not a number, and a local also given a
  # parameter: alerts.
  File.read(File.join(root, name.to_s))
  other = "notes"
  other = name
  File.read(File.join(root, other))
end

def digest_name(name : String) : String
  Digest::SHA256.hexdigest(name)[0, 32]
end

def digest_or_name(name : String) : String
  return name if name.size < 4
  Digest::SHA256.hexdigest(name)
end

def climb_free(root : String, name : String)
  # A method of this file that gives back only a hex digest, a name with
  # everything but letters, digits, "_" and "-" replaced, and names from
  # a directory listing: no alert.
  File.read(File.join(root, "#{digest_name(name)}.key"))
  File.read(File.join(root, "#{name.gsub(/[^A-Za-z0-9_-]/, "_")}.burl"))
  Dir.each_child(root) { |entry| File.delete(File.join(root, entry)) }
  Dir.children(root).sort!.each { |entry| File.read(File.join(root, entry)) }
  # A method that can give back its parameter, a class that keeps "."
  # or "/", a replacement with a ".", a listing whose name is changed,
  # and Dir.entries, which gives "." and "..": alerts.
  File.read(File.join(root, digest_or_name(name)))
  File.read(File.join(root, name.gsub(/[^\w.]/, "_")))
  File.read(File.join(root, name.gsub(/[^a-z]/, ".")))
  Dir.each_child(root) { |entry| entry = name; File.delete(File.join(root, entry)) }
  Dir.entries(root).each { |entry| File.delete(File.join(root, entry)) }
end

def fixed_hash(root : String, name : String)
  # The key and the value of a block over a literal hash of fixed text:
  # no alert.
  {"XDG_CONFIG_HOME" => "config", "XDG_CACHE_HOME" => "cache"}.each do |var, sub|
    Dir.mkdir_p(File.join(root, sub))
    File.read(File.join(root, var))
  end
  # A value that is not fixed, a key that is not fixed, and a value
  # given another value in the block: alerts.
  {"config" => name}.each { |key, value| File.read(File.join(root, value)) }
  {name => "config"}.each { |key, value| File.read(File.join(root, key)) }
  {"config" => "config"}.each { |key, value| value = name; File.read(File.join(root, value)) }
end

def filtered_listing(root : String)
  # A name from Dir.children kept by select or reject, then sorted, and
  # given to compact_map or each: no alert. The filters' own parameters
  # have other names, so no test of the joined name is what passes it.
  Dir.children(root).select(&.ends_with?(".json")).compact_map { |kept| File.read(File.join(root, kept)) }
  Dir.children(root).reject { |hidden| hidden.starts_with?(".") }.sort.each { |listed| File.delete(File.join(root, listed)) }
end

def changed_listing(root : String, name : String)
  # A listing changed by map before the block, Dir.entries filtered, and
  # a name given another value in the block: alerts.
  Dir.children(root).map { |child| "#{child}/.." }.each { |climbs| File.read(File.join(root, climbs)) }
  Dir.entries(root).select(&.ends_with?(".json")).compact_map { |dotted| File.read(File.join(root, dotted)) }
  Dir.children(root).select(&.ends_with?(".json")).compact_map { |given| given = name; File.read(File.join(root, given)) }
end

class Contained
  def export(directory : String, name : String, root_from_outside : String)
    root = File.expand_path(directory)
    # Passed straight to a check that the expanded path stays under root,
    # and the root is not the empty string: no alert.
    File.write(inside!(root, File.join(directory, name)), "x")
    File.write(refused_if!(root, File.join(directory, name)), "x")
    # A root from outside is passed over too: a root that is empty when
    # the program runs is not seen.
    File.write(inside!(root_from_outside, File.join(directory, name)), "x")
    # 1. A check on the root with no "/" after it: an alert.
    File.write(no_slash!(root, File.join(directory, name)), "x")
    # 2. A check on the path before it is expanded: an alert.
    File.write(before_expand!(root, File.join(directory, name)), "x")
    # 3. A wrapper that warns and does not raise: an alert.
    File.write(warns!(root, File.join(directory, name)), "x")
    # 4. A wrapper that gives back the path it was given: an alert.
    File.write(gives_input!(root, File.join(directory, name)), "x")
    # 5. The join used directly as well: an alert for the direct use.
    File.write(File.join(directory, name), "x")
    # 6. A root left to its default, the empty string: an alert.
    File.write(defaulted!(File.join(directory, name)), "x")
    # 7. A root followed by text other than exactly "/": an alert.
    File.write(other_tail!(root, File.join(directory, name)), "x")
  end

  private def inside!(root : String, path : String) : String
    full = File.expand_path(path)
    raise ArgumentError.new("outside") unless full.starts_with?("#{root}/")
    full
  end

  private def refused_if!(root : String, path : String) : String
    full = File.expand_path(path)
    if !full.starts_with?("#{root}/")
      raise ArgumentError.new("outside")
    end
    full
  end

  private def no_slash!(root : String, path : String) : String
    full = File.expand_path(path)
    raise ArgumentError.new("outside") unless full.starts_with?(root)
    full
  end

  private def before_expand!(root : String, path : String) : String
    raise ArgumentError.new("outside") unless path.starts_with?("#{root}/")
    File.expand_path(path)
  end

  private def warns!(root : String, path : String) : String
    full = File.expand_path(path)
    warn("outside") unless full.starts_with?("#{root}/")
    full
  end

  private def gives_input!(root : String, path : String) : String
    full = File.expand_path(path)
    raise ArgumentError.new("outside") unless full.starts_with?("#{root}/")
    path
  end

  private def defaulted!(path : String, root : String = "") : String
    full = File.expand_path(path)
    raise ArgumentError.new("outside") unless full.starts_with?("#{root}/")
    full
  end

  private def other_tail!(root : String, path : String) : String
    full = File.expand_path(path)
    raise ArgumentError.new("outside") unless full.starts_with?("#{root}/x")
    full
  end
end

module Names
  def self.check_name!(name : String) : Nil
    raise ArgumentError.new("not one name") if name.empty? || name.includes?('/') || name.in?(".", "..")
  end

  def self.valid_name?(name : String) : Bool
    !(name.empty? || name.includes?('/') || name.in?(".", ".."))
  end

  def self.check_other!(name : String) : Nil
  end
end

module Other
  def self.check_name!(name : String) : Nil
  end
end

record Upload, filename : String

# A value a listed check that raises was given first, at the top of the
# method, the local itself or a method read on it: no alert.
def checked_first(root : String, name : String, upload : Upload)
  Names.check_name!(name)
  Names.check_name!(upload.filename)
  File.read(File.join(root, name))
  File.write(File.join(root, upload.filename), "")
end

# The check after the join: alert.
def checked_after(root : String, name : String)
  File.read(File.join(root, name))
  Names.check_name!(name)
end

# The check on another value: alert.
def checked_other_value(root : String, name : String, other : String)
  Names.check_name!(other)
  File.read(File.join(root, name))
end

# The local given another value between the check and the join: alert.
def checked_then_changed(root : String, name : String, input : String)
  Names.check_name!(name)
  name = input
  File.read(File.join(root, name))
end

# The check inside a branch: alert.
def checked_in_branch(root : String, name : String, strict : Bool)
  Names.check_name!(name) if strict
  File.read(File.join(root, name))
end

# The check inside a begin whose rescue swallows the raise: alert.
def checked_and_rescued(root : String, name : String)
  begin
    Names.check_name!(name)
  rescue ArgumentError
  end
  File.read(File.join(root, name))
end

# A method of the same shape that is not listed: alert.
def checked_unlisted(root : String, name : String)
  Names.check_other!(name)
  File.read(File.join(root, name))
end

# A listed name called on a type that does not list it: alert.
def checked_other_type(root : String, name : String)
  Other.check_name!(name)
  File.read(File.join(root, name))
end

# A listed method that answers with a Bool, its answer ignored: alert.
def checked_ignored(root : String, name : String)
  Names.valid_name?(name)
  File.read(File.join(root, name))
end

# A name with every character but letters, digits, "_", "-" and "."
# replaced, cut to 40, or a fixed default, pasted before ".burl", with a
# number beside it: one component, no alert.
def slash_free_part(dir : String, url : String)
  host = url.sub(%r{^https?://}, "").gsub(/[^A-Za-z0-9._-]/, "-")
  host = host[0, 40] if host.size > 40
  host = "host" if host.empty?
  candidate = File.join(dir, "#{host}.burl")
  n = 2
  while File.exists?(candidate)
    candidate = File.join(dir, "#{host}-#{n}.burl")
    n += 1
  end
  File.write(candidate, "")
end

# A class that keeps "/": alert.
def slash_kept(dir : String, url : String)
  host = url.gsub(/[^A-Za-z0-9.\/-]/, "-")
  File.write(File.join(dir, "#{host}.burl"), "")
end

# A replacement that is "/": alert.
def slash_replacement(dir : String, url : String)
  host = url.gsub(/[^a-z.]/, "/")
  File.write(File.join(dir, "#{host}.burl"), "")
end

# A part that ends in dots only, or in nothing: alerts.
def dots_after(dir : String, url : String)
  host = url.gsub(/[^a-z.]/, "-")
  File.write(File.join(dir, "#{host}."), "")
  File.write(File.join(dir, "#{host}.."), "")
  File.write(File.join(dir, "#{host}"), "")
end

# A "/" in the literal after it: alert.
def slash_after(dir : String, url : String)
  host = url.gsub(/[^a-z.]/, "-")
  File.write(File.join(dir, "#{host}/x.burl"), "")
end

# A local also given a parameter: alert.
def given_parameter(dir : String, url : String, raw : String)
  host = url.gsub(/[^a-z.]/, "-")
  host = raw if host.empty?
  File.write(File.join(dir, "#{host}.burl"), "")
end

# A slice of a value that can hold "/": alert.
def cut_unchecked(dir : String, url : String)
  cut = url[0, 40]
  File.write(File.join(dir, "#{cut}.burl"), "")
end

# Outside any method. A check at the top of the script counts for a use
# in a later block: no alert.
page = ARGV[0]
raise ArgumentError.new("not a page") unless page.matches?(/\A[a-z]+\z/)
1.times do
  File.read(File.join("/srv/pages", page))
end

# A check in one block says nothing of the same name in another block:
# no alert in the first, an alert in the second.
1.times do
  leaf = ARGV[1]
  next unless leaf.matches?(/\A[a-z]+\z/)
  File.read(File.join("/srv/pages", leaf))
end
1.times do
  leaf = ARGV[2]
  File.read(File.join("/srv/pages", leaf))
end

# A check inside a branch that may not run guards nothing after it: alert.
def checked_in_a_branch(root : String, name : String, strict : Bool)
  if strict
    raise ArgumentError.new("not a name") unless name.matches?(/\A[a-z]+\z/)
  end
  File.read(File.join(root, name))
end

# Checked, then given another value: alert. Checked again after: none.
def written_after_the_check(root : String, name : String, other : String)
  raise ArgumentError.new("not a name") unless name.matches?(/\A[a-z]+\z/)
  name = other
  File.read(File.join(root, name))
  raise ArgumentError.new("not a name") unless name.matches?(/\A[a-z]+\z/)
  File.read(File.join(root, name))
end

# A call that changes the text in place, between the check and the use: alert.
def changed_in_place(root : String, name : String, other : String)
  raise ArgumentError.new("not a name") unless name.matches?(/\A[a-z]+\z/)
  name.gsub!("a", other)
  File.read(File.join(root, name))
end

# A setter on the record whose getter was checked: alert.
def set_after_the_check(root : String, record, other : String)
  raise ArgumentError.new("not a name") unless record.label.matches?(/\A[a-z]+\z/)
  record.label = other
  File.read(File.join(root, record.label))
end

# not_nil! changes nothing: no alert.
def read_between(root : String, name : String)
  raise ArgumentError.new("not a name") unless name.matches?(/\A[a-z]+\z/)
  name.not_nil!
  File.read(File.join(root, name))
end

NOTE_PREFIX = "note-"

# Only how the name begins or ends is tested, against fixed text: alerts.
# Against a value that is not fixed text it stays a test: no alert.
def edge_tested(root : String, name : String, base : String)
  return unless name.starts_with?("note-")
  File.read(File.join(root, name))
  return unless name.ends_with?(".md") && name.starts_with?(NOTE_PREFIX)
  File.read(File.join(root, name))
  return unless name.starts_with?(base)
  File.read(File.join(root, name))
end

# A block parameter with the checked local's name is not the checked value: alert.
def hidden_by_a_block(root : String, name : String, names : Array(String))
  if name.matches?(/\A[a-z]+\z/)
    names.each { |name| File.read(File.join(root, name)) }
  end
end

# Outside any method: checked, used in a block, and given another value
# later in the text, which the block can run after: alert.
shown = ARGV[3]
raise ArgumentError.new("not a page") unless shown.matches?(/\A[a-z]+\z/)
1.times do
  File.read(File.join("/srv/pages", shown))
end
shown = ARGV[4]

# A check outside any method says nothing of a method's own value of the
# same name: alert.
titled = ARGV[5]
raise ArgumentError.new("not a page") unless titled.matches?(/\A[a-z]+\z/)

def named_like_the_script(titled : String)
  File.read(File.join("/srv/pages", titled))
end
