# Sendeli 0.9.9 (27) — Smart Toolkit, development branch
Baseline: a3fdddf947e2468219f7c3cee4ae14a2c4c2678e (0.9.8 build 26).
This commit is a development increment, not an approved release.

## Implemented
- Forest SwiftUI dashboard, eight original destinations, adaptive layout and system light/dark mode.
- Read-only health panel (loaded ledger counts, available photo scope, backup history, reminder status).
- Renewal: per-bundle embedded dates, separate user-confirmed reminder date with profile fingerprint, invalidation on profile changes, minute countdown, notifications rescheduled from the chosen reminder date, bounded notification requests.
- Bounded local diagnostic JSON: version/build, OS/hardware, renewal metadata and fixed technical events; no images, customer details, raw profile or unique device identifier.
- Compression presets and stale-source/output protection on failed import/encode.
- Toolkit photo deletion blocks known device-local evidence links and favorites. This does not identify every possible copy or altered version; review before deleting.
- New pure renewal-policy tests. Preserve bundle identifiers, app group, ledger schema, backup and report image pipeline.

## Not implemented / not verified yet
- Direct read of AltStore effective expiry is not available through the ordinary iOS sandbox; user entry is a reminder date, not signing validation. No automatic +7 days.
- Full app Forest redesign, near-duplicate Vision scan, screenshot OCR, batch/target compression, file indexing/management, routing and contact enhancements, cleaner audit and payroll PDF/statistics remain follow-up increments.
- Real iPhone 11 / iOS and AltStore refresh, share extension, Zalo delivery and update-in-place must be tested before replacing build 26.
- Do not publish from this branch automatically. Use separate validation workflow artifacts.

## Acceptance
- Confirm manual reminder from AltStore even when an embedded date is stale; verify old requests removed; change profile fingerprint and verify reconfirmation; verify minute countdown and JSON without personal data.
- Check all eight navigation destinations in light/dark mode, on compact width and accessibility text sizes; verify attendance dot and existing toolbar/back navigation.
- Attempt to select linked evidence and favorite photos; verify blocked deletion, explicit confirmation for other photos and original report deletion policy unchanged.
- Fail image import and recompression; verify old source/output cannot accidentally be shared; compare presets on invoice small text.
- Re-run existing ledger, backup, report-share and UI tests. Install over a backed-up build 26 on device, verify 1–4 photo reports and receipt at destination before release.

## Validation increment
Report validation, image preparation, persistence, system share presentation, incomplete share and share errors now have fixed SHR diagnostic codes. Existing payload/encoding logic is unchanged; receipt confirmation is still the build-26 flow and requires further redesign. Added UI navigation smoke test and a development-only CI workflow that creates artifacts without publishing releases or changing the AltStore source.
