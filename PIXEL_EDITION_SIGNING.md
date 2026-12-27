# Pixel Edition — permanent Android signing

## Why this change is required

The APKs from two previous GitHub Actions builds were inspected directly. Their Android signing certificates were different:

- Earlier V1.0.2 APK: `92:A9:1D:24:0C:37:23:A3:C1:1B:E8:71:67:1F:B7:A1:9D:E6:F4:15:1C:C0:C6:94:BF:33:95:BC:57:35:5A:5F`
- V1.3.0 APK: `76:A7:B8:F9:63:00:21:A1:07:4D:05:F6:CA:F5:D8:0B:EF:CA:8B:05:89:64:91:6A:76:DB:1C:90:5C:42:30:F2`

Both were signed with the Android debug identity, but the certificate fingerprints differ. Android therefore rejects an update from one build to the other. The ephemeral runner's old private signing key is not available to sign future builds.

A new, permanent Pixel Edition release key has been generated and is intentionally **not committed to this repository**.

## Set up the GitHub Actions secrets once

Download the private keystore file supplied separately:

`Local-Diffusion-Pixel-Edition-release-v1.jks`

Its SHA-256 checksum is:

`d31a80ac6645f28f55a72316b743370d713963853c539f443709d75afed3db95`

The release certificate SHA-256 fingerprint is:

`AE:24:0D:76:C1:B1:35:9C:DD:8F:CC:CC:4C:CB:12:B2:FC:9D:6B:6F:48:63:2D:C5:0A:94:D9:26:A1:B3:2B:77`


On the phone, place it in Downloads and use Termux to create the one-line Base64 value. Run `termux-setup-storage` once first if Termux has not been granted shared-storage access:

```sh
pkg install coreutils
base64 ~/storage/downloads/Local-Diffusion-Pixel-Edition-release-v1.jks | tr -d '\\n'
```

Copy the entire output. In GitHub, open this repository's **Settings → Secrets and variables → Actions → New repository secret**. Add these four secrets:

| Secret name | Value |
|---|---|
| `PIXEL_EDITION_KEYSTORE_BASE64` | The complete Base64 output from the command above |
| `PIXEL_EDITION_STORE_PASSWORD` | The generated password supplied with the keystore |
| `PIXEL_EDITION_KEY_ALIAS` | `pixel-edition` |
| `PIXEL_EDITION_KEY_PASSWORD` | The same generated password |

Do not paste the password or Base64 value into source files, issues, commits, workflow logs, or public messages. The build workflow reads the secrets and decodes the keystore into the temporary Gradle build directory. The decoded key is not uploaded as an artifact.

## App identity and versioning

Keep this Android application ID unchanged:

`com.saife48.localdiffusion.pixelized`

The app label can change independently, but changing the application ID creates a different Android app and prevents normal in-place updates.

Every release must also have a strictly higher Android `versionCode`. In this Flutter project, that is the number after the plus sign in `pubspec.yaml` (currently `1.3.0+5`). Increase it for every installable release.

The release Gradle configuration now refuses to build a release APK unless all four permanent signing secrets are present. Debug builds do not require the release key. This prevents another temporary-key release from being published.

## One-time migration from the old APKs

The previous private keys cannot be recovered from an APK; APKs contain the public signing certificate, not the private key. Because the new permanent key has a different certificate, Android will not accept its first APK as an update over an old Pixel Edition installation.

The main model directory is `/storage/emulated/0/Local Diffusion/Models`, which is outside the app package and should remain after uninstalling. Generated images saved to the shared gallery also remain. App-private items such as Generation History and Saved Generation Presets are removed with the old app, so export or manually preserve anything important from those features before migrating. Then:

1. Complete the four GitHub Actions secrets above.
2. Build and download the first APK signed with the new permanent key.
3. Uninstall **Local Diffusion Pixel Edition only**.
4. Install the new signed APK.
5. Restore any app-private files you backed up, if needed.

The original Local Diffusion app has a different application ID and is not removed by this migration.

After this one-time change, future APKs signed with the same key and a higher versionCode should install as normal updates without uninstalling.

## Keep the signing key safe

Back up the `.jks` file and its password in two safe places. Anyone who gets both can sign an APK that Android accepts as an update to Pixel Edition. Losing the key means future updates under this application ID will no longer be possible without another uninstall/reinstall migration.
