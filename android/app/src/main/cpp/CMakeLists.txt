cmake_minimum_required(VERSION 3.22.1)
project(pixel_nnapi_probe LANGUAGES CXX)

add_library(nnapi_probe SHARED nnapi_probe.cpp nnapi_conv_benchmark.cpp nnapi_diffusion_blocks.cpp)

find_library(android_log_lib log)
find_library(android_neuralnetworks_lib neuralnetworks)

if (NOT android_neuralnetworks_lib)
    message(FATAL_ERROR "Android NNAPI library (libneuralnetworks.so) was not found")
endif()

target_compile_features(nnapi_probe PRIVATE cxx_std_17)
target_compile_options(nnapi_probe PRIVATE -Wall -Wextra -Werror=return-type)
target_link_libraries(nnapi_probe PRIVATE ${android_neuralnetworks_lib} ${android_log_lib})
