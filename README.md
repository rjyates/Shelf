# Shelf

[Architecture](docs/decisions/0001-rust-server-and-shared-flutter-mobile.md) · [API](protocol/openapi.json) · [Releases](https://github.com/rjyates/Shelf/releases) · [CI](https://github.com/rjyates/Shelf/actions/workflows/ci.yml)

A self-hosted Rust book server with a dark academia web interface and one Flutter/Dart app for Android and iPhone.

Shelf supports account setup, a persistent catalogue, manual page progress, and EPUB importing and reading with saved positions. EPUB support is new since v0.1.0; build this branch from source until its server and mobile releases are published. Book Orbit is the functional reference; other readers, audio, offline access, and external sync remain on the [feature roadmap](docs/parity.md). See the [approved v3 design](docs/design/v3.md).

## Run with Docker

Copy this into `compose.yaml`:

```yaml
services:
  shelf:
    image: ghcr.io/rjyates/shelf-server:latest
    ports:
      - "127.0.0.1:8080:8080"
    volumes:
      - shelf-data:/data
      - ./books:/books:ro
    restart: unless-stopped

volumes:
  shelf-data:
```

Run:

```sh
docker compose up -d
```

Open [localhost:8080](http://localhost:8080) and create your account. There is no default password, database service, or required environment file. One container includes Combine/readalong (CTC via ghost-story on loopback). `/data` stores the SQLite database, sessions, imported EPUB bytes, covers, saved reader positions, and the CTC model cache under `ghost-story/` (downloaded on first boot, ~1.2GB). Back up this volume. A host directory works in place of the named volume, for example `./data:/data`. A root-owned folder is given to uid 10001 on startup. A folder you already own is left alone, and the server runs as that user. The optional books mount is reserved for future folder scanning; it is not automatically imported.

For repeatable installations, use the version-pinned Compose file attached to a [server release](https://github.com/rjyates/Shelf/releases). The published image includes Linux amd64 and arm64.

### Faster Combine with a GPU (optional)

One `compose.yaml`. Change the image tag and uncomment the matching GPU block already in that file (NVIDIA or AMD — not both). CTC emit supports `cpu`, `cuda`, and `webgpu`.

| Tag | Uncomment in compose | Host needs |
| --- | --- | --- |
| `ghcr.io/rjyates/shelf-server:latest` | nothing | CPU only |
| `…:cuda` | NVIDIA block (`runtime: nvidia`, …) | [NVIDIA Container Toolkit](https://docs.nvidia.com/datacenter/cloud-native/container-toolkit/latest/install-guide.html) |
| `…:rocm` | AMD block (`/dev/dri`, `/dev/kfd`, `group_add`) | AMD drivers; user in `render`/`video`. Image ships Mesa ≥25 (bookworm-backports) for RDNA3.5 iGPUs (860M/880M/890M); bookworm’s Mesa 22 cannot initialize those chips. |

Example — AMD:

```yaml
image: ghcr.io/rjyates/shelf-server:rocm
environment:
  GHOST_STORY_DEVICE: webgpu
devices:
  - /dev/dri:/dev/dri
  - /dev/kfd:/dev/kfd
group_add:
  - render
  - video
```

Building from this repo: set `build.args.SHELF_GPU_VARIANT` to `cuda` or `rocm` (same comments in `compose.yaml`). Override device anytime with `GHOST_STORY_DEVICE=cpu|cuda|webgpu|auto`; the entrypoint falls back to CPU if device nodes are missing. Each server release also pushes multi-arch `:cuda` / `:rocm` (plus `X.Y.Z-cuda` / `X.Y.Z-rocm`) from the same SHA with `SHELF_GPU_VARIANT`; `:latest` remains the smoke-tested CPU image.

### Build the unreleased source

To try changes that have not been released, build locally from this repository:

```sh
docker build -f deploy/Dockerfile -t shelf-local .
docker run --rm -p 127.0.0.1:8080:8080 -v shelf-data:/data shelf-local
```

### Access from a phone

The quick start binds to loopback for private setup. To connect a phone, complete account setup locally, then put the server behind an HTTPS reverse proxy and enter that HTTPS address in the app. Set `SHELF_SECURE_COOKIE=true` on the server when using HTTPS. The mobile app rejects remote plain HTTP and never disables certificate validation. Do not expose initial setup on a public address.

### LAN discovery (mDNS)

Shelf advertises itself on the local network as mDNS service **`_shelf._tcp`** (instance `Shelf`, host `shelf.local`) so SHELFos / LAN clients can prefill the server URL. TXT records include `path=/api/v1/opds` and `url=<base>`.

| Situation | What to set |
| --- | --- |
| Host process with a real LAN bind, or Compose **`network_mode: host`** | Nothing — Shelf uses the listen address or the primary non-loopback IPv4 |
| Docker **bridge** (default Compose), where the container IP is useless on the LAN | `SHELF_ADVERTISE_URL=http://<host-lan-ip>:<published-port>` and prefer host networking so multicast reaches the LAN |
| Disable advertise | `SHELF_MDNS=0` |

Credentials are never advertised. Publish a non-loopback port (not only `127.0.0.1:8080`) if devices on Wi‑Fi must reach the server. The image healthcheck follows `SHELF_LISTEN` (so host-network `:8090` is not marked Unhealthy while curling `:8080`). After recreate on a large library, wait for `Shelf listening on …` in the logs before signing in — SQLite open/migrate can take a short window.

When `/data` (and `shelf.db`) lives on NFS/SMB/FUSE, Shelf detects the mount from `/proc/mounts` and switches to network-safe SQLite settings: connection reuse, DELETE journal (no WAL/`-shm`), larger page cache, `temp_store=MEMORY`, mmap off. Force that path with `SHELF_SQLITE_NETWORK=1`, or force local WAL behaviour with `SHELF_SQLITE_NETWORK=0` if autodetection is wrong (e.g. bind-mount from a share that looks local inside the container).

The foundation supports one account. Sessions expire after seven days; signing out revokes that account's sessions on all devices. Mobile sessions stay in memory and require sign-in after the app closes. Sign-in attempts are limited to twenty per minute across the server. Multiple users, persisted mobile sessions, and device management are later milestones.

## Quick start for Android

Install the app from a computer with `adb`.

1. On the phone, turn on Developer options and USB debugging.
2. Install [Android platform-tools](https://developer.android.com/tools/releases/platform-tools) so `adb` is on your PATH.
3. Download `app-release.apk` from the latest [`mobile-v` release](https://github.com/rjyates/Shelf/releases).
4. Plug in the phone, unlock it, and accept the USB debugging prompt.
5. In the folder that contains the APK, run:

```sh
adb install -r app-release.apk
```

Open Shelf and enter the server's HTTPS address. See [Access from a phone](#access-from-a-phone). If install reports a conflicting package, remove the old copy and install again:

```sh
adb uninstall app.shelf.shelf_mobile
adb install -r app-release.apk
```

## Audible AAX → M4B

Upload an `.aax` file like any other audiobook. Shelf keeps the original in storage and converts it to a playable M4B in the background (same pipeline as [audible-tools](https://audible-tools.codestars.at/): checksum at offset 653, rainbow-table activation bytes, `ffmpeg -c copy`).

The image includes **ffmpeg**. You must also mount [inAudible-NG/tables](https://github.com/inAudible-NG/tables) and point the server at it:

```yaml
services:
  shelf:
    image: ghcr.io/rjyates/shelf-server:latest
    environment:
      SHELF_AAX_TABLES: /aax-tables
    volumes:
      - shelf-data:/data
      - ./aax-tables:/aax-tables:ro
```

Clone the tables repo into `./aax-tables` on the host (includes `rcrack` and `*.rtc`). Optional overrides: `SHELF_AAX_RCRACK`, `SHELF_AAX_FFMPEG`. Without tables, AAX import still succeeds but conversion fails with a clear catalogue error.

## Import and read EPUBs

In Library, choose **Add book** and select your EPUBs. On mobile, **Add book** opens your phone's document picker. Exact duplicates reuse the existing entry without resetting progress. Title, author, and an available JPEG/PNG cover come from the EPUB; no metadata provider receives the file.

Choose **Read book** to open the shared reader. That UI is [Book Orbit](https://github.com/bookorbit/bookorbit)'s Foliate EPUB reader (AGPL-3.0-only, attributed under `web/orbit-reader/`), hosted by Shelf without Shelf journal theming. It saves an EPUB CFI and percentage to your account; reopening a book restores that position, including across online devices. Page totals remain for manually added books; EPUB percentages do not invent printed page counts. Update older mobile clients before using an EPUB library.

There is no fixed EPUB upload-size limit. Very large imports still depend on available server memory, SQLite storage capacity, and any reverse-proxy request limits. Archive path, entry-count, and extreme-compression checks remain in place. Encrypted/obfuscated resources and scripted interactivity are unsupported. Book scripts, popups, external links, and external resources are blocked in the reader. Location generation happens when opening a book and can take a moment. Offline reading, annotations, and conflict-aware synchronization remain planned.

## Develop and test

The server toolchain is pinned in `rust-toolchain.toml`; Flutter is pinned in `.flutter-version`.

```sh
cargo run --manifest-path server/Cargo.toml
cargo fmt --manifest-path server/Cargo.toml --check
cargo clippy --manifest-path server/Cargo.toml --locked --all-targets -- -D warnings
cargo test --manifest-path server/Cargo.toml --locked
python3 -m unittest discover -s tests -v
```

From `mobile/`:

```sh
flutter pub get --enforce-lockfile
dart format --output=none --set-exit-if-changed lib test
flutter analyze --fatal-infos
flutter test
flutter run
```

Enable the local commit hook with `git config core.hooksPath .githooks`. CI enforces Conventional Commit subjects and PR titles independently of local hooks.

## Releases

- **Server:** `server-vX.Y.Z`, Docker image, pinned Compose file, image digest/source manifest, and generated changelog.
- **Mobile:** `mobile-vX.Y.Z`, Android/iPhone artifacts and a separate generated changelog.

Every shipped component change releases at least a patch; features produce a minor and breaking changes a major. The first release starts at `0.1.0`. A server-only change does not build or release mobile. Shared API changes check both. Releases publish from main only after semantic checks, relevant tests, and relevant builds pass. See [release policy](docs/releases.md).

Android artifacts initially use development signing. iOS builds run on GitHub macOS runners and produce an unsigned IPA. Install it with a sideload tool that re-signs the app using your Apple ID. Store signing and publishing are deferred.

## Project references

- [Architecture decisions](docs/decisions/0001-rust-server-and-shared-flutter-mobile.md)
- [API contract](protocol/openapi.json)
- [Feature parity and next milestones](docs/parity.md)
- [Build and release decisions](docs/decisions/0002-component-releases-and-selective-ci.md)

Shelf's original code is licensed under AGPL-3.0-only. The shared EPUB reader includes Book Orbit reader sources under the same AGPL-3.0-only terms; see `web/orbit-reader/vendor/bookorbit/ATTRIBUTION.md` and [decision 0004](docs/decisions/0004-bookorbit-foliate-reader.md). Bundled fonts retain their Open Font License notices.
