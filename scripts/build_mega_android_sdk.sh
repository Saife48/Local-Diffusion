#!/usr/bin/env bash
set -euo pipefail

# Build MEGA's official Android file-storage SDK for ARM64 and stage its Java/Kotlin
# bindings plus libmega.so into the app's generated-source directory.
#
# Pinned source: https://github.com/meganz/sdk/tree/v10.23.0
# The SDK is built from source; no unofficial upload endpoint or custom crypto is used.

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SDK_TAG="v10.23.0"
SDK_DIR="${MEGA_SDK_DIR:-${RUNNER_TEMP:-/tmp}/mega-sdk-${SDK_TAG}}"
VCPKG_ROOT="${VCPKG_ROOT:-${RUNNER_TEMP:-/tmp}/vcpkg}"
ANDROID_HOME="${ANDROID_HOME:-${ANDROID_SDK_ROOT:-}}"
NDK_VERSION="27.1.12297006"
CMAKE_VERSION="3.31.1"
NDK_ROOT="${NDK_ROOT:-${ANDROID_HOME}/ndk/${NDK_VERSION}}"
OUTPUT_DIR="${ROOT_DIR}/android/app/src/main/mega-sdk"

fail() {
  echo "ERROR: $*" >&2
  exit 1
}

[[ -n "${ANDROID_HOME}" ]] || fail "ANDROID_HOME or ANDROID_SDK_ROOT is not set."
[[ -x "${NDK_ROOT}/ndk-build" ]] || fail "Android NDK ${NDK_VERSION} was not found at ${NDK_ROOT}."
CMAKE_BIN="${ANDROID_HOME}/cmake/${CMAKE_VERSION}/bin"
if [[ -x "${CMAKE_BIN}/cmake" ]]; then
  export PATH="${CMAKE_BIN}:${PATH}"
fi
command -v cmake >/dev/null 2>&1 || fail "CMake is not installed."
CMAKE_ACTUAL_VERSION="$(cmake --version | head -n 1)"
echo "Using ${CMAKE_ACTUAL_VERSION}"
command -v swig >/dev/null 2>&1 || fail "SWIG is not installed."
command -v javac >/dev/null 2>&1 || fail "A JDK is required to generate the Java bindings."
command -v git >/dev/null 2>&1 || fail "Git is not installed."

echo "==> Preparing MEGA SDK ${SDK_TAG}"
if [[ ! -d "${SDK_DIR}/.git" ]]; then
  rm -rf "${SDK_DIR}"
  mkdir -p "$(dirname "${SDK_DIR}")"
  git clone --filter=blob:none --depth 1 --branch "${SDK_TAG}" \
    https://github.com/meganz/sdk.git "${SDK_DIR}"
fi
git -C "${SDK_DIR}" fetch --depth 1 origin "refs/tags/${SDK_TAG}:refs/tags/${SDK_TAG}" >/dev/null 2>&1 || true
git -C "${SDK_DIR}" checkout --detach "${SDK_TAG}"
SDK_COMMIT="$(git -C "${SDK_DIR}" rev-parse HEAD)"
echo "MEGA SDK commit: ${SDK_COMMIT}"

echo "==> Preparing VCPKG"
if [[ ! -f "${VCPKG_ROOT}/bootstrap-vcpkg.sh" ]]; then
  rm -rf "${VCPKG_ROOT}"
  mkdir -p "$(dirname "${VCPKG_ROOT}")"
  git clone --filter=blob:none https://github.com/microsoft/vcpkg.git "${VCPKG_ROOT}"
fi
"${VCPKG_ROOT}/bootstrap-vcpkg.sh" -disableMetrics

EXAMPLE_JNI="${SDK_DIR}/examples/android/ExampleApp/app/src/main/jni"
EXAMPLE_MAIN="${SDK_DIR}/examples/android/ExampleApp/app/src/main"
[[ -f "${EXAMPLE_JNI}/cmake.sh" ]] || fail "The official MEGA Android CMake script is missing."

# CMake 4.5 on newer hosted runners attempts to build a C++26 std module
# with the Android NDK clang toolchain. That host standard-library module is
# optional and currently incompatible with this NDK. Use the pinned Android
# SDK CMake and disable only CMake's optional module scanning/import support.
python3 - "${EXAMPLE_JNI}/cmake.sh" <<'PY'
from pathlib import Path
import sys

script = Path(sys.argv[1])
source = script.read_text()
needle = "        -DANDROID_ABI=${ABI} &>>${LOG_FILE}"
replacement = (
    "        -DANDROID_ABI=${ABI} \\\n"
    "        -DCMAKE_CXX_MODULE_STD=OFF \\\n"
    "        -DCMAKE_CXX_SCAN_FOR_MODULES=OFF &>>${LOG_FILE}"
)
if needle not in source:
    raise SystemExit("Could not find the pinned MEGA cmake.sh argument insertion point.")
script.write_text(source.replace(needle, replacement))
PY

echo "==> Building the official ARM64 SDK (this is the slow native-build step)"
(
  cd "${EXAMPLE_JNI}"
  BUILD_ARCHS="arm64-v8a" \
  NDK_ROOT="${NDK_ROOT}" \
  ANDROID_NDK_HOME="${NDK_ROOT}" \
  VCPKG_ROOT="${VCPKG_ROOT}" \
  bash cmake.sh
)

LIBRARY="${EXAMPLE_MAIN}/jniLibs/arm64-v8a/libmega.so"
GENERATED_JAVA="${EXAMPLE_MAIN}/java/nz/mega/sdk"
BINDING_SOURCE="${SDK_DIR}/bindings/java/nz/mega/sdk"
[[ -s "${LIBRARY}" ]] || fail "The SDK build did not produce libmega.so."
[[ -d "${GENERATED_JAVA}" ]] || fail "The SDK build did not produce its Java bindings."
[[ -f "${BINDING_SOURCE}/MegaApiJava.java" ]] || fail "MegaApiJava.java was not found in the pinned SDK."

echo "==> Staging SDK files in the Android app"
rm -rf "${OUTPUT_DIR}"
mkdir -p "${OUTPUT_DIR}/java/nz/mega/sdk" "${OUTPUT_DIR}/jniLibs/arm64-v8a"

# The SDK's public Android binding layer includes maintained Java and Kotlin files.
# MegaApiSwing is the official desktop GUI adapter and imports javax.swing,
# which is not part of Android. The Android app uses MegaApiAndroid instead.
find "${BINDING_SOURCE}" -maxdepth 1 -type f \
  \( -name '*.java' -o -name '*.kt' \) \
  ! -name 'MegaApiSwing.java' \
  -exec cp -f {} "${OUTPUT_DIR}/java/nz/mega/sdk/" \;

# SWIG-generated Java wrappers are produced by the official CMake build.
find "${GENERATED_JAVA}" -maxdepth 1 -type f -name '*.java' \
  ! -name 'MegaApiSwing.java' \
  -exec cp -f {} "${OUTPUT_DIR}/java/nz/mega/sdk/" \;

cp -f "${LIBRARY}" "${OUTPUT_DIR}/jniLibs/arm64-v8a/libmega.so"
cp -f "${SDK_DIR}/LICENSE" "${OUTPUT_DIR}/MEGA-SDK-LICENSE.txt"

cat > "${OUTPUT_DIR}/SDK-VERSION.txt" <<EOF
MEGA Android SDK tag: ${SDK_TAG}
MEGA Android SDK commit: ${SDK_COMMIT}
Android ABI: arm64-v8a
Android native API baseline: 28
SDK source: https://github.com/meganz/sdk
EOF

# Fail early if the Android API or native library is missing from the staged output.
# The desktop Swing adapter must never enter the Android Java source set.
[[ ! -e "${OUTPUT_DIR}/java/nz/mega/sdk/MegaApiSwing.java" ]] || fail "Desktop-only MegaApiSwing.java was staged into the Android source set."
for required in MegaApiJava.java MegaApiAndroid.java MegaRequestListenerInterface.kt MegaTransferListenerInterface.kt; do
  [[ -s "${OUTPUT_DIR}/java/nz/mega/sdk/${required}" ]] || fail "Required SDK binding is missing: ${required}"
done

mkdir -p "${ROOT_DIR}/android/app/src/main/assets/licenses"
cp -f "${SDK_DIR}/LICENSE" \
  "${ROOT_DIR}/android/app/src/main/assets/licenses/MEGA-SDK-LICENSE.txt"

echo "MEGA SDK staged successfully:"
du -h "${OUTPUT_DIR}/jniLibs/arm64-v8a/libmega.so"
find "${OUTPUT_DIR}/java/nz/mega/sdk" -maxdepth 1 -type f | wc -l
