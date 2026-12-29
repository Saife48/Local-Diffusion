#include <jni.h>
#include <android/NeuralNetworks.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <iomanip>
#include <limits>
#include <memory>
#include <sstream>
#include <string>
#include <utility>
#include <vector>

namespace {
constexpr int kWarmup = 2;
constexpr int kRuns = 8;
constexpr int32_t kNone = ANEURALNETWORKS_FUSED_NONE;

struct Operand {
    int32_t type;
    std::vector<uint32_t> dims;
    std::vector<uint8_t> data;
};

struct Graph {
    ANeuralNetworksModel* model = nullptr;
    std::string name;
    std::string description;
    int buildStatus = 0;
    std::vector<Operand> operands;
    std::vector<uint32_t> inputs;
    std::vector<uint32_t> outputs;
    std::vector<std::string> operations;

    Graph() = default;
    Graph(const Graph&) = delete;
    Graph& operator=(const Graph&) = delete;
    Graph(Graph&& other) noexcept { *this = std::move(other); }
    Graph& operator=(Graph&& other) noexcept {
        if (this == &other) return *this;
        if (model) ANeuralNetworksModel_free(model);
        model = std::exchange(other.model, nullptr);
        name = std::move(other.name);
        description = std::move(other.description);
        buildStatus = other.buildStatus;
        operands = std::move(other.operands);
        inputs = std::move(other.inputs);
        outputs = std::move(other.outputs);
        operations = std::move(other.operations);
        return *this;
    }
    ~Graph() { if (model) ANeuralNetworksModel_free(model); }

    uint32_t add(int32_t type, std::vector<uint32_t> dims,
                 const void* value = nullptr, size_t bytes = 0) {
        if (buildStatus != 0) return 0;
        Operand op{type, std::move(dims), {}};
        if (value && bytes) {
            const auto* p = static_cast<const uint8_t*>(value);
            op.data.assign(p, p + bytes);
        }
        operands.push_back(std::move(op));
        const uint32_t index = static_cast<uint32_t>(operands.size() - 1);
        const auto& stored = operands.back();
        ANeuralNetworksOperandType t{};
        t.type = stored.type;
        t.dimensionCount = static_cast<uint32_t>(stored.dims.size());
        t.dimensions = stored.dims.empty() ? nullptr :
            const_cast<uint32_t*>(stored.dims.data());
        t.scale = 0.0f;
        t.zeroPoint = 0;
        buildStatus = ANeuralNetworksModel_addOperand(model, &t);
        if (buildStatus == 0 && !stored.data.empty()) {
            buildStatus = ANeuralNetworksModel_setOperandValue(
                model, static_cast<int32_t>(index),
                stored.data.data(), stored.data.size());
        }
        return index;
    }

    template<typename T>
    uint32_t scalar(int32_t type, const T& value) {
        return add(type, {}, &value, sizeof(T));
    }

    template<typename T>
    uint32_t constant(int32_t type, std::vector<uint32_t> dims,
                      const std::vector<T>& values) {
        return add(type, std::move(dims),
                   values.empty() ? nullptr : values.data(),
                   values.size() * sizeof(T));
    }

    void op(int32_t code, std::vector<uint32_t> in,
            std::vector<uint32_t> out, const char* label) {
        if (buildStatus != 0) return;
        buildStatus = ANeuralNetworksModel_addOperation(
            model, code, static_cast<uint32_t>(in.size()), in.data(),
            static_cast<uint32_t>(out.size()), out.data());
        if (buildStatus == 0) operations.emplace_back(label);
    }

    void finish() {
        if (buildStatus != 0) return;
        buildStatus = ANeuralNetworksModel_identifyInputsAndOutputs(
            model, static_cast<uint32_t>(inputs.size()), inputs.data(),
            static_cast<uint32_t>(outputs.size()), outputs.data());
        if (buildStatus == 0) buildStatus = ANeuralNetworksModel_finish(model);
    }
};

bool start(Graph& g) {
    g.buildStatus = ANeuralNetworksModel_create(&g.model);
    return g.buildStatus == 0;
}

size_t elements(const std::vector<uint32_t>& dims) {
    size_t n = 1;
    for (uint32_t d : dims) n *= d;
    return n;
}

std::string escape(const std::string& s) {
    std::string o;
    for (unsigned char c : s) {
        switch (c) {
            case '\\': o += "\\\\"; break;
            case '"': o += "\\\""; break;
            case '\n': o += "\\n"; break;
            case '\r': o += "\\r"; break;
            case '\t': o += "\\t"; break;
            default:
                if (c < 0x20) {
                    const char h[] = "0123456789abcdef";
                    o += "\\u00"; o += h[(c >> 4) & 15]; o += h[c & 15];
                } else o += static_cast<char>(c);
        }
    }
    return o;
}

uint64_t hashBytes(const void* p, size_t n) {
    const auto* b = static_cast<const uint8_t*>(p);
    uint64_t h = 1469598103934665603ULL;
    for (size_t i = 0; i < n; ++i) { h ^= b[i]; h *= 1099511628211ULL; }
    return h;
}

std::string hexHash(uint64_t h) {
    std::ostringstream o; o << std::hex << h; return o.str();
}

float halfToFloat(uint16_t h) {
    const float sign = (h & 0x8000U) ? -1.0f : 1.0f;
    const uint16_t exp = (h >> 10U) & 31U;
    const uint16_t mant = h & 1023U;
    if (exp == 0) return sign * std::ldexp(static_cast<float>(mant), -24);
    if (exp == 31) return mant == 0
        ? sign * std::numeric_limits<float>::infinity()
        : std::numeric_limits<float>::quiet_NaN();
    return sign * std::ldexp(1.0f + static_cast<float>(mant) / 1024.0f,
                            static_cast<int>(exp) - 15);
}

std::vector<uint16_t> makeInput(size_t n, size_t stream) {
    static const uint16_t values[] = {
        0xb800, 0xb400, 0xb000, 0xac00, 0x0000,
        0x2c00, 0x3000, 0x3400, 0x3800, 0x3c00
    };
    std::vector<uint16_t> v(n);
    for (size_t i = 0; i < n; ++i) v[i] = values[(i * 3 + stream * 2) % 10];
    return v;
}

Graph residualGraph() {
    Graph g; g.name = "residual_add";
    g.description = "FP16 skip/residual add, shape [1,32,32,64].";
    if (!start(g)) return g;
    const std::vector<uint32_t> d{1,32,32,64};
    uint32_t x=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,d);
    uint32_t r=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,d);
    int32_t none=kNone; uint32_t act=g.scalar(ANEURALNETWORKS_INT32,none);
    uint32_t y=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,d);
    g.inputs={x,r}; g.outputs={y};
    g.op(ANEURALNETWORKS_ADD,{x,r,act},{y},"ADD"); g.finish(); return g;
}

Graph siluGraph() {
    Graph g; g.name = "silu";
    g.description = "FP16 SiLU = x * logistic(x), shape [1,32,32,64].";
    if (!start(g)) return g;
    const std::vector<uint32_t> d{1,32,32,64};
    uint32_t x=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,d);
    uint32_t sig=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,d);
    int32_t none=kNone; uint32_t act=g.scalar(ANEURALNETWORKS_INT32,none);
    uint32_t y=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,d);
    g.inputs={x}; g.outputs={y};
    g.op(ANEURALNETWORKS_LOGISTIC,{x},{sig},"LOGISTIC");
    g.op(ANEURALNETWORKS_MUL,{x,sig,act},{y},"MUL");
    g.finish(); return g;
}

Graph groupNormGraph() {
    Graph g; g.name = "group_norm";
    g.description =
        "FP16 grouped normalization over [1,8,1024]: mean, variance, epsilon, RSQRT and affine scale/bias. The group/spatial axes are flattened for this micrograph.";
    if (!start(g)) return g;
    const std::vector<uint32_t> xDims{1,8,1024}, statDims{1,8,1};
    uint32_t x=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,xDims);
    std::vector<int32_t> axisValues{2};
    uint32_t axes=g.constant(ANEURALNETWORKS_TENSOR_INT32,{1},axisValues);
    int32_t keep=1; uint32_t keepDims=g.scalar(ANEURALNETWORKS_INT32,keep);
    uint32_t mean=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,statDims);
    uint32_t centered=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,xDims);
    uint32_t squared=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,xDims);
    uint32_t variance=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,statDims);
    uint16_t epsValue=0x1c00; // 1/256
    uint32_t eps=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,{1},&epsValue,sizeof(epsValue));
    uint32_t varEps=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,statDims);
    uint32_t invStd=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,statDims);
    uint32_t normalized=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,xDims);
    uint16_t one=0x3c00, zero=0;
    uint32_t gamma=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,{1},&one,sizeof(one));
    uint32_t scaled=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,xDims);
    uint32_t beta=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,{1},&zero,sizeof(zero));
    uint32_t y=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,xDims);
    int32_t none=kNone; uint32_t act=g.scalar(ANEURALNETWORKS_INT32,none);
    g.inputs={x}; g.outputs={y};
    g.op(ANEURALNETWORKS_MEAN,{x,axes,keepDims},{mean},"MEAN(group)");
    g.op(ANEURALNETWORKS_SUB,{x,mean,act},{centered},"SUB(center)");
    g.op(ANEURALNETWORKS_MUL,{centered,centered,act},{squared},"MUL(square)");
    g.op(ANEURALNETWORKS_MEAN,{squared,axes,keepDims},{variance},"MEAN(variance)");
    g.op(ANEURALNETWORKS_ADD,{variance,eps,act},{varEps},"ADD(epsilon)");
    g.op(ANEURALNETWORKS_RSQRT,{varEps},{invStd},"RSQRT");
    g.op(ANEURALNETWORKS_MUL,{centered,invStd,act},{normalized},"MUL(normalize)");
    g.op(ANEURALNETWORKS_MUL,{normalized,gamma,act},{scaled},"MUL(gamma)");
    g.op(ANEURALNETWORKS_ADD,{scaled,beta,act},{y},"ADD(beta)");
    g.finish(); return g;
}

Graph matmulGraph() {
    Graph g; g.name = "batch_matmul";
    g.description = "FP16 batched matrix multiply [1,32,64] x [1,64,32] -> [1,32,32].";
    if (!start(g)) return g;
    uint32_t a=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,{1,32,64});
    uint32_t b=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,{1,64,32});
    bool no=false;
    uint32_t adjX=g.scalar(ANEURALNETWORKS_BOOL,no);
    uint32_t adjY=g.scalar(ANEURALNETWORKS_BOOL,no);
    uint32_t y=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,{1,32,32});
    g.inputs={a,b}; g.outputs={y};
    g.op(ANEURALNETWORKS_BATCH_MATMUL,{a,b,adjX,adjY},{y},"BATCH_MATMUL");
    g.finish(); return g;
}

Graph attentionGraph() {
    Graph g; g.name = "self_attention";
    g.description =
        "FP16 scaled dot-product attention: Q*K-transpose, softmax over keys, weights*V; [1,4 heads,32 tokens,16 dimensions].";
    if (!start(g)) return g;
    const std::vector<uint32_t> qkv{1,4,32,16}, scoresDims{1,4,32,32};
    uint32_t q=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,qkv);
    uint32_t k=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,qkv);
    uint32_t v=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,qkv);
    uint32_t scores=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,scoresDims);
    bool no=false, yes=true;
    uint32_t adjQ=g.scalar(ANEURALNETWORKS_BOOL,no);
    uint32_t adjK=g.scalar(ANEURALNETWORKS_BOOL,yes);
    uint16_t quarter=0x3400; // 1/sqrt(16)
    uint32_t beta=g.scalar(ANEURALNETWORKS_FLOAT16,quarter);
    int32_t axis=-1; uint32_t softmaxAxis=g.scalar(ANEURALNETWORKS_INT32,axis);
    uint32_t weights=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,scoresDims);
    uint32_t adjW=g.scalar(ANEURALNETWORKS_BOOL,no);
    uint32_t adjV=g.scalar(ANEURALNETWORKS_BOOL,no);
    uint32_t y=g.add(ANEURALNETWORKS_TENSOR_FLOAT16,qkv);
    g.inputs={q,k,v}; g.outputs={y};
    g.op(ANEURALNETWORKS_BATCH_MATMUL,{q,k,adjQ,adjK},{scores},"BATCH_MATMUL(Q,K^T)");
    g.op(ANEURALNETWORKS_SOFTMAX,{scores,beta,softmaxAxis},{weights},"SOFTMAX(keys)");
    g.op(ANEURALNETWORKS_BATCH_MATMUL,{weights,v,adjW,adjV},{y},"BATCH_MATMUL(weights,V)");
    g.finish(); return g;
}


Graph sizedResidualGraph(const std::string& name,
                         const std::vector<uint32_t>& dims) {
    Graph g;
    g.name = name;
    g.description = "FP16 residual addition, shape [" +
        std::to_string(dims[0]) + "," + std::to_string(dims[1]) + "," +
        std::to_string(dims[2]) + "," + std::to_string(dims[3]) + "].";
    if (!start(g)) return g;
    uint32_t x = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, dims);
    uint32_t residual = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, dims);
    int32_t none = kNone;
    uint32_t activation = g.scalar(ANEURALNETWORKS_INT32, none);
    uint32_t output = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, dims);
    g.inputs = {x, residual};
    g.outputs = {output};
    g.op(ANEURALNETWORKS_ADD, {x, residual, activation}, {output}, "ADD");
    g.finish();
    return g;
}

Graph sizedSiluGraph(const std::string& name,
                     const std::vector<uint32_t>& dims) {
    Graph g;
    g.name = name;
    g.description = "FP16 SiLU (LOGISTIC + MUL), shape [" +
        std::to_string(dims[0]) + "," + std::to_string(dims[1]) + "," +
        std::to_string(dims[2]) + "," + std::to_string(dims[3]) + "].";
    if (!start(g)) return g;
    uint32_t x = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, dims);
    uint32_t sigmoid = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, dims);
    int32_t none = kNone;
    uint32_t activation = g.scalar(ANEURALNETWORKS_INT32, none);
    uint32_t output = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, dims);
    g.inputs = {x};
    g.outputs = {output};
    g.op(ANEURALNETWORKS_LOGISTIC, {x}, {sigmoid}, "LOGISTIC");
    g.op(ANEURALNETWORKS_MUL, {x, sigmoid, activation}, {output}, "MUL");
    g.finish();
    return g;
}

Graph meanProbeGraph(const std::string& name,
                     const std::vector<uint32_t>& inputDims,
                     const std::vector<int32_t>& axesValues,
                     const std::vector<uint32_t>& outputDims) {
    Graph g;
    g.name = name;
    g.description = "Isolated FP16 MEAN reduction. Input rank " +
        std::to_string(inputDims.size()) + ", reduction axes count " +
        std::to_string(axesValues.size()) + ".";
    if (!start(g)) return g;
    uint32_t input = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, inputDims);
    uint32_t axes = g.constant(
        ANEURALNETWORKS_TENSOR_INT32,
        {static_cast<uint32_t>(axesValues.size())},
        axesValues);
    int32_t keepDimsValue = 1;
    uint32_t keepDims = g.scalar(ANEURALNETWORKS_INT32, keepDimsValue);
    uint32_t output = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, outputDims);
    g.inputs = {input};
    g.outputs = {output};
    g.op(ANEURALNETWORKS_MEAN, {input, axes, keepDims}, {output}, "MEAN");
    g.finish();
    return g;
}

Graph binaryProbeGraph(const std::string& name,
                       const char* description,
                       int32_t operation,
                       const char* operationName,
                       const std::vector<uint32_t>& leftDims,
                       const std::vector<uint32_t>& rightDims,
                       const std::vector<uint32_t>& outputDims) {
    Graph g;
    g.name = name;
    g.description = description;
    if (!start(g)) return g;
    uint32_t left = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, leftDims);
    uint32_t right = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, rightDims);
    int32_t none = kNone;
    uint32_t activation = g.scalar(ANEURALNETWORKS_INT32, none);
    uint32_t output = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, outputDims);
    g.inputs = {left, right};
    g.outputs = {output};
    g.op(operation, {left, right, activation}, {output}, operationName);
    g.finish();
    return g;
}

Graph unaryProbeGraph(const std::string& name,
                      const char* description,
                      int32_t operation,
                      const char* operationName,
                      const std::vector<uint32_t>& dims) {
    Graph g;
    g.name = name;
    g.description = description;
    if (!start(g)) return g;
    uint32_t input = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, dims);
    uint32_t output = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, dims);
    g.inputs = {input};
    g.outputs = {output};
    g.op(operation, {input}, {output}, operationName);
    g.finish();
    return g;
}

Graph sizedMatmulGraph(const std::string& name,
                       uint32_t m, uint32_t k, uint32_t n) {
    Graph g;
    g.name = name;
    g.description = "FP16 BATCH_MATMUL [1," + std::to_string(m) + "," +
        std::to_string(k) + "] x [1," + std::to_string(k) + "," +
        std::to_string(n) + "] -> [1," + std::to_string(m) + "," +
        std::to_string(n) + "].";
    if (!start(g)) return g;
    uint32_t a = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, {1,m,k});
    uint32_t b = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, {1,k,n});
    bool transposeA = false, transposeB = false;
    uint32_t adjA = g.scalar(ANEURALNETWORKS_BOOL, transposeA);
    uint32_t adjB = g.scalar(ANEURALNETWORKS_BOOL, transposeB);
    uint32_t output = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, {1,m,n});
    g.inputs = {a,b};
    g.outputs = {output};
    g.op(ANEURALNETWORKS_BATCH_MATMUL,
         {a,b,adjA,adjB},{output},"BATCH_MATMUL");
    g.finish();
    return g;
}

Graph sizedAttentionGraph(const std::string& name,
                          uint32_t heads, uint32_t tokens, uint32_t depth) {
    Graph g;
    g.name = name;
    g.description = "FP16 scaled dot-product attention, heads=" +
        std::to_string(heads) + ", tokens=" + std::to_string(tokens) +
        ", head dimension=" + std::to_string(depth) + ".";
    if (!start(g)) return g;
    const std::vector<uint32_t> qkvDims{1,heads,tokens,depth};
    const std::vector<uint32_t> scoreDims{1,heads,tokens,tokens};
    uint32_t q = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, qkvDims);
    uint32_t k = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, qkvDims);
    uint32_t v = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, qkvDims);
    uint32_t scores = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, scoreDims);
    bool no = false, yes = true;
    uint32_t adjQ = g.scalar(ANEURALNETWORKS_BOOL, no);
    uint32_t adjK = g.scalar(ANEURALNETWORKS_BOOL, yes);
    const uint16_t scaleValue = depth == 64 ? 0x3000 :
        (depth == 32 ? 0x31a8 : 0x3400);
    uint32_t beta = g.scalar(ANEURALNETWORKS_FLOAT16, scaleValue);
    int32_t axis = -1;
    uint32_t softmaxAxis = g.scalar(ANEURALNETWORKS_INT32, axis);
    uint32_t weights = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, scoreDims);
    uint32_t adjWeights = g.scalar(ANEURALNETWORKS_BOOL, no);
    uint32_t adjValues = g.scalar(ANEURALNETWORKS_BOOL, no);
    uint32_t output = g.add(ANEURALNETWORKS_TENSOR_FLOAT16, qkvDims);
    g.inputs = {q,k,v};
    g.outputs = {output};
    g.op(ANEURALNETWORKS_BATCH_MATMUL,
         {q,k,adjQ,adjK},{scores},"BATCH_MATMUL(Q,K^T)");
    g.op(ANEURALNETWORKS_SOFTMAX,
         {scores,beta,softmaxAxis},{weights},"SOFTMAX(keys)");
    g.op(ANEURALNETWORKS_BATCH_MATMUL,
         {weights,v,adjWeights,adjValues},{output},
         "BATCH_MATMUL(weights,V)");
    g.finish();
    return g;
}

struct Result {
    std::string device;
    bool allSupported=false, compared=false, exact=false, numericallyEqual=false;
    size_t comparedFiniteElements=0, differentBitPatterns=0;
    int queryStatus=-1, compileCreate=-1, preference=-1, compileFinish=-1;
    int executionCreate=-1, inputBind=-1, outputBind=-1, compute=-1;
    std::vector<bool> operationSupport;
    double compileMs=0, medianMs=0, meanMs=0, minMs=0;
    double maxError=-1, meanError=-1;
    int successful=0;
    size_t outputElements=0, finite=0, nonzero=0;
    std::string outputHash;
    std::vector<uint16_t> output;
};

Result run(Graph& g, ANeuralNetworksDevice* device, const std::string& name) {
    Result r; r.device=name;
    if (!device || !g.model || g.operations.empty()) return r;
    const ANeuralNetworksDevice* devices[]={device};
    const size_t opCount=g.operations.size();
    std::unique_ptr<bool[]> support(new bool[opCount]);
    for(size_t i=0;i<opCount;++i) support[i]=false;
    r.queryStatus=ANeuralNetworksModel_getSupportedOperationsForDevices(
        g.model,devices,1,support.get());
    if(r.queryStatus!=0) return r;
    r.allSupported=true;
    for(size_t i=0;i<opCount;++i) {
        r.operationSupport.push_back(support[i]);
        if(!support[i]) r.allSupported=false;
    }
    if(!r.allSupported) return r;

    ANeuralNetworksCompilation* compilation=nullptr;
    auto compileStart=std::chrono::steady_clock::now();
    r.compileCreate=ANeuralNetworksCompilation_createForDevices(
        g.model,devices,1,&compilation);
    if(r.compileCreate==0)
        r.preference=ANeuralNetworksCompilation_setPreference(
            compilation,ANEURALNETWORKS_PREFER_SUSTAINED_SPEED);
    if(r.compileCreate==0 && r.preference==0)
        r.compileFinish=ANeuralNetworksCompilation_finish(compilation);
    r.compileMs=std::chrono::duration<double,std::milli>(
        std::chrono::steady_clock::now()-compileStart).count();
    if(r.compileCreate!=0 || r.preference!=0 || r.compileFinish!=0) {
        if(compilation) ANeuralNetworksCompilation_free(compilation);
        return r;
    }

    std::vector<std::vector<uint16_t>> inputs;
    std::vector<size_t> inputBytes;
    for(size_t i=0;i<g.inputs.size();++i) {
        const auto& operand=g.operands[g.inputs[i]];
        inputs.push_back(makeInput(elements(operand.dims),i));
        inputBytes.push_back(inputs.back().size()*sizeof(uint16_t));
    }
    const auto& outputDef=g.operands[g.outputs.front()];
    std::vector<uint16_t> output(elements(outputDef.dims),0);
    const size_t outputBytes=output.size()*sizeof(uint16_t);

    auto execute=[&](double* elapsed)->int {
        ANeuralNetworksExecution* execution=nullptr;
        int status=ANeuralNetworksExecution_create(compilation,&execution);
        if(r.executionCreate<0) r.executionCreate=status;
        for(size_t i=0;status==0 && i<inputs.size();++i) {
            status=ANeuralNetworksExecution_setInput(
                execution,static_cast<int32_t>(i),nullptr,
                inputs[i].data(),inputBytes[i]);
            if(r.inputBind<0) r.inputBind=status;
        }
        if(status==0) {
            status=ANeuralNetworksExecution_setOutput(
                execution,0,nullptr,output.data(),outputBytes);
            if(r.outputBind<0) r.outputBind=status;
        }
        if(status==0) {
            auto t0=std::chrono::steady_clock::now();
            status=ANeuralNetworksExecution_compute(execution);
            auto t1=std::chrono::steady_clock::now();
            if(elapsed) *elapsed=std::chrono::duration<double,std::milli>(t1-t0).count();
        }
        if(execution) ANeuralNetworksExecution_free(execution);
        return status;
    };

    for(int i=0;i<kWarmup;++i) {
        r.compute=execute(nullptr);
        if(r.compute!=0) break;
    }
    std::vector<double> times;
    if(r.compute==0) for(int i=0;i<kRuns;++i) {
        double ms=0;
        r.compute=execute(&ms);
        if(r.compute!=0) break;
        times.push_back(ms);
    }
    ANeuralNetworksCompilation_free(compilation);
    r.successful=static_cast<int>(times.size());
    r.outputElements=output.size();
    if(!times.empty()) {
        std::sort(times.begin(),times.end());
        r.minMs=times.front();
        const size_t mid=times.size()/2;
        r.medianMs=times.size()%2 ? times[mid] : (times[mid-1]+times[mid])/2.0;
        double sum=0;
        for(double t:times) sum+=t;
        r.meanMs=sum/times.size();
        for(uint16_t h:output) {
            if((h&0x7fffU)!=0) ++r.nonzero;
            if(std::isfinite(halfToFloat(h))) ++r.finite;
        }
        r.outputHash=hexHash(hashBytes(output.data(),outputBytes));
        r.output=std::move(output);
    }
    return r;
}

void compare(Result& accel,const Result& cpu) {
    if(accel.output.empty() || cpu.output.empty() ||
       accel.output.size()!=cpu.output.size()) return;
    accel.compared=true;
    accel.exact=accel.outputHash==cpu.outputHash;
    double sum=0,maxError=0;
    bool allFiniteValuesEqual=true;
    for(size_t i=0;i<accel.output.size();++i) {
        if(accel.output[i]!=cpu.output[i]) ++accel.differentBitPatterns;
        float a=halfToFloat(accel.output[i]), b=halfToFloat(cpu.output[i]);
        if(!std::isfinite(a)||!std::isfinite(b)) {
            allFiniteValuesEqual=false;
            continue;
        }
        double e=std::fabs(static_cast<double>(a)-b);
        maxError=std::max(maxError,e);
        sum+=e;
        ++accel.comparedFiniteElements;
        if(a!=b) allFiniteValuesEqual=false;
    }
    if(accel.comparedFiniteElements) {
        accel.maxError=maxError;
        accel.meanError=sum/static_cast<double>(accel.comparedFiniteElements);
    }
    accel.numericallyEqual=
        allFiniteValuesEqual &&
        accel.comparedFiniteElements==accel.output.size();
}

void appendResult(std::ostringstream& j,const Graph& g,const Result& r) {
    j << "{\"device\":\"" << escape(r.device) << "\""
      << ",\"allOperationsSupported\":" << (r.allSupported?"true":"false")
      << ",\"supportQueryStatus\":" << r.queryStatus
      << ",\"operationSupport\":[";
    for(size_t i=0;i<g.operations.size();++i) {
        if(i) j << ",";
        bool ok=i<r.operationSupport.size() && r.operationSupport[i];
        j << "{\"operation\":\"" << escape(g.operations[i])
          << "\",\"supported\":" << (ok?"true":"false") << "}";
    }
    j << "]"
      << ",\"compilationCreateStatus\":" << r.compileCreate
      << ",\"compilationPreferenceStatus\":" << r.preference
      << ",\"compilationFinishStatus\":" << r.compileFinish
      << ",\"compileMs\":" << std::fixed << std::setprecision(3) << r.compileMs
      << ",\"executionCreateStatus\":" << r.executionCreate
      << ",\"inputBindStatus\":" << r.inputBind
      << ",\"outputBindStatus\":" << r.outputBind
      << ",\"computeStatus\":" << r.compute
      << ",\"successfulRuns\":" << r.successful
      << ",\"medianMs\":" << r.medianMs
      << ",\"meanMs\":" << r.meanMs
      << ",\"minMs\":" << r.minMs
      << ",\"outputElements\":" << r.outputElements
      << ",\"finiteOutputs\":" << r.finite
      << ",\"nonZeroOutputs\":" << r.nonzero
      << ",\"outputHash\":\"" << r.outputHash << "\""
      << ",\"comparedWithCpu\":" << (r.compared?"true":"false")
      << ",\"exactMatchVsCpu\":" << (r.exact?"true":"false")
      << ",\"bitwiseMatchVsCpu\":" << (r.exact?"true":"false")
      << ",\"numericallyEqualVsCpu\":" << (r.numericallyEqual?"true":"false")
      << ",\"comparedFiniteElements\":" << r.comparedFiniteElements
      << ",\"differentBitPatternsVsCpu\":" << r.differentBitPatterns
      << ",\"maxAbsErrorVsCpu\":" << r.maxError
      << ",\"meanAbsErrorVsCpu\":" << r.meanError << "}";
}

ANeuralNetworksDevice* findDevice(uint32_t count,int32_t wanted,
                                  const char* preferred,std::string& name) {
    ANeuralNetworksDevice* fallback=nullptr; std::string fallbackName;
    for(uint32_t i=0;i<count;++i) {
        ANeuralNetworksDevice* d=nullptr;
        if(ANeuralNetworks_getDevice(i,&d)!=0 || !d) continue;
        const char* raw=nullptr; int32_t type=ANEURALNETWORKS_DEVICE_UNKNOWN;
        if(ANeuralNetworksDevice_getName(d,&raw)!=0 ||
           ANeuralNetworksDevice_getType(d,&type)!=0 || type!=wanted) continue;
        std::string n=raw?raw:"";
        if(!fallback) { fallback=d; fallbackName=n; }
        if(preferred && n==preferred) { name=n; return d; }
    }
    if(fallback) name=fallbackName;
    return fallback;
}
} // namespace

extern "C" JNIEXPORT jstring JNICALL
Java_com_example_local_1diffusion_MainActivity_nativeBenchmarkNnapiDiffusionBlocks(
        JNIEnv* env,jobject) {
    uint32_t count=0;
    int enumeration=ANeuralNetworks_getDeviceCount(&count);
    if(enumeration!=0) {
        std::ostringstream fail;
        fail << "{\"enumerationStatus\":" << enumeration
             << ",\"error\":\"Could not enumerate NNAPI devices\"}";
        return env->NewStringUTF(fail.str().c_str());
    }

    std::string acceleratorName,cpuName;
    auto* accelerator=findDevice(count,ANEURALNETWORKS_DEVICE_ACCELERATOR,
                                 "google-edgetpu",acceleratorName);
    auto* cpu=findDevice(count,ANEURALNETWORKS_DEVICE_CPU,
                         "nnapi-reference",cpuName);
    std::vector<Graph> graphs;
    // Baseline graphs from V1.5.6.
    graphs.push_back(residualGraph());
    graphs.push_back(siluGraph());
    graphs.push_back(groupNormGraph());
    graphs.push_back(matmulGraph());
    graphs.push_back(attentionGraph());

    // Workload scaling toward a Stable Diffusion 1.x UNet feature tensor.
    graphs.push_back(sizedResidualGraph(
        "residual_add_unet_64x64x320", {1,64,64,320}));
    graphs.push_back(sizedSiluGraph(
        "silu_unet_64x64x320", {1,64,64,320}));
    graphs.push_back(sizedMatmulGraph("batch_matmul_medium_64x128x64",64,128,64));
    graphs.push_back(sizedMatmulGraph("batch_matmul_large_128x256x128",128,256,128));
    graphs.push_back(sizedAttentionGraph("self_attention_medium_4x64x32",4,64,32));
    graphs.push_back(sizedAttentionGraph("self_attention_large_4x128x64",4,128,64));

    // Isolate the normalization primitives so one unsupported reduction or
    // broadcast does not hide support for the remaining operations.
    graphs.push_back(meanProbeGraph(
        "groupnorm_mean_rank3", {1,8,1024}, {2}, {1,8,1}));
    graphs.push_back(meanProbeGraph(
        "groupnorm_mean_rank4", {1,8,32,32}, {2,3}, {1,8,1,1}));
    graphs.push_back(binaryProbeGraph(
        "groupnorm_sub_same_shape_rank4",
        "FP16 SUB between equal [1,8,32,32] tensors; isolates rank-4 elementwise subtraction.",
        ANEURALNETWORKS_SUB,"SUB",
        {1,8,32,32},{1,8,32,32},{1,8,32,32}));
    graphs.push_back(binaryProbeGraph(
        "groupnorm_sub_broadcast_rank4",
        "FP16 SUB broadcast from [1,8,1,1] across [1,8,32,32].",
        ANEURALNETWORKS_SUB,"SUB",
        {1,8,32,32},{1,8,1,1},{1,8,32,32}));
    graphs.push_back(binaryProbeGraph(
        "groupnorm_mul_same_shape_rank4",
        "FP16 MUL between equal [1,8,32,32] tensors.",
        ANEURALNETWORKS_MUL,"MUL",
        {1,8,32,32},{1,8,32,32},{1,8,32,32}));
    graphs.push_back(binaryProbeGraph(
        "groupnorm_mul_broadcast_rank4",
        "FP16 MUL broadcast from [1,8,1,1] across [1,8,32,32].",
        ANEURALNETWORKS_MUL,"MUL",
        {1,8,32,32},{1,8,1,1},{1,8,32,32}));
    graphs.push_back(unaryProbeGraph(
        "groupnorm_rsqrt_rank4",
        "FP16 reciprocal square-root over [1,8,1,1].",
        ANEURALNETWORKS_RSQRT,"RSQRT",{1,8,1,1}));

    std::ostringstream j;
    j << "{\"enumerationStatus\":0,\"deviceCount\":" << count
      << ",\"acceleratorFound\":" << (accelerator?"true":"false")
      << ",\"acceleratorName\":\"" << escape(acceleratorName) << "\""
      << ",\"cpuReferenceFound\":" << (cpu?"true":"false")
      << ",\"cpuReferenceName\":\"" << escape(cpuName) << "\""
      << ",\"executionMode\":\"Explicit one-device NNAPI compilation; no cross-device fallback\""
      << ",\"precision\":\"FLOAT16\",\"runsPerDevice\":" << kRuns
      << ",\"warmupRuns\":" << kWarmup << ",\"tests\":[";
    for(size_t n=0;n<graphs.size();++n) {
        if(n) j << ",";
        Graph& g=graphs[n];
        Result ar,cr; bool haveA=false,haveC=false;
        if(g.buildStatus==0) {
            if(accelerator) { ar=run(g,accelerator,acceleratorName); haveA=true; }
            if(cpu) { cr=run(g,cpu,cpuName); haveC=true; }
            if(haveA && haveC) compare(ar,cr);
        }
        j << "{\"name\":\"" << escape(g.name)
          << "\",\"description\":\"" << escape(g.description)
          << "\",\"modelBuildStatus\":" << g.buildStatus
          << ",\"operationCount\":" << g.operations.size()
          << ",\"operations\":[";
        for(size_t i=0;i<g.operations.size();++i) {
            if(i) j << ",";
            j << "\"" << escape(g.operations[i]) << "\"";
        }
        j << "],\"deviceResults\":[";
        bool first=true;
        if(haveA) { appendResult(j,g,ar); first=false; }
        if(haveC) { if(!first) j << ","; appendResult(j,g,cr); }
        j << "]}";
    }
    j << "]}";
    return env->NewStringUTF(j.str().c_str());
}
