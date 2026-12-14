# Shelf server image: Rust binary + Book Orbit reader + in-process Rust MMS CTC emit.
# One container = full Combine/readalong. No sidecar, no Whisper fallback, no Node ghost-story.
#
# GPU variants (Storyteller-style tags):
#   SHELF_GPU_VARIANT=cpu  → ghcr.io/.../shelf-server:latest (default)
#   SHELF_GPU_VARIANT=cuda → ...:cuda  (NVIDIA ORT EP; pass nvidia devices)
#   SHELF_GPU_VARIANT=rocm → ...:rocm  (AMD WebGPU/Mesa; pass /dev/dri + /dev/kfd)
# :rocm means AMD GPU via WebGPU + Mesa Vulkan, matching Storyteller's AMD compose devices.
# :cuda/:rocm pull mesa-vulkan-drivers from bookworm-backports (Mesa ≥25) so RDNA3.5
# iGPUs (gfx1150/1151/1152 — 860M/880M/890M) work; bookworm main Mesa 22.3 cannot.
ARG SHELF_GPU_VARIANT=cpu

FROM node:24-bookworm AS reader
WORKDIR /src/web/orbit-reader
COPY web/orbit-reader/package.json web/orbit-reader/package-lock.json ./
RUN npm ci
COPY web/orbit-reader/ ./
RUN npm run build

FROM rust:1.99.1-bookworm AS build
WORKDIR /src
# ort aarch64 static libs need GCC 14 libstdc++ symbols (_M_replace_cold, __cxa_call_terminate).
# Prefer -static-libstdc++; runtime still installs trixie libstdc++6 for residual DT_NEEDED.
RUN apt-get update \
    && apt-get install -y --no-install-recommends g++ \
    && printf 'deb http://deb.debian.org/debian trixie main\n' \
         >/etc/apt/sources.list.d/trixie.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends -t trixie libstdc++-14-dev \
    && rm -f /etc/apt/sources.list.d/trixie.list \
    && rm -rf /var/lib/apt/lists/*
ENV RUSTFLAGS="-C link-arg=-static-libstdc++"
COPY server/Cargo.toml server/Cargo.lock server/
# Dependency crates stay cached when only the application sources change.
RUN mkdir server/src \
    && printf 'fn main() {}\n' > server/src/main.rs \
    && : > server/src/lib.rs \
    && cargo build --manifest-path server/Cargo.toml --locked --release
COPY server/ server/
COPY web/ web/
COPY --from=reader /src/web/orbit-reader/dist web/orbit-reader/dist
ARG VERSION=dev
ENV SHELF_VERSION=${VERSION}
RUN find server/src server/schema.sql web -type f -exec touch {} + \
    && cargo build --manifest-path server/Cargo.toml --locked --release

FROM debian:bookworm-slim
ARG SHELF_GPU_VARIANT=cpu
LABEL org.opencontainers.image.source="https://github.com/rjyates/Shelf"
LABEL org.opencontainers.image.licenses="AGPL-3.0-only"
LABEL org.opencontainers.image.title="shelf-server"
LABEL shelf.gpu.variant="${SHELF_GPU_VARIANT}"

# ORT-linked binary needs GCC 14 GLIBCXX/CXXABI (build uses trixie libstdc++-14);
# -static-libstdc++ still leaves a dynamic libstdc++.so.6 requirement on arm64.
RUN apt-get update && apt-get install -y --no-install-recommends ca-certificates curl ffmpeg util-linux \
    && printf 'deb http://deb.debian.org/debian trixie main\n' \
         >/etc/apt/sources.list.d/trixie.list \
    && apt-get update \
    && apt-get install -y --no-install-recommends -t trixie libstdc++6 \
    && rm -f /etc/apt/sources.list.d/trixie.list \
    && case "${SHELF_GPU_VARIANT}" in \
         cuda|rocm) \
           printf 'deb http://deb.debian.org/debian bookworm-backports main\n' \
             >/etc/apt/sources.list.d/backports.list \
           && apt-get update \
           && apt-get install -y --no-install-recommends -t bookworm-backports \
                libvulkan1 mesa-vulkan-drivers vulkan-tools ;; \
       esac \
    && rm -rf /var/lib/apt/lists/* \
    && groupadd --system --gid 10001 shelf \
    && useradd --system --uid 10001 --gid 10001 --create-home shelf \
    && case "${SHELF_GPU_VARIANT}" in \
         cuda|rocm) \
           groupadd -f -g 987 render; groupadd -f -g 983 video ;; \
       esac \
    && mkdir -p /data /books && chown shelf:shelf /data /books

COPY --from=build /src/server/target/release/shelf-server /usr/local/bin/shelf-server
COPY LICENSE /usr/share/licenses/shelf/LICENSE
COPY web/fonts/*LICENSE.txt /usr/share/licenses/shelf/fonts/
COPY web/orbit-reader/vendor/bookorbit/ATTRIBUTION.md /usr/share/licenses/shelf/reader/BOOKORBIT-ATTRIBUTION.md
COPY third_party/storyteller-align/NOTICE.md /usr/share/licenses/shelf/align/STORYTELLER-ALIGN-NOTICE.md
COPY third_party/storyteller-align/LICENSE.txt /usr/share/licenses/shelf/align/STORYTELLER-ALIGN-LICENSE.txt
COPY deploy/entrypoint.sh /usr/local/bin/shelf-entrypoint
COPY deploy/healthcheck.sh /usr/local/bin/shelf-healthcheck
RUN chmod 755 /usr/local/bin/shelf-entrypoint /usr/local/bin/shelf-healthcheck

# CTC emit is in-process Rust MMS; models live under /data/ghost-story/models.
ENV SHELF_DATA=/data \
    SHELF_LISTEN=0.0.0.0:8080 \
    SHELF_GPU_VARIANT=${SHELF_GPU_VARIANT} \
    NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=compute,utility,graphics

RUN case "${SHELF_GPU_VARIANT}" in \
      cuda) echo cuda >/etc/shelf-gpu-default-device ;; \
      rocm) echo webgpu >/etc/shelf-gpu-default-device ;; \
      *) echo cpu >/etc/shelf-gpu-default-device ;; \
    esac

EXPOSE 8080
# First boot may download the MMS CTC model into /data/ghost-story (~1.2GB).
# Large libraries also spend start-period on SQLite open/migrate before listen.
# Probe SHELF_LISTEN (see healthcheck.sh) so host-network :8090 is not Unhealthy.
HEALTHCHECK --interval=30s --timeout=10s --start-period=180s \
  CMD ["/usr/local/bin/shelf-healthcheck"]
ENTRYPOINT ["/usr/local/bin/shelf-entrypoint"]
