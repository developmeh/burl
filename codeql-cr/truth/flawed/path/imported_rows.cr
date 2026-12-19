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
        File.write(File.join(@root, name), data)
      end
    end
  end
end
