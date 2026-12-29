#!/usr/bin/env bash
set -euo pipefail
SOURCE="native/stable-diffusion.cpp"
if [[ $# -gt 0 ]]; then SOURCE="$1"; fi
ROOT="$(pwd)"
PATCH_DIR="$ROOT/native_engine/patches"
if [[ ! -f "$SOURCE/CMakeLists.txt" || ! -f "$SOURCE/src/core/ggml_extensions.cpp" ]]; then
  echo "::error::Pinned stable-diffusion.cpp source tree was not found at: $SOURCE"
  exit 1
fi
if [[ ! -f "$SOURCE/ggml/include/ggml-ext.h" ]]; then
  echo "::error::Pinned GGML submodule does not expose the custom-kernel extension API."
  exit 1
fi
cp "$PATCH_DIR/nnapi_silu_extension.cpp" "$SOURCE/src/core/nnapi_silu_extension.cpp"
cp "$PATCH_DIR/nnapi_silu_extension.h" "$SOURCE/src/core/nnapi_silu_extension.h"
python3 - "$SOURCE/CMakeLists.txt" "$SOURCE/src/core/ggml_extensions.cpp" <<'PY'
from pathlib import Path
import sys
dollar = chr(36)
cmake = Path(sys.argv[1])
extensions = Path(sys.argv[2])
text = cmake.read_text()
anchor = "target_link_libraries(" + dollar + "{SD_LIB} PRIVATE Threads::Threads)\n"
addition = """target_link_libraries(@DOLLAR@{SD_LIB} PRIVATE Threads::Threads)
if(ANDROID)
    find_library(SD_ANDROID_NEURALNETWORKS_LIB neuralnetworks)
    if(NOT SD_ANDROID_NEURALNETWORKS_LIB)
        message(FATAL_ERROR "Android NNAPI library libneuralnetworks.so was not found")
    endif()
    target_link_libraries(@DOLLAR@{SD_LIB} PRIVATE @DOLLAR@{SD_ANDROID_NEURALNETWORKS_LIB})
    target_compile_definitions(@DOLLAR@{SD_LIB} PRIVATE SD_ENABLE_NNAPI_SILU=1)
endif()
""".replace("@DOLLAR@", dollar)
if "SD_ENABLE_NNAPI_SILU" not in text:
    if anchor not in text: raise SystemExit("CMake link anchor was not found.")
    cmake.write_text(text.replace(anchor, addition, 1))
text = extensions.read_text()
inc = '#include "ggml-ext.h"\n'
if '#include "core/nnapi_silu_extension.h"' not in text:
    if inc not in text: raise SystemExit("GGML extension include anchor was not found.")
    text = text.replace(inc, inc + '#include "core/nnapi_silu_extension.h"\n', 1)
reg = "    auto device    = ggml_backend_get_device(backend);\n"
if "sd_nnapi_silu_register(device);" not in text:
    if reg not in text: raise SystemExit("backend device registration anchor was not found.")
    text = text.replace(reg, reg + """#ifdef SD_ENABLE_NNAPI_SILU
    // Register on every compute backend (CPU and Vulkan), so the denoiser's
    // selected backend can offload large SiLU nodes to google-edgetpu.
    sd_nnapi_silu_register(device);
#endif
""", 1)
extensions.write_text(text)
PY
echo "Applied Tensor G2 NNAPI SiLU extension to $SOURCE"
