# SafeNetic performance and reliability audit

Date: 2026-12-19
Scope: Android-first Flutter client, its local detection pipeline, location, Bluetooth, and SOS UI.

## Implemented in this pass

| Finding | Change | Expected effect |
| --- | --- | --- |
| Dashboard SOS rings and shield animated indefinitely | Static gradient, ring and glow styling; short entrance transitions | Idle UI no longer continuously requests animation frames |
| Incoming alert repeatedly animated its full-screen gradient and alarm icon | Static high-contrast emergency visuals and a 280 ms entrance; vibration remains active while foregrounded | Less GPU work, same urgent visual hierarchy |
| Real-time backdrop blur on app bars and scan sheets | Opaque tinted surfaces, retaining gradients and borders | Less backdrop compositing during scrolling |
| Rebuilt entrance curves attached status listeners | CurveTween-based transitions, shortened entrance animations, reduced-motion preference respected | Fewer retained animation listeners |
| Dashboard requested location every 5 seconds / 10 m and could show a fabricated default marker | 15 seconds / 25 m dashboard request, lite map, non-animated camera moves, no marker without a real fix; pause dashboard location stream while app is hidden | Fewer GPS/map updates without changing emergency GPS accuracy |
| Manual SOS countdown ran one second too long; automatic detection applied a second countdown | Dispatch as countdown reaches zero; only one cancellation window; block duplicate SOS routes | More predictable alert timing |
| Cached or incomplete location could be used for an SOS | Use valid cached fixes only within 30 seconds; otherwise fetch with a 10-second bound and continue without a fix if necessary | Avoid invalid map markers or indefinite location wait |
| Profile and emergency event stream subscriptions outlived their routes | Explicit cancellation; stable dashboard Firestore streams | Fewer duplicate listeners and retained widgets |
| Detection toggles did not control active subscriptions reliably | Read persisted preferences before starting and react to changes; separately control motion and audio | Turning off a detection mode stops the corresponding pipeline |
| Diagnostics reused and disposed the production ML singleton | Read broadcast inference results, only stop a diagnostic-owned session; waveform UI updates batched | Leaving diagnostics no longer shuts down normal monitoring |
| Audio fallback still generated expensive spectrograms without a noise model | Skip feature extraction when only amplitude fallback is available or the model is busy; calculate RMS in a single pass; lazy mic initialization; serialized audio operations | Lower CPU usage in fallback mode and no microphone initialization when noise detection is disabled |
| Background service had a no-op 1 Hz heartbeat and restarted all monitoring on battery mode changes | Remove heartbeat; update inference interval without restarting sensor/audio subscriptions; dispose on stop | Fewer wakeups and avoid interruption during interval changes |
| BLE subscriptions survived disconnects and scan sheets could continue scanning after dismissal | Normalize UUIDs to full 128-bit form (the plugin normally uses short IDs); cancel characteristic/connection/scan subscriptions and stop scan on every dismissal path | Less duplicate sensor processing and radio activity |

The ML thresholds, model input shapes, default foreground inference cadence and SOS delivery channels were intentionally kept unchanged. No battery-life percentage is claimed without profiling.

## Verification

- Direct Dart static analysis: no errors or warnings; SDK reports informational deprecations (the installed SDK is a Flutter prerelease).
- `git diff --check`: passes.
- Regression coverage added for idle dashboard/emergency animations, SOS countdown presentation and persisted detection settings.
- `flutter test --no-pub` could not run because the Flutter tool was denied write access to its SDK cache lockfile on `D:\Flutter\flutter\bin\cache\lockfile`. Run the full test suite from a writable SDK environment before merging/releasing.

## Still required before relying on SafeNetic for emergencies

1. Test manual cancellation and timed dispatch to dedicated test guardians; verify SMS and FCM outcomes without creating real emergency alerts.
2. Exercise automatic detection cancellation and dispatch with fall/noise settings independently enabled and disabled; verify detection quality with representative recordings, not just thresholds.
3. Verify microphone permission denial, location permission denial, stale fixes, airplane mode, and no configured guardians.
4. Reopen profile/settings/ML diagnostics repeatedly, reconnect wearables, sign out/in, and check memory and subscription counts.
5. Profile an Android release/profile build in idle dashboard, scrolling, background, and active detection scenarios. Compare frame times, CPU, memory, wakeups and battery drain with the original revision under matched conditions.
6. Background monitoring remains an existing scaffold, not automatically activated by this patch. Validate Android foreground-service permissions, lifecycle and delivery while the UI is unavailable before implementing/activating continuous background protection. The backend setup notice in README still applies.
7. Voice command and sensitivity controls are still not backed by a fully verified detection policy; changing detection thresholds or sampling rates requires model validation. Production SOS delivery and security require separate emulator/backend/device tests.

8. With the full noise model active, spectrogram extraction still executes synchronously. Profile this code path under realistic audio input and, if it causes UI jank, move preprocessing to a reusable worker isolate with output equivalence tests.
