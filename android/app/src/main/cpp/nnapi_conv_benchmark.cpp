#include <jni.h>
#include <android/NeuralNetworks.h>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <iomanip>
#include <sstream>
#include <string>
#include <vector>

namespace {

constexpr uint32_t kBatch = 1;
constexpr uint32_t kInputHeight = 64;
constexpr uint32_t kInputWidth = 64;
constexpr uint32_t kInputChannels = 16;
constexpr uint32_t kOutputChannels = 32;
constexpr uint32_t kKernel = 3;
constexpr uint32_t kOutputHeight = kInputHeight - kKernel + 1;
constexpr uint32_t kOutputWidth = kInputWidth - kKernel + 1;
constexpr int kWarmupRuns = 2;
constexpr int kMeasuredRuns = 8;

std::string EscapeJson(const char* value) {
    if (value == nullptr) return "";
    std::string out;
    for (const unsigned char ch : std::string(value)) {
        switch (ch) {
            case '\\': out += "\\\\"; break;
            case '"': out += "\\\""; break;
            case '\n': out += "\\n"; break;
            case '\r': out += "\\r"; break;
            case '\t': out += "\\t"; break;
            default:
                if (ch < 0x20) {
                    const char hex[] = "0123456789abcdef";
                    out += "\\u00";
                    out += hex[(ch >> 4) & 0xf];
                    out += hex[ch & 0xf];
                } else {
                    out += static_cast<char>(ch);
                }
        }
    }
    return out;
}

int AddOperand(ANeuralNetworksModel* model,
               int32_t typeCode,
               const std::vector<uint32_t>& dimensions,
               float scale = 0.0f,
               int32_t zeroPoint = 0) {
    ANeuralNetworksOperandType type{};
    type.type = typeCode;
    type.dimensionCount = static_cast<uint32_t>(dimensions.size());
    type.dimensions = dimensions.empty()
        ? nullptr
        : const_cast<uint32_t*>(dimensions.data());
    type.scale = scale;
    type.zeroPoint = zeroPoint;
    return ANeuralNetworksModel_addOperand(model, &type);
}

int AddInt32Constant(ANeuralNetworksModel* model, int32_t value) {
    const int addStatus = AddOperand(model, ANEURALNETWORKS_INT32, {});
    if (addStatus != ANEURALNETWORKS_NO_ERROR) return addStatus;
    // The scalar operands are added in order after input/filter/bias:
    // left, right, top, bottom, stride width, stride height, fused activation.
    return ANEURALNETWORKS_NO_ERROR;
}

struct ConvGraph {
    ANeuralNetworksModel* model = nullptr;
    std::vector<uint8_t> quantizedFilter;
    std::vector<int32_t> quantizedBias;
    std::vector<uint16_t> float16Filter;
    std::vector<uint16_t> float16Bias;

    ConvGraph() = default;
    ConvGraph(const ConvGraph&) = delete;
    ConvGraph& operator=(const ConvGraph&) = delete;

    ~ConvGraph() {
        if (model != nullptr) ANeuralNetworksModel_free(model);
    }
};

bool BuildConvGraph(bool useFloat16, ConvGraph* graph, int* failedStatus) {
    if (graph == nullptr || failedStatus == nullptr) return false;
    *failedStatus = ANeuralNetworksModel_create(&graph->model);
    if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;

    const int32_t tensorType = useFloat16
        ? ANEURALNETWORKS_TENSOR_FLOAT16
        : ANEURALNETWORKS_TENSOR_QUANT8_ASYMM;
    const float inputScale = 0.02f;
    const float filterScale = 0.02f;
    const float outputScale = 0.05f;
    const std::vector<uint32_t> inputDims{
        kBatch, kInputHeight, kInputWidth, kInputChannels
    };
    const std::vector<uint32_t> filterDims{
        kOutputChannels, kKernel, kKernel, kInputChannels
    };
    const std::vector<uint32_t> biasDims{kOutputChannels};
    const std::vector<uint32_t> outputDims{
        kBatch, kOutputHeight, kOutputWidth, kOutputChannels
    };

    // Operand 0: input tensor.
    *failedStatus = AddOperand(
        graph->model, tensorType, inputDims,
        useFloat16 ? 0.0f : inputScale,
        useFloat16 ? 0 : 128);
    if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;

    // Operand 1: constant filter tensor.
    *failedStatus = AddOperand(
        graph->model, tensorType, filterDims,
        useFloat16 ? 0.0f : filterScale,
        useFloat16 ? 0 : 128);
    if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;

    // Operand 2: constant bias tensor.
    if (useFloat16) {
        *failedStatus = AddOperand(graph->model, tensorType, biasDims);
        if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;
        graph->float16Filter.assign(
            kOutputChannels * kKernel * kKernel * kInputChannels, 0x2400);
        graph->float16Bias.assign(kOutputChannels, 0x0000);
        *failedStatus = ANeuralNetworksModel_setOperandValue(
            graph->model, 1, graph->float16Filter.data(),
            graph->float16Filter.size() * sizeof(uint16_t));
        if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;
        *failedStatus = ANeuralNetworksModel_setOperandValue(
            graph->model, 2, graph->float16Bias.data(),
            graph->float16Bias.size() * sizeof(uint16_t));
        if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;
    } else {
        *failedStatus = AddOperand(
            graph->model, ANEURALNETWORKS_TENSOR_INT32, biasDims,
            inputScale * filterScale, 0);
        if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;
        graph->quantizedFilter.assign(
            kOutputChannels * kKernel * kKernel * kInputChannels, 129);
        graph->quantizedBias.assign(kOutputChannels, 0);
        *failedStatus = ANeuralNetworksModel_setOperandValue(
            graph->model, 1, graph->quantizedFilter.data(),
            graph->quantizedFilter.size() * sizeof(uint8_t));
        if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;
        *failedStatus = ANeuralNetworksModel_setOperandValue(
            graph->model, 2, graph->quantizedBias.data(),
            graph->quantizedBias.size() * sizeof(int32_t));
        if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;
    }

    // Operands 3..9 are explicit padding, stride and fused activation scalars.
    const int32_t scalarValues[] = {0, 0, 0, 0, 1, 1, ANEURALNETWORKS_FUSED_NONE};
    for (int32_t value : scalarValues) {
        *failedStatus = AddOperand(graph->model, ANEURALNETWORKS_INT32, {});
        if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;
        const uint32_t operandIndex = static_cast<uint32_t>(&value - scalarValues);
        // The range-for value is a copy, so use the explicit loop below instead.
        (void)operandIndex;
    }
    // Set the scalar values by their fixed operand indexes.
    for (uint32_t i = 0; i < 7; ++i) {
        *failedStatus = ANeuralNetworksModel_setOperandValue(
            graph->model, static_cast<int32_t>(3 + i),
            &scalarValues[i], sizeof(int32_t));
        if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;
    }

    // Operand 10: output tensor.
    *failedStatus = AddOperand(
        graph->model, tensorType, outputDims,
        useFloat16 ? 0.0f : outputScale,
        useFloat16 ? 0 : 128);
    if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;

    const uint32_t inputs[] = {0, 1, 2, 3, 4, 5, 6, 7, 8, 9};
    const uint32_t outputs[] = {10};
    *failedStatus = ANeuralNetworksModel_addOperation(
        graph->model, ANEURALNETWORKS_CONV_2D, 10, inputs, 1, outputs);
    if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;

    const uint32_t modelInputs[] = {0};
    const uint32_t modelOutputs[] = {10};
    *failedStatus = ANeuralNetworksModel_identifyInputsAndOutputs(
        graph->model, 1, modelInputs, 1, modelOutputs);
    if (*failedStatus != ANEURALNETWORKS_NO_ERROR) return false;

    *failedStatus = ANeuralNetworksModel_finish(graph->model);
    return *failedStatus == ANEURALNETWORKS_NO_ERROR;
}

uint64_t HashBytes(const void* data, size_t length) {
    const auto* bytes = static_cast<const uint8_t*>(data);
    uint64_t hash = 1469598103934665603ULL;
    for (size_t i = 0; i < length; ++i) {
        hash ^= bytes[i];
        hash *= 1099511628211ULL;
    }
    return hash;
}

std::string HashString(uint64_t hash) {
    std::ostringstream out;
    out << std::hex << hash;
    return out.str();
}

struct DeviceResult {
    bool supported = false;
    int supportQueryStatus = -1;
    int compilationCreateStatus = -1;
    int compilationPreferenceStatus = -1;
    int compilationFinishStatus = -1;
    int executionCreateStatus = -1;
    int inputBindStatus = -1;
    int outputBindStatus = -1;
    int reusableStatus = -1;
    int computeStatus = -1;
    double compileMs = 0.0;
    double medianMs = 0.0;
    double meanMs = 0.0;
    double minMs = 0.0;
    int successfulRuns = 0;
    size_t nonZeroOutputs = 0;
    std::string outputHash;
};

DeviceResult RunOnDevice(ConvGraph* graph,
                         bool useFloat16,
                         ANeuralNetworksDevice* device) {
    DeviceResult result;
    if (graph == nullptr || graph->model == nullptr || device == nullptr) return result;

    const ANeuralNetworksDevice* selectedDevices[] = {device};
    bool supported = false;
    result.supportQueryStatus =
        ANeuralNetworksModel_getSupportedOperationsForDevices(
            graph->model, selectedDevices, 1, &supported);
    result.supported = result.supportQueryStatus == ANEURALNETWORKS_NO_ERROR && supported;
    if (!result.supported) return result;

    ANeuralNetworksCompilation* compilation = nullptr;
    const auto compileStart = std::chrono::steady_clock::now();
    result.compilationCreateStatus = ANeuralNetworksCompilation_createForDevices(
        graph->model, selectedDevices, 1, &compilation);
    if (result.compilationCreateStatus == ANEURALNETWORKS_NO_ERROR) {
        result.compilationPreferenceStatus = ANeuralNetworksCompilation_setPreference(
            compilation, ANEURALNETWORKS_PREFER_SUSTAINED_SPEED);
    }
    if (result.compilationCreateStatus == ANEURALNETWORKS_NO_ERROR &&
        result.compilationPreferenceStatus == ANEURALNETWORKS_NO_ERROR) {
        result.compilationFinishStatus = ANeuralNetworksCompilation_finish(compilation);
    }
    result.compileMs = std::chrono::duration<double, std::milli>(
        std::chrono::steady_clock::now() - compileStart).count();

    if (result.compilationCreateStatus != ANEURALNETWORKS_NO_ERROR ||
        result.compilationPreferenceStatus != ANEURALNETWORKS_NO_ERROR ||
        result.compilationFinishStatus != ANEURALNETWORKS_NO_ERROR) {
        if (compilation != nullptr) ANeuralNetworksCompilation_free(compilation);
        return result;
    }

    std::vector<uint8_t> input8;
    std::vector<uint8_t> output8;
    std::vector<uint16_t> input16;
    std::vector<uint16_t> output16;
    const void* inputData = nullptr;
    void* outputData = nullptr;
    size_t inputBytes = 0;
    size_t outputBytes = 0;
    if (useFloat16) {
        input16.assign(kBatch * kInputHeight * kInputWidth * kInputChannels, 0x3c00);
        output16.assign(kBatch * kOutputHeight * kOutputWidth * kOutputChannels, 0x0000);
        inputData = input16.data();
        outputData = output16.data();
        inputBytes = input16.size() * sizeof(uint16_t);
        outputBytes = output16.size() * sizeof(uint16_t);
    } else {
        input8.assign(kBatch * kInputHeight * kInputWidth * kInputChannels, 178);
        output8.assign(kBatch * kOutputHeight * kOutputWidth * kOutputChannels, 0);
        inputData = input8.data();
        outputData = output8.data();
        inputBytes = input8.size() * sizeof(uint8_t);
        outputBytes = output8.size() * sizeof(uint8_t);
    }

    ANeuralNetworksExecution* reusableExecution = nullptr;
    result.executionCreateStatus =
        ANeuralNetworksExecution_create(compilation, &reusableExecution);
    if (result.executionCreateStatus == ANEURALNETWORKS_NO_ERROR) {
        result.inputBindStatus = ANeuralNetworksExecution_setInput(
            reusableExecution, 0, nullptr, inputData, inputBytes);
        if (result.inputBindStatus == ANEURALNETWORKS_NO_ERROR) {
            result.outputBindStatus = ANeuralNetworksExecution_setOutput(
                reusableExecution, 0, nullptr, outputData, outputBytes);
        }
        if (result.inputBindStatus == ANEURALNETWORKS_NO_ERROR &&
            result.outputBindStatus == ANEURALNETWORKS_NO_ERROR) {
            result.reusableStatus =
                ANeuralNetworksExecution_setReusable(reusableExecution, true);
        }
    }

    const bool useReusableExecution =
        result.executionCreateStatus == ANEURALNETWORKS_NO_ERROR &&
        result.inputBindStatus == ANEURALNETWORKS_NO_ERROR &&
        result.outputBindStatus == ANEURALNETWORKS_NO_ERROR &&
        result.reusableStatus == ANEURALNETWORKS_NO_ERROR;

    if (!useReusableExecution && reusableExecution != nullptr) {
        ANeuralNetworksExecution_free(reusableExecution);
        reusableExecution = nullptr;
    }

    auto computeOnce = [&](double* elapsedMs) -> int {
        ANeuralNetworksExecution* execution = reusableExecution;
        const bool temporaryExecution = !useReusableExecution;
        int status = ANEURALNETWORKS_NO_ERROR;
        if (temporaryExecution) {
            status = ANeuralNetworksExecution_create(compilation, &execution);
            if (status == ANEURALNETWORKS_NO_ERROR) {
                status = ANeuralNetworksExecution_setInput(
                    execution, 0, nullptr, inputData, inputBytes);
            }
            if (status == ANEURALNETWORKS_NO_ERROR) {
                status = ANeuralNetworksExecution_setOutput(
                    execution, 0, nullptr, outputData, outputBytes);
            }
        }
        if (status == ANEURALNETWORKS_NO_ERROR) {
            const auto start = std::chrono::steady_clock::now();
            status = ANeuralNetworksExecution_compute(execution);
            const auto finish = std::chrono::steady_clock::now();
            if (elapsedMs != nullptr) {
                *elapsedMs = std::chrono::duration<double, std::milli>(
                    finish - start).count();
            }
        }
        if (temporaryExecution && execution != nullptr) {
            ANeuralNetworksExecution_free(execution);
        }
        return status;
    };

    for (int i = 0; i < kWarmupRuns; ++i) {
        result.computeStatus = computeOnce(nullptr);
        if (result.computeStatus != ANEURALNETWORKS_NO_ERROR) break;
    }

    std::vector<double> timings;
    if (result.computeStatus == ANEURALNETWORKS_NO_ERROR) {
        for (int i = 0; i < kMeasuredRuns; ++i) {
            double elapsed = 0.0;
            result.computeStatus = computeOnce(&elapsed);
            if (result.computeStatus != ANEURALNETWORKS_NO_ERROR) break;
            timings.push_back(elapsed);
        }
    }

    if (reusableExecution != nullptr) {
        ANeuralNetworksExecution_free(reusableExecution);
    }
    ANeuralNetworksCompilation_free(compilation);

    result.successfulRuns = static_cast<int>(timings.size());
    if (!timings.empty()) {
        std::sort(timings.begin(), timings.end());
        result.minMs = timings.front();
        result.medianMs = timings[timings.size() / 2];
        double total = 0.0;
        for (double value : timings) total += value;
        result.meanMs = total / static_cast<double>(timings.size());
        if (useFloat16) {
            for (uint16_t value : output16) if (value != 0) ++result.nonZeroOutputs;
            result.outputHash = HashString(HashBytes(
                output16.data(), outputBytes));
        } else {
            for (uint8_t value : output8) if (value != 0) ++result.nonZeroOutputs;
            result.outputHash = HashString(HashBytes(
                output8.data(), outputBytes));
        }
    }
    return result;
}

void AppendDeviceResult(std::ostringstream& json,
                        const char* label,
                        const DeviceResult& result) {
    json << "{\"device\":\"" << EscapeJson(label) << "\""
         << ",\"supported\":" << (result.supported ? "true" : "false")
         << ",\"supportQueryStatus\":" << result.supportQueryStatus
         << ",\"compilationCreateStatus\":" << result.compilationCreateStatus
         << ",\"compilationPreferenceStatus\":" << result.compilationPreferenceStatus
         << ",\"compilationFinishStatus\":" << result.compilationFinishStatus
         << ",\"compileMs\":" << std::fixed << std::setprecision(3) << result.compileMs
         << ",\"executionCreateStatus\":" << result.executionCreateStatus
         << ",\"inputBindStatus\":" << result.inputBindStatus
         << ",\"outputBindStatus\":" << result.outputBindStatus
         << ",\"reusableStatus\":" << result.reusableStatus
         << ",\"computeStatus\":" << result.computeStatus
         << ",\"successfulRuns\":" << result.successfulRuns
         << ",\"medianMs\":" << result.medianMs
         << ",\"meanMs\":" << result.meanMs
         << ",\"minMs\":" << result.minMs
         << ",\"nonZeroOutputs\":" << result.nonZeroOutputs
         << ",\"outputHash\":\"" << result.outputHash << "\"}";
}

}  // namespace

extern "C" JNIEXPORT jstring JNICALL
Java_com_example_local_1diffusion_MainActivity_nativeBenchmarkNnapiConv2d(
        JNIEnv* env, jobject) {
    uint32_t deviceCount = 0;
    const int enumerationStatus = ANeuralNetworks_getDeviceCount(&deviceCount);
    if (enumerationStatus != ANEURALNETWORKS_NO_ERROR) {
        std::ostringstream failed;
        failed << "{\"enumerationStatus\":" << enumerationStatus
               << ",\"error\":\"Could not enumerate NNAPI devices\"}";
        return env->NewStringUTF(failed.str().c_str());
    }

    ANeuralNetworksDevice* accelerator = nullptr;
    ANeuralNetworksDevice* cpuReference = nullptr;
    std::string acceleratorName;
    std::string cpuName;
    for (uint32_t i = 0; i < deviceCount; ++i) {
        ANeuralNetworksDevice* device = nullptr;
        if (ANeuralNetworks_getDevice(i, &device) != ANEURALNETWORKS_NO_ERROR ||
            device == nullptr) continue;
        const char* name = nullptr;
        int32_t type = ANEURALNETWORKS_DEVICE_UNKNOWN;
        if (ANeuralNetworksDevice_getName(device, &name) != ANEURALNETWORKS_NO_ERROR ||
            ANeuralNetworksDevice_getType(device, &type) != ANEURALNETWORKS_NO_ERROR) {
            continue;
        }
        const std::string currentName = name == nullptr ? "" : name;
        if (type == ANEURALNETWORKS_DEVICE_ACCELERATOR &&
            (accelerator == nullptr || currentName == "google-edgetpu")) {
            accelerator = device;
            acceleratorName = currentName;
        }
        if (type == ANEURALNETWORKS_DEVICE_CPU &&
            (cpuReference == nullptr || currentName == "nnapi-reference")) {
            cpuReference = device;
            cpuName = currentName;
        }
    }

    std::ostringstream json;
    json << "{\"enumerationStatus\":0,\"deviceCount\":" << deviceCount
         << ",\"acceleratorFound\":" << (accelerator != nullptr ? "true" : "false")
         << ",\"acceleratorName\":\"" << EscapeJson(acceleratorName.c_str()) << "\""
         << ",\"cpuReferenceFound\":" << (cpuReference != nullptr ? "true" : "false")
         << ",\"cpuReferenceName\":\"" << EscapeJson(cpuName.c_str()) << "\""
         << ",\"note\":\"Each compilation explicitly selects one device. CPU fallback is not included in the accelerator result.\""
         << ",\"tests\":[";

    const bool useFloat16Types[] = {false, true};
    for (size_t testIndex = 0; testIndex < 2; ++testIndex) {
        if (testIndex != 0) json << ",";
        const bool useFloat16 = useFloat16Types[testIndex];
        json << "{\"workload\":\"64x64 NHWC Conv2D, 3x3, 16 input channels, 32 output channels\""
             << ",\"precision\":\"" << (useFloat16 ? "FLOAT16" : "INT8_ASYMM") << "\"";

        ConvGraph graph;
        int buildStatus = ANEURALNETWORKS_NO_ERROR;
        const bool built = BuildConvGraph(useFloat16, &graph, &buildStatus);
        json << ",\"modelBuildStatus\":" << buildStatus
             << ",\"deviceResults\":[";
        bool first = true;
        if (built && accelerator != nullptr) {
            const DeviceResult acceleratorResult =
                RunOnDevice(&graph, useFloat16, accelerator);
            AppendDeviceResult(json, acceleratorName.c_str(), acceleratorResult);
            first = false;
        }
        if (built && cpuReference != nullptr) {
            if (!first) json << ",";
            const DeviceResult cpuResult =
                RunOnDevice(&graph, useFloat16, cpuReference);
            AppendDeviceResult(json, cpuName.c_str(), cpuResult);
            first = false;
        }
        json << "]}";
    }
    json << "],\"runsPerDevice\":" << kMeasuredRuns
         << ",\"warmupRuns\":" << kWarmupRuns
         << ",\"inputSize\":\"64x64x16\""
         << ",\"outputSize\":\"62x62x32\"}";
    return env->NewStringUTF(json.str().c_str());
}
