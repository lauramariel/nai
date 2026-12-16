#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

source ~/.env

NAI_VERSION="2.9.0"

# Management-plane profile, passed to BOTH charts. Leave empty for the Default profile
# (300 concurrent requests, 100 API keys, single replicas). Options:
#   c1k_k200 -> 1,000 concurrent requests, 200 API keys
#   c5k_k1k  -> 5,000 concurrent requests, 1,000 API keys
NAI_PROFILE="${NAI_PROFILE:-}"

# Upgrading from 2.8? It needs planned downtime (logins are unavailable), block storage
# expanded to 150 GiB, and GPU/CPU licenses can't be added during an upgrade.
if helm status nai-core -n nai-system >/dev/null 2>&1; then
  echo "WARNING: nai-core is already installed; this run upgrades it to ${NAI_VERSION}."
  echo "         Run it in a maintenance window: user logins are unavailable during the upgrade."
fi

# Make sure KServe is running
echo "Checking for Kserve"
until kubectl wait --for condition=ready pods -l app.kubernetes.io/name=kserve-controller-manager -n kserve; do sleep 2; done

# KAI Scheduler: nai-core points GPU workloads at it (scheduler.kai.name, default kai-scheduler).
# If it isn't installed, GPU endpoints would stay Pending, so leave scheduler.kai.name empty.
echo "Checking for KAI Scheduler"
KAI_ARGS=()
if helm status kai-scheduler -n kai-scheduler >/dev/null 2>&1; then
  until kubectl wait pod --all --for=condition=Ready --field-selector=status.phase!=Succeeded -n kai-scheduler; do sleep 2; done
else
  echo "WARNING: KAI Scheduler not installed; installing nai-core with scheduler.kai.name empty"
  echo "         (no gang scheduling for multi-node GPU endpoints)."
  KAI_ARGS=(--set "scheduler.kai.name=")
fi

# Set up overrides
echo "Generating darksite-nai-operators.yaml from template"
envsubst < templates/darksite-nai-operators.yaml.template > darksite-nai-operators.yaml
echo "Generating darksite-nai-core.yaml from template"
envsubst < templates/darksite-nai-core.yaml.template > darksite-nai-core.yaml

# Profile files ship inside each chart under profiles/
OPERATORS_PROFILE_ARGS=()
CORE_PROFILE_ARGS=()
if [[ -n "$NAI_PROFILE" ]]; then
  for CHART in nai-operators nai-core; do
    rm -rf "./${CHART}-profile" && mkdir -p "./${CHART}-profile"
    tar -xzf "./${CHART}-${NAI_VERSION}.tgz" -C "./${CHART}-profile" "${CHART}/profiles/${NAI_PROFILE}.yaml"
  done
  OPERATORS_PROFILE_ARGS=(-f "./nai-operators-profile/nai-operators/profiles/${NAI_PROFILE}.yaml")
  CORE_PROFILE_ARGS=(-f "./nai-core-profile/nai-core/profiles/${NAI_PROFILE}.yaml")
  echo "Using profile ${NAI_PROFILE}"
fi

# Install nai-operators
echo "Installing nai-operators ${NAI_VERSION} in nai-system (profile: ${NAI_PROFILE:-default}, timeout 15m)"
helm upgrade --install nai-operators ./nai-operators-${NAI_VERSION}.tgz \
  -n nai-system --create-namespace --wait --timeout 15m \
  ${OPERATORS_PROFILE_ARGS[@]+"${OPERATORS_PROFILE_ARGS[@]}"} \
  -f ./darksite-nai-operators.yaml

# Wait until it's done installing and everything is up and running
echo -n "Waiting for nai-operators to be created in namespace nai-system"
until kubectl wait --for condition=ready pods -l app.kubernetes.io/name=nai-operators -n nai-system >/dev/null 2>&1; do echo -n "."; sleep 2; done; echo " Done"
echo -n "Waiting for nai-clickhouse-operator to be created in namespace nai-system"
until kubectl wait --for condition=ready pods -l app.kubernetes.io/name=nai-clickhouse-operator -n nai-system >/dev/null 2>&1; do echo -n "."; sleep 2; done; echo " Done"
echo -n "Waiting for nai-db-iep-1 to be created in namespace nai-system"
until kubectl wait --for condition=ready pods -l app.kubernetes.io/name=postgresql  -n nai-system >/dev/null 2>&1; do echo -n "."; sleep 2; done; echo " Done"
echo -n "Waiting for envoy to be created in namespace envoy-gateway-system"
until kubectl wait --for condition=ready pods -l control-plane=envoy-gateway  -n envoy-gateway-system >/dev/null 2>&1; do echo -n "."; sleep 2; done; echo " Done"

# Install nai-core
echo "Installing nai-core ${NAI_VERSION} in nai-system (profile: ${NAI_PROFILE:-default}, timeout 15m; takes 10-15 minutes)"
helm upgrade --install nai-core ./nai-core-${NAI_VERSION}.tgz -n nai-system --create-namespace --wait --timeout 15m \
  ${CORE_PROFILE_ARGS[@]+"${CORE_PROFILE_ARGS[@]}"} \
  ${KAI_ARGS[@]+"${KAI_ARGS[@]}"} \
  --set "naiLabs.enabled=true" \
  -f ./darksite-nai-core.yaml

# Optional flags
# --set "naiLabs.enabled=true"                    (Labs Chat and Talk to My Data)
# --set "gateway.certManager.selfSigned=true"     (self-signed test certificate; skip 03-post-install.sh)
# --set "global.deploymentType=gateway-mode"      (agent gateway only, no inference; set on both charts)
# --set "gateway.replicaCount=<Number_of_replicas>"
# --set "naiApi.replicaCount=<Number_of_replicas>"
# --set "naiDatabase.postgresConfig.maxConnections=<Number_of_Connections>" (default is 1000)

# After an upgrade from 2.8: hibernate and resume GPU endpoints that were running before,
# so they move to KAI; do the same for endpoints that fail with
# "Unable to pull runtime image with provided credentials".
