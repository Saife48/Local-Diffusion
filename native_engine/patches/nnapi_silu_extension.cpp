#include "core/nnapi_silu_extension.h"
#if defined(__ANDROID__) && defined(SD_ENABLE_NNAPI_SILU)
#include "ggml-ext.h"
#include <android/NeuralNetworks.h>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <sstream>
#include <string>
#include <vector>

namespace {
constexpr int64_t kMinimumElements = 65536;
struct Counters {
    std::atomic<uint64_t> selectedCalls{0}, compiledPlans{0}, compileFailures{0};
    std::atomic<uint64_t> tpuExecutions{0}, executionFailures{0}, cpuFallbacks{0};
    std::atomic<uint64_t> registrationAttempts{0}, registrationSuccesses{0}, registrationFailures{0};
    std::atomic<uint64_t> deviceLookupAttempts{0}, edgeTpuFound{0}, edgeTpuMissing{0};
    std::atomic<uint64_t> processedElements{0}, nnapiComputeUs{0}, cpuFallbackUs{0}, totalKernelUs{0};
    std::atomic<uint64_t> largestTensorElements{0};
    std::atomic<int> lastNnapiStatus{0}, registrationStatus{0};
};
Counters g;
struct SiluPlan {
    ANeuralNetworksCompilation* compilation = nullptr;
    bool ready = false;
    int status = 0;
    ~SiluPlan() { if (compilation) ANeuralNetworksCompilation_free(compilation); }
};

ANeuralNetworksDevice* findEdgeTpu(int* status) {
    g.deviceLookupAttempts.fetch_add(1, std::memory_order_relaxed);
    uint32_t count = 0;
    int result = ANeuralNetworks_getDeviceCount(&count);
    if (result != ANEURALNETWORKS_NO_ERROR) { if (status) *status = result; return nullptr; }
    for (uint32_t i = 0; i < count; ++i) {
        ANeuralNetworksDevice* device = nullptr;
        result = ANeuralNetworks_getDevice(i, &device);
        if (result != ANEURALNETWORKS_NO_ERROR || !device) continue;
        const char* name = nullptr;
        int32_t type = ANEURALNETWORKS_DEVICE_UNKNOWN;
        if (ANeuralNetworksDevice_getName(device, &name) != ANEURALNETWORKS_NO_ERROR ||
            ANeuralNetworksDevice_getType(device, &type) != ANEURALNETWORKS_NO_ERROR) continue;
        if (name && std::strcmp(name, "google-edgetpu") == 0 &&
            type == ANEURALNETWORKS_DEVICE_ACCELERATOR) {
            if (status) *status = ANEURALNETWORKS_NO_ERROR;
            g.edgeTpuFound.fetch_add(1, std::memory_order_relaxed);
            return device;
        }
    }
    if (status) *status = -10001;
    g.edgeTpuMissing.fetch_add(1, std::memory_order_relaxed);
    return nullptr;
}

int compileSilu(const ggml_tensor* node, SiluPlan* plan) {
    int status = ANEURALNETWORKS_NO_ERROR;
    ANeuralNetworksDevice* device = findEdgeTpu(&status);
    if (!device) return status;
    const int32_t type = node->type == GGML_TYPE_F16
        ? ANEURALNETWORKS_TENSOR_FLOAT16 : ANEURALNETWORKS_TENSOR_FLOAT32;
    // GGML dim 0 is innermost; reverse dimensions for NNAPI's row-major layout.
    uint32_t dims[4] = {uint32_t(node->ne[3]), uint32_t(node->ne[2]),
                        uint32_t(node->ne[1]), uint32_t(node->ne[0])};
    ANeuralNetworksModel* model = nullptr;
    status = ANeuralNetworksModel_create(&model);
    if (status != ANEURALNETWORKS_NO_ERROR || !model) return status;
    auto addTensor = [&](int32_t tensorType) {
        ANeuralNetworksOperandType desc{};
        desc.type = tensorType; desc.dimensionCount = 4; desc.dimensions = dims;
        return ANeuralNetworksModel_addOperand(model, &desc);
    };
    status = addTensor(type); // input 0
    if (!status) status = addTensor(type); // sigmoid 1
    if (!status) {
        ANeuralNetworksOperandType activationDesc{};
        activationDesc.type = ANEURALNETWORKS_INT32;
        status = ANeuralNetworksModel_addOperand(model, &activationDesc); // fused activation 2
    }
    if (!status) status = addTensor(type); // output 3
    const int32_t noFusion = ANEURALNETWORKS_FUSED_NONE;
    if (!status) status = ANeuralNetworksModel_setOperandValue(model, 2, &noFusion, sizeof(noFusion));
    const uint32_t input = 0, sigmoid = 1, activation = 2, output = 3;
    if (!status) status = ANeuralNetworksModel_addOperation(model, ANEURALNETWORKS_LOGISTIC, 1, &input, 1, &sigmoid);
    if (!status) {
        const uint32_t ins[] = {input, sigmoid, activation};
        status = ANeuralNetworksModel_addOperation(model, ANEURALNETWORKS_MUL, 3, ins, 1, &output);
    }
    if (!status) status = ANeuralNetworksModel_identifyInputsAndOutputs(model, 1, &input, 1, &output);
    if (!status) status = ANeuralNetworksModel_finish(model);
    if (!status) {
        const ANeuralNetworksDevice* devices[] = {device};
        bool supported[2] = {false, false};
        status = ANeuralNetworksModel_getSupportedOperationsForDevices(model, devices, 1, supported);
        if (!status && (!supported[0] || !supported[1])) status = -10002;
    }
    ANeuralNetworksCompilation* compilation = nullptr;
    if (!status) {
        const ANeuralNetworksDevice* devices[] = {device};
        status = ANeuralNetworksCompilation_createForDevices(model, devices, 1, &compilation);
    }
    if (!status) status = ANeuralNetworksCompilation_setPreference(compilation, ANEURALNETWORKS_PREFER_SUSTAINED_SPEED);
    if (!status) status = ANeuralNetworksCompilation_finish(compilation);
    ANeuralNetworksModel_free(model);
    if (status) {
        if (compilation) ANeuralNetworksCompilation_free(compilation);
        return status;
    }
    plan->compilation = compilation;
    plan->ready = true;
    return ANEURALNETWORKS_NO_ERROR;
}

bool supportsSilu(ggml_backend_dev_t, const ggml_tensor* node, void*) {
    if (!node || node->op != GGML_OP_UNARY ||
        ggml_get_unary_op(node) != GGML_UNARY_OP_SILU || !node->src[0]) return false;
    if (node->type != GGML_TYPE_F16 && node->type != GGML_TYPE_F32) return false;
    if (node->src[0]->type != node->type || !ggml_is_contiguous(node) ||
        !ggml_is_contiguous(node->src[0]) || ggml_nelements(node) < kMinimumElements ||
        ggml_nelements(node) != ggml_nelements(node->src[0]) ||
        ggml_nbytes(node) != ggml_nbytes(node->src[0])) return false;
    for (int i = 0; i < GGML_MAX_DIMS; ++i)
        if (node->ne[i] <= 0 || node->ne[i] > UINT32_MAX) return false;
    return true;
}
bool preferredSilu(ggml_backend_dev_t d, const ggml_tensor* n, void* u) { return supportsSilu(d, n, u); }

ggml_status prepareSilu(ggml_backend_t, ggml_tensor* const* nodes, int count,
                        void** state, size_t* workspace, void*) {
    if (!state || !workspace || count != 1 || !nodes || !nodes[0]) return GGML_STATUS_FAILED;
    auto* plan = new SiluPlan();
    plan->status = compileSilu(nodes[0], plan);
    if (plan->ready) g.compiledPlans.fetch_add(1, std::memory_order_relaxed);
    else {
        g.compileFailures.fetch_add(1, std::memory_order_relaxed);
        g.lastNnapiStatus.store(plan->status, std::memory_order_relaxed);
    }
    *state = plan; *workspace = 0;
    return GGML_STATUS_SUCCESS;
}

void cpuSilu(const ggml_tensor* node, const std::vector<uint8_t>& input,
             std::vector<uint8_t>& output, size_t count) {
    if (node->type == GGML_TYPE_F32) {
        const auto* src = reinterpret_cast<const float*>(input.data());
        auto* dst = reinterpret_cast<float*>(output.data());
        for (size_t i = 0; i < count; ++i) { const float x = src[i]; dst[i] = x / (1.0f + std::exp(-x)); }
    } else {
        const auto* src = reinterpret_cast<const ggml_fp16_t*>(input.data());
        auto* dst = reinterpret_cast<ggml_fp16_t*>(output.data());
        for (size_t i = 0; i < count; ++i) {
            const float x = ggml_fp16_to_fp32(src[i]);
            dst[i] = ggml_fp32_to_fp16(x / (1.0f + std::exp(-x)));
        }
    }
}

ggml_status executeSilu(const ggml_ext_execution_context* ctx, ggml_tensor* const* nodes,
                        int count, void* state, void*) {
    if (!ctx || !nodes || count != 1 || !nodes[0] || !nodes[0]->src[0]) return GGML_STATUS_FAILED;
    auto* plan = static_cast<SiluPlan*>(state);
    ggml_tensor* node = nodes[0];
    const ggml_tensor* src = node->src[0];
    const size_t bytes = ggml_nbytes(src), elements = size_t(ggml_nelements(src));
    if (!bytes || bytes != ggml_nbytes(node)) return GGML_STATUS_FAILED;

    const auto start = std::chrono::steady_clock::now();
    std::vector<uint8_t> input(bytes), output(bytes);
    ggml_backend_tensor_get(src, input.data(), 0, bytes);

    bool usedTpu = false;
    if (plan && plan->ready && plan->compilation) {
        ANeuralNetworksExecution* execution = nullptr;
        int status = ANeuralNetworksExecution_create(plan->compilation, &execution);
        if (!status && execution) status = ANeuralNetworksExecution_setInput(execution, 0, nullptr, input.data(), bytes);
        if (!status) status = ANeuralNetworksExecution_setOutput(execution, 0, nullptr, output.data(), bytes);
        if (!status) {
            const auto t0 = std::chrono::steady_clock::now();
            status = ANeuralNetworksExecution_compute(execution);
            const auto t1 = std::chrono::steady_clock::now();
            const auto us = std::chrono::duration_cast<std::chrono::microseconds>(t1 - t0).count();
            if (us > 0) g.nnapiComputeUs.fetch_add(uint64_t(us), std::memory_order_relaxed);
        }
        if (execution) ANeuralNetworksExecution_free(execution);
        if (!status) { usedTpu = true; g.tpuExecutions.fetch_add(1, std::memory_order_relaxed); }
        else {
            g.executionFailures.fetch_add(1, std::memory_order_relaxed);
            g.lastNnapiStatus.store(status, std::memory_order_relaxed);
        }
    }
    if (!usedTpu) {
        const auto fallbackStart = std::chrono::steady_clock::now();
        g.cpuFallbacks.fetch_add(1, std::memory_order_relaxed);
        cpuSilu(node, input, output, elements);
        const auto fallbackEnd = std::chrono::steady_clock::now();
        const auto fallbackUs = std::chrono::duration_cast<std::chrono::microseconds>(
            fallbackEnd - fallbackStart).count();
        if (fallbackUs > 0) g.cpuFallbackUs.fetch_add(uint64_t(fallbackUs), std::memory_order_relaxed);
    }
    ggml_backend_tensor_set(node, output.data(), 0, bytes);
    const auto end = std::chrono::steady_clock::now();
    const auto totalUs = std::chrono::duration_cast<std::chrono::microseconds>(end - start).count();
    if (totalUs > 0) g.totalKernelUs.fetch_add(uint64_t(totalUs), std::memory_order_relaxed);
    g.selectedCalls.fetch_add(1, std::memory_order_relaxed);
    g.processedElements.fetch_add(uint64_t(elements), std::memory_order_relaxed);
    uint64_t largest = g.largestTensorElements.load(std::memory_order_relaxed);
    while (largest < elements && !g.largestTensorElements.compare_exchange_weak(
        largest, uint64_t(elements), std::memory_order_relaxed)) {}
    return GGML_STATUS_SUCCESS;
}
void destroySilu(void* state, void*) { delete static_cast<SiluPlan*>(state); }
} // namespace

void sd_nnapi_silu_register(ggml_backend_dev_t device) {
    g.registrationAttempts.fetch_add(1, std::memory_order_relaxed);
    if (!device) {
        g.registrationFailures.fetch_add(1, std::memory_order_relaxed);
        g.registrationStatus.store(-1, std::memory_order_relaxed);
        return;
    }
    ggml_ext_kernel_desc desc{};
    desc.abi_version = GGML_EXT_ABI_VERSION;
    desc.name = "pixel.tensor_g2.nnapi_silu.v1";
    desc.op = GGML_OP_UNARY;
    desc.priority = 100;
    desc.supports = supportsSilu;
    desc.preferred = preferredSilu;
    desc.prepare = prepareSilu;
    desc.execute = executeSilu;
    desc.destroy = destroySilu;
    const bool ok = ggml_ext_register_kernel(device, &desc);
    if (ok) g.registrationSuccesses.fetch_add(1, std::memory_order_relaxed);
    else g.registrationFailures.fetch_add(1, std::memory_order_relaxed);
    g.registrationStatus.store(ok ? 0 : -2, std::memory_order_relaxed);
}

extern "C" __attribute__((visibility("default"))) void sd_nnapi_silu_reset_stats(void) {
    g.selectedCalls.store(0); g.compiledPlans.store(0); g.compileFailures.store(0);
    g.tpuExecutions.store(0); g.executionFailures.store(0); g.cpuFallbacks.store(0);
    // Registration counters are process-lifetime diagnostics: registration
    // happens when GGML backends initialize, before per-generation reset.
    g.deviceLookupAttempts.store(0); g.edgeTpuFound.store(0); g.edgeTpuMissing.store(0);
    g.processedElements.store(0); g.nnapiComputeUs.store(0); g.cpuFallbackUs.store(0); g.totalKernelUs.store(0);
    g.largestTensorElements.store(0); g.lastNnapiStatus.store(0);
}
extern "C" __attribute__((visibility("default"))) const char* sd_nnapi_silu_stats_json(void) {
    static thread_local std::string report;
    std::ostringstream j;
    j << "{\"backend\":\"google-edgetpu\""
      << ",\"registrationStatus\":" << g.registrationStatus.load()
      << ",\"registrationAttempts\":" << g.registrationAttempts.load()
      << ",\"registrationSuccesses\":" << g.registrationSuccesses.load()
      << ",\"registrationFailures\":" << g.registrationFailures.load()
      << ",\"deviceLookupAttempts\":" << g.deviceLookupAttempts.load()
      << ",\"edgeTpuFound\":" << g.edgeTpuFound.load()
      << ",\"edgeTpuMissing\":" << g.edgeTpuMissing.load()
      << ",\"selectedKernelCalls\":" << g.selectedCalls.load()
      << ",\"compiledPlans\":" << g.compiledPlans.load()
      << ",\"compileFailures\":" << g.compileFailures.load()
      << ",\"tpuExecutions\":" << g.tpuExecutions.load()
      << ",\"executionFailures\":" << g.executionFailures.load()
      << ",\"cpuFallbacks\":" << g.cpuFallbacks.load()
      << ",\"processedElements\":" << g.processedElements.load()
      << ",\"largestTensorElements\":" << g.largestTensorElements.load()
      << ",\"nnapiComputeMs\":" << (g.nnapiComputeUs.load() / 1000.0)
      << ",\"cpuFallbackMs\":" << (g.cpuFallbackUs.load() / 1000.0)
      << ",\"totalKernelMs\":" << (g.totalKernelUs.load() / 1000.0)
      << ",\"lastNnapiStatus\":" << g.lastNnapiStatus.load()
      << ",\"minimumElements\":" << kMinimumElements << "}";
    report = j.str();
    return report.c_str();
}
#else
void sd_nnapi_silu_register(ggml_backend_dev_t) {}
extern "C" __attribute__((visibility("default"))) void sd_nnapi_silu_reset_stats(void) {}
extern "C" __attribute__((visibility("default"))) const char* sd_nnapi_silu_stats_json(void) {
    return "{\"backend\":\"unavailable\",\"selectedKernelCalls\":0}";
}
#endif
