require "json"

struct DeviceRecord
  include JSON::Serializable

  getter label : String
end

# Files each record a paired device left in the inbox under the label it gives.
class DeviceInbox
  def initialize(@inbox : String, @root : String)
  end

  def sort : Nil
    Dir.children(@inbox).each do |entry|
      record = DeviceRecord.from_json(File.read(File.join(@inbox, entry)))
      File.rename(File.join(@inbox, entry), File.join(@root, record.label, entry))
    end
  end
end
