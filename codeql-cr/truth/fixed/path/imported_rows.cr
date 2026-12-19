require "db"

# Copies the attachments a notebook copy lists into this notebook's folder.
class AttachmentCopy
  def initialize(@root : String)
  end

  def copy_from(copy_path : String) : Nil
    DB.open("sqlite3://#{copy_path}") do |copy|
      copy.query_each("SELECT name, data FROM attachments") do |rs|
        name = rs.read(String)
        data = rs.read(Bytes)
        raise ArgumentError.new("not a file name") unless name.matches?(/\A[A-Za-z0-9_-]+(\.[A-Za-z0-9]+)?\z/)
        File.write(File.join(@root, name), data)
      end
    end
  end
end
