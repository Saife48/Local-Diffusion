# Local Diffusion – Pixel Edition

This file records custom changes made on the `pixel-edition` branch. The upstream `main` branch is kept unchanged.

## Target device

- Google Pixel 7 Pro, Google Tensor G2
- 12 GB RAM, Mali-G710 MP7
- Android 16 / Evolution X
- Existing inference baseline: Cortex-A78 variant

## Implemented

### Generated preview visibility
- Added a hide/show control for the generated-image preview.
- Hiding the preview does not clear the retained image widget or cancel image saving.
- A new generation automatically shows its result.
- Clearing/resetting app state restores preview visibility.

### Saved Text-to-Image presets
- Added a save/load panel for generation settings.
- Presets store sampler, CFG, steps, resolution, seed, ETA, guidance, SLG values, clip skip and ControlNet strength.
- Presets are stored in app-private support storage; no extra storage permission is required.
- Prompt and negative prompt text are deliberately excluded.
- Each preset records the model filename as a reminder; loading a preset never changes the currently loaded model.
- Saving a preset with the same name replaces the previous preset of that name.

### Contextual setting help
- Advanced Clip Skip, Eta, Guidance, SLG Scale, Skip Layers and SLG timing explanations are also included in Img2Img, Inpainting, Scribble-to-Image, Outpainting and PhotoMaker.

### Contextual setting help
- Added a reusable information button beside generation and editing settings.
- Tapping the icon expands a short explanation directly below the relevant control.
- Added explanations across Text-to-Image, Img2Img, Inpainting, Scribble-to-Image, Outpainting and PhotoMaker for prompts, sampling, CFG, steps, resolution, seeds, strengths, mask, reference and model options.

### Read-only Pixel performance panel
- Refreshes approximately every two seconds while the main screen is alive.
- Reads RAM totals and availability from `/proc/meminfo`.
- Reads active swap totals/usage from `/proc/swaps`.
- Reads zRAM disk size and compression statistics when exposed in sysfs.
- Estimates aggregate and per-core CPU utilization from successive `/proc/stat` samples.
- Reads CPU frequencies where Android exposes the relevant cpufreq nodes.
- Attempts to read Mali GPU frequency from devfreq.
- Attempts to read accessible thermal zones.
- Displays average generation steps per second based on the UI generation stopwatch.
- Added an optional CPU thread-count selector in the model-load dialog. “Auto (original default)” preserves the previous `getCores() * 2` behavior; manual values pass a chosen thread count to the native context. Android still schedules those threads; this is not CPU affinity.

## Known limitations / not yet implemented

- Android may restrict individual procfs and sysfs files. Unavailable readings are shown as unavailable; the monitor does not request root.
- GPU utilization is not yet exposed. A Mali frequency reading is not the same as GPU utilization.
- Temperature labels are kernel thermal-zone names and may not map cleanly to CPU/GPU package temperatures.
- CPU utilization is observational only. CPU affinity, governors, frequencies, GPU clocks and thermal limits are not changed.
- The configurable thread-count option passes `n_threads` to the existing native context initializer. Its effect must be benchmarked on-device; more threads are not guaranteed to be faster.
- This repository contains prebuilt ARM64 native shared libraries under `android/app/src/main/jniLibs/arm64-v8a`. No native C++ engine source/build tree was found in the checked repository paths, so Tensor G2-specific native compiler or Vulkan changes are not included yet.
- The read-only monitor, preview control, CPU thread selector, contextual help UI and Text-to-Image presets compile in the latest ARM64 build. All still require on-device functional and performance testing on the Pixel 7 Pro.

## Validation status

- Source changes are committed to `pixel-edition`.
- GitHub Actions workflow added for an ARM64 release APK.
- Latest ARM64 APK build succeeded: GitHub Actions run 52108288381; artifact ID 17975298259. This confirms Flutter/Android compilation and artifact upload, not runtime correctness or performance.
