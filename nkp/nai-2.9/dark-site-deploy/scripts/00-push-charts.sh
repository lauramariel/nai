#!/usr/bin/env bash
set -euo pipefail

# Authenticate to your registry first:
#   helm registry login -u $REGISTRY_USERNAME -p $REGISTRY_PASSWORD ${IMAGE_REGISTRY_URL%%/*}

source ~/.env

# Path where nai-helm-charts-2.9.0.tar was extracted (override with CHART_DIR=...)
CHART_DIR="${CHART_DIR:-./nai-helm-charts-2.9.0}"

if [[ ! -d "$CHART_DIR" ]]; then
  echo "ERROR: chart directory $CHART_DIR not found. Extract nai-helm-charts-2.9.0.tar first (see README)."
  exit 1
fi

# charts.txt is generated per run (and gitignored); create it from the extracted bundle if missing
if [[ ! -s charts.txt ]]; then
  echo "charts.txt not found; generating it from $CHART_DIR"
  ls "$CHART_DIR" | grep '\.tgz$' > charts.txt
fi

# Push each chart listed in charts.txt to the registry
for CHART in $(grep -v -e '^#' -e '^$' charts.txt); do
  echo "Pushing $CHART_DIR/$CHART..."
  helm push "$CHART_DIR/$CHART" "oci://$IMAGE_REGISTRY_URL"
done
