# Pixel Edition V2 Experimental

A second, side-by-side app for comparing the experimental native engine against the stable Pixel Edition.

## App identity

- Stable app package ID: `com.saife48.localdiffusion.pixelized`
- Stable version checkpoint: `1.4.0+6`
- Experimental package ID: `com.saife48.localdiffusion.pixelized.experimental`
- Experimental version: `1.5.0+7`
- Launcher label: `Local Diffusion Pixel Edition V2 Experimental`
- Development branch: `pixel-v2-experimental`
- Stable branch: `pixel-edition` (not modified by experimental work)

The distinct Android package IDs permit both apps to be installed simultaneously. The two apps have independent private app data, preferences, presets, history, queues, and WorkManager databases. The existing stable release key is retained for update continuity within each package; a package ID mismatch prevents either APK from updating the other.

## Storage separation

- Model files explicitly selected from shared storage are not duplicated; either app may select the same model.
- Private generation history and copied history images are stored in each app's own Android sandbox.
- Generated images are saved into a separate gallery album named `Local Diffusion V2 Experimental`.
- MEGA backup uploads use a V2-specific remote filename prefix so V2 backups do not overwrite stable app uploads.
- Files saved by the Android gallery remain visible in the device's shared media collection, but are sorted into the V2 album.

## Engine routing

The experimental app defaults to **V2 Vulkan (Experimental)** and also offers **V2 CPU (Experimental)**. Both choices load the V2 Vulkan build containing the runtime CPU/Vulkan backend plugins and select a device through the engine's device list. Legacy CPU, Vulkan and OpenCL choices remain available.

V2 currently handles the Text-to-Image path only. Img2Img, Inpainting, Outpainting, ControlNet editing, PhotoMaker/reference conditioning, Scribble and Upscaling remain on the existing legacy engine. The app keeps the original native libraries and does not replace their C ABI.

The V2 worker checks Android API level before loading its library. If the V2 library cannot be opened, or if V2 model loading/preload fails (including a model using legacy-only LoRA, textual-inversion or ControlNet components), the worker retries with the existing Legacy CPU engine. If V2 generation itself returns an error or a request uses unsupported advanced conditioning, it reports the reason instead of silently ignoring those settings; the user can choose a Legacy backend for that request.

## Current validation state (2026-12-28)

- Experimental app identity and side-by-side APK workflow configured.
- V2 Dart FFI bindings and explicit sampler/scheduler/quantization mapping tests added.
- V2 Text-to-Image worker-isolate integration is in source.
- V2 library staging is configured to preserve the original native libraries and fail on conflicting ELF dependencies.
- Native shared libraries are stripped of unneeded symbols and checked for ABI, exported symbols, SONAME and `$ORIGIN` runpaths by CI.

**No installable experimental APK has been built yet. Native V2 library loading, model loading and image generation have not been tested on the Pixel 7 Pro.** Static analysis and a successful native compile do not establish runtime correctness or a speed improvement. Do not claim performance until controlled on-device comparisons are completed.

## Release workflow

The `Pixel Edition V2 Experimental Android APK` workflow now runs automatically when relevant source/build files change on `pixel-v2-experimental`; it also supports manual dispatch. It calls the dedicated V2 native workflow, stages only the V2 Vulkan bundle beside the original app libraries, and verifies package ID, signature and native library entries before uploading a versioned APK.

Do not merge this branch into `pixel-edition` to install it. Keep the stable branch and its app independent.
