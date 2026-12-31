# burl's Android app (plan 1507, SLICE DROID-ENGINE): burl's own engine,
# cross-compiled to one static libburl.so, in a thin Kotlin shell that shows
# the phone's copy of a notebook in a WebView.
#
#   packages.burl-android-engine  libburl.so for arm64-v8a, every C library
#                                 static, exporting only its JNI functions
#   packages.burl-android         the APK, built without gradle (burl.apk,
#                                 test-signed, and burl-unsigned.apk)
#   packages.burl-android-signer  `just droid-sign`'s tool (REVIEW 1585)
#
#   checks.burl-android-guards    the APK's build without libburl.so: every
#                                 JVM test, R8 and the dex's size and keeps,
#                                 the icon, and the badging read back
#   checks.burl-android-engine    libburl.so itself, so a change to the backend
#                                 that the phone's Crystal build (-Dwithout_mt,
#                                 cross-compiled) cannot compile fails `just check`
#                                 and not only the APK build (DROIDBUILD, 2026-11-26)
#
# x86_64-linux only, which is where androidenv's SDK runs. The one check
# (burl-coordinator, 2026-11-23) runs what only an APK build ran before, so
# `just check` meets a failing JVM test, a dex over its limit, a keep R8
# dropped or a wrong version without anyone building the APK. It is the
# APK's own buildPhase, not a copy of it, and leaves out only the engine,
# whose Crystal cross-compile is the build's one expensive step.
#
# **The compiler is the root's.** The engine compiles with `pkgs.crystal`,
# which the root flake overlays to burl's 1.21.0 (`nix/crystal-pr/`). The
# spike built with nixpkgs' 1.19.1 instead and nobody noticed until the
# phone printed it, so this module takes the root's `pkgs` and nothing else
# for the compiler.
#
# **The unfree licence stays here.** The Android SDK and NDK are under
# Google's licence (accepted when Paul chose stack A, REVIEW 1512 item 1).
# They come from a nixpkgs import of this module's own, which allows
# exactly the twelve names below (traced off evaluation, 2026-11-18).
# The root's `pkgs` stays free.
#
# Measured on the spike (note 1558): NDK r27 is a 618 MiB download, and the
# whole SDK closure 3.8 GiB. One derivation, an i686 ncurses5 that
# androidenv's build-tools depend on, cannot build on the x86_64-only
# builders and builds locally.
{ inputs, ... }:
{
  perSystem = { pkgs, lib, system, burlVersion, ... }:
    let
      enabled = system == "x86_64-linux";

      # The APK's version, from VERSION like every other artifact (v1.76.0
      # attaches a signed APK to its tag; Paul's ruling). versionName is
      # VERSION itself; versionCode must only grow, so it is
      # major*10000 + minor*100 + patch (1.75.0 -> 17500), and a minor or
      # patch of 100 or more would break that order, so it stops the build.
      #
      # On master VERSION reads the next release with `-dev` (plan 282,
      # DEVVERSION): `1.82.0-dev` is versionName as written and versionCode
      # one below the release's (18199), so it sorts after every 1.81.x and
      # before 1.82.0, and installing the release over it still grows.
      apkVersion =
        let
          dev = lib.hasSuffix "-dev" burlVersion;
          parts = map lib.toInt (lib.splitString "." (lib.removeSuffix "-dev" burlVersion));
          major = builtins.elemAt parts 0;
          minor = builtins.elemAt parts 1;
          patch = builtins.elemAt parts 2;
        in
        assert lib.assertMsg (builtins.length parts == 3 && minor < 100 && patch < 100)
          "VERSION ${burlVersion} is not MAJOR.MINOR.PATCH (or that with -dev) with MINOR and PATCH under 100, so it has no versionCode";
        { name = burlVersion; code = toString (major * 10000 + minor * 100 + patch - (if dev then 1 else 0)); };

      unfreeNames = [
        "android-sdk-build-tools" "android-sdk-cmdline-tools" "android-sdk-ndk"
        "android-sdk-platforms" "android-sdk-platform-tools"
        "build-tools" "cmdline-tools" "ndk" "platforms" "platform-tools"
        # The NDK as nixpkgs' cross toolchain uses it.
        "aarch64-unknown-linux-android-ndk-toolchain"
        "aarch64-unknown-linux-android-ndk-toolchain-wrapper"
      ];
      androidPkgs = import inputs.nixpkgs {
        inherit system;
        config = {
          allowUnfreePredicate = p: builtins.elem (lib.getName p) unfreeNames;
          android_sdk.accept_license = true;
        };
      };

      # Paul's phone, an SM-S921U, runs Android 17 (API 37): the APK targets
      # it. Native code targets API 35, the highest NDK r27 knows.
      composed = androidPkgs.androidenv.composeAndroidPackages {
        platformVersions = [ "37.0" ];
        buildToolsVersions = [ "37.0.0" ];
        includeNDK = true;
        # The NDK pkgsCross.aarch64-android-prebuilt uses, so only one NDK.
        ndkVersions = [ "27.0.12077973" ];
        # The legacy tools and cmake each pull pkgsi686Linux deps.
        toolsVersion = null;
        includeCmake = false;
        abiVersions = [ "arm64-v8a" ];
        includeEmulator = false;
        includeSystemImages = false;
      };
      sdk = composed.androidsdk;
      sdkRoot = "${sdk}/libexec/android-sdk";

      # The C libraries the engine links, as static archives. Three need an
      # override to build for Android at this nixpkgs (note 1558, Q3).
      cross = androidPkgs.pkgsCross.aarch64-android-prebuilt;
      xcc = "${cross.stdenv.cc}/bin/aarch64-unknown-linux-android-cc";
      pic = o: { configureFlags = (o.configureFlags or [ ]) ++ [ "--with-pic" ]; };
      gc = (cross.boehmgc.override { enableStatic = true; }).overrideAttrs pic;
      # sljit's sealloc calls secure_getenv, which bionic lacks; libtool's
      # version script names _init/_fini, which lld refuses unless told.
      pcre2 = (cross.pcre2.override { withJitSealloc = false; }).overrideAttrs (o: (pic o) // {
        configureFlags = (pic o).configureFlags ++ [ "LDFLAGS=-Wl,--undefined-version" ];
        dontDisableStatic = true;
      });
      # --with-tcl cross-builds tcl, whose tzdata fails on bionic.
      sqlite = ((cross.sqlite.override { tcl = androidPkgs.tcl; }).overrideAttrs (o: {
        configureFlags = map (f: if lib.hasPrefix "--with-tcl" f then "--disable-tcl" else f) o.configureFlags;
        dontDisableStatic = true;
      }));
      # include/internal/ktls.h does not build against bionic.
      openssl = cross.openssl.override { enableKTLS = false; static = true; };
      zlib = cross.zlib.static;
      cmark = cross.cmark-gfm;

      crystalTarget = "aarch64-linux-android35";
      # 16 KB pages, so the library also loads on a 16 KB-page kernel.
      soFlags = "-Wl,-z,max-page-size=16384";

      engine = pkgs.stdenv.mkDerivation {
        pname = "burl-android-engine";
        version = "0.1.0";
        src = lib.fileset.toSource {
          root = ../.;
          fileset = lib.fileset.unions [
            ../backend/src ../backend/shard.yml ../backend/shard.lock ../backend/db/schema.sql
            ./src/libburl.cr ./exports.map
          ];
        };
        nativeBuildInputs = [ pkgs.crystal ];
        buildPhase = ''
          export HOME=$TMPDIR CRYSTAL_CACHE_DIR=$TMPDIR/crystal-cache
          # A new engine draws every published page once (HtmlExport::RENDERER).
          export BURL_BUILD_STAMP=$out
          cd backend
          ${(import ../backend/shards.nix { inherit pkgs lib; }).vendorShards}
          chmod -R u+w lib/cmark/ext src
          cp -f ${cmark}/lib/libcmark-gfm.a ${cmark}/lib/libcmark-gfm-extensions.a lib/cmark/ext/
          cp ../android/src/libburl.cr src/libburl.cr
          crystal --version
          # -Dwithout_mt: the legacy scheduler, one OS thread (ADR-0049's
          # option (ii)). Under 1.21's execution contexts a scheduler blocked
          # in a syscall is handed to another thread, and the fiber running a
          # JNI call goes with it: on the S24 a pull's file I/O ended on
          # "DEFAULT-0", and NewStringUTF there aborted the app (CheckJNI,
          # 2026-11-19, DROID-PULL's device test). libburl.cr refuses to
          # compile without it.
          crystal build --cross-compile --target ${crystalTarget} --release -Dwithout_mt src/libburl.cr -o libburl
          archives="${lib.getLib sqlite}/lib/libsqlite3.a ${lib.getLib openssl}/lib/libssl.a \
            ${lib.getLib openssl}/lib/libcrypto.a ${lib.getLib pcre2}/lib/libpcre2-8.a \
            ${lib.getLib gc}/lib/libgc.a ${zlib}/lib/libz.a"
          for a in $archives; do test -f "$a" || { echo "MISSING static archive: $a"; exit 1; }; done
          # The version script exports only the JNI functions; every C
          # library and every Crystal global stays inside the library.
          ${xcc} -shared -o libburl.so libburl.o -Wl,-soname,libburl.so ${soFlags} \
            -Wl,--version-script=../android/exports.map -Wl,--gc-sections \
            lib/cmark/ext/libcmark-gfm-extensions.a lib/cmark/ext/libcmark-gfm.a \
            $archives -ldl -lm
        '';
        installPhase = "mkdir -p $out/lib && cp libburl.so $out/lib/";
        dontStrip = true;
        dontPatchELF = true;
      };

      # The APK. `mutant` builds a deliberately weakened copy for the device
      # test of burl-support2's finding F1, and nothing else: each turns
      # defences off by the markers in MainActivity.kt, so a web page can load
      # (the app holds INTERNET since DROID-PULL, for the engine's socket).
      #   "guard-only"   no link policy, no network block: only the bridge's
      #                  own check stands between a web page and an answer.
      #   "no-defences"  that, with the bridge's check gone too. The control:
      #                  if this one writes no answer, the test proves nothing.
      # They are passthru attributes of packages.burl-android, never packages.
      #
      # `dev` builds the side-by-side test app (burl-coordinator, 2026-11-22):
      # package co.burl.droid.dev, labeled "burl dev", with no burl:// link
      # handler. Android keeps an app's files per package, so it installs
      # beside Paul's app with its own empty data and never opens his
      # notebooks. A test of a master build on a phone whose real copy is an
      # older format must never replace the app (an install keeps the data,
      # and a newer build migrates it one way). The Kotlin classes keep their
      # co.burl.droid names, which libburl.so's JNI names depend on; only the
      # manifest's package is renamed.
      #
      # `guards` builds checks.burl-android-guards: the same phase with no
      # libburl.so in the APK, ending at the badging read back. `fault` plants
      # one failure for a guard to catch (its passthru.faults, never checks):
      #   "big-dex"       R8 keeps all of kotlin-stdlib: the size limit fails
      #   "dropped-keep"  the sync job's keep rule removed: its constructor goes
      #   "any-local-page" every local file counts as a page: LinkPolicyTest fails
      #   "early-notice"  the kept-answers notice said before the pages are written
      #   "raw-page-url"  a page's address made by pasting the file name: PageUrlTest fails
      #   "white-status-icons" the theme does not ask for dark icons: the resources read back fails
      #   "failing-test"  a c6 sentence changed: MobileTest fails
      #   "wrong-badging" linked with versionCode 1: the badging read back fails
      #   "debuggable"    the release manifest sets debuggable: the badging read back fails
      #   "backup"        allowBackup true: the manifest read back fails
      #   "exported-alias" the PendingIntent alias exported: the manifest read back fails
      #   "recreate-on-rotate" no configChanges on the activity: the manifest read back fails
      #   "shared-provider" the provider of handed files exported: the manifest read back fails
      mkApkWith = { mutant ? null, dev ? false, guards ? false, fault ? null }: pkgs.stdenv.mkDerivation {
        pname = (if guards then "burl-android-guards" else "burl-android")
          + lib.optionalString (fault != null) "-fault-${fault}"
          + lib.optionalString (mutant != null) "-mutant-${mutant}"
          + lib.optionalString dev "-dev";
        version = apkVersion.name;
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [ ./app ./test ];
        };
        nativeBuildInputs = [ pkgs.kotlin pkgs.jdk17 pkgs.zip pkgs.librsvg pkgs.xmlstarlet ];
        # burl's one icon (REVIEW 1649): the launcher's layers are made from
        # it below, so the phone's icon cannot drift from the desktop's.
        iconSvg = ../ui/assets/burl.svg;
        postPatch = lib.optionalString (mutant != null) ''
          f=app/src/co/burl/droid/MainActivity.kt
          substituteInPlace $f \
            --replace-fail 'if (LinkPolicy.mayShow(url, pagesDir)) return false // NAV-POLICY' 'return false // NAV-POLICY off (mutant)' \
            --replace-fail 'web.settings.blockNetworkLoads = true // NET-BLOCK' 'web.settings.blockNetworkLoads = false // NET-BLOCK off (mutant)'
        '' + lib.optionalString (mutant == "no-defences") ''
          substituteInPlace $f \
            --replace-fail 'if (!LinkPolicy.isPage(page, pagesDir)) { // BRIDGE-GUARD' 'if (false) { // BRIDGE-GUARD off (mutant)' \
            --replace-fail 'if (!LinkPolicy.isPage(page, pagesFor(at).path)) { // BRIDGE-GUARD' 'if (false) { // BRIDGE-GUARD off (mutant)'
        '' + lib.optionalString dev ''
          # The label, and no burl:// handler (the only intent-filter with
          # data): two apps answering the scheme would split Paul's links.
          # The dev app alone is debuggable, so `adb shell run-as` reaches
          # its files and never the release app's (plan 1967, pass 6, L1).
          substituteInPlace app/AndroidManifest.xml --replace-fail 'android:label="burl"' 'android:label="burl dev" android:debuggable="true"'
          xmlstarlet ed -d '//intent-filter[data]' app/AndroidManifest.xml > manifest-dev.xml
          mv manifest-dev.xml app/AndroidManifest.xml
          ! grep -q 'android:scheme' app/AndroidManifest.xml
          substituteInPlace app/AndroidManifest.xml --replace-fail 'android:authorities="co.burl.droid.files"' 'android:authorities="co.burl.droid.dev.files"'
        '' + lib.optionalString (fault == "debuggable") ''
          substituteInPlace app/AndroidManifest.xml --replace-fail 'android:allowBackup="false"' 'android:allowBackup="false" android:debuggable="true"'
        '' + lib.optionalString (fault == "backup") ''
          substituteInPlace app/AndroidManifest.xml --replace-fail 'android:allowBackup="false"' 'android:allowBackup="true"'
        '' + lib.optionalString (fault == "exported-alias") ''
          sed -i '/<activity-alias/,/\/>/ s/android:exported="false"/android:exported="true"/' app/AndroidManifest.xml
          grep -A2 '<activity-alias' app/AndroidManifest.xml | grep -q 'exported="true"'
        '' + lib.optionalString (fault == "recreate-on-rotate") ''
          substituteInPlace app/AndroidManifest.xml \
            --replace-fail 'android:configChanges="orientation|screenSize|screenLayout|smallestScreenSize"' ""
        '' + lib.optionalString (fault == "shared-provider") ''
          sed -i '/<provider/,/\/>/ s/android:exported="false"/android:exported="true"/' app/AndroidManifest.xml
          grep -A3 '<provider' app/AndroidManifest.xml | grep -q 'exported="true"'
        '' + lib.optionalString (fault == "big-dex") ''
          echo '-keep class kotlin.** { *; }' >> app/proguard-rules.pro
        '' + lib.optionalString (fault == "dropped-keep") ''
          grep -q '^-keep class co.burl.droid.SyncJobService' app/proguard-rules.pro
          sed -i '/^-keep class co.burl.droid.SyncJobService/d' app/proguard-rules.pro
          ! grep -q 'SyncJobService' app/proguard-rules.pro
        '' + lib.optionalString (fault == "any-local-page") ''
          substituteInPlace app/src/co/burl/droid/LinkPolicy.kt \
            --replace-fail 'fun isPage(url: String?, pagesDir: String): Boolean {' 'fun isPage(url: String?, pagesDir: String): Boolean { if (true) return isLocal(url, pagesDir)'
        '' + lib.optionalString (fault == "white-status-icons") ''
          substituteInPlace app/res/values/themes.xml \
            --replace-fail 'windowLightStatusBar">true<' 'windowLightStatusBar">false<'
        '' + lib.optionalString (fault == "early-notice") ''
          sed -i 's/^        if (!quiet) publishAndShow()$/        tellKept(offerNote = !quiet)\n&/' app/src/co/burl/droid/MainActivity.kt
          [ "$(grep -c '^        tellKept(' app/src/co/burl/droid/MainActivity.kt)" = 2 ]
        '' + lib.optionalString (fault == "raw-page-url") ''
          sed -i 's|val out = StringBuilder("file://")|return "file://" + path\n&|' app/src/co/burl/droid/PageUrl.kt
          grep -q 'return "file://" + path' app/src/co/burl/droid/PageUrl.kt
        '' + lib.optionalString (fault == "failing-test") ''
          substituteInPlace app/src/co/burl/droid/SyncWords.kt \
            --replace-fail '"The code changed: type the one $home shows now."' '"The code changed (fault)."'
        '';
        buildPhase = ''
          export HOME=$TMPDIR
          BT=$(echo ${sdkRoot}/build-tools/*)
          JAR=$(echo ${sdkRoot}/platforms/*/android.jar)
          # The phone key's two byte formats (DROID-KEY, note 1624).
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/KeyFormats.kt test/KeyFormatsTest.kt -d keyformats-test.jar
          java -cp keyformats-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar KeyFormatsTestKt
          # The words and decisions behind frames k1-k9 (REVIEW 1625).
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/KeyWords.kt app/src/co/burl/droid/KeyFormats.kt \
            test/KeyWordsTest.kt -d keywords-test.jar
          java -cp keywords-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar KeyWordsTestKt
          # The chip's and the tree header's words (DROID-SCREENS).
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/CopyAge.kt test/CopyAgeTest.kt -d copyage-test.jar
          java -cp copyage-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar CopyAgeTestKt
          # The tree drawer's rows and badges (DROID-SCREENS).
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/TreeModel.kt app/src/co/burl/droid/BurlLink.kt app/src/co/burl/droid/Patterns.kt test/TreeModelTest.kt -d tree-test.jar
          java -cp tree-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar TreeModelTestKt
          # Which strings open as burl links, and what a page searches for.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/BurlLink.kt app/src/co/burl/droid/Patterns.kt test/BurlLinkTest.kt -d link-test.jar
          java -cp link-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar BurlLinkTestKt
          # The link policy's own test, on the JVM, before anything is
          # packaged: a wrong answer fails the build.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/LinkPolicy.kt test/LinkPolicyTest.kt -d policy-test.jar
          java -cp policy-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar LinkPolicyTestKt
          # What a tapped attached file becomes, and what another app can reach.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/HandOver.kt app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/LinkPolicy.kt app/src/co/burl/droid/Patterns.kt \
            test/HandOverTest.kt -d handover-test.jar
          java -cp handover-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar HandOverTestKt
          # DROID-IMAGE's decisions (which pictures, what a swipe means).
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/Pictures.kt app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/LinkPolicy.kt app/src/co/burl/droid/HandOver.kt app/src/co/burl/droid/Patterns.kt \
            test/PicturesTest.kt -d pictures-test.jar
          java -cp pictures-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar PicturesTestKt
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/TapGate.kt test/TapGateTest.kt -d tapgate-test.jar
          java -cp tapgate-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar TapGateTestKt
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/SyncOutcome.kt app/src/co/burl/droid/Patterns.kt test/SyncOutcomeTest.kt -d syncoutcome-test.jar
          java -cp syncoutcome-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar SyncOutcomeTestKt
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/LocalNetwork.kt test/LocalNetworkTest.kt -d localnet-test.jar
          java -cp localnet-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar LocalNetworkTestKt
          # REVIEW 1588's screens: the bell, the answer sheet, sync's words and
          # the four gestures (DROID-SCREENS).
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/BellModel.kt app/src/co/burl/droid/AnswerModel.kt \
            app/src/co/burl/droid/SyncWords.kt app/src/co/burl/droid/Gestures.kt app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/TreeModel.kt \
            app/src/co/burl/droid/BurlLink.kt app/src/co/burl/droid/Patterns.kt test/MobileTest.kt -d mobile-test.jar
          java -cp mobile-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar MobileTestKt
          # Which intents' sync extras MainActivity acts on.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/SyncEntryActs.kt test/SyncEntryActsTest.kt -d syncentry-test.jar
          java -cp syncentry-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar SyncEntryActsTestKt
          # LINKALL: which notebook a burl link opens in.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/LinkSearch.kt app/src/co/burl/droid/BurlLink.kt \
            app/src/co/burl/droid/Patterns.kt test/LinkSearchTest.kt -d linksearch-test.jar
          java -cp linksearch-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar LinkSearchTestKt
          # DROID-MULTI: the notebook index and the words of m1-m6 and m3r.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/Notebooks.kt app/src/co/burl/droid/Found.kt \
            app/src/co/burl/droid/Patterns.kt test/NotebooksTest.kt -d notebooks-test.jar
          java -cp notebooks-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar NotebooksTestKt
          # PHONECODE: what the Show a code sheet says.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/CodeSheet.kt app/src/co/burl/droid/Notebooks.kt \
            app/src/co/burl/droid/Found.kt app/src/co/burl/droid/Patterns.kt test/CodeSheetTest.kt -d codesheet-test.jar
          java -cp codesheet-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar CodeSheetTestKt
          # The fixes from the S24's first run (DROID-SCREENS, note 1564):
          # one engine thread per process (D8), and a sheet whose content
          # scrolls to the screen's foot (D4).
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/EngineThread.kt test/EngineThreadTest.kt -d engine-test.jar
          java -cp engine-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar EngineThreadTestKt
          # SLEEP-1: a sync belongs to the process, not to the Activity.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/SyncRunner.kt test/SyncRunnerTest.kt -d syncrunner-test.jar
          java -cp syncrunner-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar SyncRunnerTestKt
          # M8 (REVIEW 1908 item 4): syncs wait their turn, and Sync all walks the list.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/SyncQueue.kt test/SyncQueueTest.kt -d syncqueue-test.jar
          java -cp syncqueue-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar SyncQueueTestKt
          # Plan 247 slice B2: a copy is compacted when a line of syncs ends and when the app leaves the screen.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/CompactionDue.kt test/CompactionDueTest.kt -d compaction-test.jar
          java -cp compaction-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar CompactionDueTestKt
          # REMARKS (REVIEW 1908 items 5-8): which lines are marked, a line's remarks, their words.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/RemarkModel.kt test/RemarkModelTest.kt -d remark-test.jar
          java -cp remark-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar RemarkModelTestKt
          # PHONEQUEUE P5 (REVIEW 2055 items 7b, 12): the conflict strip's and sheet's words and steps.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/ConflictModel.kt test/ConflictModelTest.kt -d conflict-test.jar
          java -cp conflict-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar ConflictModelTestKt
          # A page is named after its note's title, which may hold '#', '?'
          # or '%': only PageUrl makes a page's address or reads one.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/LinkPolicy.kt \
            app/src/co/burl/droid/ReadingPlace.kt app/src/co/burl/droid/TreeModel.kt app/src/co/burl/droid/BurlLink.kt \
            app/src/co/burl/droid/Patterns.kt test/PageUrlTest.kt -d pageurl-test.jar
          LANG=C.UTF-8 java -Dsun.jnu.encoding=UTF-8 -Dfile.encoding=UTF-8 -cp pageurl-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar PageUrlTestKt
          if grep -n '"file://\|URLDecoder' app/src/co/burl/droid/*.kt | grep -v '/PageUrl.kt:'; then
            echo 'a page address is made or read outside PageUrl'; exit 1
          fi
          # The kept-answers notice offers to open a note's page, so it is said
          # after the pages are written, and has no button on a quiet open.
          open=$(sed -n '/private fun openNotebook(/,/^    }/p' app/src/co/burl/droid/MainActivity.kt)
          [ "$(grep -n 'publishAndShow()' <<< "$open" | head -1 | cut -d: -f1)" -lt "$(grep -n '^        tellKept(' <<< "$open" | head -1 | cut -d: -f1)" ] \
            || { echo 'the kept-answers notice is said before the pages are written'; exit 1; }
          grep -q 'if (offerNote && answers == 1)' app/src/co/burl/droid/MainActivity.kt \
            || { echo 'the kept-answers notice offers a page on a quiet open'; exit 1; }
          # The bar a sync ended with closes when that sync's details are opened.
          entry=$(sed -n '/private fun openEntry(/,/^    }/p' app/src/co/burl/droid/MainActivity.kt)
          grep -q 'clearFoot()' <<< "$entry" \
            || { echo 'the bar of a sync stays over the details it opens'; exit 1; }
          # Item 6: Remark stays in the page's text menu through the WebView's rebuilds (run (d)).
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/RemarkMenu.kt test/RemarkMenuTest.kt -d remarkmenu-test.jar
          java -cp remarkmenu-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar RemarkMenuTestKt
          # M7 (REVIEW 1908 item 4b): another notebook reads from its own pages while one syncs.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/MidSync.kt test/MidSyncTest.kt -d midsync-test.jar
          java -cp midsync-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar MidSyncTestKt
          # Answers given while another notebook syncs: kept, then written.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/Given.kt test/GivenTest.kt -d given-test.jar
          java -cp given-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar GivenTestKt
          # SLEEP-3: the first sync asks about notifications once.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/NotifyAsk.kt app/src/co/burl/droid/SyncWords.kt app/src/co/burl/droid/SyncOutcome.kt app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/TreeModel.kt app/src/co/burl/droid/BurlLink.kt app/src/co/burl/droid/Patterns.kt test/NotifyAskTest.kt -d notifyask-test.jar
          java -cp notifyask-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar NotifyAskTestKt
          # SLEEP-2: the words of the sync's notifications.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/SyncNotice.kt app/src/co/burl/droid/SyncWords.kt app/src/co/burl/droid/SyncOutcome.kt app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/TreeModel.kt app/src/co/burl/droid/BurlLink.kt app/src/co/burl/droid/Patterns.kt test/SyncNoticeTest.kt -d syncnotice-test.jar
          java -cp syncnotice-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar SyncNoticeTestKt
          # SYNCLOG: one entry per sync, the newest 200 kept.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/SyncLog.kt app/src/co/burl/droid/SyncWords.kt app/src/co/burl/droid/SyncOutcome.kt app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/TreeModel.kt app/src/co/burl/droid/BurlLink.kt app/src/co/burl/droid/Patterns.kt test/SyncLogTest.kt -d synclog-test.jar
          java -cp synclog-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar SyncLogTestKt
          # Phone outcomes review (plan 1507): back-to-back outcomes as one summary.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/OutcomeSummary.kt app/src/co/burl/droid/SyncWords.kt app/src/co/burl/droid/SyncOutcome.kt app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/TreeModel.kt app/src/co/burl/droid/BurlLink.kt app/src/co/burl/droid/Patterns.kt test/OutcomeSummaryTest.kt -d outcomesummary-test.jar
          java -cp outcomesummary-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar OutcomeSummaryTestKt
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/SheetGeometry.kt test/SheetGeometryTest.kt -d sheet-test.jar
          java -cp sheet-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar SheetGeometryTestKt
          # ROTATEROOT: a new Activity opens at the note the old one saved.
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/ReadingPlace.kt app/src/co/burl/droid/PageGone.kt app/src/co/burl/droid/PageUrl.kt app/src/co/burl/droid/LinkPolicy.kt \
            test/ReadingPlaceTest.kt -d readingplace-test.jar
          java -cp readingplace-test.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar ReadingPlaceTestKt
          # Every regex the app compiles, compiled again with ICU4C, the
          # engine under Android's java.util.regex (D3: a `}` the JVM took
          # crashed the phone). A pattern outside Patterns.kt would escape
          # the check, so one fails the build.
          if grep -rnE 'Regex\("|toRegex\(|Pattern\.compile' app/src --include=*.kt | grep -v '/Patterns.kt:'; then
            echo "a regex outside Patterns.kt: add it there, so ICU compiles it" >&2
            exit 1
          fi
          kotlinc -no-reflect -jvm-target 17 app/src/co/burl/droid/Patterns.kt test/PatternsList.kt -d patterns.jar
          java -cp patterns.jar:${pkgs.kotlin}/lib/kotlin-stdlib.jar PatternsListKt > patterns.txt
          $CC -I${pkgs.icu.dev}/include test/icu_check.c -L${pkgs.icu}/lib -licui18n -licuuc -o icu-check
          LD_LIBRARY_PATH=${pkgs.icu}/lib ./icu-check < patterns.txt
          cd app
          kotlinc -no-reflect -jvm-target 17 -cp "$JAR" src -d classes.jar
          mkdir dex
          # R8, not d8: it keeps what proguard-rules.pro names and drops the
          # rest of kotlin-stdlib (plan 1507, Backlog). The dex is held under
          # 560000 bytes, so a change that pulls the stdlib back in fails here.
          java -cp $BT/lib/d8.jar com.android.tools.r8.R8 --release --min-api 35 --lib "$JAR" \
            --pg-conf proguard-rules.pro --output dex classes.jar ${pkgs.kotlin}/lib/kotlin-stdlib.jar
          dex=$(stat -c %s dex/classes.dex)
          echo "classes.dex: $dex bytes"
          [ "$dex" -lt 560000 ] || { echo "classes.dex is $dex bytes, over the 560000 the APK is held to"; exit 1; }
          # What R8 must not drop, read back off the dex: the bridge's runtime
          # annotation (without it the WebView exposes no method, and no tap
          # answers) and Engine's JNI methods, which libburl.so finds by name.
          $BT/dexdump -a dex/classes.dex > dex.txt
          grep -q 'VISIBILITY_RUNTIME Landroid/webkit/JavascriptInterface;' dex.txt \
            || { echo "R8 dropped the bridge's @JavascriptInterface"; exit 1; }
          # The names come from Engine's own `external fun`s, so a method
          # added there is checked here without anyone editing a list (a fixed
          # list of 8 missed DROID-SCREENS' held, tree and land). An empty or
          # short read fails rather than checking nothing.
          ms=$(sed -n 's/^ *external fun \([A-Za-z0-9_]*\)(.*/\1/p' src/co/burl/droid/MainActivity.kt)
          n=$(echo "$ms" | grep -c .)
          [ "$n" -ge 8 ] && echo "$ms" | grep -qx open \
            || { echo "read $n of Engine's external funs off MainActivity.kt, expected 8 or more"; exit 1; }
          for m in $ms; do
            awk -v m="$m" '/Class descriptor/ { inside = /Lco\/burl\/droid\/Engine;/ } inside && $0 ~ "name *: \x27" m "\x27" { found = 1 } END { exit !found }' dex.txt \
              || { echo "R8 dropped Engine.$m, which libburl.so's JNI names"; exit 1; }
          done
          # libburl looks up PullProgress.onProgress(long, long) by name.
          awk '/Class descriptor/ { inside = /Lco\/burl\/droid\/PullProgress;/ } inside && /name *: \x27onProgress\x27/ { found = 1 } END { exit !found }' dex.txt \
            || { echo "R8 dropped PullProgress.onProgress, which libburl calls by name"; exit 1; }
          # And PhoneKey.sign(byte[]) (DROID-KEY).
          awk '/Class descriptor/ { inside = /Lco\/burl\/droid\/PhoneKey;/ } inside && /name *: \x27sign\x27/ { found = 1 } END { exit !found }' dex.txt \
            || { echo "R8 dropped PhoneKey.sign, which libburl calls by name"; exit 1; }
          # Every component the manifest names must keep its no-argument constructor,
          # which Android calls by reflection: read back off the dex, for each
          # <service> and <receiver> the manifest declares.
          comps=$(sed -n 's/.*<\(service\|receiver\)[^>]*android:name="\.\([A-Za-z0-9_]*\)".*/\2/p' AndroidManifest.xml)
          [ -n "$comps" ] || { echo "read no <service> or <receiver> off AndroidManifest.xml"; exit 1; }
          for c in $comps; do
            awk -v c="$c" '/Class descriptor/ { inside = ($0 ~ "Lco/burl/droid/" c ";") } inside && /name *: '"'"'<init>'"'"'/ { found = 1 } END { exit !found }' dex.txt \
              || { echo "R8 dropped $c's constructor, which Android calls to create the manifest component"; exit 1; }
          done
          echo "dex keeps the bridge's annotation, Engine's $n JNI methods ("$ms"), PullProgress.onProgress and PhoneKey.sign"
          # The launcher icon's three layers, from ui/assets/burl.svg's two
          # groups (REVIEW 1649, Paul: B). An adaptive layer is 108 units with
          # the middle 72 shown, so the 224-unit card becomes the middle of a
          # 336-unit canvas (viewBox -40 -40 336 336). The background is the
          # card made full bleed, since the launcher draws the shape; the
          # foreground is the rings as cut in the svg; the monochrome is the
          # foreground again, whose alpha a themed icon tints.
          ns='-N s=http://www.w3.org/2000/svg'
          xmlstarlet ed $ns -d '//s:g[@id="foreground"]' -u '/s:svg/@viewBox' -v '-40 -40 336 336' \
            -u '//s:rect[@id="card-face"]/@x' -v -40 -u '//s:rect[@id="card-face"]/@y' -v -40 \
            -u '//s:rect[@id="card-face"]/@width' -v 336 -u '//s:rect[@id="card-face"]/@height' -v 336 \
            -d '//s:rect[@id="card-face"]/@rx' $iconSvg > ic-background.svg
          xmlstarlet ed $ns -d '//s:g[@id="background"]' -u '/s:svg/@viewBox' -v '-40 -40 336 336' $iconSvg > ic-foreground.svg
          grep -q 'card-face' ic-background.svg && ! grep -q 'card-face' ic-foreground.svg \
            || { echo "ui/assets/burl.svg lost its background or foreground group"; exit 1; }
          for d in mdpi:108 hdpi:162 xhdpi:216 xxhdpi:324 xxxhdpi:432; do
            mkdir -p res/mipmap-''${d%%:*}
            rsvg-convert -w ''${d##*:} -h ''${d##*:} -o res/mipmap-''${d%%:*}/ic_launcher_background.png ic-background.svg
            rsvg-convert -w ''${d##*:} -h ''${d##*:} -o res/mipmap-''${d%%:*}/ic_launcher_foreground.png ic-foreground.svg
            cp res/mipmap-''${d%%:*}/ic_launcher_foreground.png res/mipmap-''${d%%:*}/ic_launcher_monochrome.png
          done
          $BT/aapt2 compile --dir res -o res.zip
          $BT/aapt2 link -o base.apk -I "$JAR" --manifest AndroidManifest.xml res.zip \
            --min-sdk-version 35 --target-sdk-version 37 \
            ${lib.optionalString dev "--rename-manifest-package co.burl.droid.dev"} \
            --version-code ${if fault == "wrong-badging" then "1" else apkVersion.code} --version-name ${apkVersion.name}
          (cd dex && zip -q ../base.apk classes*.dex)
        '' + lib.optionalString (!guards) ''
          mkdir -p lib/arm64-v8a && cp ${engine}/lib/libburl.so lib/arm64-v8a/
          zip -q -0 base.apk lib/arm64-v8a/libburl.so
        '' + ''
          $BT/zipalign -P 16 -f 4 base.apk aligned.apk
          # A throwaway key made in the build, readable in the store, for
          # test installs: every build signs with a new one, so an install
          # over an earlier build fails (`adb uninstall co.burl.droid`
          # first). The app Paul uses is signed after the build instead,
          # from burl-unsigned.apk, by `just droid-sign` with the one
          # release key (REVIEW 1585).
          keytool -genkeypair -keystore build.jks -storepass burlbuild -keypass burlbuild \
            -alias burl -keyalg RSA -keysize 2048 -validity 365 -dname CN=burl-build
          $BT/apksigner sign --ks build.jks --ks-pass pass:burlbuild --out burl.apk aligned.apk
          $BT/apksigner verify burl.apk
          # The version a phone shows and compares on install, read back
          # out of the built APK, not trusted from the link's flags.
          $BT/aapt2 dump badging burl.apk > badging.txt
          grep -q "versionCode='${apkVersion.code}' versionName='${apkVersion.name}'" badging.txt \
            || { echo "the APK says $(grep -o "versionCode='[^']*' versionName='[^']*'" badging.txt), not versionCode='${apkVersion.code}' versionName='${apkVersion.name}' from VERSION"; exit 1; }
          echo "the APK is versionName ${apkVersion.name}, versionCode ${apkVersion.code}"
          # burl's own icon (REVIEW 1649, Paul: B), an adaptive icon whose
          # layers come from ui/assets/burl.svg: the launcher entry names it.
          # The package and label say which app this is, read off the built
          # APK: the dev app must never carry the real app's package.
          grep -q "^package: name='${if dev then "co.burl.droid.dev" else "co.burl.droid"}' " badging.txt \
            || { echo "the APK's package is not ${if dev then "co.burl.droid.dev" else "co.burl.droid"}: $(grep '^package:' badging.txt)"; exit 1; }
          grep -q "^application: label='${if dev then "burl dev" else "burl"}' icon='res/mipmap-anydpi-v26/ic_launcher.xml'" badging.txt \
            || { echo "the APK names no adaptive launcher icon: $(grep '^application:' badging.txt)"; exit 1; }
          echo "the APK's icon is the adaptive res/mipmap-anydpi-v26/ic_launcher.xml"
          # Plan 1967, pass 6, L1 to L3, read back off the built APK: only the
          # dev app is debuggable, nothing is backed up, and burl's own
          # PendingIntents come in through a non-exported alias of the
          # exported activity.
          ${if dev
            then "grep -q '^application-debuggable' badging.txt || { echo 'the dev APK is not debuggable'; exit 1; }"
            else "! grep -q '^application-debuggable' badging.txt || { echo 'the release APK is debuggable: run-as would read its notebooks'; exit 1; }"}
          $BT/aapt2 dump xmltree --file AndroidManifest.xml burl.apk > manifest.txt
          grep -q 'allowBackup.*=false' manifest.txt \
            || { echo 'the APK allows backup of the notebooks and pairings'; exit 1; }
          grep -A4 'E: activity-alias' manifest.txt | grep -q 'exported.*=false' \
            || { echo 'the activity-alias for burl PendingIntents is missing or exported'; exit 1; }
          # A file is handed to another app through burl's own provider: not
          # exported, reachable only by a grant for one address. And nothing
          # burl takes from other apps is a file or a kind of file.
          provider=$(awk '/E: provider /{a=1;print;next} /E: /{a=0} a' manifest.txt)
          grep -q 'exported.*=false' <<< "$provider" \
            || { echo 'the provider of handed files is missing or exported'; exit 1; }
          grep -q 'grantUriPermissions.*=true' <<< "$provider" \
            || { echo 'the provider of handed files cannot grant a read'; exit 1; }
          grep -q 'authorities.*="${if dev then "co.burl.droid.dev" else "co.burl.droid"}.files"' <<< "$provider" \
            || { echo "the provider's authority is not this app's: $(grep authorities <<< "$provider")"; exit 1; }
          taken=$(awk '/E: intent-filter /{a=1;next} /E: / && !/E: (action|category|data) /{a=0} a' manifest.txt)
          ! grep -E 'mimeType|:scheme\(0x[0-9a-f]*\)="(content|file)"' <<< "$taken" \
            || { echo 'burl takes files from other apps, so a handed file could come back to it'; exit 1; }
          echo "handed files leave through a provider that is not exported"
          # ROTATEROOT: the activity is kept when the phone turns, so the
          # note, its scroll, an open sheet and typed text stay. Android
          # recreates it unless configChanges has both orientation (0x80)
          # and screenSize (0x400).
          changes=$(awk '/E: activity /{a=1;next} /E: /{a=0} a' manifest.txt | grep -o 'configChanges([^)]*)=.*' | grep -o '0x[0-9a-f]*$' || true)
          (( (''${changes:-0} & 0x480) == 0x480 )) \
            || { echo "the activity is recreated when the phone turns: configChanges is ''${changes:-unset}, not orientation|screenSize"; exit 1; }
          echo "the activity keeps itself through a rotation (configChanges $changes)"
          # The app is light and draws behind the status bar, so the theme its
          # manifest names asks for dark status bar icons (0x010104e0 is
          # windowLightStatusBar).
          theme=$(grep -o 'android:theme(0x01010000)=@0x[0-9a-f]*' manifest.txt | head -n 1 | grep -o '0x[0-9a-f]*$' || true)
          $BT/aapt2 dump resources burl.apk > resources.txt
          awk -v id="$theme" '$1 == "resource" { on = ($2 == id) } on' resources.txt | grep -q '0x010104e0=true' \
            || { echo "the app's theme ($theme) does not ask for dark status bar icons"; exit 1; }
          echo "the status bar's icons are dark"
        '';
        installPhase = if guards
          then "mkdir -p $out && { echo \"classes.dex: $dex bytes\"; grep -E '^(package|application):' badging.txt; } > $out/guards.txt"
          else "mkdir -p $out && cp burl.apk $out/ && cp aligned.apk $out/burl-unsigned.apk";
      };
      mkApk = mutant: dev: mkApkWith { inherit mutant dev; };
      # `just droid-sign`'s tool: sign.sh with the SDK's apksigner and the
      # JDK's keytool (REVIEW 1585: Paul, "Sign after the build"). The key
      # never passes through here; the harness signs with throwaway keys in
      # the build's own temp directory, and a failure stops the build.
      signer = pkgs.stdenv.mkDerivation {
        pname = "burl-android-signer";
        version = "0.1.0";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [ ./sign.sh ./test/sign-test.sh ];
        };
        nativeBuildInputs = [ pkgs.makeWrapper pkgs.jdk17 ];
        dontBuild = true;
        installPhase = ''
          BT=$(echo ${sdkRoot}/build-tools/*)
          install -Dm755 sign.sh $out/libexec/burl-android-sign
          makeWrapper ${pkgs.bash}/bin/bash $out/bin/burl-android-sign \
            --add-flags $out/libexec/burl-android-sign \
            --set APKSIGNER $BT/apksigner --set KEYTOOL ${pkgs.jdk17}/bin/keytool \
            --prefix PATH : ${lib.makeBinPath [ pkgs.coreutils pkgs.gnused pkgs.jdk17 ]}
        '';
        doInstallCheck = true;
        installCheckPhase = ''
          export HOME=$TMPDIR
          bash test/sign-test.sh $out/bin/burl-android-sign \
            $(echo ${sdkRoot}/build-tools/*) $(echo ${sdkRoot}/platforms/*/android.jar)
        '';
      };
      # A throwaway Keystore probe (SLICE DROID-KEY, step 1): package
      # co.burl.keyprobe, so it installs beside the app and never touches it.
      # Test-signed with a throwaway key; uninstall it after the run. It
      # compiles the app's own PhoneKey.kt and KeyFormats.kt, so a device
      # run checks the class the app uses, in a package that holds none of
      # Paul's data.
      keyprobe = pkgs.stdenv.mkDerivation {
        pname = "burl-android-keyprobe";
        version = "0.1.0";
        src = lib.fileset.toSource {
          root = ./.;
          fileset = lib.fileset.unions [ ./keyprobe ./app/src/co/burl/droid/PhoneKey.kt ./app/src/co/burl/droid/KeyFormats.kt ];
        };
        nativeBuildInputs = [ pkgs.kotlin pkgs.jdk17 pkgs.zip ];
        buildPhase = ''
          export HOME=$TMPDIR
          BT=$(echo ${sdkRoot}/build-tools/*)
          JAR=$(echo ${sdkRoot}/platforms/*/android.jar)
          cd keyprobe
          kotlinc -no-reflect -jvm-target 17 -cp "$JAR" Probe.kt ../app/src/co/burl/droid/PhoneKey.kt \
            ../app/src/co/burl/droid/KeyFormats.kt -d classes.jar
          mkdir dex
          java -cp $BT/lib/d8.jar com.android.tools.r8.D8 --release --min-api 35 --lib "$JAR" \
            --output dex classes.jar ${pkgs.kotlin}/lib/kotlin-stdlib.jar
          $BT/aapt2 link -o base.apk -I "$JAR" --manifest AndroidManifest.xml \
            --min-sdk-version 35 --target-sdk-version 37 --version-code 1 --version-name 0.1.0
          (cd dex && zip -q ../base.apk classes*.dex)
          $BT/zipalign -P 16 -f 4 base.apk aligned.apk
          keytool -genkeypair -keystore p.jks -storepass probe1 -keypass probe1 \
            -alias p -keyalg RSA -keysize 2048 -validity 30 -dname CN=burl-keyprobe
          $BT/apksigner sign --ks p.jks --ks-pass pass:probe1 --out keyprobe.apk aligned.apk
        '';
        installPhase = "mkdir -p $out && cp keyprobe.apk $out/";
      };
      apk = (mkApk null false).overrideAttrs (_: {
        passthru = {
          mutant-guard-only = mkApk "guard-only" false;
          mutant-no-defences = mkApk "no-defences" false;
          # The API 37 platform alone: its android.jar is all the app's
          # kotlinc reads. CodeQL's java-kotlin job
          # (.github/workflows/codeql.yml) compiles against it, so a hosted
          # runner fetches 128 MB rather than the whole SDK's 4.1 GB.
          android-platform = builtins.head composed.platforms;
        };
      });
      apkDev = mkApk null true;
      guards = (mkApkWith { guards = true; }).overrideAttrs (_: {
        passthru.faults = lib.genAttrs [ "big-dex" "dropped-keep" "failing-test" "any-local-page" "white-status-icons" "wrong-badging" "debuggable" "backup" "exported-alias" "recreate-on-rotate" "early-notice" "raw-page-url" "shared-provider" ]
          (fault: mkApkWith { guards = true; inherit fault; });
      });
    in
    {
      packages = lib.optionalAttrs enabled {
        burl-android-engine = engine;
        burl-android = apk;
        burl-android-dev = apkDev;
        burl-android-signer = signer;
        burl-android-keyprobe = keyprobe;
      };
      checks = lib.optionalAttrs enabled {
        burl-android-engine = engine;
        burl-android-guards = guards;
      };
    };
}
