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


### Enable additional readings with KernelSU

1. Expand **Pixel performance** on the main screen.
2. Turn on **Use KernelSU root for hidden readings**.
3. When KernelSU asks, grant superuser access to **Local Diffusion Pixel Edition**.
4. Return to the app. The panel should show a root status and attempt to read zRAM, swap, CPU frequency, Mali frequency and thermal files that Android normally restricts.
5. If you denied the request or it timed out, toggle root off and on to retry.

Root access is optional and is used only for fixed, read-only telemetry file reads. It does not tune or modify the kernel. If the panel says root was denied, open KernelSU and check that this app is allowed. Some individual sensors may still be hidden by SELinux or the kernel driver.

### Generate while the app is backgrounded

When you press **Generate**, Pixel Edition starts an Android foreground service and shows an ongoing notification. The service holds a partial CPU wake lock while inference is active, so the app can continue generating when you switch to another app or turn the display off. It releases the wake lock when generation finishes or fails, when the generation screen is disposed, or after its two-hour safety timeout.

- Allow notifications when Android asks, so the ongoing generation notification is visible.
- Keep the notification present while generation is running.
- Do not force-stop the app or clear its app data during generation.
- Background generation is best-effort. Android can still terminate a process in exceptional memory/system conditions, and thermal throttling may slow inference.
- Root is not required for this feature.

If the new ZIP reports **Data error**, delete the incomplete download and download the versioned artifact again. Extract the ZIP first, then install the APK inside it. The build process checks the APK archive and includes a SHA-256 file; in Termux, run `sha256sum -c [APK filename].sha256` from the extracted folder to verify it.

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

Release APKs now use one persistent Pixel Edition signing key. The GitHub Actions release workflow requires the four `PIXEL_EDITION_...` signing secrets described in [PIXEL_EDITION_SIGNING.md](PIXEL_EDITION_SIGNING.md); release builds are blocked if they are missing. The package ID remains `com.saife48.localdiffusion.pixelized`, and every release must increase the build number after the plus sign in `pubspec.yaml`.

**One-time migration:** older APKs were signed with different temporary debug certificates. Android cannot update those with the new permanent key, so back up any files stored only in Pixel Edition's private app storage, uninstall Pixel Edition once, and install the first permanently signed build. Do not uninstall the original Local Diffusion app. After migration, future builds signed with the same key and a higher build number should update normally.

## Current limitations

- Cloud backup is not part of V1.3.0 yet. Do not expect automatic uploads or cloud sign-in in this build; the current candidate is MEGA, pending a real SDK integration and security testing.

- The monitor is best-effort and read-only. KernelSU access can expose more values, but individual files may still be restricted.
- Mali GPU utilization is not currently measured. A frequency reading does not prove GPU acceleration is being used by inference.
- Background generation uses a foreground service and partial wake lock, but is not immune to force-stop, process termination, severe memory pressure or system restrictions.
- Generation may heat the phone and drain battery while the screen is off; the wake lock is active only during generation and has a failsafe timeout.
- No Tensor G2-specific native engine rebuild or Vulkan optimization has been performed yet. The repository currently contains prebuilt ARM64 native libraries rather than the native engine's C++ source/build tree.
- Root telemetry and screen-off generation need on-device validation.


## Generation History (V1.3.0)

Tap the **history/clock icon** in the top bar of any generation screen to open **Generation History**.

- **Save a local history copy** is on by default. Turn it off to stop making extra local copies; the existing save-to-gallery behavior is unchanged.
- Pixel Edition keeps up to 30 history images, with prompt, mode, sampler, seed, size and date/time details. Older entries are automatically removed when the limit is exceeded.
- Tap an entry to view it full-screen and zoom. Use the delete icon to remove one item or the top-right clear button to remove all history copies.
- These copies are private to the app's storage. They are not uploaded to a cloud service. Clearing app data or uninstalling Pixel Edition removes them.

## Preview visibility (V1.3.0)

After generation, use the labelled **Hide image preview / Show image preview** button beneath the progress area. The control stays visible while the image is hidden. Hiding a preview only collapses it; it does not delete the generated result or stop the existing gallery save. This control is available in all six generation modes.

## Version labels

The release label is now **V1.3.0**. Future releases follow V1.4.0, V1.5.0, and so on. The Android build counter remains an internal number needed for app updates; it is not added to APK filenames or the visible release label.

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
