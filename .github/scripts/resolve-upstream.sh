#!/usr/bin/env bash
set -euo pipefail

upstream=ghcr.io/ggml-org/llama.cpp
destination="ghcr.io/${GITHUB_REPOSITORY,,}"

fetch_manifest() {
    if [[ ! "$1" =~ ^sha256:[0-9a-f]{64}$ ]]; then
        echo "::error::Invalid upstream image digest" >&2
        return 1
    fi

    docker buildx imagetools inspect "$upstream@$1" --raw
}

resolve_amd64_manifest() {
    # Pin the tag before reading the manifest so an upstream update cannot change it.
    digest=$(docker buildx imagetools inspect "$upstream:server-intel" --format '{{.Manifest.Digest}}')
    manifest=$(fetch_manifest "$digest")

    # A single image already carries its own annotations.
    if jq -e 'has("manifests")' <<<"$manifest" >/dev/null; then
        digest=$(jq -er '
            [
                .manifests[]
                | select(.platform.os == "linux" and .platform.architecture == "amd64")
            ]
            | if length == 1
              then .[0].digest
              else error("Expected one linux/amd64 image")
              end
        ' <<<"$manifest")
        manifest=$(fetch_manifest "$digest")
    fi
}

read_upstream_metadata() {
    revision=$(jq -er '.annotations["org.opencontainers.image.revision"]' <<<"$manifest")
    version=$(jq -er '.annotations["org.opencontainers.image.version"]' <<<"$manifest")

    if [[ ! "$revision" =~ ^[0-9a-f]{40}$ || ! "$version" =~ ^b[0-9]+$ ]]; then
        echo "::error::Invalid upstream revision or build number" >&2
        return 1
    fi
}

generate_image_tag() {
    local dockerfile_hash
    dockerfile_hash=$(sha256sum Dockerfile)
    # Skip the sha256: prefix and include both inputs that trigger a rebuild.
    tag="a380-$version-${digest:7:16}-${dockerfile_hash:0:12}"
}

export_build_environment() {
    {
        echo "INTEL_IMAGE=$upstream@$digest"
        echo "LLAMA_REVISION=$revision"
        echo "LLAMA_NUMBER=${version#b}"
        echo "IMAGE=$destination:$tag"
        echo "DEST=$destination"
    } >> "$GITHUB_ENV"
}

resolve_amd64_manifest
read_upstream_metadata
generate_image_tag
export_build_environment

echo "Upstream [$version](https://github.com/ggml-org/llama.cpp/commit/$revision) using \`$upstream@$digest\`." >> "$GITHUB_STEP_SUMMARY"
