# SafeNetic Improvement Plan

This roadmap tracks the work that will make SafeNetic safer to use, easier to contribute to, and more useful in an emergency. It is a living plan: check the repository and linked tracking issues before starting work, and update this document when scope or status changes.

## How to contribute

1. Pick an unchecked task below, or open an issue describing a new improvement.
2. For substantial work, open an issue first and agree on the scope before starting. This helps avoid duplicate effort on safety-critical flows.
3. Keep changes focused. Include tests for changed behavior, especially authorization, alert delivery, and sensor detection.
4. Do not include real credentials, private keys, personal data, or production user information in code, commits, screenshots, or test fixtures.
5. Update this roadmap and relevant documentation when behavior or deployment steps change.
6. Never describe SOS delivery or automatic detection as guaranteed. Explain limitations and validate changes on supported devices.

Statuses: **Done in code** means present in this repository but may still need deployment or verification; **In progress** means partially implemented; **Planned** means not yet complete.

## P0 — Safety and release readiness

- [x] **Security foundation — Done in code.** Default-deny Firestore rules, server-issued expiring single-use guardian invites, Firebase identity checks for backend requests, secret removal, and release-signing safeguards are documented as implemented. See [SECURITY_CHECKS.md](../SECURITY_CHECKS.md). Still verify project-side key rotation/restrictions, deploy the current rules and functions, and confirm release signing configuration in the target environment.
- [ ] **End-to-end SOS verification — Planned.** Add emulator and integration coverage for authorization, duplicate/retried events, concurrency, timeouts, partial delivery, stale tokens, missing location, offline behavior, and fallback behavior. Exercise the complete flow on real Android devices before release.
- [ ] **Clear delivery and acknowledgement — In progress.** The app reports notification/SMS delivery outcomes. Add a guardian acknowledgement action and show received, acknowledged, and missed states with timestamps. Do not treat provider acceptance as proof that a person saw the alert.
- [ ] **Safe escalation — Planned.** Define configurable escalation when no guardian acknowledges within a chosen period. Test duplicate prevention, cancellation, and network recovery; do not contact public emergency services automatically.
- [ ] **Safe test alert — Planned.** Provide a visibly labeled practice flow that cannot be confused with a real emergency and does not contact public emergency services.

## P1 — Detection quality, privacy, and onboarding

- [ ] **Validate automatic detection — Planned.** Measure false positives and missed events across representative devices, activities, and environments. Document model limits and keep unvalidated detection clearly labeled as experimental.
- [x] **Detection sensitivity control — Done in code.** A fall-sensitivity preference is present in settings. Review its effect on actual model thresholds, persist/restore behavior, and communicate what the setting changes.
- [ ] **Calibration and trigger explanations — Planned.** Add an optional setup/calibration flow, show whether an alert was manual, motion-triggered, or sound-triggered, and let users report false alarms for local review.
- [ ] **Privacy controls and explanation — Planned.** Explain when audio, motion, and location are accessed and transmitted; provide clear controls for monitoring and data retention. Document what is stored locally and remotely.
- [ ] **Onboarding and readiness status — Planned.** Guide users through permissions, guardian setup, and a safe practice alert. Show which protections are configured, unavailable, or paused.

## P2 — Everyday usability and growth

- [ ] **Alert history improvements — Planned.** Add useful filters, clear delivery and acknowledgement details, map context where available, and an export option with privacy-conscious defaults.
- [ ] **Accessibility and one-handed use — Planned.** Review large text, screen-reader names and order, contrast, touch targets, and the end-to-end SOS flow on small screens and with one hand.
- [ ] **Battery and monitoring controls — Planned.** Show when background monitoring is active, support pause/schedule controls, and measure battery use on representative devices.
- [ ] **Platform support — Future decision.** Evaluate iOS or other targets only after Android safety and release criteria are met and platform-specific emergency behavior is understood.

## Suggested delivery order

1. Complete project-side security actions and verify the deployed rules/functions and release configuration.
2. Build emulator/integration coverage and run a real-device SOS delivery matrix.
3. Add guardian acknowledgement, safe test alerts, and carefully bounded escalation.
4. Validate detection quality before expanding automatic-alert claims or controls.
5. Improve privacy explanations, onboarding, accessibility, history, and battery controls.
6. Revisit additional platform support based on project capacity and user needs.

## Completion checklist for roadmap work

- The change has a clear issue or task description and a defined user outcome.
- Relevant tests cover the behavior and failure cases; safety-critical work includes emulator or device evidence where appropriate.
- User-facing copy states important limitations and does not promise guaranteed protection or delivery.
- Privacy, permissions, offline behavior, and battery impact have been considered.
- Documentation and this roadmap reflect the resulting state.
