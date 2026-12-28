# Pixel Edition V2 Experimental

This branch produces a second, side-by-side Android application. It is deliberately isolated from the installed V1.4.0 Pixel Edition.

## App identity

- Stable app package ID: `com.saife48.localdiffusion.pixelized`
- Experimental app package ID: `com.saife48.localdiffusion.pixelized.experimental`
- Launcher label: `Local Diffusion Pixel Edition V2 Experimental`
- Branch: `pixel-v2-experimental`
- Stable branch: `pixel-edition` (not modified by this branch setup)

Because Android identifies installed applications by package ID, the two builds can be installed at the same time. They use the same persistent release signing key, but their different package IDs keep Android from treating one as an update of the other.

## Data separation

Android gives each package its own private application sandbox. The following app-private data therefore stays separate:

- Pixel Edition preferences and performance profiles.
- Generation presets.
- Private generation-history index and copied history images.
- Other app-private files and preferences maintained by Android plugins.

Model files that the user explicitly selects from shared storage are not copied or duplicated by this split. Both apps may select the same read-only model file. Images saved to Android's shared gallery/media collection can be visible from either app; the apps' private in-app history stores remain separate.

## Native-engine status (2026-12-28)

The experimental native libraries have compiled successfully in GitHub Actions, including the expected device-diagnostic exports. The V2 FFI bindings and memory-profile code are present in this branch.

**The V2 engine is not yet wired into the generation pipeline and has not passed on-device inference testing.** A successful native-library build is not proof that the experimental app can generate images. Integration, fallback behavior, ABI/package validation, APK build checks and Pixel 7 Pro runtime testing are still required before a test APK is produced.

## Release workflow

Use the manual `Pixel Edition V2 Experimental Android APK` workflow on this branch only. The workflow verifies the APK's package ID and signature before publishing the versioned artifact.

Do not merge this branch into `pixel-edition` merely to install the experimental app. Keep the stable branch and its installed app independent.
