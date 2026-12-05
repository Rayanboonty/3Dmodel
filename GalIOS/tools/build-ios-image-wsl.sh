#!/usr/bin/env bash
# Build your own iOS 27 image set for GalIOS on a Windows PC, inside WSL2 (Ubuntu 24.04), from the .ipsw you
# downloaded. It runs OneiOS's own scripts (github.com/akshaynexus/OneiOS, docs/building.md sections 1-3):
#
#   your .ipsw  ->  fetch (decrypts the OS images)  ->  kernel inputs  ->  XNU kernel  ->  kernel.kc  ->  image set
#   -> OneiOS_iOS27.0.1_24A446_iPhone18-2.tar.zst (about 11 GB), copied to your Windows Downloads folder.
#
# Usage, in the Ubuntu window:
#   bash build-ios-image-wsl.sh "C:\Users\You\Downloads\iPhone18,2_27.0.1_24A446_Restore.ipsw"
#   bash build-ios-image-wsl.sh /mnt/c/Users/You/Downloads/iPhone18,2_27.0.1_24A446_Restore.ipsw
#   bash build-ios-image-wsl.sh --setup-only        # install and build the tools, then stop
#   bash build-ios-image-wsl.sh --download          # no .ipsw: read the needed parts from Apple's servers (10.6 GB)
#
# GalIOS runs this same script on the phone itself (inside an Ubuntu chroot, see phone-build.sh) with
#   GALIOS_PROGRESS=<file>   the current step is written there, and "done" or "failed: <step>" at the end
#   GALIOS_OUT_DIR=<dir>     the finished archive is copied there (the phone's Download folder)
#
# The IPSW must be the one OneiOS pins: iPhone 17 Pro Max (iPhone18,2), iOS 27.0.1, build 24A446. Any other is
# refused by OneiOS's checks. Run it again after any stop: finished steps are skipped (markers in ~/oneios-build).
# Needs: about 60 GB free inside WSL, internet (Apple's key service decrypts the OS images; sources from GitHub).
# The result stays on your PC. Never upload or share it: it is built from Apple's firmware.
set -euo pipefail

WORK="${GALIOS_WORK:-$HOME/oneios-build}"
ONEIOS="$WORK/OneiOS"
PROFILE="profiles/ios-27.0.1-iPhone18,2.toml"
ARCHIVE="OneiOS_iOS27.0.1_24A446_iPhone18-2.tar.zst"
LIBDISPATCH_TAG="swift-6.0.3-RELEASE"
APFS_FUSE_COMMIT="66b86bd525e8cb90f9012543be89b1f092b75cf3"
BWRAP_TAG="v0.11.2"

STEP="starting"
progress() { [ -z "${GALIOS_PROGRESS:-}" ] || printf '%s\n' "$*" > "$GALIOS_PROGRESS" 2>/dev/null || true; }
say()  { STEP="$*"; progress "$*"; printf '\n\033[1;36m==> %s\033[0m\n' "$*"; }
ok()   { printf '\033[1;32m    %s\033[0m\n' "$*"; }
die()  { progress "failed: $*"; printf '\n\033[1;31mSTOPPED: %s\033[0m\n' "$*" >&2; exit 1; }
done_mark() { touch "$WORK/.done-$1"; }
is_done()   { [ -f "$WORK/.done-$1" ]; }
SUDO=""; [ "$(id -u)" = 0 ] || SUDO="sudo"
# Any failing command ends the run with the step it was in; finished steps are kept, so running again resumes.
trap 'rc=$?; progress "failed: $STEP (exit $rc)"; printf "\n\033[1;31mSTOPPED during: %s (exit %s).\033[0m\nRun the same command again to continue from here. If it stops at the same place, send the last 20 lines above.\n" "$STEP" "$rc" >&2' ERR

setup_only=0
download=0
ipsw_arg=""
for a in "$@"; do
  case "$a" in
    --setup-only) setup_only=1 ;;
    --download) download=1 ;;
    -h|--help) sed -n '2,19p' "$0"; exit 0 ;;
    *) ipsw_arg="$a" ;;
  esac
done
[ "$setup_only" = 1 ] || [ "$download" = 1 ] || [ -n "$ipsw_arg" ] || { sed -n '2,19p' "$0"; die "give the path of your .ipsw, or --download"; }

mkdir -p "$WORK"

# ---------------------------------------------------------------------------------------------------------------
# 0. Checks: Linux (WSL2), space, and the IPSW
# ---------------------------------------------------------------------------------------------------------------
[ "$(uname -s)" = Linux ] || die "run this inside Ubuntu (WSL2), not in Windows PowerShell"
if grep -qi microsoft /proc/version 2>/dev/null; then
  ok "WSL detected"
  [ -e /dev/fuse ] || die "/dev/fuse is missing: update WSL from PowerShell with 'wsl --update', then 'wsl --shutdown' and reopen Ubuntu"
fi
free_gb=$(df -Pk "$WORK" | awk 'NR==2 {print int($4/1048576)}')
[ "$free_gb" -ge "${GALIOS_MIN_FREE_GB:-60}" ] || [ "$setup_only" = 1 ] || die "only ${free_gb} GB free; about 60 GB are needed (on a PC: free space on drive C:; on the phone: internal storage)"
ok "${free_gb} GB free"

IPSW=""
if [ "$setup_only" = 0 ] && [ "$download" = 0 ]; then
  case "$ipsw_arg" in
    [A-Za-z]:\\*|[A-Za-z]:/*) command -v wslpath >/dev/null || die "wslpath missing: give the path as /mnt/c/..."
                              IPSW=$(wslpath -u "$ipsw_arg") ;;
    *) IPSW="$ipsw_arg" ;;
  esac
  [ -f "$IPSW" ] || die "no file at $IPSW"
  case "$(basename "$IPSW")" in
    iPhone18,2_27.0.1_24A446_Restore.ipsw) ok "IPSW: $(basename "$IPSW") ($(du -h "$IPSW" | cut -f1))" ;;
    *) printf '\033[1;33m    The file is named %s, not iPhone18,2_27.0.1_24A446_Restore.ipsw.\n    OneiOS checks the contents and will stop if it is not iOS 27.0.1 (24A446) for iPhone18,2.\033[0m\n' "$(basename "$IPSW")" ;;
  esac
  # Reading 10 GB through /mnt/c is slow; a copy inside WSL is much faster for the many range reads.
  if [[ "$IPSW" == /mnt/* ]]; then
    local_copy="$WORK/$(basename "$IPSW")"
    if [ ! -f "$local_copy" ] || [ "$(stat -c %s "$local_copy")" != "$(stat -c %s "$IPSW")" ]; then
      say "Copying the IPSW into WSL (faster to read there; a few minutes)"
      cp "$IPSW" "$local_copy.part" && mv "$local_copy.part" "$local_copy"
    fi
    IPSW="$local_copy"
  fi
fi

# ---------------------------------------------------------------------------------------------------------------
# 1. Packages
# ---------------------------------------------------------------------------------------------------------------
PACKAGES=(build-essential clang lld llvm git make cmake ninja-build python3 python3-venv flex bison m4 autoconf
  automake pkg-config bubblewrap libblocksruntime-dev zstd tmux curl patch unzip xz-utils ca-certificates
  fuse3 libfuse3-dev zlib1g-dev libbz2-dev libattr1-dev libicu-dev lzfse liblzfse-dev meson libcap-dev
  libbsd-dev uuid-dev bc libelf-dev libssl-dev)  # libbsd + libuuid: OneiOS kernel/README.md, "Linux"
# Checked on every run (not a done-marker): a newer version of this script may need packages an older run did not.
missing=()
for p in "${PACKAGES[@]}"; do dpkg-query -W -f='${Status}' "$p" 2>/dev/null | grep -q "install ok installed" || missing+=("$p"); done
if [ ${#missing[@]} -gt 0 ]; then
  say "Installing build packages: ${missing[*]}${SUDO:+ (asks for your Ubuntu password)}"
  $SUDO apt-get update -q
  $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q "${missing[@]}"
fi
ok "build packages installed"

# OneiOS's kernel is built on Linux with clang 23 (kernel/README.md: "clang 23.1.4 + ld64-956.6"); Ubuntu 24.04's own
# clang is 18, too old for it. LLVM's own package server has clang 23 for Ubuntu 24.04 (amd64 and arm64).
LLVM_VER=23
# CMake 4 refuses old projects (cmake_minimum_required < 3.5): accept them.
export CMAKE_POLICY_VERSION_MINIMUM=3.5
LLVM_BIN=/usr/lib/llvm-$LLVM_VER/bin
if [ ! -x "$LLVM_BIN/clang" ] || [ ! -x "$LLVM_BIN/ld.lld" ]; then
  say "Installing clang $LLVM_VER from apt.llvm.org (the kernel needs it; Ubuntu's clang is 18)"
  . /etc/os-release
  $SUDO install -d -m 0755 /etc/apt/keyrings
  curl -fsSL https://apt.llvm.org/llvm-snapshot.gpg.key | $SUDO tee /etc/apt/keyrings/apt.llvm.org.asc >/dev/null
  echo "deb [signed-by=/etc/apt/keyrings/apt.llvm.org.asc] http://apt.llvm.org/$VERSION_CODENAME/ llvm-toolchain-$VERSION_CODENAME-$LLVM_VER main" |
    $SUDO tee /etc/apt/sources.list.d/llvm-$LLVM_VER.list >/dev/null
  $SUDO apt-get update -q
  $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q clang-$LLVM_VER lld-$LLVM_VER llvm-$LLVM_VER
fi
export PATH="$LLVM_BIN:$PATH" XNU_LINUX_CLANG="$LLVM_BIN/clang" CROSS_CLANG="$LLVM_BIN/clang"
ok "compiler: $(clang --version | head -1)"
python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 11) else 1)' || die "python3 3.11 or newer is needed"

# ---------------------------------------------------------------------------------------------------------------
# 2. libdispatch (the kernel's Apple-style linker needs it; Ubuntu 24.04 has no package)
# ---------------------------------------------------------------------------------------------------------------
if [ ! -e /usr/include/dispatch/dispatch.h ] || ! ldconfig -p | grep -q 'libdispatch\.so '; then
  say "Building libdispatch ($LIBDISPATCH_TAG)"
  rm -rf "$WORK/src/libdispatch"
  git clone -q --depth 1 -b "$LIBDISPATCH_TAG" https://github.com/swiftlang/swift-corelibs-libdispatch.git "$WORK/src/libdispatch"
  # Its warnings are errors (-Werror), and clang 23 has warnings swift-6.0.3's code predates
  # (-Wunused-but-set-global, stricter -Wsign-conversion): warnings stay warnings.
  sed -i '/-Werror>/d' "$WORK/src/libdispatch/cmake/modules/DispatchCompilerWarnings.cmake"
  cmake -S "$WORK/src/libdispatch" -B "$WORK/src/libdispatch/build" -G Ninja -DCMAKE_BUILD_TYPE=Release \
    -DCMAKE_C_COMPILER=clang -DCMAKE_CXX_COMPILER=clang++ -DCMAKE_INSTALL_PREFIX=/usr -DBUILD_TESTING=OFF >/dev/null
  ninja -C "$WORK/src/libdispatch/build"
  $SUDO ninja -C "$WORK/src/libdispatch/build" install >/dev/null
  $SUDO ldconfig
fi
ok "libdispatch: $(ldconfig -p | awk '/libdispatch\.so /{print $NF; exit}')"

# ---------------------------------------------------------------------------------------------------------------
# 3. apfs-fuse (reads the iOS disk images without root; not packaged for Ubuntu)
# ---------------------------------------------------------------------------------------------------------------
if ! command -v apfs-fuse >/dev/null; then
  say "Building apfs-fuse"
  $SUDO env DEBIAN_FRONTEND=noninteractive apt-get install -y -q build-essential cmake git libfuse3-dev zlib1g-dev \
    libbz2-dev libattr1-dev libicu-dev liblzfse-dev >/dev/null 2>&1 || true
  # Up to three tries: a clone or submodule cut short by the network was the usual cause of a stop here.
  # Built with gcc (cc/c++): apfs-fuse is plain C++ and needs nothing from clang 23.
  apfs_ok=0
  for try in 1 2 3; do
    # gcc first; if this Ubuntu's gcc rejects the code, clang 23 next.
    if [ $try = 2 ]; then ACC=$LLVM_BIN/clang ACXX=$LLVM_BIN/clang++; else ACC=/usr/bin/gcc ACXX=/usr/bin/g++; fi
    rm -rf "$WORK/src/apfs-fuse"
    if git clone -q https://github.com/sgan81/apfs-fuse.git "$WORK/src/apfs-fuse" &&
       git -C "$WORK/src/apfs-fuse" checkout -q "$APFS_FUSE_COMMIT" &&
       git -C "$WORK/src/apfs-fuse" submodule update -q --init --recursive &&
       cmake -S "$WORK/src/apfs-fuse" -B "$WORK/src/apfs-fuse/build" -DCMAKE_BUILD_TYPE=Release -DUSE_FUSE3=ON -DCMAKE_POLICY_VERSION_MINIMUM=3.5 \
         "-DCMAKE_CXX_FLAGS=-include cstdint -include cstring -include cstdio -w" "-DCMAKE_C_FLAGS=-w" \
         -DCMAKE_C_COMPILER="$ACC" -DCMAKE_CXX_COMPILER="$ACXX" > "$WORK/apfs-fuse-build.log" 2>&1 &&
       make -C "$WORK/src/apfs-fuse/build" -j"$(nproc)" >> "$WORK/apfs-fuse-build.log" 2>&1; then
      apfs_ok=1; break
    fi
    echo "apfs-fuse: try $try failed; the errors:"; grep -E -A3 'error|Error' "$WORK/apfs-fuse-build.log" 2>/dev/null | head -n 30
    sleep 5
  done
  [ $apfs_ok = 1 ] || die "apfs-fuse did not build (log: $WORK/apfs-fuse-build.log, its last lines are above)"
  $SUDO install -m 0755 "$WORK/src/apfs-fuse/build/apfs-fuse" /usr/local/bin/apfs-fuse
fi
ok "apfs-fuse: $(command -v apfs-fuse)"

# ---------------------------------------------------------------------------------------------------------------
# 3b. bubblewrap 0.10 or newer: the kernel build overlays /usr/bin with --overlay-src/--tmp-overlay, which Ubuntu
#     24.04's bubblewrap 0.9.0 does not have. Built into /usr/local/bin, which comes before /usr/bin on PATH.
# ---------------------------------------------------------------------------------------------------------------
bwrap_ok() { command -v bwrap >/dev/null && bwrap --help 2>&1 | grep -q -- '--overlay-src'; }
if ! bwrap_ok; then
  say "Building bubblewrap ${BWRAP_TAG#v} (the kernel build needs 0.10 or newer)"
  rm -rf "$WORK/src/bubblewrap"
  git clone -q --depth 1 -b "$BWRAP_TAG" https://github.com/containers/bubblewrap.git "$WORK/src/bubblewrap"
  meson setup "$WORK/src/bubblewrap/build" "$WORK/src/bubblewrap" --prefix=/usr/local \
    -Dman=disabled -Dselinux=disabled -Dtests=false >/dev/null
  ninja -C "$WORK/src/bubblewrap/build" >/dev/null
  $SUDO ninja -C "$WORK/src/bubblewrap/build" install >/dev/null
  hash -r
fi
bwrap_ok || die "bubblewrap with --overlay-src is still not first on PATH ($(command -v bwrap))"
ok "bubblewrap: $(bwrap --version) at $(command -v bwrap)"

# ---------------------------------------------------------------------------------------------------------------
# 4. Rust (OneiOS's oneios-tool builds the kernel collection)
# ---------------------------------------------------------------------------------------------------------------
[ -f "$HOME/.cargo/env" ] && . "$HOME/.cargo/env"
if ! command -v cargo >/dev/null; then
  say "Installing Rust"
  curl -fsSL https://sh.rustup.rs | sh -s -- -y --profile minimal
  . "$HOME/.cargo/env"
fi
ok "rust: $(rustc --version)"

# ---------------------------------------------------------------------------------------------------------------
# 5. OneiOS and its references
# ---------------------------------------------------------------------------------------------------------------
# The same OneiOS commit as GalaxyIOS's runtime and GPU pack (GalIOS/gpu/ONEIOS_REF): its main moves many times a day,
# and a kernel built from whatever main was at that moment could fail to build or not match the runtime (the
# on-phone build's kernel error). ONEIOS_REF=main builds from the newest main instead.
ONEIOS_REF="${ONEIOS_REF:-0fd47d4eb68f560933f4cdd72c678d4fe3959eda}"
if [ ! -d "$ONEIOS/.git" ]; then
  say "Getting OneiOS"
  git clone -q https://github.com/akshaynexus/OneiOS.git "$ONEIOS"
fi
git -C "$ONEIOS" fetch -q origin || echo "    (could not update OneiOS; using the copy already here)"
if [ "$ONEIOS_REF" = main ]; then
  git -C "$ONEIOS" checkout -q -B main origin/main 2>/dev/null || true
else
  git -C "$ONEIOS" -c advice.detachedHead=false checkout -q "$ONEIOS_REF" || die "OneiOS $ONEIOS_REF is not reachable: check the connection and run again"
fi
cd "$ONEIOS"
if ! is_done references; then
  say "Getting OneiOS's source references (UniXNU and the drivers it builds)"
  scripts/setup/get-references.sh
  done_mark references
fi
# The kernel's own sources at OneiOS's pinned commits (kernel/pins.sh). kernel/build-hosted.sh does not fetch them
# itself (only build-linux.sh does), so on a fresh checkout its base, Droid-VM-UniXNU, would be missing.
if ! is_done kernel-sources || [ ! -d external/Droid-VM-UniXNU ]; then
  say "Getting the kernel's pinned sources"
  kernel/fetch.sh
  done_mark kernel-sources
fi
# OneiOS since 2026-11-21 fetches, decrypts and builds the image set with its own oneios-tool (no ipsw program, no
# scripts/fetch or scripts/image/build.sh); an older pin (ONEIOS_REF) still has those scripts and uses them.
OT="$ONEIOS/tools/oneios-tool/target/release/oneios-tool"
if [ -x scripts/fetch/fetch.sh ]; then
  if [ ! -x out/bin/ipsw ]; then
    say "Getting the ipsw tool (decrypts Apple's OS images)"
    scripts/fetch/get-ipsw-cli.sh
  fi
elif [ ! -x "$OT" ] || [ "$(cat "$WORK/.oneios-tool" 2>/dev/null)" != "$(git rev-parse HEAD)" ]; then
  say "Building OneiOS's oneios-tool (fetch, decryption, image set)"
  cargo build --release --manifest-path tools/oneios-tool/Cargo.toml -p oneios-tool
  git rev-parse HEAD > "$WORK/.oneios-tool"
fi
ok "OneiOS ready: $(git log -1 --format='%h %cs')"

# A newer OneiOS whose kernel changed (its hosted patches, the drivers, the kernel's pins, the generators and the
# prelink in oneios-tool): the kernel, its collection and the image are made again, from a clean kernel build, and
# the pinned sources are fetched again when the pins moved. Git's tree hashes of those folders name what the kernel
# was built from; a kernel built before GalIOS kept that record counts as an old one.
src_of() { local out="" p; for p in "$@"; do out="$out $(git rev-parse -q --verify "HEAD:$p" 2>/dev/null || echo none)"; done; echo "${out# }"; }
kernel_src=$(src_of kernel drivers tools/oneios-tool/crates/oneios-kernel tools/oneios-tool/crates/oneios-prelink)
pins_src=$(src_of kernel/pins.sh)
if is_done kernel && [ "$(cat "$WORK/.kernel-src" 2>/dev/null)" != "$kernel_src" ]; then
  say "OneiOS's kernel changed since this kernel was built ($(git log -1 --format='%h %cs' -- kernel drivers)): it is built again with the image"
  rm -f "$WORK/.done-kernel" "$WORK/.done-prelink" "$WORK/.done-image" "$WORK/.done-verify"
  rm -rf "$ONEIOS/out/kernel-hosted-galios"
  if [ "$(cat "$WORK/.kernel-pins" 2>/dev/null)" != "$pins_src" ]; then
    say "Getting the kernel's pinned sources again (the pins moved)"
    kernel/fetch.sh
  fi
fi

if [ "$setup_only" = 1 ]; then
  say "Setup done. Run again with the path of your .ipsw to build the image."
  exit 0
fi

# ---------------------------------------------------------------------------------------------------------------
# 6. The build (OneiOS docs/building.md sections 1-3)
# ---------------------------------------------------------------------------------------------------------------
# The inputs of the old scripts (the ipsw program's decryption) are not what oneios-tool's image build reads: a change
# of fetcher fetches again (from the same .ipsw; nothing is downloaded with one given).
fetcher=$([ -x scripts/fetch/fetch.sh ] && echo scripts || echo oneios-tool)
if is_done fetch && [ "$(cat "$WORK/.fetcher" 2>/dev/null || echo scripts)" != "$fetcher" ]; then
  say "OneiOS reads the IPSW with its own tool now: the IPSW is read again"
  rm -f "$WORK/.done-fetch" "$WORK/.done-image" "$WORK/.done-verify"
  rm -rf inputs/24A446
fi
if ! is_done fetch; then
  if [ -n "$IPSW" ]; then
    say "Reading the IPSW and decrypting the OS images (10.6 GB; asks Apple's key service for the keys)"
  else
    say "Downloading iOS 27.0.1 from Apple and decrypting the OS images (10.6 GB)"
  fi
  if [ -x scripts/fetch/fetch.sh ]; then scripts/fetch/fetch.sh ${IPSW:+--source "$IPSW"} "$PROFILE"
  else "$OT" build fetch ${IPSW:+--source "$IPSW"} "$PROFILE"; fi
  echo "$fetcher" > "$WORK/.fetcher"
  done_mark fetch
fi
if ! is_done kernel-inputs; then
  say "Kernel inputs (Apple's kernelcache and device tree from the IPSW)"
  scripts/image/kernel-inputs.sh "$PROFILE"
  done_mark kernel-inputs
fi
# When the kernel build stops: the first real errors from its logs (make runs many jobs at once, so the line that
# failed is usually far above the last lines), and a copy of the logs next to the finished image's place.
kernel_failed() {
  local logs; logs=$(find "$ONEIOS/out/kernel-hosted-galios" -path '*/logs/*.log' -newer "$WORK/.kernel-start" 2>/dev/null)
  [ -n "$logs" ] || logs=$(find "$ONEIOS/out/kernel-hosted-galios" -path '*/logs/*.log' 2>/dev/null)
  printf '\n\033[1;33m── the first errors in the kernel logs ──\033[0m\n'
  # shellcheck disable=SC2086
  grep -h -E '(error:|Error [0-9]+|\*\*\*|fatal|No such file|not found|undefined|Permission denied|Traceback|Killed|out of memory)' $logs 2>/dev/null |
    grep -v -E 'Entering directory|Leaving directory|warning:|-Werror|jobserver' | awk '!seen[$0]++' | head -40 || true
  local dest="${GALIOS_OUT_DIR:-}"
  [ -n "$dest" ] && [ -d "$dest" ] || dest="$HOME"
  mkdir -p "$dest/galios-build-logs" && for f in $logs; do cp -f "$f" "$dest/galios-build-logs/" 2>/dev/null; done
  printf '\033[1;33mThe full kernel logs are in %s/galios-build-logs (send kernel-bootstrap.log or kernel.log).\033[0m\n' "$dest"
}
if ! is_done kernel; then
  touch "$WORK/.kernel-start"
  # The toolchain OneiOS lays out remembers which clang it found: after a compiler change (clang 18 -> 23), it and
  # the half-built kernel are made again, once.
  want_cc="$(clang --version | head -1)"
  if [ -f "$WORK/.kernel-clang" ] && [ "$(cat "$WORK/.kernel-clang")" != "$want_cc" ] || { [ ! -f "$WORK/.kernel-clang" ] && [ -d "$ONEIOS/out/toolchain" ]; }; then
    say "The compiler changed: rebuilding the kernel toolchain (a few minutes, once)"
    rm -rf "$ONEIOS/out/toolchain" "$ONEIOS/out/kernel-hosted-galios"
  fi
  echo "$want_cc" > "$WORK/.kernel-clang"
  say "Building the XNU kernel (10-20 minutes the first time)"
  if [ -n "${GALIOS_CHROOT:-}" ]; then
    # On the phone (GalIOS's own Ubuntu): the kernel build puts four helpers (xcrun, plutil, codesign, csh) in
    # /usr/bin through a bwrap overlay mount, which Android's /data refuses ("Can't make overlay mount", GalIOS 1.8
    # on an S25 Ultra). This Ubuntu is GalIOS's alone, so they are installed there for good instead; build-hosted.sh
    # then finds them in place and skips bwrap. The same toolchain steps build-hosted.sh runs first come first here.
    kernel/linux/setup-toolchain.sh
    TC="$ONEIOS/out/toolchain"
    [ -x "$TC/unixnu/CommandLineTools/usr/bin/xnu-host-cc" ] && [ "$TC/unixnu" -nt kernel/linux/clang-wrapper ] || kernel/linux/unixnu-layout.sh
    for t in xcrun plutil codesign csh; do install -m 0755 "$TC/unixnu/usrbin/$t" "/usr/bin/$t"; done
    ok "kernel helpers installed in this Ubuntu's /usr/bin (no overlay needed)"
  fi
  env HOSTED_OUT=galios XNU_FILESET_REFERENCE=1 kernel/build-hosted.sh || { kernel_failed; false; }
  echo "$kernel_src" > "$WORK/.kernel-src"
  echo "$pins_src" > "$WORK/.kernel-pins"
  done_mark kernel
fi
if ! is_done prelink; then
  say "Building the kernel collection (kernel.kc)"
  env KERNEL=out/kernel/current-hosted-galios/xnu.macho REFERENCE=out/kernel/current-hosted-galios/reference.macho \
    kernel/prelink/build.sh
  done_mark prelink
fi
# The GPU pack: OneiOS's Metal plug-in (GPU acceleration: wallpaper, blur, Liquid Glass, smooth animation), guest
# helpers and capture plug-in. They need Apple's iOS SDK (Xcode), so GalIOS builds them on GitHub's macOS runners
# (.github/workflows/galios-gpu.yml) and publishes them as a release; here the newest one is fetched, checked and put
# in out/userland, where OneiOS's image hook places and trusts them. A new pack means a new image (and a new Data seed).
GPU_REPO=${GALIOS_GPU_REPO:-Rayanboonty/3Dmodel}
gpu_pack() {
  local api="https://api.github.com/repos/$GPU_REPO/releases?per_page=40" auth=() tag url dir
  [ -z "${GITHUB_TOKEN:-}" ] || auth=(-H "Authorization: Bearer $GITHUB_TOKEN")
  tag=$(curl -fsSL "${auth[@]}" "$api" 2>/dev/null | python3 -c 'import json, sys
for r in json.load(sys.stdin):
    if r["tag_name"].startswith("galios-gpu-") and not r.get("draft") and any(a["name"] == "galios-gpu-pack.tar.gz" for a in r["assets"]):
        print(r["tag_name"]); break' 2>/dev/null || true)
  if [ -z "$tag" ]; then
    printf '\033[1;33m    No GPU pack published yet (or GitHub not reachable): this image composites on the CPU.\033[0m\n'
    return 0
  fi
  if [ "$(cat "$WORK/.gpu-pack" 2>/dev/null)" = "$tag" ] && [ -f "$ONEIOS/out/userland/NativeAdrenoMetal.bundle/Info.plist" ]; then
    ok "GPU pack $tag in place"
    return 0
  fi
  say "Getting the GPU pack $tag (OneiOS's Metal plug-in, built on macOS)"
  url="https://github.com/$GPU_REPO/releases/download/$tag"
  dir=$(mktemp -d)
  curl -fL --retry 3 -o "$dir/pack.tar.gz" "$url/galios-gpu-pack.tar.gz"
  curl -fsSL --retry 3 -o "$dir/pack.sha256" "$url/galios-gpu-pack.tar.gz.sha256"
  [ "$(cut -d' ' -f1 < "$dir/pack.sha256")" = "$(sha256sum "$dir/pack.tar.gz" | cut -d' ' -f1)" ] ||
    die "the GPU pack download is damaged: run again"
  rm -rf "$ONEIOS/out/userland.new" && mkdir -p "$ONEIOS/out/userland.new"
  tar -xzf "$dir/pack.tar.gz" -C "$ONEIOS/out/userland.new" && rm -rf "$dir"
  [ -f "$ONEIOS/out/userland.new/userland/NativeAdrenoMetal.bundle/Info.plist" ] || die "the GPU pack $tag has no NativeAdrenoMetal.bundle"
  rm -rf "$ONEIOS/out/userland" && mv "$ONEIOS/out/userland.new/userland" "$ONEIOS/out/userland" && rm -rf "$ONEIOS/out/userland.new"
  echo "$tag" > "$WORK/.gpu-pack"
  rm -f "$WORK/.done-image"   # the image is made again with it
  ok "GPU pack $tag: $(python3 -c 'import json,sys; j=json.load(open(sys.argv[1])); print(j.get("xcode",""), "SDK", j.get("sdk",""))' "$ONEIOS/out/userland/galios-gpu.json" 2>/dev/null)"
}
[ -n "${GALIOS_NO_GPU_PACK:-}" ] || gpu_pack

if ! is_done image; then
  say "Building the image set (about 11 GB)"
  rm -f "$WORK/.done-verify"
  if [ -x scripts/image/build.sh ]; then scripts/image/build.sh "$PROFILE" --kernel out/kernel/24A446/kernel.kc
  else "$OT" build image "$PROFILE" --repo . --no-fetch --pack --kernel-kc out/kernel/24A446/kernel.kc; fi
  done_mark image
fi
if ! is_done verify || [ ! -f "out/image/$ARCHIVE" ]; then
  say "Checking the archive"
  if [ -x scripts/image/verify.sh ]; then scripts/image/verify.sh "out/image/$ARCHIVE"
  else "$OT" image verify "out/image/$ARCHIVE"; fi
  done_mark verify
fi

# ---------------------------------------------------------------------------------------------------------------
# 7. Hand it to Windows
# ---------------------------------------------------------------------------------------------------------------
dest="${GALIOS_OUT_DIR:-}"
if [ -z "$dest" ] && command -v cmd.exe >/dev/null 2>&1; then
  winuser=$(cmd.exe /c "echo %USERNAME%" 2>/dev/null | tr -d '\r')
  [ -n "$winuser" ] && [ -d "/mnt/c/Users/$winuser/Downloads" ] && dest="/mnt/c/Users/$winuser/Downloads"
fi
if [ -n "$dest" ]; then
  if [ -f "$dest/$ARCHIVE" ] && cmp -s "out/image/$ARCHIVE.sha256" "$dest/$ARCHIVE.sha256" &&
     [ "$(stat -c %s "$dest/$ARCHIVE")" = "$(stat -c %s "out/image/$ARCHIVE")" ]; then
    ok "the image in $dest is this one already"
  else
    say "Copying the image to $dest"
    mkdir -p "$dest"
    cp "out/image/$ARCHIVE" "$dest/$ARCHIVE.part" && mv -f "$dest/$ARCHIVE.part" "$dest/$ARCHIVE"
    cp "out/image/$ARCHIVE.sha256" "$dest/"
    ok "$dest/$ARCHIVE"
  fi
  [ -z "${winuser:-}" ] || ok "Windows path: C:\\Users\\$winuser\\Downloads\\$ARCHIVE"
else
  ok "The image is at $ONEIOS/out/image/$ARCHIVE"
fi
# The iPhone's own identity: the iPhone18,2 device tree read from your IPSW (kernel inputs), for GalIOS's
# "iPhone screen features" switch (always-on display, Dynamic Island, the iPhone's panel values). Built from Apple's
# firmware like the image: it stays on your PC and phone. Copied every run, so an image built before has it too.
IDENTITY="OneiOS_iPhone18-2_identity.adt"
ident=$(ls out/kernel-inputs/*/devicetree.bin 2>/dev/null | head -1 || true)
if [ -n "$ident" ] && [ -s "$ident" ]; then
  if [ -n "$dest" ]; then
    cp "$ident" "$dest/$IDENTITY.part" && mv -f "$dest/$IDENTITY.part" "$dest/$IDENTITY"
    ok "$dest/$IDENTITY (for iPhone screen features)"
  else
    ok "The iPhone identity is at $ONEIOS/$ident (copy it as $IDENTITY)"
  fi
else
  printf '\033[1;33m    No iPhone device tree in out/kernel-inputs: iPhone screen features need it (run again).\033[0m\n'
  rm -f "$WORK/.done-kernel-inputs"
fi
cat <<EOF

Done. Next, on the phone:
  1. Copy $ARCHIVE to the phone's Download folder (USB cable, File Explorer: Phone > Internal storage > Download).
  2. Open GalIOS > Setup > iOS 27 image: it appears under "Found on this phone". Tap Import.
  3. For the always-on display and the Dynamic Island: copy $IDENTITY to the same Download folder, then
     GalIOS > Setup > iPhone screen features > Turn on.
Keep these files to yourself: they are built from Apple's firmware.
EOF
progress "done"
