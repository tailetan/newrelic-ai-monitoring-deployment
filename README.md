# New Relic AI Monitoring Demo – Deployment (Windows + minikube)

Kubernetes manifests, Helm values and scripts to deploy the
[application repository](https://github.com/tailetan/newrelic-ai-monitoring-application)
and monitor it with **New Relic (Free account): APM, Distributed Tracing, Logs, Kubernetes and AI Monitoring**.

Everything runs on **Windows 11** – no Docker Desktop and no WSL needed.
Kubernetes runs in a small Hyper-V VM managed by **minikube**, which replaces K3s from the original guide.

## Architecture

```
                         ┌──────────────── minikube (Hyper-V VM) ─────────────────────────────┐
 Browser ──port-forward──▶ frontend (React + Node.js)  ──▶ backend-api (.NET 8) ──▶ PostgreSQL │
 http://localhost:5000   │        │                                           (ns: database)   │
                         │        └──▶ ai-chatbot (Python/Flask) ──▶ Ollama (qwen2.5:0.5b)     │
                         │                                                                     │
                         │ newrelic-bundle (ns: newrelic): infrastructure, kube-state-metrics, │
                         │ kube-events, logging (fluent-bit), metadata-injection, k8s-agents-  │
                         │ operator                                                            │
                         └─────────────────────────────────────────────────────────────────────┘
                                      │ APM agents (.NET, Node.js, Python) + K8s integration
                                      ▼
                                 New Relic One
```

| Service | Image (built in minikube) | Port | New Relic agent |
|---|---|---|---|
| frontend | `newrelic-demo/react-crud-app:<tag>` | 80 → 5000 | Node.js agent (`require('newrelic')`) |
| backend-api | `newrelic-demo/dotnet:<tag>` | 80 → 9080 (NodePort 31080) | .NET profiler (`CORECLR_*`) |
| ai-chatbot-service | `newrelic-demo/python:<tag>` | 80 → 5000 | Python agent + **AI Monitoring** |
| ollama | `ollama/ollama:0.5.7` | 11434 | – (LLM server, OpenAI-compatible) |
| postgresql | `bitnamilegacy/postgresql` (Helm) | 5432 | via K8s integration |

`<tag>` = `withoutnewrelic` (Setup Infrastructure) or `withnewrelic` (New Relic AI Monitoring).

## Repository layout

```
├── app/                    # manifests WITHOUT New Relic (Setup_Infrastructure guide)
├── app-with-newrelic/      # manifests WITH New Relic env vars / config (AI Monitoring guide)
├── newrelic/
│   ├── values.yaml.sample  # nri-bundle Helm values (copied to values.yaml, git-ignored)
│   ├── newrelic-config.yaml# ConfigMaps: newrelic.ini (Python, AI monitoring) + newrelic.config (.NET)
│   └── instrumentation.yaml# k8s-agents-operator auto-instrumentation (python/dotnet/nodejs)
├── ollama/ollama.yaml      # free local LLM used by the AI chatbot
├── postgresql/             # Bitnami Helm values + init-db.sql (users table + sample data)
├── secrets/secrets.yaml.sample
├── appsettings.test.json   # backend connection string -> secret "appsettings-backend"
└── scripts/                # PowerShell automation (Windows)
```

## Prerequisites

* Windows 10/11 **Pro/Enterprise** (Hyper-V), 16 GB RAM or more (the VM uses 6 GB), ~40 GB free disk space
* A free [New Relic account](https://newrelic.com/signup) and its **INGEST - LICENSE** key
  (profile menu → *API keys*)
* Both repositories cloned next to each other:

```powershell
git clone https://github.com/tailetan/newrelic-ai-monitoring-application.git
git clone https://github.com/tailetan/newrelic-ai-monitoring-deployment.git
```

## Step-by-step

### 0. One-time: enable Hyper-V (Administrator PowerShell, then reboot)

```powershell
.\scripts\00-enable-hyperv.ps1
Restart-Computer
```

This enables Hyper-V and adds your user to *Hyper-V Administrators*, so the remaining steps work from a normal terminal.

**Company-managed laptops:** `minikube start` may fail with `create host timed out` because the VM never gets an IP.
In that case the firewall policy is blocking DHCP on Hyper-V's *Default Switch* (`AllowLocalFirewallRules = False` on the Public profile).
The fix is an external switch bridged to your Wi-Fi/Ethernet, created from an Administrator PowerShell.
`01-setup-minikube.ps1` uses it automatically:

```powershell
.\scripts\00b-create-external-switch.ps1      # creates switch "minikube-external"
minikube delete                               # remove the half-created VM, then run step 1 again
```

### 1. Set up infrastructure – Kubernetes cluster (minikube)

```powershell
cd newrelic-ai-monitoring-deployment
.\scripts\01-setup-minikube.ps1          # installs kubectl/helm/minikube, starts the cluster
kubectl get nodes
```

### 2. Deploy PostgreSQL (Bitnami Helm chart)

```powershell
.\scripts\02-deploy-postgresql.ps1       # namespace "database", init-db.sql, connection test
```

### 3. Build the application images

```powershell
cd ..\newrelic-ai-monitoring-application
.\build-images.ps1 all                   # withoutnewrelic + withnewrelic images, built inside minikube
cd ..\newrelic-ai-monitoring-deployment
```

### 4a. Deploy WITHOUT New Relic (Setup Infrastructure guide)

```powershell
.\scripts\03-deploy-apps.ps1 without-newrelic
kubectl port-forward svc/frontend 5000:80          # open http://localhost:5000
```

### 4b. Deploy WITH New Relic AI Monitoring (New Relic guide)

```powershell
$env:NEW_RELIC_LICENSE_KEY = '<your INGEST - LICENSE key>'
.\scripts\03-deploy-apps.ps1 with-newrelic
```

The script performs the same steps as the guide:

1. `helm upgrade --install newrelic-bundle newrelic/nri-bundle -n newrelic` (with `newrelic/values.yaml`)
2. `kubectl apply -f newrelic/newrelic-config.yaml` and `newrelic/instrumentation.yaml`
3. creates the secrets `newrelic-license-key`, `ai-secrets` and `appsettings-backend`. Key values come from
   environment variables and are never written to git.
4. `kubectl apply -f ollama/` and `kubectl apply -f app-with-newrelic/`, then waits for all rollouts

### 5. Generate traffic and verify

```powershell
.\scripts\04-generate-traffic.ps1 -Rounds 20 -IncludeErrors
kubectl get pods --all-namespaces
```

Then in New Relic (wait 2–5 minutes for data):

| New Relic menu | What you should see |
|---|---|
| **APM & Services** | `frontend`, `backend-api`, `ai-chatbot` with throughput, response time, errors |
| **AI Monitoring** | `ai-chatbot` LLM requests: model `qwen2.5:0.5b`, prompts and responses, tokens, latency |
| **Distributed tracing** | `frontend → backend-api → PostgreSQL` and `frontend → ai-chatbot → Ollama` traces |
| **Kubernetes** | cluster `minikube-newrelic-demo`: nodes, pods, containers, events |
| **Logs** | container logs (fluent-bit) and APM logs in context |
| **Errors Inbox** | simulated exceptions from `backend-api` |
| **Query your data** | NRQL, e.g. `FROM LlmChatCompletionSummary SELECT count(*), average(duration) FACET request.model SINCE 1 hour ago` |

### Cleanup

```powershell
.\scripts\99-cleanup.ps1                 # remove workloads + Helm releases
.\scripts\99-cleanup.ps1 -DeleteCluster  # also delete the minikube VM
minikube stop                            # or just stop the VM to save resources
```

## Differences from the original K3s guide

| Original (Linux) | This repo (Windows) | Why |
|---|---|---|
| K3s via `setup-k3s.sh` | minikube + Hyper-V via `01-setup-minikube.ps1` | runs on Windows without WSL/Docker |
| `docker build` + `docker push` to Docker Hub | `minikube image build` (images live in the cluster) | no Docker Desktop / registry needed |
| OpenAI `gpt-4` (paid key) | Ollama `qwen2.5:0.5b` through the same OpenAI client | free; New Relic AI Monitoring still instruments the OpenAI client |
| `bitnami/postgresql` image | `bitnamilegacy/postgresql` | Bitnami stopped publishing free versioned images in 2025 |
| secrets in `secrets.yaml` | secrets created from env vars by the script | no keys on disk / in git |

## Troubleshooting

* **`minikube start` fails with a Hyper-V permission error.** Sign out and back in (or reboot) after running `00-enable-hyperv.ps1`, so your new group membership applies.
* **The `ai-chatbot` answer is slow the first time.** Ollama loads the model on the first request, which takes about 10–30 s on CPU.
* **No data in New Relic.** Check the license key (`kubectl get secret newrelic-license-key -o yaml`) and the agent logs:
  `kubectl logs deploy/ai-chatbot`, `kubectl logs deploy/backend-api`.
* **Pods are `Pending`.** The VM is too small. Run `minikube delete`, then `.\scripts\01-setup-minikube.ps1 -Memory 8192`.
* **`Unable to allocate ... MB of RAM`.** Not enough free host memory, often because WSL is using it. Close apps or run `wsl --shutdown`, or use a smaller VM with `-Memory`.
* **`create host timed out`.** The VM got no IP. See *Company-managed laptops* in step 0.
* **Ollama pod not Ready.** The model download from registry.ollama.ai failed. The container retries automatically. Check with `kubectl logs deploy/ollama`.
