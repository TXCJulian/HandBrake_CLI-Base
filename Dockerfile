# HandBrake CLI base image: two HandBrakeCLI builds side by side.
#
#   /usr/local/bin/HandBrakeCLI      stock HandBrake, every encoder (x264, x265,
#                                    SVT-AV1, NVENC, QSV, VCE, ...)
#   /usr/local/bin/HandBrakeCLI-hdr  the same HandBrake with SVT-AV1 swapped for
#                                    the SVT-AV1-HDR fork, trimmed to what
#                                    differs (no x265/NVENC/QSV/VCE)
#   /usr/local/share/handbrake/encoders.json   virtual encoder map for the apps
#   /usr/local/share/licenses/handbrake-base/  license texts + NOTICE.md
#
# Both builds link SVT-AV1 statically under the same symbol names, so they
# cannot live in one binary. Apps choose the binary per encode through
# encoders.json; see README.md.
#
# No ENTRYPOINT, no user, no Python, no GPU userspace drivers: the apps built
# on this image own those.

ARG HANDBRAKE_VERSION=1.11.2
# SVT-AV1-HDR versions are git tags of https://github.com/juliobbv-p/svt-av1-hdr
# (its Releases page only holds third-party PGO binary builds). The hash is of
# the tag's GitHub source tarball.
ARG SVT_AV1_HDR_VERSION=4.3.1
ARG SVT_AV1_HDR_SHA256=082ba7f2d1b07530b7b2b6184054dcec8376339f9903e87c6bb1d7f26b76101b

# ---- shared build environment ------------------------------------------------
FROM ubuntu:26.04 AS deps
ARG DEBIAN_FRONTEND=noninteractive
ARG HANDBRAKE_VERSION

RUN apt-get update && apt-get install -y --no-install-recommends \
      autoconf automake build-essential cmake git libass-dev libbz2-dev \
      libfontconfig-dev libfreetype-dev libfribidi-dev libharfbuzz-dev \
      libjansson-dev liblzma-dev libmp3lame-dev libnuma-dev libogg-dev \
      libopus-dev libsamplerate0-dev libspeex-dev libtheora-dev libtool \
      libtool-bin libturbojpeg0-dev libvorbis-dev libx11-dev libx264-dev \
      libxml2-dev libvpx-dev m4 make meson nasm ninja-build patch pkg-config \
      python3 tar zlib1g-dev ca-certificates \
      libva-dev libdrm-dev \
      curl clang llvm libssl-dev xz-utils \
    && rm -rf /var/lib/apt/lists/*

# libdovi (Dolby Vision RPU parsing/injection) is a Rust crate built through
# cargo-c. HandBrake treats it as optional, so --enable-libdovi below is
# required; without it, the build can succeed while silently dropping DoVi
# metadata from x265 and SVT-AV1 encodes.
# libssl-dev above is cargo-c's own build-time dep (TLS for crates.io);
# clang/llvm are HandBrake's own NVENC/NVDEC requirement, not cargo-c's,
# though clang incidentally also covers cargo-c's bindgen use.
ENV RUSTUP_HOME=/opt/rust CARGO_HOME=/opt/rust PATH="/opt/rust/bin:$PATH"
RUN curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs \
      | sh -s -- -y --profile minimal --default-toolchain stable \
    && cargo install cargo-c --locked

RUN git clone --depth 1 --branch ${HANDBRAKE_VERSION} \
      https://github.com/HandBrake/HandBrake.git /src
WORKDIR /src

# ---- stock build: exactly the encoder service's former build ----------------
# NVENC/QSV/VCE are amd64-only. On arm64 the build falls back to the CPU
# encoders (x264/x265), which is the only thing that hardware can do anyway.
# NVDEC needs its own flag: HandBrake's configure defaults --enable-nvenc to
# on but --enable-nvdec to off, so it must be requested explicitly or the
# build reports "nvdec: is not compiled into this build" despite NVENC working.
FROM deps AS build-stock
RUN set -eux; \
    if [ "$(dpkg --print-architecture)" = "amd64" ]; then \
      GPU_FLAGS="--enable-nvenc --enable-nvdec --enable-qsv --enable-vce"; \
    else \
      GPU_FLAGS=""; \
    fi; \
    ./configure --launch-jobs="$(nproc)" --launch --disable-gtk --enable-libdovi ${GPU_FLAGS}
# Copied only now, so editing the script does not invalidate the compile.
COPY scripts/collect-licenses.sh scripts/collect-crates.sh /usr/local/lib/hb-base/
# libdovi's Rust crates are linked statically: their notices ship with the
# binary and their .crate archives land in /src/crates-libdovi, which the
# source bundle below picks up with the rest of the stock tree.
RUN sh /usr/local/lib/hb-base/collect-licenses.sh build/contrib /licenses/stock \
    && sh /usr/local/lib/hb-base/collect-crates.sh build/contrib/libdovi/*/ \
         /licenses/stock/libdovi-crates /src/crates-libdovi \
    && mkdir -p /licenses/handbrake \
    && cp COPYING LICENSE AUTHORS.markdown THANKS.markdown /licenses/handbrake/

# ---- SVT-AV1-HDR build: only what differs from stock ------------------------
# x265 and the GPU encoders are off: the stock binary provides them, and the
# app only routes svt_av1_hdr/svt_av1_hdr_10bit here. libdovi stays on, because
# HandBrake also uses it for Dolby Vision metadata in SVT-AV1 10-bit encodes.
# FFmpeg and the audio encoders stay too: real encodes through this binary
# still decode the source and encode its audio. x264 has no off switch in
# HandBrake 1.11 and is never reachable through the encoder map.
FROM deps AS build-hdr
ARG SVT_AV1_HDR_VERSION
ARG SVT_AV1_HDR_SHA256
COPY scripts/swap-svt-av1.sh /usr/local/lib/hb-base/
RUN sh /usr/local/lib/hb-base/swap-svt-av1.sh "${SVT_AV1_HDR_VERSION}" "${SVT_AV1_HDR_SHA256}"
RUN ./configure --launch-jobs="$(nproc)" --launch --disable-gtk --enable-libdovi \
      --disable-x265 --disable-nvenc --disable-qsv --disable-vce
COPY scripts/collect-licenses.sh scripts/collect-crates.sh /usr/local/lib/hb-base/
# Same libdovi version as stock, so its crate archives are not packed twice.
RUN sh /usr/local/lib/hb-base/collect-licenses.sh build/contrib /licenses/hdr \
    && sh /usr/local/lib/hb-base/collect-crates.sh build/contrib/libdovi/*/ \
         /licenses/hdr/libdovi-crates /tmp/crates-libdovi

# ---- corresponding source (GPLv2 section 3) ---------------------------------
# The stock tree with every contrib tarball it fetched, plus the SVT-AV1-HDR
# tarball, the exact edits that turn the stock tree into the HDR one, and
# libdovi's statically linked Rust crates (crates-libdovi/). The
# HDR build's other tarballs are a subset of the stock build's. Exported by CI
# (--target source) and attached to the GitHub Release of this version.
FROM deps AS source-pack
ARG HANDBRAKE_VERSION
ARG SVT_AV1_HDR_VERSION
COPY Dockerfile encoders.json.in NOTICE.md.in /pack/handbrake-base/
COPY scripts/ /pack/handbrake-base/scripts/
RUN --mount=type=bind,from=build-stock,source=/src,target=/mnt/stock \
    --mount=type=bind,from=build-hdr,source=/src,target=/mnt/hdr \
    set -eux; \
    name="handbrake-base-${HANDBRAKE_VERSION}-svthdr${SVT_AV1_HDR_VERSION}-source"; \
    mkdir -p /pack/HandBrake /pack/hdr; \
    tar -C /mnt/stock --exclude=./build --exclude=./.git -cf - . | tar -C /pack/HandBrake -xf -; \
    cp /mnt/hdr/download/SVT-AV1-HDR-v${SVT_AV1_HDR_VERSION}.tar.gz /mnt/hdr/hdr-changes.patch /pack/hdr/; \
    mkdir /out; \
    tar -C /pack -cJf "/out/${name}.tar.xz" --transform "s,^\./,${name}/," .

FROM scratch AS source
COPY --from=source-pack /out/ /

# ---- runtime ----------------------------------------------------------------
# Keep the runtime base on the same Ubuntu release as the build stages. The
# binaries link against system libraries from the build stage, so runtime
# packages need to provide the matching ABI. Recheck the runtime package list
# when changing either base image. Images built FROM this one inherit the
# matching release automatically.
FROM ubuntu:26.04 AS runtime
ARG DEBIAN_FRONTEND=noninteractive
ARG HANDBRAKE_VERSION
ARG SVT_AV1_HDR_VERSION

RUN apt-get update && apt-get install -y --no-install-recommends \
      libass9 libjansson4 libmp3lame0 libnuma1 libogg0 libopus0 \
      libsamplerate0 libspeex1 libtheoradec2 libtheoraenc2 \
      libturbojpeg0 libvorbis0a \
      libvorbisenc2 libx264-165 libvpx12 libfribidi0 libharfbuzz0b \
      libfontconfig1 libfreetype6 \
      libva2 libva-drm2 libdrm2 \
      ca-certificates \
    && rm -rf /var/lib/apt/lists/*

COPY --from=build-stock /src/build/HandBrakeCLI /usr/local/bin/HandBrakeCLI
COPY --from=build-hdr /src/build/HandBrakeCLI /usr/local/bin/HandBrakeCLI-hdr
COPY --from=build-stock /licenses/ /usr/local/share/licenses/handbrake-base/
COPY --from=build-hdr /licenses/hdr/ /usr/local/share/licenses/handbrake-base/hdr/
COPY encoders.json.in NOTICE.md.in /tmp/hb-base/
RUN set -eu; \
    mkdir -p /usr/local/share/handbrake; \
    for f in encoders.json NOTICE.md; do \
      sed -e "s/@HANDBRAKE_VERSION@/${HANDBRAKE_VERSION}/g" \
          -e "s/@SVT_AV1_HDR_VERSION@/${SVT_AV1_HDR_VERSION}/g" \
          "/tmp/hb-base/$f.in" > "/tmp/hb-base/$f"; \
    done; \
    mv /tmp/hb-base/encoders.json /usr/local/share/handbrake/encoders.json; \
    mv /tmp/hb-base/NOTICE.md /usr/local/share/licenses/handbrake-base/NOTICE.md; \
    rm -rf /tmp/hb-base

# NVENC: libnvidia-encode.so.1 is injected at runtime by the NVIDIA container
# runtime, but only when the container is granted the "video" capability.
# Without these, the runtime defaults to compute,utility and every NVENC
# encode fails with "Cannot load libnvidia-encode.so.1". Set here so every
# image built on this one works on Kubernetes without per-manifest env.
ENV NVIDIA_VISIBLE_DEVICES=all \
    NVIDIA_DRIVER_CAPABILITIES=compute,video,utility

# Smoke checks: both binaries start, each offers what the encoder map relies
# on, the trimmed build really is trimmed, and the fork's license texts ship.
RUN set -eu; \
    block='/-e, --encoder/,/^ *-[^ ]/p'; \
    stock=$(HandBrakeCLI --help 2>&1 | sed -n "$block" | sed 's/^ *//'); \
    hdr=$(HandBrakeCLI-hdr --help 2>&1 | sed -n "$block" | sed 's/^ *//'); \
    HandBrakeCLI --version; \
    HandBrakeCLI-hdr --version; \
    echo "$hdr" | grep -qx svt_av1; \
    echo "$hdr" | grep -qx svt_av1_10bit; \
    if echo "$hdr" | grep -qx x265; then echo "HDR build must not contain x265" >&2; exit 1; fi; \
    echo "$stock" | grep -qx x265; \
    echo "$stock" | grep -qx svt_av1; \
\
    for f in LICENSE.md LICENSE-BSD2.md PATENTS.md; do \
      find /usr/local/share/licenses/handbrake-base/hdr -name "$f" | grep -q . ; \
    done; \
    test -s /usr/local/share/licenses/handbrake-base/handbrake/COPYING; \
    for v in stock hdr; do \
      ls /usr/local/share/licenses/handbrake-base/$v/libdovi-crates | grep -q . ; \
    done

LABEL org.opencontainers.image.title="handbrake-base" \
      org.opencontainers.image.description="HandBrakeCLI (stock) and HandBrakeCLI-hdr (SVT-AV1-HDR) for the HandBrake services" \
      org.opencontainers.image.source="https://github.com/TXCJulian/HandBrake_CLI-Base" \
      org.opencontainers.image.version="${HANDBRAKE_VERSION}-svthdr${SVT_AV1_HDR_VERSION}" \
      org.opencontainers.image.licenses="GPL-2.0-only AND BSD-3-Clause-Clear"

CMD ["HandBrakeCLI", "--version"]
