require "burl-backend/burl/database"
require "burl-backend/burl/identity"
require "burl-backend/burl/read_only"
require "burl-backend/burl/write_transaction"

module Burl
  module UI
    # Why a write failed (plan 3242). The places that choose words for a
    # failure ask `write_reason` and `case ... in` over this, so a new
    # reason does not compile until each of them says something for it.
    enum WriteReason
      NotSigned
      NoFile
      Busy
      # A refused BEGIN or COMMIT that was not busy: a full disk, say.
      RefusedOther
      Queued
      QueueAhead
      KeptInLog
      NewerFile
      UnknownSchema
      Damaged
      Unwritable
      HeldElsewhere
      Replaced
      NotAtPath
      ArchivedNote
      FromHome
      Interrupted
      DiskFull
      DiskError
      Corrupt
      Other
    end

    # Reads the exception and changes nothing about it. Classes come
    # first, each subclass before its parent; the SQLite code is read only
    # for a plain error, because burl's own refusals carry negative codes.
    def self.write_reason(ex : SQLite3::Exception) : WriteReason
      case ex
      when Burl::Identity::SignRefused    then WriteReason::NotSigned
      when Burl::NoFileHeldError          then WriteReason::NoFile
      when Burl::WriteRefused             then busy_code?(ex.code) ? WriteReason::Busy : WriteReason::RefusedOther
      when Burl::Database::CheckpointBusy then WriteReason::Busy
      when Burl::Database::OpenBusy       then WriteReason::Busy
      when Burl::Queued                   then WriteReason::Queued
      when Burl::QueueAhead               then WriteReason::QueueAhead
      when Burl::KeptInLog                then WriteReason::KeptInLog
      when Burl::NewerFileRefused         then WriteReason::NewerFile
      when Burl::UnknownSchemaRefused     then WriteReason::UnknownSchema
      when Burl::DamagedRefused           then WriteReason::Damaged
      when Burl::UnwritableRefused        then WriteReason::Unwritable
      when Burl::HeldElsewhereRefused     then WriteReason::HeldElsewhere
      when Burl::ReplacedRefused          then WriteReason::Replaced
      when Burl::PathEmptyRefused         then WriteReason::NotAtPath
      when Burl::ReadOnly::Refused        then WriteReason::ArchivedNote
      when Burl::ReadOnly::FromHomeRefused
        WriteReason::FromHome
      else
        plain_write_reason(ex.code)
      end
    end

    # SQLITE_BUSY and SQLITE_LOCKED, with their extended codes.
    private def self.busy_code?(code : Int32) : Bool
      (code & 0xff).in?(5, 6)
    end

    private def self.plain_write_reason(code : Int32) : WriteReason
      return WriteReason::Busy if busy_code?(code)
      case code & 0xff
      when 9      then WriteReason::Interrupted
      when 13     then WriteReason::DiskFull
      when 10     then WriteReason::DiskError
      when 11, 26 then WriteReason::Corrupt
      else             WriteReason::Other
      end
    end

    # The identity places' words: today each says its own "the file is
    # busy" sentence for every reason, and this keeps that.
    def self.identity_write_words(reason : WriteReason, busy : String) : String
      case reason
      in WriteReason::NotSigned, WriteReason::NoFile, WriteReason::Busy, WriteReason::RefusedOther,
         WriteReason::Queued, WriteReason::QueueAhead, WriteReason::KeptInLog, WriteReason::NewerFile,
         WriteReason::UnknownSchema, WriteReason::Damaged, WriteReason::Unwritable,
         WriteReason::HeldElsewhere, WriteReason::Replaced, WriteReason::NotAtPath,
         WriteReason::ArchivedNote, WriteReason::FromHome, WriteReason::Interrupted,
         WriteReason::DiskFull, WriteReason::DiskError, WriteReason::Corrupt, WriteReason::Other
        busy
      end
    end
  end
end
