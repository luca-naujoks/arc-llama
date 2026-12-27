#!/usr/bin/env bash
set -euo pipefail

metadata_file="$RUNNER_TEMP/build.json"

skip_if_published() {
    local result
    if result=$(docker buildx imagetools inspect "$IMAGE" --format '{{.Manifest.Digest}}' 2>&1); then
        echo "Already published \`$IMAGE\` with digest \`$result\`." >> "$GITHUB_STEP_SUMMARY"
        exit 0
    fi

    # Only a missing image should start a build. Surface other registry errors.
    if ! grep -Eiq 'not found|manifest unknown|name unknown|\b404\b' <<<"$result"; then
        echo "$result" >&2
        return 1
    fi
}

build_and_push() {
    df -h /
    docker buildx build \
        --platform linux/amd64 \
        --target a380 \
        --build-arg INTEL_IMAGE \
        --build-arg LLAMA_REVISION \
        --build-arg LLAMA_NUMBER \
        --build-arg BUILD_JOBS=2 \
        --build-arg AOT_LINK_JOBS=2 \
        --label "org.opencontainers.image.source=$GITHUB_SERVER_URL/$GITHUB_REPOSITORY" \
        --label "org.opencontainers.image.revision=$GITHUB_SHA" \
        --label "org.opencontainers.image.version=b$LLAMA_NUMBER" \
        --label "org.ggml.llama.revision=$LLAMA_REVISION" \
        --label "org.ggml.llama.intel-image=$INTEL_IMAGE" \
        --tag "$IMAGE" \
        --metadata-file "$metadata_file" \
        --push \
        .
}

write_build_summary() {
    local published_digest
    published_digest=$(jq -er '."containerimage.digest"' "$metadata_file")
    if [[ ! "$published_digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
        echo "::error::Invalid published image digest" >&2
        return 1
    fi

    {
        echo "Published \`$IMAGE\`."
        echo
        echo 'Copy this line into Portainer after testing on the A380.'
        echo '```yaml'
        echo "image: $DEST@$published_digest"
        echo '```'
    } >> "$GITHUB_STEP_SUMMARY"
}

skip_if_published
build_and_push
write_build_summary
