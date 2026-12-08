# Shelf working agreement

Shelf is a Rust server with an embedded web frontend and a shared Flutter/Dart Android and iPhone client. This repository was deliberately reset before this foundation; do not restore the old device OS code without an explicit request.

## Implementation

- Use feature branches and Conventional Commit subjects and PR titles: `type(scope): description`.
- Prefer small complete changes, existing components, and meaningful tests. Use the ponytail skill for coding and Picasso for UI work when available.
- Follow `.picasso.md` and `docs/design/v3.md`. Version 3 is approved; preserve its palette and layout direction.
- **LAN mDNS:** server advertises `_shelf._tcp` by default (`server/src/mdns_advertise.rs`). Base URL = concrete `SHELF_LISTEN` / primary LAN IPv4; set `SHELF_ADVERTISE_URL=http://<lan-ip>:<port>` only when that is unknowable (typical Docker bridge). `SHELF_MDNS=0` disables. Operator notes: README “LAN discovery (mDNS)” + `compose.yaml` comments. Do not invent a parallel discovery protocol without updating those docs.
- Project skills live under `.agents/skills/` (locked by `skills-lock.json`). Hermes/Claude/Cursor entrypoints are relative symlinks under `.hermes/skills/`, `.claude/skills/`, and `.cursor/skills/`. Restore with `npx skills experimental_install`. Hallmark (`hallmark`) is installed for anti-slop design builds/redesigns/audits; journal Insights and product chrome still follow Picasso + v3 — do not replace the locked Shelf direction with a Hallmark theme deal unless the user asks.
- Book Orbit is the functional reference, not an assertion of implemented parity. Update `docs/parity.md` whenever a capability becomes usable.
- Keep private paths, books, credentials, generated signing keys, local databases, and SDK/build caches out of Git.
- Do not provision paid services or buy accounts. Store signing and store publishing remain deferred.

## Verification

- Server: `npm ci --prefix web/orbit-reader`, `npm run build --prefix web/orbit-reader`, then `cargo fmt --manifest-path server/Cargo.toml --check`, `cargo clippy --manifest-path server/Cargo.toml --locked --all-targets -- -D warnings`, `cargo test --manifest-path server/Cargo.toml --locked`.
- Mobile, from `mobile/`: `flutter pub get --enforce-lockfile`, `dart format --output=none --set-exit-if-changed lib test`, `flutter analyze --fatal-infos`, `flutter test`.
- M12 remaining stats/integrations (charts, injectors, OPDS, Kindle email, Hardcover/Readwise/StoryGraph): `docs/research/m12-stats-and-integrations.md` (capture inventory: `docs/research/m12-stats-inventory.md`).
- Split audiobook folders (`.m3u` + many MP3s): format `audiolist` — see `docs/research/multipart-audiobook-m3u.md`. Scan groups tracks into one catalogue book; mobile Listen streams, Manage downloads offline. Do not treat each track as a separate shelf book.
- Mobile reader future enrichment (Kindle-shaped wishlist): `docs/research/mobile-reader-future.md`.
- Physical e-ink Android (Nomad) against a local server: follow `.cursor/skills/shelf-eink-android/SKILL.md` (`adb reverse`, debug cleartext, device login helper). Do not invent a parallel sideload path. Live ink lessons and do-not-retread: `docs/research/nomad-stylus.md`.
- CI policy: `python3 -m unittest discover -s tests -v`. The Book Orbit reader host is `web/orbit-reader/` (AGPL attribution in tree; do not restyle it to the journal theme while aligning behavior).
- The GitHub workflow also validates Compose, builds and smoke-tests the container on Linux amd64 and arm64, and builds Android. Unsigned iPhone IPA CI is temporarily skipped (`ios` job `if: false` + `scripts/ci.py`); restore both when bringing IPA builds back.

## Releases

Server tags are `server-vX.Y.Z`; shared mobile tags are `mobile-vX.Y.Z`. Never use the historical `vX.Y.Z` series for either. Each changed shipped component releases independently after the required `ci-gate` passes on main. All component changes release at least a patch; `feat` produces a minor and breaking changes a major. A first release starts at `0.1.0`.

Changelogs are generated from component-relevant commits and attached to their GitHub release. Do not hand-edit a generated changelog or have a bot commit it directly to protected main. Publishing uses the exact tested image and mobile artifacts. Preserve the stable required `ci-gate` job even when component jobs are skipped.

Keep README, architecture, parity status, and API documentation consistent with the delivered behavior. Never report builds or workflows as passing until their results are verified.
