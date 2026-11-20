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
  NEW_STRING_UTF          = 167
  GET_STRING_UTF_CHARS    = 169
  RELEASE_STRING_UTF_CHARS = 170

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

  # Runs `block`, and answers `ok:<its value>` or `error:<message>`. On
  # the wrong thread it answers a literal, which allocates nothing.
  def self.answer(env : LibJNI::JNIEnv, & : -> String) : Void*
    return to_jstring(env, "error:called off the engine thread; nothing was done") unless owner?
    result = begin
      "ok:#{yield}"
    rescue ex
      "error:#{ex.message || ex.class.name}"
    end
    to_jstring(env, result)
  end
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

# Engine.answer(note, question, option, want): answers the redrawn page's
# path. `want` is a jboolean: the state the tap asks for.
fun jni_answer = "Java_co_burl_droid_Engine_answer"(env : LibJNI::JNIEnv, this : Void*, note : Int64, question : Int32, option : Int32, want : UInt8) : Void*
  BurlJni.answer(env) { BurlJni.engine.answer(note, question, option, want != 0) }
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

# Engine.pull(baseUrl, code, note, path, appDir): the first pull, before
# any copy is open (plan 1507, DROID-PULL). Points HOME and XDG at `appDir`
# first, so home's pin lands in the app's own known_hosts. `path` is where
# the copy lives: the engine writes the fork beside it and moves it into
# place, and refuses while an answer in the copy there waits (DROID-QUEUE).
# The copy must be closed. Answers the new fork's copy id; the app then
# opens `path` with Engine.open.
fun jni_pull = "Java_co_burl_droid_Engine_pull"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, code : Void*, note : Void*, path : Void*, app_dir : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    Burl::PhoneEngine.pull_first(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, code),
      BurlJni.from_jstring(env, note), BurlJni.from_jstring(env, path)).copy_id
  end
end

# Engine.sync(baseUrl, code, note): sends the open copy home, then pulls a
# fresh fork of `note` retiring the one it was. Answers five fields split
# by tabs: the answers sent, home's import id (empty when home had nothing
# to do), the conflicts home reported, what home did with the old fork,
# and the new copy id (`SyncOutcome.parse` reads them).
fun jni_sync = "Java_co_burl_droid_Engine_sync"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, code : Void*, note : Void*) : Void*
  BurlJni.answer(env) do
    synced = BurlJni.engine.sync(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, code),
      BurlJni.from_jstring(env, note))
    [synced.answers, synced.sent.try(&.import_id) || "", synced.sent.try(&.conflict_count) || 0,
     synced.forked.retired || "", synced.forked.copy_id].join('\t')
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

# Engine.offer(baseUrl, code, appDir): home's titles for the picker, before
# any copy is held (REVIEW 1578 Q4). Answers JSON:
# {"fingerprint": "...", "notes": [{"id", "parent", "title", "count"}]}.
fun jni_offer = "Java_co_burl_droid_Engine_offer"(env : LibJNI::JNIEnv, this : Void*, base_url : Void*, code : Void*, app_dir : Void*) : Void*
  BurlJni.answer(env) do
    Burl::PhoneEngine.home!(BurlJni.from_jstring(env, app_dir))
    offer = Burl::PhoneEngine.offer(BurlJni.from_jstring(env, base_url), BurlJni.from_jstring(env, code))
    JSON.build do |json|
      json.object do
        json.field "fingerprint", offer.fingerprint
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
end
