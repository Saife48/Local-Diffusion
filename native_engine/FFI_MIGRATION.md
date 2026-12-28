# Native engine V2 FFI migration plan

Status (December 28, 2026): the V2 Dart FFI adapter, explicit sampler/scheduler/weight-type mappings and mapping tests pass the targeted Flutter validation. The V2 adapter is now wired to the experimental Text-to-Image worker isolate only. V2 library-open and model-load failures fall back to the existing Legacy CPU engine; a V2 Vulkan model-load failure first retries the V2 CPU device. Img2Img, Inpainting, Outpainting, ControlNet editing, PhotoMaker/reference conditioning, Scribble and Upscaling remain on the legacy engine. The experimental app has a separate package ID and an APK workflow that stages the V2 Vulkan library without replacing legacy libraries. Native V2 packaging and Pixel 7 Pro runtime inference are not yet validated; generation-time stability, output quality, full feature parity and performance remain untested.

## Implemented in the isolated Dart adapter

- Runtime device enumeration with `sd_list_devices`; prefer Vulkan, then CPU, and allow explicit CPU/Vulkan selection. The adapter rejects OpenCL.
- Android API 28 guard before opening the experimental library; the app's minimum SDK is unchanged.
- Model and diffusion-model path selection, separate CLIP-L/CLIP-G/T5XXL/VAE/TAESD/ControlNet paths, quantization/backend parameters, flash-attention options, CPU thread count, and model preloading.
- Text-to-Image settings: prompt, negative prompt, dimensions, seed, sampler, scheduler, steps, batch count, CFG, distilled guidance, eta, clip skip, VAE tiling and optional inference caching controls. Caching is opt-in.
- Img2Img with RGB initial-image tensor and strength.
- Inpainting with RGB initial-image tensor and one-channel grayscale mask. When the caller supplies no mask, the adapter creates a full-white mask, matching the existing worker's default.
- Outpainting using the app's pre-padded RGB image plus one-channel mask.
- Optional RGB ControlNet input image, strength and caller-specified control type. Control type is not guessed; use the correct type for the selected model/input.
- Explicit typed LoRA arrays (path, multiplier, high-noise flag) and typed textual-inversion embedding name/path arrays.
- Synchronous per-context progress callback relay for loading stages and per-step sampling progress. Native log callback registration is intentionally deferred: the current Dart callback bridge is not safe to invoke from the native output thread. Native errors use status codes and `sd_get_last_error` instead.
- Cooperative cancellation (`SD_CANCEL_ALL` and `SD_CANCEL_NEW_LATENTS`) with an explicit reset before each new request; no borrowed preview tensors are retained.
- Standalone upscaler context using `sd_upscaler_create` / `sd_upscale`, with native model scale reporting.
- Image tensor shape/byte validation, copying native result memory into Dart-owned bytes, and conversion to Flutter RGBA8888.

The adapter remains isolated from production. Preview tensor lifetime, automatic LoRA-tag/path resolution, full PhotoMaker/DGL and SLG coverage, output-orientation fixtures, runtime library packaging, and worker-isolate/UI integration remain future work. Unsupported generation settings/modes must continue using the legacy engine until a parity adapter is implemented.


## Backend priority from initial device observation

On 2026-12-28 the device owner informally reported roughly 120 seconds per step on the existing CPU backend versus roughly 50 seconds per step on the existing Vulkan backend with the same model/settings. The reported ratio is approximately 2.4×, but it is not a controlled benchmark. The third backend option is OpenCL in the current app UI and reportedly crashes while loading the model. Prioritise validating Vulkan on Mali-G710, keep CPU as fallback, and exclude OpenCL from the V2 runtime path until compatibility is demonstrated.

Pinned engine source: [stable-diffusion.cpp](https://github.com/leejet/stable-diffusion.cpp/tree/400a53052b71177602590abfb33f8a39829d7d0a)



## Pixel performance preparation (source-level only)

- CPU build uses GGML's ARM runtime variants and KleidiAI, with no global Cortex-A78-only compiler target. The Tensor G2 combines X1, A78 and A55 cores; leave thread placement to Android until per-thread-count benchmarks demonstrate a better safe policy.
- Vulkan V2 uses the native capability checks, not forced Mali subgroup/workgroup values. The V2 profile requests automatic flash-attention selection, `max_vram=0` live free-memory budgeting, and `segmented_compute=auto`; VAE tiling stays enabled in the initial memory-saver profile and direct VAE convolution is opt-in.
- The isolated Dart adapter now exposes `sd_get_system_info` and `sd_device_memory` as diagnostic queries. These APIs have static analysis coverage but not on-device runtime validation yet.
- Do not treat a 95% GPU-active reading as the performance goal. Mali active cycles can include external-memory stalls; validate queue/compute counters alongside frequency, temperatures and step time. No utilization or speed claim is made before Pixel testing.

## Why a second FFI implementation is required

The bundled engine currently uses the legacy C ABI: `new_sd_ctx`, `txt2img`, `img2img`, public `sd_image_t` buffers and legacy upscaler calls. The pinned modern engine exposes opaque option objects, explicit status codes, immutable tensors and `sd_result_t` ownership.

Do not load a V2 shared library through the existing `FFIBindings` class. Native signatures, data structures, result ownership and callback registration differ. Keep the existing engine available as the compatibility fallback until V2 feature coverage and tests are complete.

## Core API mapping

| Existing app responsibility | V2 C API |
| --- | --- |
| Create model context | `sd_ctx_opt_create`, typed `sd_opt_set_*`, `sd_ctx_create` |
| Release model context | `sd_ctx_free` |
| Change model options while idle | `sd_ctx_set_model_options` |
| Preload model weights | `sd_ctx_preload_models` |
| Generate image/batch | `sd_img_gen_opt_create`, `sd_generate_image` |
| Read generated images | `sd_result_get_image_count`, `sd_result_get_image` |
| Read image dimensions/bytes | `sd_tensor_rank`, `sd_tensor_dim`, `sd_tensor_byte_size`, `sd_tensor_data` |
| Release all generated results | `sd_result_free` |
| Release an individually retained tensor | `sd_tensor_free` |
| Native error detail | `sd_get_last_error` immediately after a failed status/accessor |
| Progress | `sd_ctx_set_progress_callback` |
| Logs | Deferred; no native output-thread callback is registered. Errors are read synchronously using `sd_get_last_error`. |
| Cancel generation | `sd_cancel_generation` |
| Enumerate backend devices | `sd_list_devices` |
| Upcaler context | `sd_upscaler_opt_create`, `sd_upscaler_create` |
| Upscale image | `sd_upscale_opt_create`, `sd_upscale` |

Every setter status must be checked. If a setter fails, preserve and report its diagnostic before making another status/accessor call.

## Core option mapping

### Context / model loading

- `model_path`, `diffusion_model_path`, `clip_l_path`, `clip_g_path`, `t5xxl_path`, `vae_path`, `taesd_path`
- `control_net_path`, `embeddings`, `loras`
- `n_threads`, `wtype`, `backend`, `params_backend`
- `diffusion_flash_attn`, `flash_attn`, `flash_attn_mode`
- `vae_tiling.enabled`, `vae_conv_direct`, `diffusion_conv_direct`
- Optional memory controls: `max_ram`, `max_vram`, `enable_mmap`, `auto_fit`, `segmented_compute`

Do not hardcode Tensor G2 instruction flags or CPU affinity. Prefer GGML's runtime-dispatched CPU variants and verify which variant is selected at runtime.

### Image generation

- Common: `prompt`, `negative_prompt`, `width`, `height`, `seed`, `batch_count`, `clip_skip`
- Sampling: `sample.method`, `sample.scheduler`, `sample.steps`, `sample.eta`
- Guidance: `sample.guidance.txt_cfg`, `sample.guidance.img_cfg`, `sample.guidance.distilled_guidance`
- Input/editing: `init_image`, `mask_image`, `strength`
- ControlNet: `control_image`, `control_strength`, `control_type`
- References/LoRA: `ref_images`, `loras`
- TAE/VAE: `vae_tiling.*`
- Hires pass: `hires.*`

Image tensors are U8 with three dimensions described as [channels, width, height]. The upstream documentation says channels are interleaved; validate the exact RGB byte order and orientation with a small known-color fixture before wiring previews or saving images.

## Feature parity and fallback policy

| Pixel Edition feature | V2 integration route | Initial policy |
| --- | --- | --- |
| Text-to-Image | `sd_generate_image` | Direct V2 candidate |
| Img2Img | `init_image` + `strength` | Isolated adapter method added; parity tests pending |
| Inpainting | `init_image` + `mask_image` + `strength` | Isolated adapter method added; grayscale mask is one channel; parity tests pending |
| Outpainting | `init_image` + `mask_image` + `strength` using the app's already padded RGB input and generated mask | Isolated adapter method added; parity and image-orientation tests pending |
| ControlNet | `control_net_path` + `control_image` + `control_strength` + `control_type` | Isolated tensor input added; caller must supply the correct explicit control type; parity tests pending |
| Scribble-to-Image | ControlNet with `control_type=scribble` | Direct V2 candidate |
| LoRA | `sd_opt_set_loras` | Typed request option added; automatic prompt-tag/path resolution and parity tests pending |
| Textual inversion / embeddings | `sd_opt_set_embeddings` and context `embeddings` | Typed context options added; file discovery and parity tests pending |
| Upscaler | `sd_upscaler_create` and `sd_upscale` | Isolated adapter method added; runtime and output parity tests pending |
| PhotoMaker | Current C API documents this as an explicit DGL workflow, not a direct C generation option | Keep legacy fallback until DGL support is implemented |
| SLG / advanced legacy sampling extensions | Some former direct options are absent and require DGL or a documented replacement | Keep legacy fallback until verified |
| Prompt Tools, presets, history, themes, thermal/RAM display | Flutter application layer | Preserve without engine-specific changes |

The V2 documentation explicitly identifies PhotoMaker, ADetailer, IP-Adapter, SLG and some advanced features as DGL workflows rather than old direct C handles. Do not silently disable those features when using V2. A per-mode engine capability/fallback decision is required.

## Ownership and memory rules

1. Create input tensors with `sd_tensor_create(SD_TENSOR_U8, 3, shape, pixels, byteCount)`. This copies the supplied pixels.
2. After `sd_opt_set_tensor` succeeds, the option object retains its own tensor reference. The caller can release its original tensor handle with `sd_tensor_free`.
3. Keep the option object alive until `sd_generate_image` returns; then it can be freed.
4. The `sd_result_t` owns output images independently from the model context. The image tensor and its data pointer are borrowed views valid until `sd_result_free`.
5. Read dimensions and byte count from the tensor; never assume the requested output size was returned unchanged.
6. Copy output bytes into Dart-owned memory before freeing the result, or explicitly retain the tensor and later free that retained reference.
7. Never call `malloc.free` / `calloc.free` on an image pointer owned by V2. Release V2 results and tensor handles only through their matching V2 APIs.
8. All native generation errors must return status plus `sd_get_last_error()`; null output pointers are not sufficient error reporting.

## Callback rules

- Register progress callbacks on an idle context and clear/replace them only while idle.
- The progress callback is synchronous on the executing thread. Copy borrowed strings/fields immediately; do not keep raw pointers from the event.
- The current V2 Dart adapter does not register `sd_set_log_callback`. Do not bridge its native output-thread callback with `Pointer.fromFunction`; implement a safe native-owned/copying relay before enabling it.
- Forward synchronous progress events to the Dart UI isolate through a send port after copying borrowed event fields. Never manipulate Flutter widgets from a native callback thread.
- Preview tensors are borrowed; retain before keeping them past the callback, then release them explicitly.

## Acceptance tests before enabling V2

1. Verify every required exported symbol in both native variants and inspect all ELF dependencies.
2. C smoke test: create context, set one model path, query capability, generate a 64×64/low-step test image if the model supports it, copy pixels, free result, free context.
3. Dart FFI test: status/error propagation, byte counts, RGB channel order, row/column orientation, result cleanup and repeated-generation memory stability.
4. Regression matrix: Text-to-Image, Img2Img, Inpainting, Outpainting, ControlNet, Scribble, LoRA, embeddings and upscaler.
5. Test PhotoMaker/SLG fallback selection. Do not send a V2 request for a mode that has not passed its parity test.
6. Only after source tests pass, build a debug/test APK. Keep release/APK packaging separate until the native adapter is stable.
7. Benchmark the same model, quantization, sampler, seed, resolution, steps, backend and cooled starting condition on the Pixel 7 Pro. Record step time, total generation time, CPU frequencies/utilization, thermal zones, available RAM, swap/zRAM and output correctness.

## Performance acceptance targets

- 896×960: under 10 minutes.
- Approximately 600×600: 3–4 minutes at 10–15 steps.

These are user acceptance targets, not measured results or promises. The 600×600 target requires substantially more than a small compiler improvement; GPU acceleration or a major reduction in per-step model compute may be necessary. Thermal throttling can erase gains from additional CPU threads.


## Android API requirement for V2 native libraries

The pinned upstream FFmpeg process helper uses `posix_spawn` and `posix_spawn_file_actions_*`. Android's NDK headers expose these only when compiling for API 28 or newer. Therefore, experimental V2 shared libraries target Android API 28. This does **not** raise the Flutter APK's minimum SDK; the V2 factory now requires the caller to supply the device API level and rejects values below 28 before opening a V2 library. The eventual production integration must obtain that level from Android's `Build.VERSION.SDK_INT` and retain the legacy engine on older Android versions. Pixel 7 Pro with Android 16 meets this requirement.
