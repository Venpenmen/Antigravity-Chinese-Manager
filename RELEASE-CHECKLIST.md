# Public-source readiness

- [x] Management scripts separated from the local installed client.
- [x] No Google client binaries, logs, account data, tokens or backup archives included.
- [x] Public MIT license and original upstream license / notices retained.
- [x] Remote stable-tag query and source clone verified; v1.0.1 regression-tested Git stderr handling on a real v0.9.5 clone.
- [x] v1.0.2 isolated install smoke test: Antigravity 2.37.0 + ACV v0.9.5, `app.asar.unpacked` sidecar copied, 1204 original files verified, zh-CN enabled, official client ASAR unchanged.
- [x] Menu install confirmation remains interactive and visible under transcript logging; input round-trip tested.
- [x] v1.0.3 confirmation tokens trim surrounding whitespace while retaining case-sensitive comparison.
- [x] Transcript is stopped before failure details are appended to its log; regression test confirms the log is unlocked after failure.
- [x] v1.0.4: installed update source under `updates\\...` can resolve the internal `release` candidate without ValidateSet failure; runtime `-Action Status -Candidate installed` smoke test passes.
- [x] v1.0.5: upstream v1.0.25 CLI + `lib/` structure validated at commit `2071c47f9de7`; internal root-level `install.js` no longer required.
- [x] Network: real Git tags, authenticated API fallback, real verified GitHub source archive (per-file blob SHA1 and approved CRLF exports) passed; no proxy node or global Git configuration change.
- [x] Antigravity 2.40.0 / ACV v1.0.25 isolated installation + zh-CN enabled, 1237 original files verified; real `app.asar` SHA unchanged.
- [x] Targeted isolation regression: sandbox USERPROFILE, HOME, APPDATA, LOCALAPPDATA; no changes to real ASAR, plugin marker, or real modules.json (post-fix run).
- [x] Antigravity 2.36.0 + upstream v0.9.3 full isolated installation and Chinese enable with complete ASAR sidecar and final patched-hash check.
- [x] PowerShell syntax and real client's unchanged hash checked.
- [ ] Full fresh-machine installation and UI smoke test by an independent user.
- [ ] Cross-version upgrade validation when a newer stable ACV release exists.

Publishing source code does not certify compatibility with every Antigravity release. No official Google endorsement or license is implied.
