#pragma once
#include "ggml-backend.h"
void sd_nnapi_silu_register(ggml_backend_dev_t device);
#ifdef __cplusplus
extern "C" {
#endif
void sd_nnapi_silu_reset_stats(void);
const char* sd_nnapi_silu_stats_json(void);
#ifdef __cplusplus
}
#endif
