# Native engine patch notes

This directory contains small, reviewable build/integration patches for the experimental
stable-diffusion.cpp engine. The upstream source is pinned in
`.github/workflows/pixel-native-engine.yml`; do not edit or vendor upstream source
directly into the production app.

## Vulkan headers

The Android NDK provides the Vulkan loader and C headers used for linking, but the
pinned GGML Vulkan backend also includes the Khronos C++ wrapper
`vulkan/vulkan.hpp`. The native workflow stages the matching Khronos
Vulkan-Headers v1.4.328 include directory into the NDK sysroot before configuring
the Vulkan cross-build. This is a build-time header dependency only; it does not
bundle a Vulkan loader or driver into the APK.

## Backend policy

- Prefer Vulkan on the Pixel 7 Pro when the runtime device enumeration confirms
  the Mali GPU is available.
- Keep CPU as the fallback.
- Do not build or select OpenCL for this experimental Pixel configuration until
  its model-load crash is independently diagnosed.
