# Pixel Edition cloud backup design

Status: design decision only — no cloud upload code or cloud settings are included in V1.3.0.

## Preferred provider: MEGA

MEGA is the current first-choice integration target because its official client SDK documents client-side end-to-end encryption, includes an Android example, and is published under the 2-clause BSD license. The free storage amount is subject to the plan shown when the account is created; do not hard-code or promise a quota.

References:
- SDK: https://github.com/meganz/sdk
- Android client: https://github.com/meganz/android
- MEGA plans: https://mega.io/pricing

Filen is a possible alternative because its API documents authentication, encryption and file uploads. Its signup free-storage grant can depend on a one-time network eligibility check, and its current Rust SDK is undergoing active development under AGPL-3.0. That creates extra integration and licensing work for this Apache-2.0 project, so it is not the first choice.

## Required user experience

- Cloud backup master switch: OFF by default.
- Automatic generated-image upload: OFF until the user signs in and explicitly enables it.
- Wi-Fi-only upload: ON by default.
- Mobile-data upload: separate opt-in; never infer consent from Android's network permission.
- One-time sign-in: reuse a provider SDK session after login; never store a plaintext password.
- Upload queue: pending, uploading, uploaded, failed, retry and remove actions.
- Per-file progress, pause/resume where supported, last-sync time and provider quota display.
- Sign out must erase the locally stored session. It must not silently delete cloud files.
- Local generation history remains useful and independent if cloud backup is disconnected or disabled.

## Security and privacy requirements

1. Use the official provider SDK's end-to-end encryption flow. Do not upload plaintext using a generic HTTP endpoint and do not invent or reimplement the provider's cryptographic format.
2. The provider SDK must encrypt each image on-device before transfer. The cloud service must not receive the app's decryption keys.
3. Persist only the provider's documented resumable session material using Android Keystore-backed secure storage. Do not log passwords, session tokens, keys or image content.
4. Request upload only after a successful generation and an explicit user opt-in. Do not upload prompts or generation metadata unless a separate future setting is added and the user opts in.
5. Check current network transport before every upload. With Wi-Fi-only enabled, queue uploads while on cellular data and resume after Wi-Fi becomes available.
6. Keep retries bounded and avoid duplicate cloud files after process restarts. Use a stable per-image identifier and verify provider upload completion before marking an item uploaded.
7. Cloud backup errors must never interrupt generation or the existing save-to-gallery flow.

## Android / Flutter integration plan

- Build the official MEGA C++ SDK for Android ARM64 with the NDK/CMake toolchain, or adopt its maintained Android binding if it can be integrated without bundling the whole MEGA app.
- Add a narrow Kotlin/NDK bridge and a Flutter MethodChannel for sign-in, session restore, upload, transfer progress, pause/cancel, quota and sign-out.
- Store the transfer queue and upload preferences in app-private storage. Store session secrets only through Android Keystore-backed storage.
- Use Android's appropriate scheduled/foreground transfer mechanism for large background uploads. Follow Android's foreground-service type and time-limit rules for the target Android release.
- Keep cloud transfer lifecycle separate from the image-generation wake lock. Uploads should not hold a CPU wake lock when idle.

## Acceptance tests before enabling it in a release

- New account sign-in, process restart and session restore.
- Wrong password, expired session, account recovery and sign-out.
- Verify uploaded content can be decrypted only by the authenticated MEGA client.
- Wi-Fi-only blocks cellular upload and resumes on Wi-Fi.
- Upload queue survives process death and does not create duplicate files on retry.
- Pause, cancel, retry, storage quota full and network loss.
- Generation and gallery saving still work when cloud sign-in fails or cloud upload is disabled.
- Confirm no password, session token, key, prompt or file bytes appear in logs.

Until these tests pass, the cloud backup controls must not appear as functional switches in the APK.
