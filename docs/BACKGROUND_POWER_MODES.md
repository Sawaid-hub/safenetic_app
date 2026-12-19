# Background battery and safety modes

## Root causes and fixes

- The installed Android background-service plugin acquired a partial CPU wake lock in `runService()` but did not release it in `onDestroy()`. The repo now overrides version 6.3.1 with a small, licensed local patch. The lock is non-reference-counted, only acquired while running, and released on stop, destruction and startup errors. No watchdog/boot/package-replacement resurrection; the Android service and receivers are non-exported. Background monitoring still needs a wake lock while actively monitoring.
- One owner at a time: enabling the Android foreground service releases local sensor/audio/model resources before starting the worker. Disabling it or turning both detection modalities off stops the worker. Failed starts fall back to visible-app monitoring only after the old worker exits; no second recorder is started during handoff.
- Background detection is opt-in (off by default). When off, the UI stops automatic detection on hide/pause, resumes on foreground; GPS dashboard updates are already stopped when hidden. The persisted switch controls the worker, not just a visual preference. User-enabled monitoring is stopped upon task removal; there is no hidden boot restart.
- Battery saver defaults on. The 2-second noise model windows keep full sample coverage under quiet conditions (one contiguous window every 2 seconds instead of 50% overlap every second). Louder windows restore the original overlap, and amplitude fallback remains active for all audio. If an inference is still busy, the existing backpressure still applies. No microphone duty-cycle gaps or changed ML thresholds. The original sampling rates and tensor shape remain unchanged.
- `SpectrogramProcessor` caches overlapping log-Mel frames and reuses temporary FFT buffers. Each window is normalized independently as before. The direct verification script confirmed 120 reused frames and bit-identical warm/cold input tensors.
- Motion inference is triggered by fresh samples instead of a timer polling the same buffer. A mode-specific activity signal can accelerate inference, but only the existing ML/heuristic decision determines whether to raise an alert. Default sensor sampling remains 200 ms; actual inference timing is constrained by sensor delivery and model completion.

## Settings > Detection

| Mode | Background routine motion cadence with saver | Priority signal | User-facing response |
| --- | --- | --- | --- |
| Balanced | 1,000 ms | Rapid movement/acceleration change | Possible fall or distress review |
| Travelling | 1,500 ms | Strong movement | Unusual travel motion or distress review |
| Hiking | 750 ms | Movement or rapid rotation | Possible hiking fall or distress review |
| Driving | 750 ms | Rapid acceleration change | Unusual driving motion or distress review |

All modes retain existing fall and noise enable switches, model thresholds and the configured SOS delay. The priority signals trigger a model evaluation sooner, not an SOS independently. These are scheduling and context presets, not separately trained activity/crash classifiers. Driving mode never promises crash detection.

Foreground service background signals produce a high-priority review notification and persist a short-lived event for the main UI. If the app is visible, the existing cancellable SOS route handles it immediately. When minimized, opening the app reviews the pending detection through that same SOS flow. **Unattended guardian dispatch while the app is minimized/killed is not implemented or verified by this change.** Never rely on this build as the sole emergency protection. A stale event older than two minutes is not silently sent. Force stop, swiping away, sign-out and denied permissions can stop detection.

Android uses the existing microphone foreground type when needed and a declared special-use type for motion-only safety detection; special-use foreground services require review for Play distribution. See https://developer.android.com/develop/background-work/services/fgs/service-types and https://developer.android.com/develop/background-work/services/fgs/restrictions-bg-start.

## Verification and next device checks

- `dart pub get --offline` succeeded with the pinned local Android plugin override.
- `dart --packages=.dart_tool/package_config.json scripts/verify_monitoring_policy.dart`: all 12 checks passed, including the profile, battery saver and spectrogram tensor equivalence checks.
- Flutter test runner is blocked by SDK cache lockfile permissions on `D:\Flutter\flutter`; Dart analysis can run directly. The test suite contains persistence/visual regressions, but full Flutter/Android execution remains required.
- ADB daemon would not start in this environment. No physical battery measurement or real emergency dispatch was attempted.

On an Android test phone in a profile/release build (use test accounts/guardians):

1. Compare 30-minute screen-off runs with saver off vs on, then background detection off. Use the same device, battery range, connectivity and app settings; never claim a percentage from static code analysis alone.
2. Record `adb shell dumpsys batterystats`, `adb shell dumpsys power`, and `adb shell dumpsys activity services com.safenetic` before/after toggling. Confirm at most one monitoring service and no SafeNetic background wake lock remaining after stop.
3. Switch modes and toggle each detection modality while open, minimized and resumed. Confirm microphone indicator goes away when noise or background is disabled. Exercise denied microphone/notification permission, task removal, sign-out and reboot. Verify no duplicate detector starts.
4. Use recordings/simulated motion rather than risky real-world tests. Check the review flow, cancellation, false positives, and emergency channel receipts. Validate mode heuristics with representative datasets before relying on them in a real emergency.
