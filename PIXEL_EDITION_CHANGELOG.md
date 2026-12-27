# Local Diffusion – Pixel Edition

This file records custom changes made on the `pixel-edition` branch. The upstream `main` branch is kept unchanged.

## Target device

- Google Pixel 7 Pro, Google Tensor G2
- 12 GB RAM, Mali-G710 MP7
- Android 16 / Evolution X
- Existing inference baseline: Cortex-A78 variant

## Implemented

### Background generation while using other apps or locking the screen
- Added an Android foreground service for user-started generation in Text-to-Image, Img2Img, Inpainting, Outpainting, Scribble-to-Image and PhotoMaker.
- Shows an ongoing “Local Diffusion is generating” notification.
- Holds a partial CPU wake lock only while the generation service is active, with a two-hour failsafe timeout.
- Stops the service on generation success, generation/model errors, or generation-screen disposal.
- No root permission is required for background generation.
- This keeps the Flutter process and inference isolate eligible to continue while the app is backgrounded or the display is off. Android can still stop an app under exceptional memory/system conditions; force-stop, app-data clearing, process termination, or a service-start rejection interrupts the work.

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
- Added a reusable information button beside generation and editing settings.
- Tapping the icon expands a short explanation directly below the relevant control.
- Added explanations across Text-to-Image, Img2Img, Inpainting, Scribble-to-Image, Outpainting and PhotoMaker for prompts, sampling, CFG, steps, resolution, seeds, strengths, mask, reference and model options.

### Pixel performance panel and optional KernelSU telemetry
- Refreshes RAM/CPU telemetry approximately every two seconds; protected-file reads are cached for five seconds when root is enabled.
- Reads RAM totals and availability from `/proc/meminfo`.
- Reads active swap totals/usage from `/proc/swaps`.
- Reads zRAM device size and compression statistics from zRAM sysfs when exposed.
- Estimates aggregate and per-core CPU utilization from successive `/proc/stat` samples.
- Reads CPU frequencies where the cpufreq nodes are exposed.
- Attempts to read Mali GPU frequency from devfreq and accessible thermal zones.
- Added an explicit **Use KernelSU root for hidden readings** switch. When enabled, the app requests superuser access and uses a fixed list of read-only shell file reads for protected telemetry. Root denial is shown in the panel; retries are blocked until the switch is toggled off/on.
- Root telemetry does not change CPU/GPU frequencies, governors, zRAM, swap, thermal limits or kernel settings.
- Displays average generation steps per second based on the UI generation stopwatch.
- Added an optional CPU thread-count selector in the model-load dialog. “Auto (original default)” preserves the previous `getCores() * 2` behavior; manual values pass a chosen thread count to the native context. Android still schedules those threads; this is not CPU affinity.

## Known limitations / not yet implemented

- Android may restrict individual procfs and sysfs files. Use the explicit KernelSU switch for the additional fixed read-only telemetry attempt; the root manager must grant access to this app.
- GPU utilization is not yet exposed. A Mali frequency reading is not the same as GPU utilization.
- Temperature labels are kernel thermal-zone names and may not map cleanly to CPU/GPU package temperatures.
- CPU utilization is observational only. CPU affinity, governors, frequencies, GPU clocks and thermal limits are not changed.
- The configurable thread-count option passes `n_threads` to the existing native context initializer. Its effect must be benchmarked on-device; more threads are not guaranteed to be faster.
- This repository contains prebuilt ARM64 native shared libraries under `android/app/src/main/jniLibs/arm64-v8a`. No native C++ engine source/build tree was found in the checked repository paths, so Tensor G2-specific native compiler or Vulkan changes are not included yet.
- Root telemetry, background generation and the foreground service still require on-device validation on the Pixel 7 Pro, including checking KernelSU authorization, screen-off continuation, service notification, wake-lock release and battery/thermal behavior.

## Validation status

- Source changes are committed to `pixel-edition`.
- GitHub Actions workflow added for an ARM64 release APK.
- Current target version: 1.0.3+4. A fresh ARM64 build is running with the root-telemetry, foreground-service, wake-lock, versioned-artifact and checksum changes; do not treat those additions as validated until the run passes and on-device testing is complete.
