#include <jni.h>
#include <android/NeuralNetworks.h>
#include <cstdint>
#include <sstream>
#include <string>

namespace {
std::string JsonEscape(const char* value) {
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

const char* DeviceTypeName(int32_t type) {
    switch (type) {
        case ANEURALNETWORKS_DEVICE_OTHER: return "OTHER";
        case ANEURALNETWORKS_DEVICE_CPU: return "CPU";
        case ANEURALNETWORKS_DEVICE_GPU: return "GPU";
        case ANEURALNETWORKS_DEVICE_ACCELERATOR: return "ACCELERATOR";
        case ANEURALNETWORKS_DEVICE_UNKNOWN: return "UNKNOWN";
        default: return "UNRECOGNIZED";
    }
}
}

extern "C" JNIEXPORT jstring JNICALL
Java_com_example_local_1diffusion_MainActivity_nativeEnumerateNnapiDevices(
        JNIEnv* env, jobject) {
    uint32_t count = 0;
    const int countStatus = ANeuralNetworks_getDeviceCount(&count);
    std::ostringstream json;
    json << "{\"api\":\"Android NNAPI NDK\",\"enumerationStatus\":" << countStatus;

    if (countStatus != ANEURALNETWORKS_NO_ERROR) {
        json << ",\"available\":false,\"deviceCount\":0,\"devices\":[]}";
        return env->NewStringUTF(json.str().c_str());
    }

    json << ",\"available\":true,\"deviceCount\":" << count << ",\"devices\":[";
    uint32_t acceleratorCount = 0;
    for (uint32_t i = 0; i < count; ++i) {
        ANeuralNetworksDevice* device = nullptr;
        const int deviceStatus = ANeuralNetworks_getDevice(i, &device);
        if (i != 0) json << ",";
        json << "{\"index\":" << i << ",\"deviceStatus\":" << deviceStatus;

        if (deviceStatus != ANEURALNETWORKS_NO_ERROR || device == nullptr) {
            json << ",\"error\":\"ANeuralNetworks_getDevice failed\"}";
            continue;
        }

        const char* name = nullptr;
        const char* version = nullptr;
        int32_t type = ANEURALNETWORKS_DEVICE_UNKNOWN;
        int64_t featureLevel = -1;
        const int nameStatus = ANeuralNetworksDevice_getName(device, &name);
        const int versionStatus = ANeuralNetworksDevice_getVersion(device, &version);
        const int typeStatus = ANeuralNetworksDevice_getType(device, &type);
        if (typeStatus == ANEURALNETWORKS_NO_ERROR &&
            type == ANEURALNETWORKS_DEVICE_ACCELERATOR) {
            ++acceleratorCount;
        }
        const int featureStatus = ANeuralNetworksDevice_getFeatureLevel(device, &featureLevel);

        json << ",\"name\":\"" << JsonEscape(nameStatus == ANEURALNETWORKS_NO_ERROR ? name : nullptr) << "\""
             << ",\"nameStatus\":" << nameStatus
             << ",\"typeValue\":" << type
             << ",\"type\":\"" << DeviceTypeName(type) << "\""
             << ",\"typeStatus\":" << typeStatus
             << ",\"driverVersion\":\"" << JsonEscape(versionStatus == ANEURALNETWORKS_NO_ERROR ? version : nullptr) << "\""
             << ",\"versionStatus\":" << versionStatus
             << ",\"featureLevelCode\":" << featureLevel
             << ",\"featureLevelStatus\":" << featureStatus << "}";
    }
    json << "],\"dedicatedAcceleratorCount\":" << acceleratorCount
         << ",\"dedicatedAcceleratorExposed\":"
         << (acceleratorCount > 0 ? "true" : "false") << "}";
    return env->NewStringUTF(json.str().c_str());
}
