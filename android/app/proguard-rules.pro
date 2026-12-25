# R8's rules for burl's APK (plan 1507, Backlog: R8 shrinking). R8 keeps
# what these name and what they reach, and drops the rest of kotlin-stdlib,
# which made up most of a 2.3 MB classes.dex.
#
# Names stay readable (-dontobfuscate), so a stack trace in logcat reads
# as the source does; shrinking alone does the job.
-dontobfuscate

# The activity Android starts, named in AndroidManifest.xml.
-keep class co.burl.droid.MainActivity { *; }

# libburl.so's JNI functions are found by name: Java_co_burl_droid_Engine_*.
# The class and its native methods must keep exactly these names.
-keep class co.burl.droid.Engine { *; }
-keepclasseswithmembernames class * { native <methods>; }

# The WebView calls the bridge's methods by name from JavaScript.
-keepclassmembers class * { @android.webkit.JavascriptInterface <methods>; }
-keepattributes JavascriptInterface,*Annotation*

# Annotations Kotlin compiles in for its own null checks. They exist only
# at compile time, so no APK ships them.
-dontwarn org.jetbrains.annotations.**

# libburl calls PullProgress.onProgress by name from JNI (plan 1507,
# PROGRESS), on whatever object the app passes, so the interface method and
# every implementation of it stay.
-keep interface co.burl.droid.PullProgress { *; }
-keepclassmembers class * implements co.burl.droid.PullProgress { boolean onProgress(long, long); }

# libburl calls PhoneKey.sign(byte[]) by name from JNI (plan 1507,
# DROID-KEY): the engine signs through the Keystore key it cannot hold.
-keep class co.burl.droid.PhoneKey { byte[] sign(byte[]); }

# Components Android instantiates from AndroidManifest.xml by name (plan 1507,
# SLEEP-2): the sync job and the notification's Cancel receiver. Without these
# R8 drops their constructors and Android cannot create them ("cannot be
# instantiated", found on the phone: the first Sync tap crashed the app).
-keep class co.burl.droid.SyncJobService { <init>(); }
-keep class co.burl.droid.SyncCancelReceiver { <init>(); }

# The provider of handed files, named in AndroidManifest.xml.
-keep class co.burl.droid.HandedOut$Provider { <init>(); }
