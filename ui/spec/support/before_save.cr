# A copy of backend/spec/support/before_save.cr: the checks that build the
# ui specs are not given backend/spec.
# Runs `spec_before_save` just before the next save of the database at
# `spec_save_at` (any database while it is nil), once: what happens between a
# committed write and the save that follows it.
class Burl::Database
  class_property spec_before_save : Proc(Database, Nil)? = nil
  class_property spec_save_at : String? = nil

  def save : Nil
    if (hook = Database.spec_before_save) && (Database.spec_save_at || @path) == @path
      Database.spec_before_save = nil
      hook.call(self)
    end
    previous_def
  end
end

# The file is moved off its path for that save, and put back after the block.
def with_file_gone_at_save(path : String, &)
  aside = "#{path}.aside"
  Burl::Database.spec_save_at = path
  Burl::Database.spec_before_save = ->(_db : Burl::Database) { File.rename(path, aside) }
  begin
    yield
  ensure
    Burl::Database.spec_before_save = nil
    Burl::Database.spec_save_at = nil
    File.rename(aside, path) if File.exists?(aside)
  end
end
