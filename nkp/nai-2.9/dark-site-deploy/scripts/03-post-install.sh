#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'

source ~/.env

# Make sure nai-core is up
until kubectl wait pod --all --for=condition=Ready --field-selector=status.phase!=Succeeded --namespace=nai-system; do sleep 2; done

# Update paths based on where your cert and key are saved locally
CERT_PATH="$HOME/certs/tmelab/fullchain.pem"
KEY_PATH="$HOME/certs/tmelab/privkey.pem"

# NAI 2.9 provisions no certificate by default. The ingress gateway's HTTPS listener (443)
# references the secret "ingress-certificate", so creating it with that name is enough.
CERT_NAME="ingress-certificate"
GATEWAY="nai-ingress-gateway"
echo "Creating secret $CERT_NAME for certificate"
kubectl create secret tls $CERT_NAME \
  -n nai-system \
  --cert=$CERT_PATH \
  --key=$KEY_PATH \
  --dry-run=client -o yaml | kubectl apply -f -

# If the 443 listener points at a different secret (e.g. one set by an older script), repoint it
LISTENER_INDEX=$(kubectl get gateway $GATEWAY -n nai-system -o json \
  | jq '[.spec.listeners[].port] | index(443)')
if [[ "$LISTENER_INDEX" == "null" ]]; then
  echo "ERROR: no listener on port 443 in gateway $GATEWAY"
  exit 1
fi
CURRENT_CERT=$(kubectl get gateway $GATEWAY -n nai-system \
  -o jsonpath="{.spec.listeners[$LISTENER_INDEX].tls.certificateRefs[0].name}")
if [[ "$CURRENT_CERT" != "$CERT_NAME" ]]; then
  echo "Listener 443 uses '$CURRENT_CERT'; patching it to '$CERT_NAME'"
  kubectl patch gateway $GATEWAY -n nai-system --type='json' \
    -p="[{\"op\": \"replace\", \"path\": \"/spec/listeners/$LISTENER_INDEX/tls/certificateRefs/0/name\", \"value\": \"$CERT_NAME\"}]"
fi

GATEWAY_IP=$(kubectl get svc -n envoy-gateway-system \
  -l "gateway.envoyproxy.io/owning-gateway-name=$GATEWAY,gateway.envoyproxy.io/owning-gateway-namespace=nai-system" \
  -o jsonpath='{.items[0].status.loadBalancer.ingress[0].ip}')
echo "Gateway external IP: ${GATEWAY_IP:-<pending>} (point your NAI FQDN's DNS record here)"

echo "Done. Log in at your FQDN as admin / Nutanix.123, change the password and accept the EULA."
echo "Then add identity providers, roles and licenses (GPU/CPU licenses only on a fresh install)."
