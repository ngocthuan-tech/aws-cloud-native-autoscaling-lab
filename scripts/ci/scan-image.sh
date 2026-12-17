#!/usr/bin/env bash
set -euo pipefail

source_type=$1
image=$2
options=()
case "$SERVICE" in
  ui|cart|orders) options+=(--ignorefile ci/spring/.trivyignore) ;;
esac

trivy image --image-src "$source_type" --scanners vuln --severity CRITICAL \
  --exit-code 2 --no-progress "${options[@]}" "$image"
