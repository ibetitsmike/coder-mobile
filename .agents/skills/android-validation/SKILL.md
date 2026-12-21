---
name: android-validation
description: Validate Coder Mobile Android changes in isolation, including JVM tests, emulator interactions, screenshots and release checks.
---

Read `AGENTS.md`, `android/README.md` and the relevant decisions. Check the
issue and pinned web sources for behavioral changes. Use JDK 21, SDK 36 and
Build Tools 36.0.0. Keep signing, AVDs and personal data outside Git.

1. Keep builds out of any deployment watch path. For a staged change, export
   `git archive "$(git write-tree)" android shared` into a fresh private
   scratch directory. Use `HEAD` for a committed change. Verify the source
   snapshot includes new files. Run commands from its `android/` directory.
2. Start with `./gradlew :app:testDebugUnitTest --tests '<class pattern>'`.
   Then run `./gradlew :app:test :app:assembleDebug :app:assembleDebugAndroidTest :app:assembleRelease :app:bundleRelease :app:lintDebug :app:lintRelease`.
   Report failures, skipped tests and lint counts by variant. Verify the
   release manifest has `com.coder.mobile` and no `DesignActivity`.
3. Only use disposable emulators you created. Verify `adb -s "$serial" emu avd name`.
   Never run unscoped `install`, `connectedCheck` or permission commands on a
   shared adb server. Install both `app/build/outputs/apk/debug/app-debug.apk`
   and `app/build/outputs/apk/androidTest/debug/app-debug-androidTest.apk`
   using `adb -s "$serial" install -r`.
4. On those emulators, run the notification tests with permission denied and
   granted. Use `adb -s "$serial" shell pm revoke com.coder.mobile android.permission.POST_NOTIFICATIONS`
   or `grant`, then `adb -s "$serial" shell am instrument -w com.coder.mobile.test/androidx.test.runner.AndroidJUnitRunner`.
   Check the final JUnit result, not just adb's exit code.
5. Launch the relevant `CoderScreen` IDs in `android/README.md` using the
   chosen serial. Exercise the real controls and check state after selecting,
   canceling, rotating or reopening. Save `adb -s "$serial" exec-out screencap -p`
   to a private PNG and inspect it alongside the accessibility tree. Check
   light/dark, 320 dp narrow, 412 dp compact, 880 dp expanded, font scaling,
   keyboard and touch targets as applicable. Distinguish fixtures from live
   deployment evidence. Shut down only your own emulators.
