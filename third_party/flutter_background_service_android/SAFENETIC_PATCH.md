# Local Android background service patch

Source: `flutter_background_service_android` 6.3.1 (MIT license, included in this directory). This is the installed Pub package with a small SafeNetic-specific Android lifecycle patch.

- Own a single non-reference-counted CPU wake lock while the active service is doing continuous detection; release it on stop/destruction and engine/start failures.
- Do not auto-start the microphone/sensors on boot, package replacement, task removal, or watchdog alarms. The visible SafeNetic app explicitly starts the service when the user enables background detection.
- Cancel watchdog alarms created by older versions.
- Keep foreground service permission errors from leaving an orphan engine/wake lock.

The lock remains necessary while continuous monitoring is enabled; removing it altogether could cause missed sensor/audio events with the screen off. Verify with `adb shell dumpsys power` and `dumpsys batterystats` on a physical device during start/stop cycles.
