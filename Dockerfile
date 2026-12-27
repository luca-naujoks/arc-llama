# llama.cpp server for Intel Arc A380 (ACM-G11), Linux x86-64.
# CI overrides INTEL_IMAGE, LLAMA_REVISION and LLAMA_NUMBER together.
ARG INTEL_IMAGE=ghcr.io/ggml-org/llama.cpp:server-intel-b13728

FROM ${INTEL_IMAGE} AS intel
USER 0

# Collect the shared libraries and device code loaded by the SYCL runtime.
# Preserve symlinks and vendor paths so the driver can find its adapters.
FROM intel AS libs

RUN set -eu; \
    mkdir -p /bundle/etc/ld.so.conf.d; \
    find /opt/intel/oneapi /usr/lib/x86_64-linux-gnu /usr/local/lib \
        \( -type f -o -type l \) ! -name '*.debug' \
        \( \
            -name 'libsycl*.so*' -o -name 'libsycl*.spv' -o -name 'libsycl*.bc' \
            -o -name 'libur_*.so*' -o -name 'libze_*.so*' -o -name 'libumf*.so*' \
            -o -name 'libigc*.so*' -o -name 'libigd*.so*' -o -name 'libiga*.so*' \
            -o -name 'libocloc*.so*' -o -name 'libopencl-clang*.so*' -o -name 'libOpenCL*.so*' \
            -o -name 'libdnnl*.so*' -o -name 'libmkl_*.so*' -o -name 'libonemkl*.so*' \
            -o -name 'libtbb*.so*' -o -name 'libiomp*.so*' -o -name 'libsvml*.so*' \
            -o -name 'libimf*.so*' -o -name 'libirng*.so*' -o -name 'libintlc*.so*' \
            -o -name 'libxptifw*.so*' \
        \) -exec cp -a --parents -t /bundle {} +; \
    if [ -d /etc/OpenCL/vendors ]; then \
        cp -a --parents /etc/OpenCL/vendors /bundle; \
    fi; \
    find /bundle -name '*.so*' -printf '%h\n' \
        | sed 's,^/bundle,,' \
        | sort -u > /bundle/etc/ld.so.conf.d/arc.conf; \
    test -s /bundle/etc/ld.so.conf.d/arc.conf; \
    du -sh /bundle

# Compile the server and its GPU kernels with the upstream oneAPI toolchain.
FROM intel AS compiler
WORKDIR /build

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        cmake \
        g++ \
        git \
        libssl-dev \
        ninja-build \
        pkg-config \
        python3 \
    && rm -rf /var/lib/apt/lists/*

ARG LLAMA_REVISION=3aac6b7107c80316abaf2920ec48f579485fca27
ARG LLAMA_NUMBER=13728

RUN curl -fsSL --retry 3 \
        "https://codeload.github.com/ggml-org/llama.cpp/tar.gz/${LLAMA_REVISION}" \
        -o /tmp/source.tar.gz \
    && tar -xzf /tmp/source.tar.gz --strip-components=1 \
    && rm /tmp/source.tar.gz

ENV DNNL_DIR=/opt/intel/oneapi/dnnl/latest/lib/cmake/dnnl \
    SYCL_PROGRAM_COMPILE_OPTIONS=-cl-fp32-correctly-rounded-divide-sqrt \
    NINJA_STATUS="[%f/%t | %e s | %r running] "

# Intel's device linker can run several memory-intensive jobs per Ninja task.
ARG BUILD_JOBS=2
ARG AOT_LINK_JOBS=1

RUN set -eu; \
    for jobs in "$BUILD_JOBS" "$AOT_LINK_JOBS"; do \
        case "$jobs" in \
            ''|0*|*[!0-9]*) \
                echo "BUILD_JOBS and AOT_LINK_JOBS must be positive integers" >&2; \
                exit 2 ;; \
        esac; \
    done; \
    command -v icpx; \
    command -v ocloc

RUN cmake -S . -B out -G Ninja \
        -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_C_COMPILER=icx \
        -DCMAKE_CXX_COMPILER=icpx \
        -DBUILD_SHARED_LIBS=ON \
        -DLLAMA_BUILD_NUMBER="$LLAMA_NUMBER" \
        -DLLAMA_BUILD_COMMIT="$(printf '%.9s' "$LLAMA_REVISION")" \
        -DLLAMA_BUILD_SERVER=ON \
        -DLLAMA_BUILD_APP=OFF \
        -DLLAMA_BUILD_TESTS=OFF \
        -DLLAMA_BUILD_EXAMPLES=OFF \
        -DLLAMA_BUILD_UI=OFF \
        -DLLAMA_USE_PREBUILT_UI=OFF \
        -DGGML_NATIVE=OFF \
        -DGGML_BACKEND_DL=OFF \
        -DGGML_SYCL=ON \
        -DGGML_SYCL_F16=ON \
        -DGGML_SYCL_DNN=ON \
        -DDNNL_DIR="$DNNL_DIR" \
        -DGGML_SYCL_DEVICE_ARCH=acm-g11 \
        -DGGML_SYCL_MAX_PARALLEL_LINK_JOBS="$AOT_LINK_JOBS"

# Fail early if upstream CMake stops emitting the A380 compilation flags.
RUN grep -q 'acm-g11' out/build.ninja \
    && grep -q 'spir64_gen' out/build.ninja \
    && echo "Building A380 kernels ($BUILD_JOBS compile jobs, $AOT_LINK_JOBS link jobs)" \
    && cmake --build out --target ggml-sycl --parallel "$BUILD_JOBS" \
    && echo "SYCL linked. Building llama-server." \
    && cmake --build out --target llama-server --parallel "$BUILD_JOBS"

# Ship the server and Intel runtimes without the compiler or build tree.
FROM docker.io/library/ubuntu:24.04 AS a380

RUN apt-get update \
    && DEBIAN_FRONTEND=noninteractive apt-get install -y --no-install-recommends \
        ca-certificates \
        curl \
        libdrm2 \
        libedit2 \
        libgomp1 \
        libhwloc15 \
        libnuma1 \
        libpciaccess0 \
        libstdc++6 \
        libtinfo6 \
        libva-drm2 \
        libva2 \
        libx11-6 \
        libxml2 \
        libzstd1 \
    && rm -rf /var/lib/apt/lists/*

COPY --from=libs /bundle/ /
RUN ldconfig \
    && ldconfig -p | grep -F libze_intel_gpu \
    && ldconfig -p | grep -F libsycl.so

WORKDIR /app
COPY --from=compiler /build/out/bin/ /app/
COPY --from=compiler /build/LICENSE /usr/share/doc/llama.cpp/LICENSE

ENV LD_LIBRARY_PATH=/app \
    LLAMA_ARG_HOST=0.0.0.0 \
    LLAMA_ARG_PORT=8080

# These checks run on the build host without access to a GPU.
RUN set -eu; \
    ldd ./llama-server ./libggml-sycl.so* > /tmp/linked; \
    if grep 'not found' /tmp/linked; then \
        exit 1; \
    fi; \
    rm /tmp/linked; \
    ./llama-server --version

HEALTHCHECK --start-period=10m --interval=30s --timeout=5s \
    CMD ["curl", "-fsS", "http://127.0.0.1:8080/health"]

ENTRYPOINT ["/app/llama-server"]
