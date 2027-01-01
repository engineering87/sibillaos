#!/usr/bin/env bash
# Builds the llmd-* .deb packages into packages/dist/
# Requires: dpkg-deb
set -euo pipefail

DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DIST="$DIR/dist"
# the dev fallback must sort ABOVE every published release AND above
# the llmd-llamacpp Breaks/Breaks cutoff (<< 0.12): a 0.2.0 fallback
# once made the carrier break the rerank package built next to it,
# because 0.2.0 << 0.12 is true in dpkg ordering. The tilde keeps a
# dev build below the real 0.12.0 tag. Bump this with each release
# branch (docs/releasing.md step 9).
VERSION="${LLMD_VERSION:-0.13.0~dev}"
LLMFIT_VERSION="0.9.36"

# MIT requires the license and copyright notice to travel with the
# binary. The repackaged upstream binaries (llmfit, llama.cpp,
# whisper.cpp, oauth2-proxy) do not carry one inside their release
# archives, so the verbatim upstream LICENSE texts, recorded from the
# pinned tags, live in packages/licenses/ and ship at the Debian
# location /usr/share/doc/<package>/copyright.
ship_license() { # staging package upstream
  install -Dm644 "$DIR/licenses/$3" "$1/usr/share/doc/$2/copyright"
}
mkdir -p "$DIST"

# Target architecture: native by default (the arm64 CI jobs run on
# arm64 runners), overridable for local cross-builds. Only llmfit is
# architecture-specific; every other package is Architecture: all.
DEB_ARCH="${SIBILLA_DEB_ARCH:-$(dpkg --print-architecture)}"
case "$DEB_ARCH" in
  amd64) LLMFIT_TRIPLE="x86_64-unknown-linux-musl" ;;
  arm64) LLMFIT_TRIPLE="aarch64-unknown-linux-musl" ;;
  *) echo "unsupported architecture: $DEB_ARCH" >&2; exit 1 ;;
esac

build_pkg() {
  local name="$1" desc="$2" deps="$3"
  local staging
  staging=$(mktemp -d)
  cp -a "$DIR/$name/." "$staging/"
  mkdir -p "$staging/DEBIAN"
  cat > "$staging/DEBIAN/control" <<EOF
Package: $name
Version: $VERSION
Section: admin
Priority: optional
Architecture: all
Depends: $deps
Maintainer: SibillaOS contributors
Description: $desc
EOF
  # executable bit for the scripts (update-motd.d scripts must be
  # executable or pam_motd silently skips them)
  find "$staging/usr/lib/llmd" "$staging/usr/bin" "$staging/etc/update-motd.d" \
    -type f -exec chmod 755 {} + 2>/dev/null || true
  # a local py_compile (the lint job runs one) must never ship
  find "$staging" -type d -name __pycache__ -exec rm -rf {} + 2>/dev/null || true
  # man pages ship gzipped (Debian policy); -n keeps the build
  # reproducible by not embedding a timestamp
  find "$staging/usr/share/man" -type f -name '*.[1-9]' -exec gzip -9n {} + 2>/dev/null || true
  find "$staging/usr/share/man" -type f -exec chmod 644 {} + 2>/dev/null || true
  # the curated model catalog ships with llmd-hw, with its detached
  # signature when the maintainer has signed it; if both the project
  # key and the signature exist, the build refuses a catalog that
  # does not verify
  if [[ "$name" == "llmd-hw" ]]; then
    # a signature can be valid over an empty file: substance is
    # checked separately before the catalog enters the package
    jq -e '.models | length > 0' "$DIR/../catalog/models.json" >/dev/null \
      || { echo "refusing to embed a catalog with no models" >&2; exit 1; }
    install -D -m644 "$DIR/../catalog/models.json" "$staging/usr/share/llmd/models.json"
    if [[ -f "$DIR/../catalog/models.json.asc" ]]; then
      if [[ -f "$DIR/../apt/sibillaos-archive-key.asc" ]]; then
        local kr
        kr=$(mktemp)
        # --batch --yes: mktemp pre-creates the file and gpg would
        # otherwise ask for overwrite confirmation on /dev/tty
        gpg --batch --yes --dearmor -o "$kr" < "$DIR/../apt/sibillaos-archive-key.asc"
        gpgv --keyring "$kr" "$DIR/../catalog/models.json.asc" "$DIR/../catalog/models.json" \
          || { echo "catalog signature does not verify, refusing to build" >&2; exit 1; }
        rm -f "$kr"
      fi
      install -D -m644 "$DIR/../catalog/models.json.asc" "$staging/usr/share/llmd/models.json.asc"
    fi
  fi
  # APT repo trust: once the project public key is committed, llmd-hw
  # ships the keyring and the sources entry, so installed systems get
  # llmd updates through plain apt
  if [[ "$name" == "llmd-hw" && -f "$DIR/../apt/sibillaos-archive-key.asc" ]]; then
    mkdir -p "$staging/usr/share/keyrings" "$staging/etc/apt/sources.list.d"
    gpg --batch --yes --dearmor -o "$staging/usr/share/keyrings/sibillaos-archive-keyring.gpg" \
      < "$DIR/../apt/sibillaos-archive-key.asc"
    # shipped DISABLED: the repository goes live with the first tagged
    # release, and an unreachable source would fail the installer's
    # final apt-get update; llmd-firstboot enables it after checking
    # that the repository answers
    cat > "$staging/etc/apt/sources.list.d/sibillaos.sources" <<'SRC'
Types: deb
URIs: https://engineering87.github.io/sibillaos/apt/
Suites: ./
Signed-By: /usr/share/keyrings/sibillaos-archive-keyring.gpg
Enabled: no
SRC
  fi
  # the hardened ollama unit lists this path in ReadWritePaths: it must
  # exist at unit start or systemd fails the namespace and ollama
  # crash-loops until firstboot creates it
  if [[ "$name" == "llmd-engine-ollama" ]]; then
    mkdir -p "$staging/var/lib/llmd/models/ollama"
  fi
  # every llmd package carries its license text at the Debian location
  # (the repackaged upstream binaries ship their upstream text instead,
  # via ship_license in their own build sections)
  install -Dm644 "$DIR/../LICENSE" "$staging/usr/share/doc/$name/copyright"
  dpkg-deb --build --root-owner-group "$staging" "$DIST/${name}_${VERSION}_all.deb"
  rm -rf "$staging"
  echo "OK $name"
}

# curl is a real runtime dependency (llmd-firstboot waits on the engine
# API, sibilla-status probes the gateway); it was inherited from the
# base images so far, but a dependency that works by luck is a bug
# zstd: llmd-install-ollama extracts the upstream .tar.zst release
# assets after verifying their recorded sha256
build_pkg llmd-hw            "Hardware detection and engine selection for SibillaOS" "pciutils, jq, curl, zstd"
build_pkg llmd-engine-ollama "Hardened systemd drop-in for Ollama"                    "systemd"
build_pkg llmd-engine-vllm   "vLLM OCI container (podman Quadlet)"                    "podman (>= 4.4)"
build_pkg llmd-gateway       "Unified OpenAI-compatible gateway (Caddy)"              "caddy"
build_pkg llmd-firstboot     "First boot model download and service setup"            "llmd-hw, jq, curl"
build_pkg llmd-webui         "Open WebUI chat interface (opt-in container)"           "podman (>= 4.4), llmd-gateway, python3"
build_pkg llmd-mcp           "Model Context Protocol server (opt-in, sibilla mcp)"    "python3, llmd-gateway"
build_pkg llmd-guard         "Guard model stage for chat completions (opt-in)"         "python3, llmd-llamacpp, llmd-gateway, llmd-hw, curl, jq"
build_pkg llmd-rerank        "Local reranking behind the gateway (opt-in)"             "llmd-llamacpp, llmd-gateway, llmd-hw, curl, jq"
build_pkg llmd-engine-llamacpp "llama.cpp engine for the large tier (opt-in)"          "llmd-llamacpp, llmd-gateway, llmd-hw, curl, jq"

# oauth2-proxy is repackaged from the pinned upstream release; unlike
# whisper.cpp, upstream publishes a per-asset checksum file, so the
# verification mirrors llmfit exactly
# v7.15.5 fixes two Critical auth-bypass advisories (GHSA-63jm-59jj-478j,
# GHSA-wr5q-7wxw-x568); OIDC must not ship on anything older
OAUTH2_PROXY_VERSION="v7.15.5"
build_llmd_oidc() {
  local staging asset base
  base="https://github.com/oauth2-proxy/oauth2-proxy/releases/download/$OAUTH2_PROXY_VERSION"
  asset="oauth2-proxy-$OAUTH2_PROXY_VERSION.linux-$DEB_ARCH.tar.gz"
  if [[ ! -f "$DIST/$asset" ]]; then
    curl -fL --retry 3 -o "$DIST/$asset" "$base/$asset"
    curl -fL --retry 3 -o "$DIST/$asset-sha256sum.txt" "$base/$asset-sha256sum.txt"
  fi
  (cd "$DIST" && sha256sum -c "$asset-sha256sum.txt")
  staging=$(mktemp -d)
  cp -a "$DIR/llmd-oidc/." "$staging/"
  mkdir -p "$staging/DEBIAN" "$staging/usr/lib/llmd/oauth2-proxy"
  tar -xzf "$DIST/$asset" -C "$staging/usr/lib/llmd/oauth2-proxy"
  [[ -n "$(find "$staging/usr/lib/llmd/oauth2-proxy" -name oauth2-proxy -type f)" ]] \
    || { echo "oauth2-proxy not present in the upstream tarball, refusing to build" >&2; exit 1; }
  find "$staging/usr/lib/llmd" "$staging/usr/bin" -type f -exec chmod 755 {} + 2>/dev/null || true
  cat > "$staging/DEBIAN/control" <<EOF
Package: llmd-oidc
Version: $VERSION
Section: admin
Priority: optional
Architecture: $DEB_ARCH
Depends: llmd-gateway
Maintainer: SibillaOS contributors
Description: OIDC authentication for the WebUI (oauth2-proxy $OAUTH2_PROXY_VERSION, opt-in)
EOF
  ship_license "$staging" llmd-oidc oauth2-proxy
  dpkg-deb --build --root-owner-group "$staging" "$DIST/llmd-oidc_${VERSION}_${DEB_ARCH}.deb"
  rm -rf "$staging"
  echo "OK llmd-oidc ($DEB_ARCH, oauth2-proxy $OAUTH2_PROXY_VERSION)"
}
build_llmd_oidc

# whisper.cpp is repackaged from the pinned upstream release like
# llmfit; upstream publishes no checksum file, so the expected hashes
# are recorded here at pin time and the build fails closed on any
# mismatch or on a missing recording
# binary builds live on numbered releases since upstream moved assets off
# semantic tags; b5454 is the build matching v1.9.5 (ggml hardening fixes)
WHISPER_TAG="b5454"
WHISPER_SHA256_AMD64="a72becf15d7917f990f6313867a52638b82b7f9ef237fb0c980dac56a135781c"
WHISPER_SHA256_ARM64="6b95ebfc60447df48e70ef00a73bdc3f41679ed2d01ef465827206a2ff325149"
build_llmd_speech() {
  local staging asset base want
  base="https://github.com/ggml-org/whisper.cpp/releases/download/$WHISPER_TAG"
  case "$DEB_ARCH" in
    amd64) asset="whisper-bin-ubuntu-x64.tar.gz";   want="$WHISPER_SHA256_AMD64" ;;
    arm64) asset="whisper-bin-ubuntu-arm64.tar.gz"; want="$WHISPER_SHA256_ARM64" ;;
  esac
  [[ -n "$want" ]] || { echo "whisper asset hash not recorded for $DEB_ARCH, refusing to build" >&2; exit 1; }
  if [[ ! -f "$DIST/$asset" ]]; then
    curl -fL --retry 3 -o "$DIST/$asset" "$base/$asset"
  fi
  echo "$want  $DIST/$asset" | sha256sum -c - \
    || { echo "whisper asset does not match the recorded sha256, refusing to build" >&2; exit 1; }
  staging=$(mktemp -d)
  cp -a "$DIR/llmd-speech/." "$staging/"
  mkdir -p "$staging/DEBIAN" "$staging/usr/lib/llmd/whisper"
  tar -xzf "$DIST/$asset" -C "$staging/usr/lib/llmd/whisper"
  [[ -n "$(find "$staging/usr/lib/llmd/whisper" -name whisper-server -type f)" ]] \
    || { echo "whisper-server not present in the upstream tarball, refusing to build" >&2; exit 1; }
  find "$staging/usr/lib/llmd" "$staging/usr/bin" -type f -exec chmod 755 {} + 2>/dev/null || true
  cat > "$staging/DEBIAN/control" <<EOF
Package: llmd-speech
Version: $VERSION
Section: admin
Priority: optional
Architecture: $DEB_ARCH
Depends: llmd-gateway, llmd-hw, curl, jq
Recommends: ffmpeg
Maintainer: SibillaOS contributors
Description: Local speech-to-text behind the gateway (whisper.cpp $WHISPER_TAG, opt-in)
EOF
  ship_license "$staging" llmd-speech whisper.cpp
  dpkg-deb --build --root-owner-group "$staging" "$DIST/llmd-speech_${VERSION}_${DEB_ARCH}.deb"
  rm -rf "$staging"
  echo "OK llmd-speech ($DEB_ARCH, whisper.cpp $WHISPER_TAG)"
}
build_llmd_speech

# llama.cpp's server is repackaged from the pinned upstream build into
# its own carrier package, shared by the llamacpp engine and the
# rerank/guard sidecars: one pinned llama.cpp on the machine, same
# discipline as whisper.cpp (numbered build releases, hashes recorded
# here at pin time from GitHub's per-asset sha256 digests, fail closed
# on any mismatch). b13368 is the build the upstream v1.2.0 release
# points at. Only llama-server and its shared libraries ship. The
# binary lived inside llmd-rerank until 0.12, hence Replaces/Breaks:
# the cutoff is the build's own version, never a literal, because
# every rerank built BEFORE this build carries the files and every
# rerank built WITH it does not - a literal 0.12 once broke the
# upgrade-test, whose branch debs are versioned RELEASED+ci1 and so
# sat below the literal together with the rerank built next to them.
LLAMACPP_TAG="b13368"
LLAMACPP_SHA256_AMD64="20bc773e5520fd593df1cd7f51d9845f4b7e565296fbda940db739727358ba83"
LLAMACPP_SHA256_ARM64="d8d87879ea308f4f3e6bfcd2ed2b913e39da20d1da890958607be6aa51494580"
build_llmd_llamacpp() {
  local staging asset base want unpack srv
  base="https://github.com/ggml-org/llama.cpp/releases/download/$LLAMACPP_TAG"
  case "$DEB_ARCH" in
    amd64) asset="llama-$LLAMACPP_TAG-bin-ubuntu-x64.tar.gz";   want="$LLAMACPP_SHA256_AMD64" ;;
    arm64) asset="llama-$LLAMACPP_TAG-bin-ubuntu-arm64.tar.gz"; want="$LLAMACPP_SHA256_ARM64" ;;
  esac
  [[ -n "$want" ]] || { echo "llama.cpp asset hash not recorded for $DEB_ARCH, refusing to build" >&2; exit 1; }
  if [[ ! -f "$DIST/$asset" ]]; then
    curl -fL --retry 3 -o "$DIST/$asset" "$base/$asset"
  fi
  echo "$want  $DIST/$asset" | sha256sum -c - \
    || { echo "llama.cpp asset does not match the recorded sha256, refusing to build" >&2; exit 1; }
  staging=$(mktemp -d)
  unpack=$(mktemp -d)
  mkdir -p "$staging/DEBIAN" "$staging/usr/lib/llmd/llamacpp"
  tar -xzf "$DIST/$asset" -C "$unpack"
  srv=$(find "$unpack" -name llama-server -type f | head -1)
  [[ -n "$srv" ]] \
    || { echo "llama-server not present in the upstream tarball, refusing to build" >&2; exit 1; }
  cp "$srv" "$staging/usr/lib/llmd/llamacpp/"
  # versioned library files plus the .so.N symlinks the loader asks
  # for; cp -a keeps the links, flattening keeps their targets adjacent
  find "$unpack" \( -type f -o -type l \) -name '*.so*' \
    -exec cp -a {} "$staging/usr/lib/llmd/llamacpp/" \;
  rm -rf "$unpack"
  find "$staging/usr/lib/llmd" -type f -exec chmod 755 {} + 2>/dev/null || true
  cat > "$staging/DEBIAN/control" <<EOF
Package: llmd-llamacpp
Version: $VERSION
Section: admin
Priority: optional
Architecture: $DEB_ARCH
Replaces: llmd-rerank (<< $VERSION)
Breaks: llmd-rerank (<< $VERSION)
Maintainer: SibillaOS contributors
Description: Pinned llama.cpp server binary (llama.cpp $LLAMACPP_TAG, shared carrier)
EOF
  ship_license "$staging" llmd-llamacpp llama.cpp
  dpkg-deb --build --root-owner-group "$staging" "$DIST/llmd-llamacpp_${VERSION}_${DEB_ARCH}.deb"
  rm -rf "$staging"
  echo "OK llmd-llamacpp ($DEB_ARCH, llama.cpp $LLAMACPP_TAG)"
}
build_llmd_llamacpp

# llmfit is repackaged from the pinned upstream release so the ISO does
# not depend on external installers at install time; the tarball is
# verified against the sha256 file published with the release
build_llmfit() {
  local staging asset base
  base="https://github.com/AlexsJones/llmfit/releases/download/v$LLMFIT_VERSION"
  asset="llmfit-v$LLMFIT_VERSION-$LLMFIT_TRIPLE.tar.gz"
  if [[ ! -f "$DIST/$asset" ]]; then
    curl -fL --retry 3 -o "$DIST/$asset" "$base/$asset"
    curl -fL --retry 3 -o "$DIST/$asset.sha256" "$base/$asset.sha256"
  fi
  (cd "$DIST" && sha256sum -c "$asset.sha256")
  staging=$(mktemp -d)
  mkdir -p "$staging/usr/bin" "$staging/DEBIAN" "$staging/tmp-extract"
  tar -xzf "$DIST/$asset" -C "$staging/tmp-extract"
  install -m755 "$(find "$staging/tmp-extract" -type f -name llmfit | head -1)" \
    "$staging/usr/bin/llmfit"
  rm -rf "$staging/tmp-extract"
  cat > "$staging/DEBIAN/control" <<EOF
Package: llmd-llmfit
Version: $LLMFIT_VERSION
Section: admin
Priority: optional
Architecture: $DEB_ARCH
Maintainer: SibillaOS contributors
Description: llmfit model recommender (repackaged upstream MIT binary)
EOF
  ship_license "$staging" llmd-llmfit llmfit
  dpkg-deb --build --root-owner-group "$staging" "$DIST/llmd-llmfit_${LLMFIT_VERSION}_${DEB_ARCH}.deb"
  rm -rf "$staging"
  echo "OK llmd-llmfit ($DEB_ARCH)"
}
build_llmfit

# llmd: metapackage so "apt install llmd" pulls the whole stack onto an
# existing Ubuntu; `sibilla setup` then turns it into an appliance
build_meta() {
  local staging
  staging=$(mktemp -d)
  mkdir -p "$staging/DEBIAN"
  cat > "$staging/DEBIAN/control" <<EOF
Package: llmd
Version: $VERSION
Section: admin
Priority: optional
Architecture: all
Depends: llmd-hw, llmd-engine-ollama, llmd-engine-vllm, llmd-engine-llamacpp, llmd-llamacpp, llmd-gateway, llmd-firstboot, llmd-webui, llmd-mcp, llmd-speech, llmd-rerank, llmd-guard, llmd-oidc, llmd-llmfit
Maintainer: SibillaOS contributors
Description: SibillaOS LLM stack (metapackage)
 Pulls the SibillaOS components onto an existing Ubuntu system. After
 installing, run 'sudo sibilla setup' to detect the hardware, install
 the inference engine and serve an OpenAI-compatible API.
EOF
  install -Dm644 "$DIR/../LICENSE" "$staging/usr/share/doc/llmd/copyright"
  dpkg-deb --build --root-owner-group "$staging" "$DIST/llmd_${VERSION}_all.deb"
  rm -rf "$staging"
  echo "OK llmd (metapackage)"
}
build_meta

echo "packages in $DIST"
