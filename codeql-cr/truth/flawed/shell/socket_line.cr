require "socket"

# Shows a desktop notification for each line a local client sends.
class NotifyListener
  def initialize(@server : UNIXServer)
  end

  def serve : Nil
    while client = @server.accept?
      while line = client.gets
        system("notify-send #{line}")
      end
      client.close
    end
  end
end
