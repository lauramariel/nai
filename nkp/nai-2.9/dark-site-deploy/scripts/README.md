# NAI 2.9 Dark Site Install

There are two workflows available:
- Pushing charts and images to private repo
  - 00-push-charts.sh
  - 00-push-images.sh
- Installing NAI
  - 01-install-dependencies.sh
  - 02-install-nai.sh
  - 03-post-install.sh

If the charts and images are already available, skip to install section

## Requirements

- NKP 2.19 cluster running Kubernetes 1.36 (air-gapped installs are NKP only)
- kubectl v1.33+, Helm CLI v4.0.5, Docker, `envsubst` and `jq`
- A private registry with a project named `nutanix`
- ~150 GB of free disk space on the machine that loads the images
- Block storage of at least 150 GiB (130 GiB for gateway-only installs)

Upgrading from 2.8? Upgrades from 2.8.0 to 2.9.0 must run in planned downtime: user logins are unavailable until the upgrade finishes. GPU and CPU licenses can only be added on a fresh install, not during an upgrade.

## Pushing charts and images to private repo

Ideally done from a VM with at least 200GB of free space.

1. Add contents of sample.env to your .env file and update to match your environment
    ```
    cat sample.env >> .env
    vi .env
    ```

2. Source .env file
    ```
    source .env
    ```

3. Download airgapped bundle and charts from portal
   1. NAI 2.9.0 Airgap Bundle (`nai-v2.9.0.tar`, ~100-120 GiB)
   2. NAI 2.9.0 Helm Charts (`nai-helm-charts-2.9.0.tar`, ~5 MB)

    e.g.
    ```
    wget -O nai-helm-charts-2.9.0.tar "$PORTAL_LINK"
    wget -O nai-v2.9.0.tar "$PORTAL_LINK"
    ```

    Replace `$PORTAL_LINK` with the short-lived URL obtained from the portal.

4. Authenticate to your registry

    ```
    helm registry login -u $REGISTRY_USERNAME -p $REGISTRY_PASSWORD ${IMAGE_REGISTRY_URL%%/*}
    ```

    Note: `${IMAGE_REGISTRY_URL%%/*}` ensures that only the domain is passed.
    e.g. registry.example.com/bootcamps becomes registry.example.com

5. Untar the helm chart directory

    ```
    mkdir nai-helm-charts-2.9.0 && tar -xvf nai-helm-charts-2.9.0.tar -C nai-helm-charts-2.9.0
    ```

    It should contain:
    ```
    gateway-crds-helm-v1.10.0.tgz
    gateway-helm-v1.10.0.tgz
    kserve-crd-v0.19.0.tgz
    kserve-llmisvc-crd-v0.19.0.tgz
    kserve-llmisvc-resources-v0.19.0.tgz
    kserve-resources-v0.19.0.tgz
    lws-0.10.0.tgz
    nai-core-2.9.0.tgz
    nai-operators-2.9.0.tgz
    opentelemetry-operator-0.114.1.tgz
    ```

6. (Optional) Put chart names in charts.txt. `00-push-charts.sh` generates it from the chart directory if it's missing. Edit it to push only some charts. It is gitignored.

    ```
    ls nai-helm-charts-2.9.0 | grep '\.tgz$' > charts.txt
    ```

7. Push charts to registry. If you extracted the charts somewhere else, set `CHART_DIR` to that path.

    ```
    bash 00-push-charts.sh
    # or
    CHART_DIR=/path/to/nai-helm-charts-2.9.0 bash 00-push-charts.sh
    ```

8. Authenticate to registry using docker for images

    ```
    echo "$REGISTRY_PASSWORD" | docker login ${IMAGE_REGISTRY_URL%%/*} -u $REGISTRY_USERNAME  --password-stdin
    ```

9. Push images to registry with `00-push-images.sh`. It takes 30-60 minutes.

    ```
    bash 00-push-images.sh ${IMAGE_REGISTRY_URL} nutanix nai-v2.9.0.tar
    ```

10. Verifying if images are in registry
    ```
    bash 00-push-images.sh --verify ${IMAGE_REGISTRY_URL} nutanix nai-v2.9.0.tar
    ```

### KAI Scheduler (pulled from ghcr.io)

NAI 2.9 uses NVIDIA KAI Scheduler v0.17.0 for GPU endpoints and fine-tuning jobs, including gang scheduling of multi-node endpoints. It isn't in the NAI air-gap bundles, so `01-install-dependencies.sh` installs it straight from `oci://ghcr.io/kai-scheduler/kai-scheduler/kai-scheduler`, as the 2.9 guide does for connected installs. The cluster needs access to ghcr.io for this step.

If KAI isn't installed when you run `02-install-nai.sh`, the script sets `scheduler.kai.name` to empty, so GPU workloads use the default scheduler without gang scheduling.

# Installing NAI

## Before you start: NKP platform applications

Enable these from the NKP platform applications catalog on the workload cluster first:

1. **Prometheus Monitoring.** It isn't in the NAI bundles. Use these minimal settings:
    ```
    alertmanager:
      enabled: false
    grafana:
      enabled: false
    prometheus:
      enabled: false
    kubeStateMetrics:
      enabled: false
    kubernetesServiceMonitors:
      enabled: false
    prometheus-node-exporter.kubeRBACProxy:
      kubeRBACProxy:
        enabled: true
    ```

2. **NVIDIA GPU Operator**, in device plugin mode:
    ```
    gpuResourcesEnabledOverride: false
    resources:
      gpus:
        enabled: false
      computeDomains:
        enabled: false
    webhook:
      enabled: false

    devicePlugin:
      enabled: true
    ```
    If the GPU nodes have no precompiled NVIDIA drivers, also add:
    ```
    driver:
      enabled: true
    ```

3. **CloudNativePG Operator**

4. **cert-manager**. You only need this to issue the certificate with cert-manager (self-signed or your own issuer).

`01-install-dependencies.sh` warns if any of these look missing.

## Install

1. If not already done, add contents of sample.env to your .env file and update to match your environment
    ```
    cat sample.env >> .env
    vi .env
    ```

    Optional settings (in `.env` or on the command line):

    | Variable | Default | Used by | Purpose |
    |---|---|---|---|
    | `DEP_PRIORITY_CLASS` | `dkp-high-priority` | 01 | PriorityClass for the NAI dependencies |
    | `NAI_PROFILE` | empty (Default) | 02 | `c1k_k200` (1,000 concurrent requests, 200 API keys) or `c5k_k1k` (5,000 / 1,000). Applied to both charts |
    | `CHART_DIR` | `./nai-helm-charts-2.9.0` | 00-push-charts | Where the chart bundle was extracted |

2. Install dependencies: LeaderWorkerSet, Envoy Gateway v1.10.0, KServe v0.19.0, OpenTelemetry Operator and KAI Scheduler v0.17.0 (from ghcr.io)

    ```
    bash 01-install-dependencies.sh
    ```

3. Install NAI Operators and Core

    ```
    bash 02-install-nai.sh
    # or, with a profile
    NAI_PROFILE=c1k_k200 bash 02-install-nai.sh
    ```

    The nai-core install takes 10-15 minutes. See the comments at the end of `02-install-nai.sh` for optional flags, such as a self-signed certificate, gateway-only mode or replica counts.

4. Post install activities (install cert)

    Update `CERT_PATH` and `KEY_PATH` in `03-post-install.sh`, then run:

    ```
    bash 03-post-install.sh
    ```

    This creates the TLS secret `ingress-certificate` in `nai-system`, which the gateway's HTTPS listener (443) uses by default. It then prints the gateway's external IP. To rotate the certificate later, run the script again with the new files. If you installed with `gateway.certManager.selfSigned=true`, skip this step.

5. Point your NAI FQDN at the gateway IP. Log in as `admin` / `Nutanix.123`, change the password and accept the EULA.

## After upgrading from 2.8

- Hibernate and resume GPU endpoints that were running before the upgrade, so they move to KAI Scheduler.
- If endpoints go from Pending to Failed with "Unable to pull runtime image with provided credentials", hibernate and resume them.
