# libburl.so: burl's engine for the Android app (plan 1507, SLICE
# DROID-ENGINE). The build copies this file into backend/src/ so `./burl`
# and `./burl/phone_engine` resolve. Everything here is JNI glue over
# `Burl::PhoneEngine`; the engine's behaviour is specced on the desktop in
# backend/spec/phone_engine_spec.cr.
#
# **One thread.** The app loads this library on its engine thread and
# calls every function below from that same thread (MainActivity's
# executor), so Boehm GC only ever sees the thread that ran JNI_OnLoad.
#
# Every function answers with a string, `ok:<value>` or `error:<words>`,
# and catches every exception: one escaping into the JVM would abort the
# app.
require "./burl"
require "./burl/phone_engine"
require "./burl/phone_views"
require "./burl/phone_pair"
require "./burl/phone_code"
require "./burl/phone_conflicts"

# **One OS thread, or no library.** A JNI call runs on the Java thread that
# made it, and its fiber must stay there until it returns. Crystal 1.21's
# execution contexts move a scheduler blocked in a syscall to another
# thread, fiber and all; then the call returns into ART from a thread ART
# never attached, and the app aborts (seen on the S24, 2026-11-19: a pull's
# file I/O, then NewStringUTF on "DEFAULT-0"). Nothing at run time can
# refuse that, because by then even returning is on the wrong thread. So
# the build refuses instead: the legacy scheduler (`-Dwithout_mt`, ADR-0049
# option (ii)) never changes thread.
{% unless flag?(:without_mt) %}
  {% raise "libburl must be built with -Dwithout_mt: a JNI call has to return on the thread that made it (see the comment above this check)" %}
{% end %}

lib LibJNI
  alias JNIEnv = Void**
end

module BurlJni
  # Slots in JNINativeInterface (jni.h).
  NEW_STRING_UTF           = 167
  GET_STRING_UTF_CHARS     = 169
  RELEASE_STRING_UTF_CHARS = 170
  # For PullProgress (plan 1507, PROGRESS), read off the NDK's jni.h.
  EXCEPTION_CLEAR       =  17
  GET_OBJECT_CLASS      =  31
  GET_METHOD_ID         =  33
  CALL_BOOLEAN_METHOD_A =  39
  EXCEPTION_CHECK       = 228
  # For PhoneKey.sign (plan 1507, DROID-KEY), read off the same jni.h.
  DELETE_LOCAL_REF      =  23
  CALL_OBJECT_METHOD_A  =  36
  GET_ARRAY_LENGTH      = 171
  NEW_BYTE_ARRAY        = 176
  GET_BYTE_ARRAY_REGION = 200
  SET_BYTE_ARRAY_REGION = 208

  @@engine : Burl::PhoneEngine? = nil

  # The thread that ran JNI_OnLoad, the only one Boehm GC knows. A call
  # from any other is refused before it can allocate (burl-support2's
  # break pass: a call from the UI thread would run the GC on a thread it
  # was never told about).
  @@owner : LibC::PthreadT = LibC::PthreadT.new(0)

  def self.own! : Nil
    @@owner = LibC.pthread_self
  end

  def self.owner? : Bool
    LibC.pthread_self == @@owner
  end

  def self.engine : Burl::PhoneEngine
    @@engine || raise Burl::PhoneEngine::Refused.new("no notebook is open")
  end

  def self.engine=(engine : Burl::PhoneEngine?)
    @@engine = engine
  end

  def self.to_jstring(env : LibJNI::JNIEnv, s : String) : Void*
    table = env.value.as(Void**)
    f = Proc(LibJNI::JNIEnv, UInt8*, Void*).new(table[NEW_STRING_UTF], Pointer(Void).null)
    f.call(env, s.to_unsafe)
  end

  # A string the app leaves empty when it has nothing to say: the key and
  # the eight characters only an add from a link's look states.
  def self.stated(env : LibJNI::JNIEnv, js : Void*) : String?
    from_jstring(env, js).presence
  end

  def self.from_jstring(env : LibJNI::JNIEnv, js : Void*) : String
    table = env.value.as(Void**)
    get = Proc(LibJNI::JNIEnv, Void*, UInt8*, UInt8*).new(table[GET_STRING_UTF_CHARS], Pointer(Void).null)
    release = Proc(LibJNI::JNIEnv, Void*, UInt8*, Void).new(table[RELEASE_STRING_UTF_CHARS], Pointer(Void).null)
    chars = get.call(env, js, Pointer(UInt8).null)
    begin
      String.new(chars)
    ensure
      release.call(env, js, chars)
    end
  end

  # The app's PullProgress as the engine's progress block, or nil when the
  # app passed none. The block calls onProgress(long, long) on this same
  # thread, inside the JNI call that received `listener`, which is the
  # only place `env` and `listener` are valid: the engine calls it only
  # while that call is running. A listener that throws stops the pull, and
  # its exception is cleared so the JNI call can return normally.
  #
  # `method_name` names which of its two: onProgress for the pull, onSend for
  # the send before it (FIX F1), both `(long, long) -> boolean`.
  def self.progress(env : LibJNI::JNIEnv, listener : Void*, method_name : String = "onProgress") : Proc(Int64, Int64, Bool)?
    return nil if listener.null?
    table = env.value.as(Void**)
    get_class = Proc(LibJNI::JNIEnv, Void*, Void*).new(table[GET_OBJECT_CLASS], Pointer(Void).null)
    get_method = Proc(LibJNI::JNIEnv, Void*, UInt8*, UInt8*, Void*).new(table[GET_METHOD_ID], Pointer(Void).null)
    call = Proc(LibJNI::JNIEnv, Void*, Void*, Int64*, UInt8).new(table[CALL_BOOLEAN_METHOD_A], Pointer(Void).null)
    pending = Proc(LibJNI::JNIEnv, UInt8).new(table[EXCEPTION_CHECK], Pointer(Void).null)
    clear = Proc(LibJNI::JNIEnv, Void).new(table[EXCEPTION_CLEAR], Pointer(Void).null)
    method = get_method.call(env, get_class.call(env, listener), method_name.to_unsafe, "(JJ)Z".to_unsafe)
    if method.null?
      clear.call(env) if pending.call(env) != 0
      raise Burl::PhoneEngine::Refused.new("the progress listener has no #{method_name}(long, long)")
    end
    ->(got : Int64, total : Int64) do
      args = StaticArray[got, total] # two jvalues, each a jlong
      answer = call.call(env, listener, method, args.to_unsafe)
      if pending.call(env) != 0
        clear.call(env)
        false
      else
        answer != 0
      end
    end
  end

  def self.from_jbytes(env : LibJNI::JNIEnv, array : Void*) : Bytes
    table = env.value.as(Void**)
    length = Proc(LibJNI::JNIEnv, Void*, Int32).new(table[GET_ARRAY_LENGTH], Pointer(Void).null)
    region = Proc(LibJNI::JNIEnv, Void*, Int32, Int32, UInt8*, Void).new(table[GET_BYTE_ARRAY_REGION], Pointer(Void).null)
    bytes = Bytes.new(length.call(env, array))
    region.call(env, array, 0, bytes.size, bytes.to_unsafe)
    bytes
  end

  def self.to_jbytes(env : LibJNI::JNIEnv, bytes : Bytes) : Void*
    table = env.value.as(Void**)
    make = Proc(LibJNI::JNIEnv, Int32, Void*).new(table[NEW_BYTE_ARRAY], Pointer(Void).null)
    region = Proc(LibJNI::JNIEnv, Void*, Int32, Int32, UInt8*, Void).new(table[SET_BYTE_ARRAY_REGION], Pointer(Void).null)
    array = make.call(env, bytes.size)
    region.call(env, array, 0, bytes.size, bytes.to_unsafe)
    array
  end

  # The app's PhoneKey as the engine's signer, for the length of the JNI
  # call that received `key` (plan 1507, DROID-KEY): the only place `env`
  # and `key` are valid, as for `progress`. `raw` is the key's 32-byte
  # public half and `name` the phone's own name (REVIEW 1625 Q2). Each sign
  # calls PhoneKey.sign(byte[]) on this thread; a Keystore that throws is
  # a DeviceRefused, with its exception cleared so the call returns.
  def self.signer(env : LibJNI::JNIEnv, key : Void*, raw : Void*, name : Void*) : Burl::Identity::DeviceSigner
    public_key = from_jbytes(env, raw)
    root = Burl::Identity::Root.new(Burl::Identity.fingerprint(public_key), public_key, from_jstring(env, name), "")
    table = env.value.as(Void**)
    get_class = Proc(LibJNI::JNIEnv, Void*, Void*).new(table[GET_OBJECT_CLASS], Pointer(Void).null)
    get_method = Proc(LibJNI::JNIEnv, Void*, UInt8*, UInt8*, Void*).new(table[GET_METHOD_ID], Pointer(Void).null)
    call = Proc(LibJNI::JNIEnv, Void*, Void*, Int64*, Void*).new(table[CALL_OBJECT_METHOD_A], Pointer(Void).null)
    pending = Proc(LibJNI::JNIEnv, UInt8).new(table[EXCEPTION_CHECK], Pointer(Void).null)
    clear = Proc(LibJNI::JNIEnv, Void).new(table[EXCEPTION_CLEAR], Pointer(Void).null)
    drop = Proc(LibJNI::JNIEnv, Void*, Void).new(table[DELETE_LOCAL_REF], Pointer(Void).null)
    method = get_method.call(env, get_class.call(env, key), "sign".to_unsafe, "([B)[B".to_unsafe)
    if method.null?
      clear.call(env) if pending.call(env) != 0
      raise Burl::PhoneEngine::Refused.new("the phone's key has no sign(byte[])")
    end
    Burl::Identity::DeviceSigner.new(root, ->(data : Bytes) do
      argument = to_jbytes(env, data)
      args = StaticArray[argument.address.to_i64] # one jvalue, a jobject
      result = call.call(env, key, method, args.to_unsafe)
      drop.call(env, argument)
      if pending.call(env) != 0
        clear.call(env)
        raise Burl::Identity::DeviceRefused.new("the Android Keystore would not sign")
      end
      raise Burl::Identity::DeviceRefused.new("the Android Keystore answered with nothing") if result.null?
      signature = from_jbytes(env, result)
      drop.call(env, result)
      signature
    end)
  end

  # `signer`, or nil when the app passed no key: an answer written before
  # this phone is paired is not signed (AC 3; Paul, REVIEW 1512 item 2a:
  # "After that it signs each sync").
  # The digest a question was shown with, or nil when the app passed none.
  def self.words?(env : LibJNI::JNIEnv, words : Void*) : String?
    words.null? ? nil : from_jstring(env, words)
  end

  def self.signer?(env : LibJNI::JNIEnv, key : Void*, raw : Void*, name : Void*) : Burl::Identity::DeviceSigner?
    return nil if key.null? || raw.null? || name.null?
    signer(env, key, raw, name)
  end

  # Runs `block`, and answers `ok:<its value>` or `error:<message>`, or
  # `stopped:<message>` when home refused this phone because it was
  # stopped there (REVIEW 1625 Q3, frame k8). With `kinds`, a refusal home
  # named a kind for answers `refused:<kind>\t<message>` (FIX B3, REVIEW
  # 1628: unlinked, receive-off, no-common-root). Only the signed sync asks:
  # every other caller reads "error:", so it keeps getting that. On the
  # wrong thread it answers a literal, which allocates nothing.
  #
  # With `sync`, a failure after the answers went up ends in `\tsent=<how
  # many>` (`PhoneEngine#sent_answers`), so no screen says nothing was sent.
  def self.answer(env : LibJNI::JNIEnv, kinds : Bool = false, sync : Bool = false, & : -> String) : Void*
    return to_jstring(env, "error:called off the engine thread; nothing was done") unless owner?
    result = begin
      engine.forget_sent! if sync
      "ok:#{yield}"
    rescue ex : Burl::Serve::Client::Stopped
      "stopped:#{ex.detail || ex.message}"
    rescue ex : Burl::Serve::Client::Refused
      (kind = ex.refusal) && kinds ? "refused:#{kind}\t#{ex.message}" : "error:#{ex.message}"
    rescue ex
      "error:#{ex.message || ex.class.name}"
    end
    result += sent_suffix if sync && !result.starts_with?("ok:")
    to_jstring(env, result)
  end

  # Empty when no copy is open, which is a sync that never began.
  private def self.sent_suffix : String
    (sent = engine.sent_answers) ? "\tsent=#{sent}" : ""
  rescue
    ""
  end

  # A pair request on its way (k4), kept between Engine.pairAsk and the
  # polls that follow it.
  @@asking : Burl::PhoneEngine::PairAsking? = nil

  def self.asking : Burl::PhoneEngine::PairAsking
    @@asking || raise Burl::PhoneEngine::Refused.new("no pair request is waiting")
  end

  def self.asking=(asking : Burl::PhoneEngine::PairAsking?)
    @@asking = asking
  end

  # The pairing Engine.connect found this phone keeps for the notebook it
  # is adding (LINK-A, F2): bound to the new notebook once its pull works.
  class_property kept : Burl::PhoneEngine::Paired? = nil

  # The store `kept` was read from by Engine.offerKept, for the pull that
  # follows it (Engine.pullKept).
  class_property kept_store : String? = nil

  # The home Engine.connect or Engine.pairAsk met, kept until Engine.pairSend
  # has the word a person typed.
  class_property checking : Burl::PhoneEngine::PairChecking? = nil
end

fun jni_on_load = "JNI_OnLoad"(vm : Void*, reserved : Void*) : Int32
  GC.init
  Crystal.init_runtime
  # A real argv: the engine reads PROGRAM_NAME (argv[0]) at startup, and a
  # null argv crashed it in kernel.cr on the phone (2026-11-18).
  argv = Pointer(UInt8*).malloc(2)
  argv[0] = "libburl".to_unsafe
  argv[1] = Pointer(UInt8).null
  Crystal.main_user_code(1, argv)
  # After main_user_code, which runs the top-level initializers: recorded
  # before it, @@owner was reset to 0 by its own initializer, and every call
  # was refused as foreign (measured on the S24, 2026-11-19).
  BurlJni.own!
  0x00010006 # JNI_VERSION_1_6
end

# Engine.open(path, host, appDir): opens the phone's copy, writing as
# `host`, with HOME and the XDG directories inside `appDir`.
fun jni_open = "Java_co_burl_droid_Engine_open"(env : LibJNI::JNIEnv, this : Void*, path : Void*, host : Void*, app_dir : Void*) : Void*
  BurlJni.answer(env) do
    BurlJni.engine?.try(&.close)
    BurlJni.engine = Burl::PhoneEngine.open(BurlJni.from_jstring(env, path), BurlJni.from_jstring(env, host),
      BurlJni.from_jstring(env, app_dir))
    "opened"
  end
end

# Engine.publish(directory): every page, answers the index page's path.
fun jni_publish = "Java_co_burl_droid_Engine_publish"(env : LibJNI::JNIEnv, this : Void*, directory : Void*) : Void*
  BurlJni.answer(env) { BurlJni.engine.publish(BurlJni.from_jstring(env, directory)) }
end

# Engine.publishIfChanged(directory): as publish, but nothing is written and
# the answer is empty when the pages there are of the copy as it stands.
fun jni_publish_if_changed = "Java_co_burl_droid_Engine_publishIfChanged"(env : LibJNI::JNIEnv, this : Void*, directory : Void*) : Void*
  BurlJni.answer(env) { BurlJni.engine.publish_if_changed(BurlJni.from_jstring(env, directory)) || "" }
end

# Engine.answer(note, question, option, want): answers the redrawn page's
# path. `want` is a jboolean: the state the tap asks for.
fun jni_answer = "Java_co_burl_droid_Engine_answer"(env : LibJNI::JNIEnv, this : Void*, note : Int64, question : Int32, option : Int32, want : UInt8, key : Void*, raw : Void*, name : Void*, words : Void*) : Void*
  BurlJni.answer(env) { BurlJni.engine.answer(note, question, option, want != 0, signer: BurlJni.signer?(env, key, raw, name), words: BurlJni.words?(env, words)) }
end

# Engine.close(): saves and closes the copy.
fun jni_close = "Java_co_burl_droid_Engine_close"(env : LibJNI::JNIEnv, this : Void*) : Void*
  BurlJni.answer(env) do
    if engine = BurlJni.engine?
      engine.db.save
      engine.close
      BurlJni.engine = nil
    end
    "closed"
  end
end

module BurlJni
  def self.engine? : Burl::PhoneEngine?
    @@engine
  end
end

# Engine.compactAt(path): compacts the copy at `path` when home's gate says it
# is worth it (plan 247, slice B2), and answers the outcome's sentence for
# logcat. The open copy is compacted on the engine's own handle, since a
# second handle would wait on its lock; any other copy, such as a notebook
# synced earlier in a Sync all line, on a handle of its own.
fun jni_compact_at = "Java_co_burl_droid_Engine_compactAt"(env : LibJNI::JNIEnv, this : Void*, path : Void*) : Void*
  BurlJni.answer(env) do
    file = BurlJni.from_jstring(env, path)
    engine = BurlJni.engine?
    outcome = if engine && !engine.closed? && File.expand_path(engine.db.path) == File.expand_path(file)
                engine.compact
              else
                Burl::PhoneEngine.compact_at(file)
              end
    outcome.sentence(File.basename(file))
  end
end

# Engine.pull(baseUrl, code, note, path, appDir, progress): the first pull, before
# any copy is open (plan 1507, DROID-PULL). Points HOME and XDG at `appDir`
# first, so home's pin lands in the app's own known_hosts. `path` is where
# the copy lives: the engine writes the fork beside it and moves it into
# place, and refuses while an answer in the copy there waits (DROID-QUEUE).
# The copy must be closed. Answers the new fork's copy id; the app then
# opens `path` with Engine.open.
fun jni_pull = "Java_co_burl_droid_Engine_pull"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, code : Void*, note : Void*, path : Void*, app_dir : Void*, listener : Void*, expect : Void*, hint : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    Burl::PhoneEngine.pull_first(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, code),
      BurlJni.from_jstring(env, note), BurlJni.from_jstring(env, path), BurlJni.progress(env, listener),
      expect: BurlJni.stated(env, expect), notebook_hint: BurlJni.stated(env, hint)).copy_id
  end
end

module BurlJni
  # Engine.sync's answer, split by tabs: the answers sent, home's import
  # id (empty when home had nothing to do), the conflicts home reported,
  # what home did with the old fork, the new copy id, and how many trust
  # levels the sync changed (`?` when they could not be read), then for
  # each who and what changed (`SyncOutcome.parse` reads them).
  def self.synced(synced : Burl::PhoneEngine::Synced) : String
    fields = [synced.answers, synced.sent.try(&.import_id) || "", synced.sent.try(&.conflict_count) || 0,
              synced.forked.try(&.retired) || "", synced.forked.try(&.copy_id) || ""].map(&.to_s)
    if trust = synced.trust
      fields << trust.size.to_s
      trust.each { |change| fields << change.who.tr("\t\n\r", "   ") << change.what.tr("\t\n\r", "   ") }
    else
      fields << "?"
    end
    fields.join('\t')
  end
end

# Engine.sync(baseUrl, code, note, progress): sends the open copy home, then pulls a
# fresh fork of `note` retiring the one it was. Answers `BurlJni.synced`'s
# fields.
fun jni_sync = "Java_co_burl_droid_Engine_sync"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, code : Void*, note : Void*, listener : Void*) : Void*
  BurlJni.answer(env, sync: true) do
    synced = BurlJni.engine.sync(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, code),
      BurlJni.from_jstring(env, note), BurlJni.progress(env, listener), BurlJni.progress(env, listener, "onSend"))
    BurlJni.synced(synced)
  end
end

# Engine.pending(path): how many answers in the copy at `path` home has not
# confirmed (plan 1507, DROID-QUEUE). The app reads it to say what waits
# after a sync that could not reach home.
fun jni_pending = "Java_co_burl_droid_Engine_pending"(env : LibJNI::JNIEnv, this : Void*, path : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.pending_at(BurlJni.from_jstring(env, path)).to_s
  end
end

# Engine.keptWaiting(path): kept answers never taken in the copy at `path`,
# for the remove sheet. It opens no engine.
fun jni_kept_waiting = "Java_co_burl_droid_Engine_keptWaiting"(env : LibJNI::JNIEnv, this : Void*, path : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.kept_waiting_at(BurlJni.from_jstring(env, path)).to_s
  end
end

# Engine.openQuestions(path): every open question in the copy at `path`, for
# the Notebooks list's badge. It opens no engine.
fun jni_open_questions = "Java_co_burl_droid_Engine_openQuestions"(env : LibJNI::JNIEnv, this : Void*, path : Void*) : Void*
  BurlJni.answer(env) { Burl::PhoneEngine.open_at(BurlJni.from_jstring(env, path)).to_s }
end

# Engine.conflictsAt(path): how many lines of the copy at `path` are owed an
# answer, for the pill in the Notebooks list.
fun jni_conflicts_at = "Java_co_burl_droid_Engine_conflictsAt"(env : LibJNI::JNIEnv, this : Void*, path : Void*) : Void*
  BurlJni.answer(env) { Burl::PhoneEngine.conflicts_at(BurlJni.from_jstring(env, path)).to_s }
end

# Engine.conflictList(): every note owing answers, as JSON
# [{"sid", "home", "title", "path", "updated", "lines": [{"line", "row", "mine"}]}],
# for the bar button's list.
fun jni_conflict_list = "Java_co_burl_droid_Engine_conflictList"(env : LibJNI::JNIEnv, this : Void*) : Void*
  BurlJni.answer(env) do
    JSON.build do |json|
      json.array do
        BurlJni.engine.conflicted.each do |note|
          owed = note.lines
          json.object do
            json.field "sid", note.note_sid
            json.field "home", note.home_id
            json.field "title", note.title
            json.field "path", note.path
            json.field "updated", note.updated_at
            json.field "lines" do
              json.array do
                owed.each do |l|
                  json.object do
                    json.field "line", l.line_sid
                    json.field "row", l.row
                    json.field "mine", l.mine
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end

# Engine.holds(path, noteSid): "true" when the copy at `path` holds the
# note, read on a connection of its own, so any notebook on the phone can
# be asked while another is open (plan 1507, LINKALL).
fun jni_holds = "Java_co_burl_droid_Engine_holds"(env : LibJNI::JNIEnv, this : Void*, path : Void*, note_sid : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.holds_at(BurlJni.from_jstring(env, path), BurlJni.from_jstring(env, note_sid)).to_s
  end
end

# Engine.notebookOf(path): the id of the notebook the copy at `path` is, or
# empty.
fun jni_notebook_of = "Java_co_burl_droid_Engine_notebookOf"(env : LibJNI::JNIEnv, this : Void*, path : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.notebook_at(BurlJni.from_jstring(env, path))
  end
end

# Engine.met(baseUrl, fingerprint, appDir): "true" when this phone keeps
# that key for the computer at that address.
fun jni_met = "Java_co_burl_droid_Engine_met"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, fingerprint : Void*, app_dir : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    Burl::PhoneEngine.met?(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, fingerprint)).to_s
  end
end

# Engine.offer(baseUrl, code, appDir): home's titles for the picker, before
# any copy is held (REVIEW 1578 Q4). Answers JSON:
# {"fingerprint": "...", "name": "..." or null, "words": "..." or null,
# "notes": [{"id", "parent", "title", "count"}]}. `words` is the host key's,
# as home's Serve panel showed them (REVIEW 2026 item 4). `home_words` is
# home's own words, the ones it shows beside its code (REVIEW 2558 item 5),
# when the caller has met home's key, or null.
# `key_fingerprint` is the fingerprint of the new key home's /host offered,
# or null when it offered none (plan 2622, HK6c, F5d).
# `name` is what home calls itself, for the chip only.
fun jni_offer = "Java_co_burl_droid_Engine_offer"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, code : Void*, app_dir : Void*, expect : Void*, hint : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    droidkey_offer_json(Burl::PhoneEngine.offer(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, code),
      expect: BurlJni.stated(env, expect), notebook_hint: BurlJni.stated(env, hint)))
  end
end

private def droidkey_offer_json(offer : Burl::PhoneEngine::Offer, home_fingerprint : String? = nil) : String
  JSON.build do |json|
    json.object do
      json.field "fingerprint", offer.fingerprint
      json.field "name", offer.name
      json.field "words", offer.words
      json.field "home_words", home_fingerprint.try { |f| Burl::Identity::Words.for(f) }
      json.field "key_fingerprint", offer.key_fingerprint
      json.field "notes" do
        json.array do
          offer.titles.each do |t|
            json.object do
              json.field "id", t.id
              json.field "parent", t.parent
              json.field "title", t.title
              json.field "count", t.count
            end
          end
        end
      end
    end
  end
end

# Engine.held(): the fork this open copy is and when home made it, as
# "<copy id>\t<RFC 3339 time>", or empty for a copy that is not a fork
# (plan 1507, DROID-SCREENS: the chip's age and the drawer's header).
fun jni_held = "Java_co_burl_droid_Engine_held"(env : LibJNI::JNIEnv, this : Void*) : Void*
  BurlJni.answer(env) do
    BurlJni.engine.held.try { |h| "#{h.copy_id}\t#{h.pulled_at.to_rfc3339}" } || ""
  end
end

# Engine.tree(): every open question in the copy, for the bar's pill, and the
# drawer's rows, parents before children, as JSON: {"open", "rows": [{"id",
# "sid", "parent", "title", "open", "page", "home"}]}, a row's `open` being the
# note's own open questions and `page` its published page, relative to the
# publish directory (plan 1507, DROID-SCREENS: android-tree).
# A tree row, as `Engine.tree` hands it over in "rows" and "off".
private def droid_tree_row(json : JSON::Builder, row : Burl::PhoneEngine::TreeRow) : Nil
  json.object do
    json.field "id", row.id
    json.field "sid", row.stable_id
    json.field "parent", row.parent_id
    json.field "title", row.title
    json.field "open", row.open
    json.field "page", row.page
    json.field "home", row.home_id
    json.field "updated", row.updated_at
    json.field "conflicts", row.conflicts
    json.field "kept", row.kept
  end
end

fun jni_tree = "Java_co_burl_droid_Engine_tree"(env : LibJNI::JNIEnv, this : Void*) : Void*
  BurlJni.answer(env) do
    rows, open = BurlJni.engine.tree_with_total
    JSON.build do |json|
      json.object do
        json.field "open", open
        json.field "rows" do
          json.array { rows.each { |row| droid_tree_row(json, row) } }
        end
        # Notes owing answers that have no row in the tree.
        json.field "off" do
          json.array { BurlJni.engine.off_tree(rows).each { |row| droid_tree_row(json, row) } }
        end
      end
    end
  end
end

# Engine.land(noteSid, lineSid): where a burl link lands in this copy, as
# JSON {"id", "title", "page", "line", "question", "text"} (the last three
# null when the link names no line the note has), or empty when the copy
# does not hold the note: android-link-missing (plan 1507, DROID-SCREENS).
# An empty `lineSid` is a link to the note alone.
fun jni_land = "Java_co_burl_droid_Engine_land"(env : LibJNI::JNIEnv, this : Void*, note_sid : Void*, line_sid : Void*) : Void*
  BurlJni.answer(env) do
    line = BurlJni.from_jstring(env, line_sid).presence
    if landing = BurlJni.engine.land(BurlJni.from_jstring(env, note_sid), line)
      JSON.build do |json|
        json.object do
          json.field "id", landing.note_id
          json.field "title", landing.title
          json.field "page", landing.page
          json.field "line", landing.line
          json.field "question", landing.question
          json.field "text", landing.text
        end
      end
    else
      ""
    end
  end
end

# Engine.bell(): every open question in the copy, by note, newest note
# first, as JSON [{"sid", "title", "path": [...], "updated", "questions":
# [{"line", "title", "kind", "options"}]}] (plan 1507, DROID-SCREENS: the
# bell). A question's `line` is its heading's line id: Engine.land takes it.
fun jni_bell = "Java_co_burl_droid_Engine_bell"(env : LibJNI::JNIEnv, this : Void*) : Void*
  BurlJni.answer(env) do
    JSON.build do |json|
      json.array do
        BurlJni.engine.bell.each do |asked|
          json.object do
            json.field "sid", asked.note_sid
            json.field "home", asked.home_id
            json.field "title", asked.title
            json.field "path", asked.path
            json.field "updated", asked.updated_at
            json.field "questions" do
              json.array do
                asked.questions.each do |q|
                  json.object do
                    json.field "line", q.line_sid
                    json.field "title", q.title
                    json.field "kind", q.kind
                    json.field "options", q.options
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end

# Engine.answerText(note, question, option, text): fills a short-answer
# field ("Other: ___") with `text`, as the answer sheet's Other field does
# (REVIEW 1588 §4 B), and answers the page's path as Engine.answer does.
fun jni_answer_text = "Java_co_burl_droid_Engine_answerText"(env : LibJNI::JNIEnv, this : Void*, note : Int64, question : Int32, option : Int32, text : Void*, key : Void*, raw : Void*, name : Void*, words : Void*) : Void*
  BurlJni.answer(env) { BurlJni.engine.answer_text(note, question, option, BurlJni.from_jstring(env, text), signer: BurlJni.signer?(env, key, raw, name), words: BurlJni.words?(env, words)) }
end

# Engine.questions(note): note `note`'s open questions, for the answer
# sheet (REVIEW 1588 §4 B), as JSON [{"index", "line", "title", "kind",
# "choices": [{"text", "checked", "field", "label"}]}]. `index`
# is what Engine.answer and Engine.answerText take as `question`, and a
# choice's place in `choices` is their `option`.
fun jni_questions = "Java_co_burl_droid_Engine_questions"(env : LibJNI::JNIEnv, this : Void*, note : Int64) : Void*
  BurlJni.answer(env) do
    BurlJni.questions_json(BurlJni.engine.questions(note))
  end
end

# Engine.everyQuestion(note): as Engine.questions, with answered and stale
# questions too.
fun jni_every_question = "Java_co_burl_droid_Engine_everyQuestion"(env : LibJNI::JNIEnv, this : Void*, note : Int64) : Void*
  BurlJni.answer(env) do
    BurlJni.questions_json(BurlJni.engine.every_question(note))
  end
end

module BurlJni
  def self.questions_json(list : Array(Burl::PhoneEngine::Open)) : String
    JSON.build do |json|
      json.array do
        list.each do |q|
          json.object do
            json.field "index", q.index
            json.field "line", q.line_sid
            json.field "title", q.title
            json.field "kind", q.kind
            json.field "words", q.words
            json.field "choices" do
              json.array do
                q.choices.each do |c|
                  json.object do
                    json.field "text", c.text
                    json.field "checked", c.checked
                    json.field "field", c.field
                    json.field "label", c.label
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end

# ---------------------------------------------------------------- REMARKS
# Slice REMARKS (REVIEW 1908, NOTE 1906): margin remarks on a note's lines.

# Engine.remark(note, line, text): writes a remark against line stable id
# `line` of note `note`, by this phone's device id, and answers the
# note's page path again, as Engine.answer does.
fun jni_remark = "Java_co_burl_droid_Engine_remark"(env : LibJNI::JNIEnv, this : Void*, note : Int64, line : Void*, text : Void*) : Void*
  BurlJni.answer(env) { BurlJni.engine.remark(note, BurlJni.from_jstring(env, line), BurlJni.from_jstring(env, text)) }
end

# Engine.remarks(note): note `note`'s remarks in reading order, as JSON
# [{"id", "line", "author", "mine", "waiting", "at", "line_text", "text",
# "retired"}]. `mine` is this phone's own; `waiting` is one home does not
# hold yet.
fun jni_remarks = "Java_co_burl_droid_Engine_remarks"(env : LibJNI::JNIEnv, this : Void*, note : Int64) : Void*
  BurlJni.answer(env) do
    engine = BurlJni.engine
    me = Burl::DeviceId.current
    waiting = Burl::PhoneEngine.unsent_remarks(engine.db.path).map(&.stable_id).to_set
    JSON.build do |json|
      json.array do
        engine.remarks(note).each do |r|
          json.object do
            json.field "id", r.stable_id
            json.field "line", r.line_stable_id
            json.field "author", r.author
            json.field "mine", r.author == me
            json.field "waiting", waiting.includes?(r.stable_id)
            json.field "at", r.at
            json.field "line_text", r.line_text
            json.field "text", r.text
            json.field "retired", r.retired?
          end
        end
      end
    end
  end
end

# Engine.lines(note): note `note`'s lines in order, as JSON [{"sid", "text"}];
# line i is source line i + 1 of its page (`data-sourcepos`).
fun jni_lines = "Java_co_burl_droid_Engine_lines"(env : LibJNI::JNIEnv, this : Void*, note : Int64) : Void*
  BurlJni.answer(env) do
    JSON.build do |json|
      json.array do
        BurlJni.engine.lines(note).each do |(sid, text)|
          json.object do
            json.field "sid", sid
            json.field "text", text
          end
        end
      end
    end
  end
end

# Engine.remarksWaiting(path): how many remarks in the copy at `path` home
# does not hold, for the chip's count beside Engine.pending's answers.
fun jni_remarks_waiting = "Java_co_burl_droid_Engine_remarksWaiting"(env : LibJNI::JNIEnv, this : Void*, path : Void*) : Void*
  BurlJni.answer(env) { Burl::PhoneEngine.remarks_waiting_at(BurlJni.from_jstring(env, path)).to_s }
end

# ---------------------------------------------------------------- DROID-KEY
# Plan 1507, SLICE DROID-KEY (note 1561, REVIEW 1625): the phone's own key
# and pairing. `key` is the app's PhoneKey, `raw` its 32-byte public half,
# and `name` the phone's own name (Q2); each call that signs reaches the
# key through `BurlJni.signer`, which is valid only inside that call.

# A root fingerprint's words, as the desktop shows them (k2, k3, k4).
private def droidkey_words(fingerprint : String) : String
  Burl::Identity::Words.for(fingerprint) || fingerprint
end

# Engine.me(raw): this phone's fingerprint and words, "<fp>\t<words>" (k2).
fun jni_me = "Java_co_burl_droid_Engine_me"(env : LibJNI::JNIEnv, this : Void*, raw : Void*) : Void*
  BurlJni.answer(env) do
    fingerprint = Burl::Identity.fingerprint(BurlJni.from_jbytes(env, raw))
    "#{fingerprint}\t#{droidkey_words(fingerprint)}"
  end
end

# A pairing as the screens read it: k1's row, k2, o7's list. JSON
# {"home", "fingerprint", "words", "address", "since", "notebook", "v1"}.
private def droidkey_paired_json(json : JSON::Builder, paired : Burl::PhoneEngine::Paired) : Nil
  json.object do
    json.field "home", paired.home_name
    json.field "fingerprint", paired.home_fingerprint
    json.field "words", droidkey_words(paired.home_fingerprint)
    json.field "address", paired.address
    json.field "since", paired.since.to_rfc3339
    json.field "notebook", paired.notebook
    json.field "v1", paired.v1?
  end
end

# Engine.paired(store, dir): the pairing the notebook in `dir` uses, from
# the phone's store (LINK-A), or empty when it has none.
fun jni_paired = "Java_co_burl_droid_Engine_paired"(env : LibJNI::JNIEnv, this : Void*, store : Void*, dir : Void*) : Void*
  BurlJni.answer(env) do
    if paired = Burl::PhoneEngine.paired(BurlJni.from_jstring(env, dir), BurlJni.from_jstring(env, store))
      JSON.build { |json| droidkey_paired_json(json, paired) }
    else
      ""
    end
  end
end

# Engine.pairings(store): every pairing this phone keeps, oldest first, as
# a JSON array of Engine.paired's objects (o7 on REVIEW 1672).
fun jni_pairings = "Java_co_burl_droid_Engine_pairings"(env : LibJNI::JNIEnv, this : Void*, store : Void*) : Void*
  BurlJni.answer(env) do
    kept = Burl::PhoneEngine.pairings(BurlJni.from_jstring(env, store))
    JSON.build { |json| json.array { kept.each { |paired| droidkey_paired_json(json, paired) } } }
  end
end

# Engine.forget(appDir, store, fingerprint, notebook, notebooks): o7's Forget. An empty
# `notebook` is a v1 pairing.
fun jni_forget = "Java_co_burl_droid_Engine_forget"(env : LibJNI::JNIEnv, this : Void*, app_dir : Void*, store : Void*, fingerprint : Void*, notebook : Void*, notebooks : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    id = BurlJni.from_jstring(env, notebook)
    Burl::PhoneEngine.forget!(BurlJni.from_jstring(env, store),
      Burl::PhoneEngine::Key.new(BurlJni.from_jstring(env, fingerprint), id.empty? ? nil : id),
      Array(Burl::PhoneEngine::NotebookAt).from_json(BurlJni.from_jstring(env, notebooks)))
    ""
  end
end

# Engine.releasePin(appDir, store, address, notebooks): after a notebook that
# pulled from `address` was removed. `notebooks` is those left, as for forget.
fun jni_release_pin = "Java_co_burl_droid_Engine_releasePin"(env : LibJNI::JNIEnv, this : Void*, app_dir : Void*, store : Void*, address : Void*, notebooks : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    Burl::PhoneEngine.release_pin!(BurlJni.from_jstring(env, store), BurlJni.from_jstring(env, address),
      Array(Burl::PhoneEngine::NotebookAt).from_json(BurlJni.from_jstring(env, notebooks)))
    ""
  end
end

# Engine.connect(baseUrl, code, appDir, store, dir, key, raw, name): an add's
# Connect (ONECODE, o1 on REVIEW 1672). Points HOME at `appDir`, as
# pairAsk does, then reads home's notebook with the code and either finds
# the pairing this phone keeps for it or keeps the home to check. A
# null key (k9) asks nothing. Answers JSON {"home", "words", "notebook",
# "kept", "asking", "check", "problem", "stop", "elsewhere"}. "stop" is the
# sentence that ends the add with nothing pulled, or null. "asking" is always false:
# no request is sent here. "check" is which of home's words to ask for, 1 to
# 5, or null; Engine.pairSend sends the request once that word is typed, and
# it is then polled with Engine.pairPoll. A kept pairing is bound with
# Engine.bindKept once the pull has worked.
# A computer met for the first time that has not updated is a "stop" too,
# with a key or without one (plan 2622, HK6c, F5a): nothing is kept or
# checked, and nothing was pinned.
fun jni_connect = "Java_co_burl_droid_Engine_connect"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, code : Void*, app_dir : Void*, store : Void*, dir : Void*, key : Void*, raw : Void*, name : Void*, expect : Void*, hint : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    BurlJni.asking = nil
    BurlJni.kept = nil
    BurlJni.checking = nil
    signer = BurlJni.signer?(env, key, raw, name)
    connected = Burl::PhoneEngine.connect(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, code),
      BurlJni.from_jstring(env, store), signer, BurlJni.from_jstring(env, dir),
      expect: BurlJni.stated(env, expect), notebook_hint: BurlJni.stated(env, hint))
    BurlJni.checking = connected.checking
    BurlJni.kept = connected.kept
    home = connected.home
    # A home that pairs but shows no words to check, met by a phone that
    # would ask: the add stops there (REVIEW 2558 item 9). A home that
    # cannot pair at all says why in `problem` and the add pulls unpaired.
    stop = connected.stop
    stop ||= Burl::Serve::Host::PAIR_HEADLESS if signer && home && connected.kept.nil? && connected.checking.nil? &&
                                                 connected.problem.nil? && connected.elsewhere.nil?
    {home: home.try { |h| Burl::Identity::Link.display_name(h.name) }, words: home.try { |h| droidkey_words(h.fingerprint) },
     notebook: connected.notebook, kept: !connected.kept.nil?, asking: false,
     check: connected.checking.try { |c| c.home.position + 1 },
     problem: connected.problem, stop: stop,
     elsewhere: connected.elsewhere.try { |e| {name: e.name, fingerprint: e.fingerprint} }}.to_json
  end
end

# Engine.bindKept(dir): the notebook in `dir`, just pulled, uses the
# pairing Engine.connect found. "bound", or empty when there was none.
fun jni_bind_kept = "Java_co_burl_droid_Engine_bindKept"(env : LibJNI::JNIEnv, this : Void*, dir : Void*) : Void*
  BurlJni.answer(env) do
    if kept = BurlJni.kept
      Burl::PhoneEngine.bind!(BurlJni.from_jstring(env, dir), kept)
      BurlJni.kept = nil
      "bound"
    else
      ""
    end
  end
end

# Engine.pairAsk(baseUrl, code, appDir, key, raw, name): k3's Pair. Points
# HOME at `appDir` first, so home's pin lands in the app's own
# known_hosts. Sends nothing: it meets home and keeps it for Engine.pairSend.
# Answers home's name, its words, which word to ask for (1 to 5) and its
# fingerprint, "<name>\t<words>\t<n>\t<fingerprint>". A home that shows no
# words to check is refused here, before any word is asked for.
fun jni_pair_ask = "Java_co_burl_droid_Engine_pairAsk"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, code : Void*, app_dir : Void*, key : Void*, raw : Void*, name : Void*, expect : Void*, hint : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    BurlJni.asking = nil
    BurlJni.checking = nil
    checking = Burl::PhoneEngine.pair_meet(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, code),
      expect: BurlJni.stated(env, expect), notebook_hint: BurlJni.stated(env, hint))
    home = checking.home
    raise Burl::PhoneEngine::Refused.new(Burl::Serve::Host::PAIR_HEADLESS) unless home.checks?
    BurlJni.checking = checking
    "#{Burl::Identity::Link.display_name(home.name)}\t#{droidkey_words(home.fingerprint)}\t#{home.position + 1}\t#{home.fingerprint}"
  end
end

# Engine.pairSend(word, key, raw, name): the word a person typed for the home
# Engine.connect or Engine.pairAsk met. "sent" when it is that home's word
# and the request went; empty, with nothing sent, for any other word. The
# home is forgotten either way.
fun jni_pair_send = "Java_co_burl_droid_Engine_pairSend"(env : LibJNI::JNIEnv, this : Void*, word : Void*, key : Void*, raw : Void*, name : Void*) : Void*
  BurlJni.answer(env) do
    checking = BurlJni.checking || raise Burl::PhoneEngine::Refused.new("no home is waiting to be checked")
    BurlJni.checking = nil
    asking = Burl::PhoneEngine.pair_send(checking, BurlJni.from_jstring(env, word), BurlJni.signer(env, key, raw, name))
    BurlJni.asking = asking
    asking ? "sent" : ""
  end
end

# Engine.pairPoll(store, dir, key, raw, name): one poll of the waiting
# request, "waiting", "refused", "accepted" (k4 to k5 or k6) or
# "not-signed" (home accepted, but its statement does not check; plan
# 2622, HK6c, F5c). Accepted keeps the pairing in `store` and the
# notebook in `dir` uses it; any answer but waiting forgets the request.
fun jni_pair_poll = "Java_co_burl_droid_Engine_pairPoll"(env : LibJNI::JNIEnv, this : Void*, store : Void*, dir : Void*, key : Void*, raw : Void*, name : Void*) : Void*
  BurlJni.answer(env) do
    status = Burl::PhoneEngine.pair_poll(BurlJni.from_jstring(env, store), BurlJni.from_jstring(env, dir),
      BurlJni.asking, BurlJni.signer(env, key, raw, name))
    BurlJni.asking = nil unless status == "waiting"
    status
  end
end

# Engine.pairCancel(): k4's Cancel. Forgets the request here; home's box
# expires on its own.
fun jni_pair_cancel = "Java_co_burl_droid_Engine_pairCancel"(env : LibJNI::JNIEnv, this : Void*) : Void*
  BurlJni.answer(env) do
    BurlJni.asking = nil
    ""
  end
end

# Engine.syncSigned(store, dir, note, progress, key, raw, name):
# Engine.sync with no code (k7), to the address the notebook in `dir`
# paired with, signed by this phone's key over the host key it pinned
# then. Answers as Engine.sync does, or "stopped:" when home has stopped
# this phone (k8).
fun jni_sync_signed = "Java_co_burl_droid_Engine_syncSigned"(env : LibJNI::JNIEnv, this : Void*, store : Void*, dir : Void*, note : Void*, listener : Void*, key : Void*, raw : Void*, name : Void*) : Void*
  BurlJni.answer(env, kinds: true, sync: true) do
    at, kept = BurlJni.from_jstring(env, dir), BurlJni.from_jstring(env, store)
    paired = Burl::PhoneEngine.paired(at, kept) || raise Burl::PhoneEngine::Refused.new("this phone is not paired with home yet")
    credential = Burl::PhoneEngine.credential(at, kept, BurlJni.signer(env, key, raw, name), paired.address)
    synced = BurlJni.engine.sync(paired.address, credential, BurlJni.from_jstring(env, note), BurlJni.progress(env, listener),
      BurlJni.progress(env, listener, "onSend"), home: paired.home_root)
    BurlJni.synced(synced)
  end
end

# Engine.signCheck(key, raw, name): signs a fixed statement through the
# phone's key, over JNI, the way a pair or a signed sync does. The
# DeviceSigner checks the signature against `raw` before answering, so
# "ok:<fingerprint>\t<hex>" means the round trip worked. For the debug
# build's device check (MainActivity.debugFrame, "sign"), not the screens.
fun jni_sign_check = "Java_co_burl_droid_Engine_signCheck"(env : LibJNI::JNIEnv, this : Void*, key : Void*, raw : Void*, name : Void*) : Void*
  BurlJni.answer(env) do
    signer = BurlJni.signer(env, key, raw, name)
    signature = signer.sign("burl droidkey device check".to_slice)
    "#{signer.root.fingerprint}\t#{signature.hexstring}"
  end
end

# o4 (REVIEW 1672, F9): adding a notebook this phone keeps a pairing for,
# with no code. Engine.keptAt(baseUrl, store, key, raw, name): that
# pairing, found with a signed GET /host (LINK-2c), as the pairing JSON
# k1 reads, or "none". It is held, so a tap that follows can offer, pull
# and bind with it (offerKept, pullKept, bindKept).
fun jni_kept_at = "Java_co_burl_droid_Engine_keptAt"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, store : Void*,
                                                     key : Void*, raw : Void*, name : Void*) : Void*
  BurlJni.answer(env) do
    signer = BurlJni.signer(env, key, raw, name)
    kept = Burl::PhoneEngine.kept_at(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, store), signer)
    BurlJni.kept = kept
    kept ? JSON.build { |json| droidkey_paired_json(json, kept) } : "none"
  end
end

# PHONECODE: Engine.code(store, dir, ask, key, raw, name): home's code for the
# notebook in `dir`, as `PhoneEngine.code_json` says it. `ask` "show" has
# home show one when none does; anything else only reads.
fun jni_code = "Java_co_burl_droid_Engine_code"(env : LibJNI::JNIEnv, this : Void*, store : Void*, dir : Void*, ask : Void*,
                                                key : Void*, raw : Void*, name : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.code_json(BurlJni.from_jstring(env, dir), BurlJni.from_jstring(env, store),
      BurlJni.from_jstring(env, ask) == "show", BurlJni.signer(env, key, raw, name))
  end
end

# REVIEW 1744: Engine.changeAddress(newUrl, store, dir, key, raw, name): one
# signed GET /host to the new address for the notebook in `dir`. "same"
# when the home this notebook is paired with answers there (the pairing's
# address is replaced, nothing else), "other" when it does not (nothing is
# saved), "stopped" when the new address answers that this phone is
# stopped (nothing is saved, REVIEW 2567); an error, "No answer from ...",
# when nobody answers.
fun jni_change_address = "Java_co_burl_droid_Engine_changeAddress"(env : LibJNI::JNIEnv, this : Void*, new_url : Void*, store : Void*,
                                                                   dir : Void*, key : Void*, raw : Void*, name : Void*) : Void*
  BurlJni.answer(env) do
    signer = BurlJni.signer(env, key, raw, name)
    moved = Burl::PhoneEngine.move_address(BurlJni.from_jstring(env, dir), BurlJni.from_jstring(env, store),
      BurlJni.from_jstring(env, new_url), signer)
    case moved
    in .same?    then "same"
    in .other?   then "other"
    in .stopped? then "stopped"
    end
  end
end

# Engine.offerKept(baseUrl, appDir, store, key, raw, name): Engine.offer's
# answer, asked with this phone's signature over the pairing it keeps for
# the notebook home serves now, found again here, since another row's
# keptAt may have run since. Refused when it keeps none: the add asks for a
# code instead.
fun jni_offer_kept = "Java_co_burl_droid_Engine_offerKept"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, app_dir : Void*,
                                                           store : Void*, key : Void*, raw : Void*, name : Void*, hint : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    url = BurlJni.from_jstring(env, base_url)
    signer = BurlJni.signer(env, key, raw, name)
    keep = BurlJni.from_jstring(env, store)
    kept = Burl::PhoneEngine.kept_at(url, keep, signer) ||
           raise Burl::PhoneEngine::Refused.new("this phone keeps no pairing for the notebook home serves now")
    BurlJni.kept = kept
    BurlJni.kept_store = keep
    droidkey_offer_json(Burl::PhoneEngine.offer(url, Burl::PhoneEngine.kept_credential(keep, kept, signer, url),
      notebook_hint: BurlJni.stated(env, hint)),
      kept.home_fingerprint)
  end
end

# Engine.pullKept(baseUrl, note, path, appDir, key, raw, name, progress):
# Engine.pull, signed over the pairing offerKept found. Home records this
# phone's key as the fork's holder, not "code", so a later signed sync can
# retire it (1507's orphan note).
fun jni_pull_kept = "Java_co_burl_droid_Engine_pullKept"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, note : Void*, path : Void*,
                                                         app_dir : Void*, key : Void*, raw : Void*, name : Void*, listener : Void*, hint : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    kept = BurlJni.kept || raise Burl::PhoneEngine::Refused.new("no kept pairing was found for this add")
    keep = BurlJni.kept_store || raise Burl::PhoneEngine::Refused.new("no kept pairing was found for this add")
    url = BurlJni.from_jstring(env, base_url)
    signed = Burl::PhoneEngine.kept_credential(keep, kept, BurlJni.signer(env, key, raw, name), url)
    Burl::PhoneEngine.pull_first(url, signed, BurlJni.from_jstring(env, note),
      BurlJni.from_jstring(env, path), BurlJni.progress(env, listener), notebook_hint: BurlJni.stated(env, hint)).copy_id
  end
end

# ---------------------------------------------------------------- PHONEQUEUE
# Plan 2052 PHONEQUEUE P4: write conflicts carried to the phone and
# answered there (`Burl::PhoneEngine#conflicts`, `phone_conflicts.cr`).

# Engine.conflicts(note): note `note`'s lines owed an answer, in note
# order, as the desktop card reads them, as JSON [{"line", "row",
# "before", "mine", "versions": [{"number", "text", "origin", "at"}]}].
# `before` is null when the line is new on both sides. A version's
# `number` is what Engine.answerConflict takes; 0 keeps mine.
fun jni_conflicts = "Java_co_burl_droid_Engine_conflicts"(env : LibJNI::JNIEnv, this : Void*, note : Int64) : Void*
  BurlJni.answer(env) do
    JSON.build do |json|
      json.array do
        BurlJni.engine.conflicts(note).each do |c|
          json.object do
            json.field "line", c.line
            json.field "row", c.row
            json.field "before", c.before
            json.field "mine", c.mine
            json.field "versions" do
              json.array do
                c.versions.each do |v|
                  json.object do
                    json.field "number", v.number
                    json.field "text", v.text
                    json.field "origin", v.origin
                    json.field "at", v.at
                    json.field "about", v.about
                  end
                end
              end
            end
          end
        end
      end
    end
  end
end

# Engine.kept(): what was set aside from the copy's write log since this was
# last asked (`PhoneEngine#kept_untold`), as JSON {"answers", "words", "notes"}.
fun jni_kept = "Java_co_burl_droid_Engine_kept"(env : LibJNI::JNIEnv, this : Void*) : Void*
  BurlJni.answer(env) do
    answers, words, notes = BurlJni.engine.kept_untold
    {answers: answers, words: words, notes: notes.map { |(title, page)| {title: title, page: page} }}.to_json
  end
end

# Engine.conflictCounts(): each note with lines owed an answer, as JSON
# [{"note", "count"}], for the strip's "8 write conflicts".
fun jni_conflict_counts = "Java_co_burl_droid_Engine_conflictCounts"(env : LibJNI::JNIEnv, this : Void*) : Void*
  BurlJni.answer(env) do
    JSON.build do |json|
      json.array do
        BurlJni.engine.conflict_counts.to_a.sort!.each do |(note, count)|
          json.object do
            json.field "note", note
            json.field "count", count
          end
        end
      end
    end
  end
end

# Engine.answerConflict(note, line, version): answers line stable id
# `line` of note `note`, 0 keeping mine and N taking version N, signed by
# the phone's key as Engine.answer is, and answers the note's page path
# again. It waits for the next sync, counted in Engine.pending.
fun jni_answer_conflict = "Java_co_burl_droid_Engine_answerConflict"(env : LibJNI::JNIEnv, this : Void*, note : Int64, line : Void*, version : Int32, key : Void*, raw : Void*, name : Void*) : Void*
  BurlJni.answer(env) do
    BurlJni.engine.answer_conflict(note, BurlJni.from_jstring(env, line), version, signer: BurlJni.signer?(env, key, raw, name))
  end
end
