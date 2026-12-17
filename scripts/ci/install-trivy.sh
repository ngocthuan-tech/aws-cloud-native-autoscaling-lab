#!/usr/bin/env bash
set -euo pipefail
tool="$RUNNER_TEMP/trivy"
mkdir -p "$tool"
curl -fsSL --retry 3 https://github.com/aquasecurity/trivy/releases/download/v0.76.2/trivy_0.76.2_Linux-64bit.tar.gz -o "$tool/archive"
echo "bc0fc726e017b8927a62b2d3531d7a84ee01769daf5c99ed866dced54089fdbf  $tool/archive" | sha256sum -c -
tar -xzf "$tool/archive" -C "$tool" trivy
echo "$tool" >> "$GITHUB_PATH"
