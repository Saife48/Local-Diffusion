# Mali-G710 Pixel Edition Engine Plan

## Scope
Build a separate experimental Android app/native engine specifically for the Google Pixel 7 Pro GPU: ARM Mali-G710 MP7 on Tensor G2. This branch is isolated from `pixel-edition` and `pixel-v2-experimental`.

Planned application ID: `com.saife48.localdiffusion.pixelized.mali`.
Planned native engine identity: `libpixel-stable-diffusion-mali-g710-vulkan.so` with a separately packaged dependency set. The app will remain independently installable alongside the stable and V2 builds.

## Starting foundation
Use the repository's pinned `stable-diffusion.cpp` + GGML Vulkan engine as the diffusion/runtime foundation, then maintain a Mali-targeted backend fork/patch set. Do not rewrite the model loader, Flutter application, samplers, schedulers, VAE or model formats from scratch.

The upstream stable-diffusion.cpp commit currently pinned by Pixel Edition is `400a53052b71177602590abfb33f8a39829d7d0a`; its GGML submodule is `1b15aef807daf06dd5b1818970f53a1f1855fc73`.

## Hardware facts versus assumptions
- Mali-G710 is a Valhall GPU; the Pixel 7 Pro variant is MP7.
- Another Mali-G710 Android 16 device has been reported with Vulkan 1.1, 16-lane subgroup/warp, 32 KiB shared memory, FP16 available, no matrix cores and no integer-dot acceleration. These are NOT assumed to be the Pixel 7 Pro's exact capabilities.
- Read actual Vulkan physical-device properties and enabled features from the Pixel before selecting shader variants or tuning workgroups.
- Do not assume OpenCL is exposed by the Pixel Android driver simply because the GPU family has an OpenCL-capable specification.

## Tensor G2 NNAPI / TPU investigation

A Pixel 7 Pro diagnostic report captured on 2026-12-29 shows two NNAPI devices:
- `google-edgetpu`, type `ACCELERATOR`, driver `2.0`, feature-level code `1000008` (NNAPI Feature Level 8).
- `nnapi-reference`, type `CPU`.

All device, type, name, version and feature-level getter statuses were zero. This confirms the Pixel's Android 16 build exposes the Tensor G2's dedicated ML accelerator through the NNAPI NDK. It does not establish operation coverage, numerical compatibility or useful inference speed.

Next gates:
1. Query support for representative convolution workloads directly on `google-edgetpu`.
2. Compile explicitly for that accelerator alone, excluding `nnapi-reference`, so execution cannot be credited to CPU fallback.
3. Measure INT8-signed and FP16 Conv2D inference against the NNAPI CPU reference, with output checksums and compile/execute status.
4. Only after these microtests, investigate a representative diffusion block containing convolution, normalization, activation, residual and attention operations. A convolution-only success is not sufficient to claim full denoiser compatibility.
5. Benchmark any practical hybrid path against existing CPU and Mali Vulkan routes before integrating it into generation.

Android's NNAPI NDK API is deprecated from Android 15, although the NNAPI HAL interface remains supported. Treat this as an experimentally verified legacy route on this exact device/build, not as a guaranteed long-term Android API.

## Engineering phases

### 1. Capability and stability probe
Record the actual Pixel Vulkan device name, vendor/device IDs, driver/API versions, subgroup size and supported stages/operations, FP16 arithmetic/storage features, storage-buffer limits, maximum workgroup dimensions/invocations, shared memory limit, device-local/shared heap information, and relevant extensions. Add explicit device-lost, allocation-failure and pipeline-creation diagnostics.

### 2. Mali-specific compute kernels and scheduling
Profile the real Stable Diffusion graph. Tune one operation family at a time:
- Matrix multiply/convolution tiling, workgroup shape, subgroup-aware dispatch and shared-memory use.
- FP16 data/storage paths only when the Pixel driver advertises the feature and image-quality checks pass; preserve FP32 accumulation where required.
- Quantized-weight dequantization and buffer sizing, respecting `maxStorageBufferRange` and per-allocation limits.
- Reduce redundant DRAM traffic and temporary allocations; fuse operations only where numerical equivalence is verified.
- Disable or bypass kernels that are slower or numerically incorrect on this exact GPU.
- Use a measured hybrid CPU/GPU placement when it is faster and more stable than forcing the whole graph onto Vulkan.

Do not change global warp/tile constants based on a single timing result. Workgroup parameters are coupled; every configuration must pass output validation.

### 3. Memory-aware inference
Measure peak allocations per stage (text encoder, denoiser, VAE), add safe segmentation/tiling where supported, and apply a tested memory budget. Distinguish Android available RAM from Vulkan heap/buffer allocation limits.

### 4. Tensor G2 CPU coordination
Benchmark 2/4/6/8 CPU workers, record cluster/core frequency telemetry where readable, and test CPU-side text encoding/VAE or fallback operations. Do not pin affinity, force governors, overclock, undervolt or patch the kernel.

### 5. Benchmark and correctness gates
Compare against current CPU, legacy Vulkan and V2 Vulkan paths using the same model, seed, sampler, steps, dimensions and warm/cool state:
- output correctness and repeatability;
- per-step latency and total generation time;
- peak RAM and Vulkan allocations;
- thermal state and sustained throughput;
- crash rate across repeated runs and resolutions.

No speedup or resolution claim is allowed without repeatable on-device measurements. A fast but corrupted/noisy/black output is a failed configuration.

## Known research leads
- GGML's Vulkan source already has a Mali vendor-specific path disabling MMVQ after measurements on a Mali G720; this is a useful starting point, not proof that the same threshold is optimal for G710.
- The original Local Diffusion maintainer reported that one Mali matrix-tile change appeared ~3x faster but generated corrupted/noisy output. This confirms tile parameters must be tuned together and verified.
- Arm's mobile-GPU guidance prioritizes data movement, supported FP16, subgroup-sized workgroups and sustained thermal performance.
- A later Mali-G715 phone diffusion experiment found further GGML/Vulkan issues (descriptor-pool growth, submit splitting, numerical correctness). It is a lead for investigation, not evidence of G710 compatibility.

## Current status
- Branch created from `pixel-v2-experimental`.
- No Mali kernel modifications or performance claims have been made yet.
- First deliverable: capability-probe build and a reproducible baseline report before experimental kernel changes.

## Tensor G2 NNAPI workload results (2026-12-29)

V1.5.6 on-device FP16 suite results: residual ADD, SiLU (LOGISTIC+MUL), BATCH_MATMUL and a small scaled dot-product attention graph all passed support, compilation and eight executions on `google-edgetpu`. The composite GroupNorm graph did not pass: MEAN, SUB and a 3-D MUL configuration were marked unsupported, while later elementwise/RSQRT operations were individually reported supported. The benchmark CPU baseline is `nnapi-reference`, not the app's optimized CPU engine.

For small tensors, the CPU reference was faster on residual ADD (0.061 ms vs 1.014 ms), SiLU (0.337 ms vs 0.739 ms), BATCH_MATMUL (0.049 ms vs 0.419 ms), and attention (0.090 ms vs 0.449 ms). These are small-graph timings and cannot be extrapolated to larger networks. Earlier Conv2D probes showed the accelerator faster on the tested INT8 and FP16 convolution shapes. Some output hashes differed although FP16-decoded numerical error was zero; V1.5.7 now reports bitwise and numerical equality independently.

V1.5.7 adds larger UNet-like tensors and isolated GroupNorm primitive variants to determine scaling and whether unsupported MEAN/SUB operations are fundamentally unsupported or rejected because of graph shape/broadcast constraints. No end-to-end performance claim or integration decision is made until these tests and a representative complete denoiser block are benchmarked.


## V1.5.8 Tensor G2 NNAPI image-generation experiment

The pinned V2 native build now applies an Android-only GGML custom kernel for large FP16/FP32 SiLU activations. It targets only the NNAPI accelerator whose reported name is exactly `google-edgetpu`, using one-device compilation. The NNAPI reference CPU is never selected. If operation support, compilation or execution fails, the activation is calculated on CPU. After each V2 text-to-image run, Dart records selected-kernel calls, TPU executions, fallback counts, compile/execution failures, processed elements, NNAPI compute time and total kernel time.

This is deliberately limited to one real denoiser operation. It does not establish an end-to-end speedup; host↔TPU transfer overhead may outweigh accelerator execution. Compare identical V2 CPU and V2 Vulkan+NNAPI runs with the same model, prompt, seed, sampler, steps, resolution and thermal starting state. Verify image quality before retaining the path.


## V1.5.8 build-fix follow-up

The first native build exposed that explicit NNAPI device APIs used by the TPU kernel are annotated as Android API 29. The experimental V2 native libraries are therefore built against Android API 29, and the V2 loader now refuses to load them below API 29 (the app's existing Legacy CPU fallback remains available there). The kernel registration hook is applied to every GGML compute backend device, including Vulkan, not only the CPU backend, so large denoiser SiLU operations on the selected Vulkan compute backend can be considered for NNAPI offload. This does not alter the stable app or legacy native engine.
