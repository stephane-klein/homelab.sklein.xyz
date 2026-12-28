#!/usr/bin/env bash
set -euo pipefail

# Copy the current production images from triton into the Forgejo registry.
# This does not rebuild the images and does not change the application repo.

TRITON_HOST="${TRITON_HOST:-root@triton.servers.stephane-klein.info}"
REGISTRY_HOST="${REGISTRY_HOST:-forgejo.sklein.internal}"
REGISTRY_USER="${REGISTRY_USER:-stephane-klein}"
REGISTRY_PREFIX="${REGISTRY_HOST}/${REGISTRY_USER}"

: "${FORGEJO_CONTAINER_REGISTRY_TOKEN:?FORGEJO_CONTAINER_REGISTRY_TOKEN is missing (run through fnox exec)}"

if [ -z "${CONTAINER_TOOL:-}" ]; then
  if command -v podman > /dev/null 2>&1; then
    CONTAINER_TOOL="podman"
  elif command -v docker > /dev/null 2>&1; then
    CONTAINER_TOOL="docker"
  else
    echo "ERROR: neither podman nor docker is installed." >&2
    exit 1
  fi
fi

# source image|target image name
IMAGES=(
  "stephaneklein/sklein.xyz:latest|sklein-xyz-webapp:prod"
  "stephaneklein/nginx-sklein.xyz:latest|sklein-xyz-nginx:prod"
  "stephaneklein/goatcounter:latest|sklein-xyz-goatcounter:prod"
  "stephaneklein/achives.sklein.xyz:latest|sklein-xyz-archives:prod"
  "stephaneklein/data.sklein.xyz:latest|sklein-xyz-data:prod"
)

echo "=== Copying production images from triton to ${REGISTRY_HOST} ==="
echo "  Source: ${TRITON_HOST}"
echo "  Container tool: ${CONTAINER_TOOL}"

for entry in "${IMAGES[@]}"; do
  source_image="${entry%%|*}"
  target_name="${entry##*|}"
  target_image="${REGISTRY_PREFIX}/${target_name}"

  echo "  Loading ${source_image} from triton..."
  ssh "$TRITON_HOST" "docker save '${source_image}'" | "$CONTAINER_TOOL" load > /dev/null

  echo "  Tagging ${source_image} as ${target_image}..."
  "$CONTAINER_TOOL" tag "$source_image" "$target_image"
done

echo "  Logging in to ${REGISTRY_HOST}..."
printf '%s' "$FORGEJO_CONTAINER_REGISTRY_TOKEN" | \
  "$CONTAINER_TOOL" login "$REGISTRY_HOST" -u "$REGISTRY_USER" --password-stdin > /dev/null

for entry in "${IMAGES[@]}"; do
  target_name="${entry##*|}"
  target_image="${REGISTRY_PREFIX}/${target_name}"
  echo "  Pushing ${target_image}..."
  "$CONTAINER_TOOL" push "$target_image" > /dev/null
done

echo "=== Done ==="
