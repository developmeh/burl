require "burl-backend/burl"

module Burl
  module UI
    # What the Serve panel says for an error that is not already a sentence
    # (plan 2985), in Paul's words (REVIEW 2994). No window shows a class
    # name: it goes to burl's log with the message (`.log_line`), where a
    # bug report can take it from.
    module ErrorWords
      DISK_FULL   = "The disk is full."
      LOST        = "The connection was lost part way."
      DAMAGED     = "What arrived from %s was damaged, so none of it was kept. Try again."
      NOT_BURL    = "Something answered that is not burl."
      BAD_CERT    = "A web server in front of the host has a bad certificate."
      PORT_TAKEN  = "%s cannot start because the port is taken."
      UNEXPECTED  = "%s stopped on an error burl did not expect."
      FILE_IN_USE = "Another program is writing to this file, so nothing was written. Try again."
      LOG_MAX     = 200

      # The sentence for `ex`, met while `doing` ("Pull", "Send", "Pairing"
      # or "Sync") with the host at `url`. `file` is the notebook's path.
      def self.said(ex : Exception, url : String, doing : String, file : String) : String
        return DISK_FULL if disk_full?(ex)
        case ex
        # Before the database's own: burl's write errors are kinds of it.
        when Burl::WriteRefused then ex.message.to_s
        when SQLite3::Exception then notebook(ex, doing, file)
        when File::Error        then unwritable(ex) || UNEXPECTED % doing
        when Socket::ConnectError, Socket::Addrinfo::Error, IO::TimeoutError, Burl::Serve::Client::Unreachable
          no_answer(url, doing)
        when Burl::Serve::Client::NotCleared then ex.message.to_s
        when Burl::Serve::Client::Corrupt    then damaged(ex, url)
        when Burl::Serve::Client::Incomplete then lost(doing)
        when Burl::Serve::Client::Unverified
          ex.message.to_s.includes?(" answered /host with ") ? NOT_BURL : ex.message.to_s
        when JSON::ParseException, KeyError, TypeCastError then NOT_BURL
        when OpenSSL::Error                                then certificate(ex, url) || UNEXPECTED % doing
        when IO::Error                                     then lost(doing)
        when Burl::Serve::Client::Error, Burl::Import::Refused, Burl::Serve::KnownHosts::Mismatch,
             Burl::SnapshotChild::Refused, Burl::Serve::HostKey::Error
          ex.message.to_s
        else UNEXPECTED % doing
        end
      end

      # The line for a listener that did not start. `what` is "Serve" or
      # "Pairing a person".
      def self.start(ex : Exception, what : String) : String
        return PORT_TAKEN % what if ex.responds_to?(:os_error) && ex.os_error == Errno::EADDRINUSE
        return ex.message.to_s if ex.is_a?(Burl::Serve::HostKey::Error)
        UNEXPECTED % what.split(' ').first
      end

      # For the log: the class and the message on one line, cut short, with
      # no code, key or quoted text, and nothing a URL carries past its path.
      def self.log_line(ex : Exception, doing : String, url : String?) : String
        where = url ? "#{host(url)}: " : ""
        "burl: #{doing.downcase}: #{where}#{ex.class}: #{scrubbed(ex.message.to_s)}"
      end

      private def self.scrubbed(text : String) : String
        text = text.scrub.gsub(/[\p{Cc}\p{Cf}\s]+/, " ")
        text = text.gsub(%r{(\w+://)[^\s/@]*@}, "\\1").gsub(%r{(\w+://[^\s?#]*)[?#]\S*}, "\\1")
        # A short name such as a missing JSON key says which; anything else
        # in quotes may be somebody's words.
        text = text.gsub(/"(?![a-z_]{1,30}")[^"]*"/, "\"...\"")
        text = text.gsub(/\b\d{6}\b/, "<code>").gsub(/[A-Za-z0-9+_=-]{24,}/, "<long>")
        text.size > LOG_MAX ? "#{text[0, LOG_MAX]}..." : text
      end

      private def self.host(url : String) : String
        RefusalWords.host_port(url).sub(/\A[^@]*@/, "")
      end

      private def self.disk_full?(ex : Exception) : Bool
        return ex.code & 0xff == 13 if ex.is_a?(SQLite3::Exception) # SQLITE_FULL
        return false unless ex.responds_to?(:os_error)
        error = ex.os_error
        error == Errno::ENOSPC || error == Errno::EDQUOT
      end

      private def self.notebook(ex : SQLite3::Exception, doing : String, file : String) : String
        case ex.code & 0xff
        when 5, 6  then FILE_IN_USE
        when 8, 14 then "could not write #{File.basename(file)}: #{ex.message}"
        else            UNEXPECTED % doing
        end
      end

      private def self.unwritable(ex : File::Error) : String?
        error = ex.os_error
        return nil unless error.is_a?(Errno) && {Errno::EACCES, Errno::EPERM, Errno::EROFS}.includes?(error)
        "could not write #{File.basename(ex.file)}: #{error.message}"
      end

      # `unreachable_sentence` is Send's and Pair's. A Pull or a Sync was
      # going to send nothing.
      private def self.no_answer(url : String, doing : String) : String
        said = Burl::Serve::Client.unreachable_sentence(url)
        doing.in?("Pull", "Sync") ? said.sub("nothing was sent", "nothing was fetched") : said
      end

      # A host that sent too much has its own sentence already.
      private def self.damaged(ex : Exception, url : String) : String
        said = ex.message.to_s
        said.ends_with?("Nothing was kept.") ? said : DAMAGED % host(url)
      end

      # Send has its own sentences for an upload that was cut.
      private def self.lost(doing : String) : String
        doing == "Send" ? UNEXPECTED % doing : LOST
      end

      private def self.certificate(ex : Exception, url : String) : String?
        BAD_CERT if Burl::Serve::Client.https?(url) && ex.message.to_s.includes?("certificate")
      end
    end

    @[Part("window")]
    class App
      # `ErrorWords.said` for the panel. Where the window's sentence is not
      # the error's own, the log keeps what it was.
      private def error_line(url : String, ex : Exception, doing : String, file : String = @db.path) : String
        said = ErrorWords.said(ex, url, doing, file)
        log_error(ex, doing, url) unless said == ex.message
        said
      end

      private def start_error_line(ex : Exception, what : String) : String
        said = ErrorWords.start(ex, what)
        log_error(ex, what, nil) unless said == ex.message
        said
      end

      # A launcher can close stderr, and that must not raise out of a rescue.
      private def log_error(ex : Exception, doing : String, url : String?) : Nil
        @refusal_log.puts ErrorWords.log_line(ex, doing, url)
        @refusal_log.flush
      rescue IO::Error
      end
    end
  end
end
