# Pixel Edition — Beginner Guide

This guide explains the first Pixel Edition additions in plain language.

## Where to find the new controls

### Pixel performance panel

Open the main generation screen. The expandable **Pixel performance** card appears below the backend selector and above the model-loading controls.

The panel is read-only. It does not change CPU clocks, GPU clocks, governors, thermal limits, swap configuration, or CPU affinity.

| Reading | What it means |
| --- | --- |
| RAM used / available | Memory figures read from Android's /proc/meminfo. |
| Swap used | Active swap devices reported by /proc/swaps. This may include zRAM and storage-backed swap. |
| zRAM compressed | Compressed data size reported by the zRAM driver's mm_stat, if readable. |
| CPU total / per-core | Approximate CPU activity calculated from two /proc/stat samples. The first sample is only a baseline. |
| CPU frequency | Current frequency if Android exposes a readable cpufreq sysfs node. |
| Mali GPU frequency | Current Mali devfreq frequency if the driver exposes it. This is not GPU utilization. |
| Thermal sensors | Kernel thermal-zone readings. Sensor names are kernel-provided and may not identify a physical component clearly. |
| Average speed | Approximate generation steps per second, measured from the app's generation timer and latest progress callback. |

Android may hide some /proc or /sys values. **Unavailable** means the operating system did not expose that reading to the app; it does not mean that hardware is not working.

### CPU Threads setting

Open **Load Model**. The model-loading dialog now includes **CPU Threads**.

- **Auto (original default):** keeps the original engine setting, getCores() * 2.
- **Manual value:** passes the selected number of inference threads to the native engine.

This is a thread-count control, not CPU pinning. Android still chooses which CPU cores run those threads. More threads do not always mean faster generation; they can increase heat, contention, and memory pressure.

## Safe way to benchmark thread counts

1. Start with **Auto** and generate the same prompt/model/resolution/steps three times.
2. Let the phone cool between runs. Keep the screen brightness, power mode, and other conditions similar.
3. Record generation time, average steps/s, hottest thermal reading, and crashes/stalls.
4. Repeat with a modest manual value such as 4 threads, then 6, then 8 if those choices are available.
5. Keep the setting that is consistently faster without excessive heat or instability. Return to Auto if results are worse.

Do not change kernel governors, CPU frequencies, GPU clocks, thermal limits, or affinity settings as part of this test.

## Generated preview hide/show

After an image is generated, use the small down-arrow control above the preview to hide it. The up-arrow restores it. Hiding the preview does not delete the image data or cancel the existing gallery-save operation. New generations automatically show their preview.

## Installation and updates

The custom Android application ID is com.saife48.localdiffusion.pixelized, and its launcher label is **Local Diffusion Pixel Edition**, so it can be installed alongside the original app.

The current cloud build uses the Gradle debug signing configuration for its release APK. A cloud runner may generate a different debug signing key on a later run. Until a persistent signing key is configured securely, an update may require uninstalling the previous Pixel Edition APK before installing a newly built one. This does not require uninstalling the original Local Diffusion app.

## Current limitations

- The monitor is best-effort and read-only.
- Mali GPU utilization is not currently measured.
- A frequency reading does not prove that GPU acceleration is being used by inference.
- No Tensor G2-specific native engine rebuild or Vulkan optimization has been performed yet. The repository currently contains prebuilt ARM64 native libraries rather than the native engine's C++ source/build tree.
- The CPU thread selector, monitor, and preview control need on-device validation.

## Inline explanations for settings

Most settings now have a small information icon beside them. Tap the icon to expand a short explanation underneath the setting. Tap it again to collapse the explanation. The help text is educational only; it does not change the setting value.

The help buttons are being added across Text-to-Image, Img2Img, Inpainting, Scribble-to-Image, Outpainting and PhotoMaker. Their descriptions are specific to each mode, especially for Img2Img denoising strength and inpainting mask strength.

## Saved Text-to-Image presets

Open the **Saved Generation Presets** accordion below the generation settings.

- **Save current settings** asks for a name and stores the current sampler, CFG, steps, width, height, seed, ETA, guidance, SLG options, Clip Skip and ControlNet strength.
- **Load a preset** shows the presets you have saved. Choose one to restore those settings.
- Saving another preset with the same name replaces the earlier one.
- The prompt and negative prompt are not saved.
- The preset remembers the model filename used when it was saved, but loading a preset does not load or change a model.
- Presets live in the app's private storage, so no new storage permission is required. They are separate from gallery images and may be lost if Pixel Edition is uninstalled or its app data is cleared.

The editing modes also include explanations for the advanced sampling controls: Clip Skip, Eta, Guidance, SLG Scale, Skip Layers, and the SLG start/end range.
