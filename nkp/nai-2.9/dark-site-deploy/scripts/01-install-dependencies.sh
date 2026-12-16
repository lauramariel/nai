#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

source ~/.env

# NAI 2.9.0 dependency versions (from the NAI 2.9 air-gap guide)
EG_VERSION="v1.10.0"          # Envoy Gateway (2.8 used v1.8.1)
KSERVE_VERSION="v0.19.0"      # KServe (unchanged from 2.8)
LWS_VERSION="v0.10.0"         # LeaderWorkerSet (2.8 used v0.8.0); bundle file is lws-0.10.0.tgz, but helm pull saves lws-v0.10.0.tgz
KAI_VERSION="v0.17.0"         # NVIDIA KAI Scheduler (new in 2.9, needed for GPU workloads)
OTEL_VERSION="0.114.1"        # OpenTelemetry Operator (unchanged from 2.8)
NAI_VERSION="2.9.0"

# Envoy Gateway images from the airgap bundle
EG_IMAGE_TAG="v1.10.0"
RATELIMIT_IMAGE_TAG="20f81739"

# New in 2.9: PriorityClass for the NAI platform dependencies
export DEP_PRIORITY_CLASS="${DEP_PRIORITY_CLASS:-dkp-high-priority}"

# Not installed here: install these first from the NKP platform applications catalog
#   - Prometheus Monitoring (minimal settings, see README)
#   - NVIDIA GPU Operator (device plugin mode)
#   - CloudNativePG Operator
#   - cert-manager (only needed for gateway.certManager.* TLS options)
echo "## Checking platform prerequisites"
for CRD in clusters.postgresql.cnpg.io servicemonitors.monitoring.coreos.com clusterpolicies.nvidia.com certificates.cert-manager.io; do
  if kubectl get crd "$CRD" >/dev/null 2>&1; then
    echo "  found $CRD"
  else
    echo "  WARNING: $CRD not found. Enable the matching app from the NKP catalog first."
  fi
done
if ! kubectl get priorityclass "$DEP_PRIORITY_CLASS" >/dev/null 2>&1; then
  echo "ERROR: PriorityClass $DEP_PRIORITY_CLASS not found. Set DEP_PRIORITY_CLASS to an existing one."
  exit 1
fi

# Create namespaces and image pull secrets
export IMAGE_PULL_SECRET="registry-image-pull-secret"
NAMESPACES=(envoy-gateway-system kserve opentelemetry lws-system nai-system)
for NS in "${NAMESPACES[@]}"; do
  kubectl create ns "$NS" --dry-run=client -o yaml | kubectl apply -f -
  kubectl create secret docker-registry "${IMAGE_PULL_SECRET}" \
    --docker-server="$IMAGE_REGISTRY_URL" \
    --docker-username="$REGISTRY_USERNAME" \
    --docker-password="$REGISTRY_PASSWORD" \
    --docker-email="$REGISTRY_EMAIL" \
    -n "$NS" \
    --dry-run=client -o yaml | kubectl apply -f -
done

# Download helm charts from registry
helm pull oci://$IMAGE_REGISTRY_URL/gateway-crds-helm --version ${EG_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/gateway-helm --version ${EG_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/kserve-crd --version ${KSERVE_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/kserve-llmisvc-crd --version ${KSERVE_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/kserve-llmisvc-resources --version ${KSERVE_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/kserve-resources --version ${KSERVE_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/lws --version ${LWS_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/nai-core --version ${NAI_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/nai-operators --version ${NAI_VERSION}
helm pull oci://$IMAGE_REGISTRY_URL/opentelemetry-operator --version ${OTEL_VERSION}

export REGISTRY="${IMAGE_REGISTRY_URL}" # to match template
envsubst < templates/eg-config-for-gateway-mode.yaml.template > eg-config-for-gateway-mode.yaml

# Print existing versions
echo "## Existing versions"
helm list -A | grep -E "NAMESPACE|envoy-gateway-system|kserve|opentelemetry|lws|kai-scheduler" || true

# Install LeaderWorkerSet
helm upgrade --install lws ./lws-${LWS_VERSION}.tgz \
  -n lws-system --create-namespace --wait \
  --set "imagePullSecrets[0].name=${IMAGE_PULL_SECRET}" \
  --set image.manager.repository=${IMAGE_REGISTRY_URL}/${PROJECT}/nai-lws \
  --set priorityClassName="$DEP_PRIORITY_CLASS"

# Install Envoy Gateway CRDs
helm template eg ./gateway-crds-helm-${EG_VERSION}.tgz \
  --set crds.gatewayAPI.enabled=true \
  --set crds.envoyGateway.enabled=true \
  | kubectl apply --server-side --force-conflicts -f -

# Install Envoy Gateway with AI Gateway Mode (rate limit fail-closed, see template)
helm upgrade --install eg ./gateway-helm-${EG_VERSION}.tgz \
  -n envoy-gateway-system --create-namespace --wait \
  --set global.images.envoyGateway.image=${IMAGE_REGISTRY_URL}/${PROJECT}/nai-gateway:${EG_IMAGE_TAG} \
  --set global.images.ratelimit.image=${IMAGE_REGISTRY_URL}/${PROJECT}/nai-ratelimit:${RATELIMIT_IMAGE_TAG} \
  --set "global.imagePullSecrets[0].name=${IMAGE_PULL_SECRET}" \
  -f ./eg-config-for-gateway-mode.yaml \
  --set deployment.priorityClassName="$DEP_PRIORITY_CLASS" \
  --set config.envoyGateway.provider.kubernetes.rateLimitDeployment.pod.priorityClassName="$DEP_PRIORITY_CLASS"

# Install Kserve CRDs
helm upgrade --install kserve-crd ./kserve-crd-${KSERVE_VERSION}.tgz -n kserve --create-namespace --wait

# Install Kserve
helm upgrade --install kserve ./kserve-resources-${KSERVE_VERSION}.tgz \
  -n kserve --wait \
  --set kserve.controller.deploymentMode=RawDeployment \
  --set kserve.controller.gateway.disableIngressCreation=true \
  --set kserve.controller.image=${IMAGE_REGISTRY_URL}/${PROJECT}/nai-kserve-controller \
  --set kserve.controller.rbacProxyImage=${IMAGE_REGISTRY_URL}/${PROJECT}/nai-kube-rbac-proxy:v0.18.0 \
  --set "kserve.controller.imagePullSecrets[0].name=${IMAGE_PULL_SECRET}"
kubectl patch deployment kserve-controller-manager -n kserve --type='strategic' \
  --patch "{\"spec\": {\"template\": {\"spec\": {\"priorityClassName\": \"$DEP_PRIORITY_CLASS\"}}}}"

# Install KServe llmisvc crds
helm upgrade --install kserve-llmisvc-crd ./kserve-llmisvc-crd-${KSERVE_VERSION}.tgz -n kserve --create-namespace --wait

# Install KServe llmisvc
helm upgrade --install kserve-llmisvc-resources ./kserve-llmisvc-resources-${KSERVE_VERSION}.tgz \
  -n kserve --create-namespace --wait --set kserve.createSharedResources=false --set kserve.llmisvc.createGIECRDs=false \
  --set kserve.llmisvc.controller.image=${IMAGE_REGISTRY_URL}/${PROJECT}/nai-llmisvc-controller \
  --set "kserve.llmisvc.controller.imagePullSecrets[0]=${IMAGE_PULL_SECRET}"
kubectl patch deployment llmisvc-controller-manager -n kserve --type='strategic' \
  --patch "{\"spec\": {\"template\": {\"spec\": {\"priorityClassName\": \"$DEP_PRIORITY_CLASS\"}}}}"

# Install OpenTelemetry Operator
helm upgrade --install opentelemetry-operator ./opentelemetry-operator-${OTEL_VERSION}.tgz \
  -n opentelemetry --create-namespace --wait \
  --set manager.image.repository=${IMAGE_REGISTRY_URL}/${PROJECT}/nai-opentelemetry-operator \
  --set manager.collectorImage.repository=${IMAGE_REGISTRY_URL}/${PROJECT}/nai-opentelemetry-collector-contrib \
  --set "imagePullSecrets[0].name=${IMAGE_PULL_SECRET}" \
  --set priorityClassName="$DEP_PRIORITY_CLASS"

# Install KAI Scheduler (new in 2.9) from ghcr.io, as in the 2.9 guide.
# Not in the NAI air-gap bundle, so this step needs access to ghcr.io (chart and images).
helm upgrade --install kai-scheduler oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler \
  --version ${KAI_VERSION} -n kai-scheduler --create-namespace --wait \
  --set global.priorityClassName="$DEP_PRIORITY_CLASS"
echo -n "Waiting for kai-scheduler pods to be ready"
until kubectl wait pod --all --for=condition=Ready --field-selector=status.phase!=Succeeded -n kai-scheduler >/dev/null 2>&1; do echo -n "."; sleep 2; done; echo " Done"

echo "## Updated versions"
helm list -A | grep -E "NAMESPACE|envoy-gateway-system|kserve|opentelemetry|lws|kai-scheduler"
