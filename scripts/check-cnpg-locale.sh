#!/usr/bin/env bash
set -euo pipefail

catalog="$(dirname "$0")/../kubernetes/apps/database/cloudnative-pg/catalog/clusterimagecatalog.yaml"
images=$(yq '.spec.images[].image' "$catalog")
while read -r image; do
    kubectl run cnpg-locale-check --namespace default --dry-run=server -o json \
        --labels=cnpg.io/cluster=silo-db --image="$image" |
        jq -e --arg image "$image" '
            any(.spec.initContainers[]; .name == "generate-locale" and .image == $image) and
            any(.spec.containers[0].env[]; .name == "LOCPATH" and .value == "/locales") and
            any(.spec.containers[0].volumeMounts[]; .mountPath == "/locales" and .readOnly)
        '
done <<< "$images"
