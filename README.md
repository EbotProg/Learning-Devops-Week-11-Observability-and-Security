# Week 11: Observability & Security (DevSecOps)

> **Goal:** know when something's broken before a user tells you, and stop shipping vulnerable containers.
>
> **Milestone:**
> - Prometheus + Grafana on EKS with **one dashboard** (request rate, error rate, p95 latency, pod CPU/memory).
> - **At least two alerts** to Discord.
> - A **Trivy scan in CI that fails the build** on HIGH/CRITICAL.
> - A **one-page runbook**.
>
> **Deliverables in this repo:**
>
> | Deliverable | Where |
> |---|---|
> | Grafana dashboard export | [`monitoring/dashboards/`](monitoring/dashboards/) |
> | Alert-firing demo | [section 5](#5-alerts--discord) + 🎥 `recordings/W11-alert-demo.mp4` |
> | CI pipeline with a security gate | [`repo-files/.github/workflows/deploy.yml`](repo-files/.github/workflows/deploy.yml) + [section 2](#2-the-security-gate-trivy-in-ci) |
> | Runbook | [`docs/RUNBOOK-p95-latency.md`](docs/RUNBOOK-p95-latency.md) |
> | Extra: IAM least-privilege audit | [`docs/IAM-AUDIT.md`](docs/IAM-AUDIT.md) |
> | Extra: NetworkPolicies | [`monitoring/networkpolicies.yaml`](monitoring/networkpolicies.yaml) (written, not applied: time) |

**Results in one line each:**
- The gate **blocked 62+ HIGH/CRITICAL vulnerabilities**: frontend **15 → 0**, backend **47 + OS findings → 0**, plus 2 documented exceptions.
- **Both alerts fired and resolved in Discord** end to end.
- The dashboard shows the **four golden signals**.

---

## 1. How the pieces fit

```
  GitHub Actions (Week 3 app repo)                  EKS cluster
  ───────────────────────────────                   ───────────
  lint → build (not pushed) → TRIVY GATE ──pass──► push to ECR (tag = commit SHA)
                                │                          │ tag set in Git (values-prod.yaml)
                              fail                         ▼
                                ▼                    ArgoCD deploys ─► backend pods
                        nothing leaves the runner                      │  GET /metrics (express-prom-bundle)
                                                                       ▼
                                   ServiceMonitor ─► Prometheus ─► PrometheusRule (3 alerts)
                                                        │                 │ firing
                                                        ▼                 ▼
                                                     Grafana         Alertmanager ─► Discord
                                                   (dashboard)       (route team=crud)
```

---

## 2. The security gate (Trivy in CI)

### 2.1 Pipeline design
[`repo-files/.github/workflows/deploy.yml`](repo-files/.github/workflows/deploy.yml). It runs in the Week 3 app repo, which is where the app code lives; this repo keeps the copy.

```
lint-test (×2) ─► build-scan-push (×2: frontend, backend)
                    1. build → load into the runner (NOT pushed)
                    2. Trivy: HIGH,CRITICAL, ignore-unfixed, exit-code 1   ← THE GATE
                    3. push to ECR, only if 2 passed (and PUSH_ENABLED=true)
               ─► notify (Discord summary incl. gate result)
```

| Setting | Why |
|---|---|
| Build with `load: true`, push in a **separate later step** | Before this, `push: true` meant a vulnerable image was in ECR **before** anyone scanned it |
| `exit-code: 1` | Findings make the step fail → the job fails → push is skipped. That's what makes it a *gate*, not a report |
| `ignore-unfixed: true` | A CVE with no fixed version can't be fixed by upgrading; failing on it would block every build with nothing to do |
| `.trivyignore` with reasons and a review date | Accepted risks are **explicit and reviewable**, not silent |
| `aquasecurity/trivy-action@57a97c7e…` (**commit SHA**, not `@v0.35.0`) | In **March 2026 the Trivy action itself was compromised**: attackers force-pushed 76 of 77 version tags to malicious code that stole CI secrets. A tag can be moved; a commit SHA can't. The SHA was checked against the real v0.35.0 tag with `git ls-remote` |
| Trivy binary pinned to `v0.69.3` | A version Aqua lists as safe (0.69.4–0.69.6 were malicious) |

**The lesson for the presentation:** *the security scanner itself became the attack. The gate protects us from vulnerable images, and SHA pinning protects the gate.*

### 2.2 Run 1: the gate blocked both images
![jobs](screenshots/01-gate-run-jobs-frontend-trivy-start.png)

| Image | Findings | Worst |
|---|---|---|
| Frontend | **15 (10 HIGH, 5 CRITICAL)** | `next` 16.3.0: **unauthenticated remote code execution** (CVE-2026-75604), RCE in the Image Optimization API |
| Backend | **47 (44 HIGH, 3 CRITICAL)** + OS | `zlib` (Alpine 3.20): buffer overflow; many parse-server dependencies |

![frontend total](screenshots/03-frontend-total-15-high10-critical5.png)
![next rce](screenshots/04-frontend-next-critical-rce.png)
![exit 1](screenshots/05-frontend-exit-code-1-push-skipped.png)
*`exit code 1` → the push steps were **skipped**. Nothing vulnerable left the runner.*

![backend total](screenshots/06-backend-total-47-high44-critical3.png)

### 2.3 Fixing the findings (what each fix teaches)

| Fix | Where | Effect |
|---|---|---|
| `next@16` (≥ 16.4.1), `sharp` update | frontend `package.json` | All 5 CRITICAL gone |
| **Remove npm from the runtime image** (`rm -rf /usr/local/lib/node_modules/npm …`), placed **before** `USER node` | both [Dockerfiles](app-changes/) | The remaining HIGHs were in the **npm tool bundled with the Node image** (`undici`, `brace-expansion`), not the app. The app starts with `node`, so npm isn't needed at runtime |
| Base `node:jod-alpine3.20` → `node:jod-alpine` | backend Dockerfile | Alpine 3.20 isn't patched any more; the newest Alpine fixed `zlib` and all OS findings |
| **Use the lock file in the image** (`npm ci` + `npm prune --omit=dev`, copy `node_modules`) | backend Dockerfile | The old release stage copied only `package.json` and ran `npm install`, so the image **ignored the fixed versions** and wasn't reproducible |
| `CMD ["node","dist/index.js"]` instead of `npm start` | backend Dockerfile | Lets npm be removed; the app also receives shutdown signals directly |
| `overrides`: `@fastify/busboy` 3.2.1, `follow-redirects` 1.16.2 | backend [`package.json`](app-changes/backend/package-json-overrides.md) | Patched versions of parse-server's own dependencies |
| **Accepted risk:** `@graphql-tools/utils` (2 CVEs) | [`.trivyignore`](repo-files/.trivyignore) | Fix needs a major version parse-server doesn't support. **Not exploitable**: the server never mounts GraphQL. Review 2027-01-31 |

![run2](screenshots/07-run2-frontend-scan-passed-push-skipped.png)
![run2 backend](screenshots/08-run2-backend-total-7-busboy.png)
*Run 2: frontend clean; backend 7 left (the parse-server dependencies above). The gate kept blocking: **it was never switched off.***

### 2.4 Final run: green, images pushed
![green](screenshots/W11-09-pipeline-v2-all-green-run15.png)
![ecr](screenshots/W11-11-ecr-backend-image-commit-sha.png)
*Run #15 (commit `a8efed0`): all jobs green; images pushed to ECR, tagged with the commit SHA. These exact images ran on EKS in Weeks 9–11.*

### 2.5 The IAM fix that came with it
Pushing to ECR needed a GitHub OIDC role. The Week 8 role trusted **any branch** (wildcard `sub`). The new role trusts **one repo + one branch** and can only push to **2 ECR repositories**. Details are in the [IAM audit](docs/IAM-AUDIT.md).
![trust](screenshots/W11-10a-oidc-role-trust-policy-repo-branch-only.png)

---

## 3. Monitoring stack (kube-prometheus-stack)

```bash
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack -n monitoring --create-namespace \
  -f monitoring/monitoring-values.yaml -f monitoring/monitoring-secrets.yaml   # secrets file is git-ignored
```

Seven pods: Prometheus, Alertmanager, Grafana (+2 sidecars), Prometheus Operator, kube-state-metrics, node-exporter (one per node).

| Setting in [`monitoring-values.yaml`](monitoring/monitoring-values.yaml) | Why |
|---|---|
| `serviceMonitorSelectorNilUsesHelmValues: false` (and rules/pods) | Without it, Prometheus ignores ServiceMonitors and rules that don't carry the Helm release label (the #1 beginner trap) |
| `kubeEtcd/kubeScheduler/kubeControllerManager: enabled: false` | EKS's control plane is managed by AWS and can't be scraped; avoids permanent false alerts |
| Discord webhook only in a **git-ignored** secrets file | No secrets in Git |

### 3.1 Making the app measurable
The backend didn't publish request metrics. I added **`express-prom-bundle`** ([`app-changes/backend/index.ts`](app-changes/backend/index.ts)), which creates the histogram `http_request_duration_seconds{method,status_code}` and serves `/metrics`.

| Choice | Why |
|---|---|
| `includePath: false` | Parse URLs contain object IDs. A path label would create a new time series per object (**cardinality** explosion) |
| Buckets 50 ms … 5 s | Needed for p95 |
| `/metrics` is not public | The Ingress only routes `/parse*` to the backend. Prometheus reaches `/metrics` inside the cluster |

**Turned on with Git:** `metrics.enabled: true` → ArgoCD created the **ServiceMonitor** (GitOps from Week 10).
![sm](screenshots/W11-12a-argocd-servicemonitor-created-via-git.png)
![targets](screenshots/W11-12-prometheus-targets-backend-2of2-up.png)
*Both backend pods scraped: **2/2 UP**, about 7 ms per scrape.*

---

## 4. The dashboard: four golden signals

| Panel | Golden signal | PromQL |
|---|---|---|
| Request rate | Traffic | `sum(rate(http_request_duration_seconds_count{namespace="crud",job="backend"}[5m]))` |
| Error rate % | Errors | `100 * sum(rate(…{status_code=~"5.."}[5m])) / sum(rate(…[5m]))` |
| p95 latency | Latency | `histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket{…}[5m])))` |
| Pod CPU | Saturation | `sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="crud",container!=""}[5m]))` |
| Pod memory | Saturation | `sum by (pod) (container_memory_working_set_bytes{namespace="crud",container!=""})` |

![dashboard](screenshots/W11-14-grafana-golden-signals-dashboard.png)
*Under load: ~330 req/s, CPU up to ~0.1 core per pod, memory ~50–90 MiB per pod.*

Two things worth explaining:
- **Error rate "No data"** = there were **zero** 5xx responses, so there was nothing to divide. Correct, not broken.
- **p95 flat at exactly 47.5 ms:** every request took < 50 ms, so all of them were in the first bucket. Prometheus estimates within a bucket: 0.95 × 50 ms = 47.5 ms. It means "under 50 ms", the limit of the bucket resolution. To measure finer, add 5/10/25 ms buckets.

**Export:** [`crud-golden-signals.grafana-export.json`](monitoring/dashboards/crud-golden-signals.grafana-export.json) (exported from Grafana 13.3.2, "dashboard as code" v2 format) and [`crud-golden-signals.json`](monitoring/dashboards/crud-golden-signals.json) (classic format, importable into any Grafana).

---

## 5. Alerts → Discord

[`monitoring/crud-alerts.yaml`](monitoring/crud-alerts.yaml) (a `PrometheusRule`; the Operator loads it into Prometheus):

| Alert | Condition | for | Severity |
|---|---|---|---|
| `CrudHighErrorRate` | 5xx > **5%** of backend requests | 2 m | critical |
| `CrudPodRestarting` | > 2 restarts in 10 min (any pod in `crud`) | 1 m | warning |
| `CrudHighP95Latency` | p95 > **1 s** | 5 m | warning → **[runbook](docs/RUNBOOK-p95-latency.md)** |

Alertmanager routes **only `team="crud"`** alerts to Discord. The ~100 built-in rules go to a "null" receiver, so the channel only shows our alerts. `group_wait 30s`, `group_interval 5m`, `send_resolved: true`.

![rules](screenshots/W11-13-prometheus-crud-rules-inactive.png)

### Demo A: pod restarts (🎥 recorded)
```bash
kubectl run crashme -n crud --image=busybox:1.36 --restart=Always -- sh -c "sleep 20; exit 1"
```
- Error → CrashLoopBackOff, with the waits growing each time (13 s, 30 s, 51 s, 77 s…).
- **FIRING at 04:46**, then the pod was deleted at ~04:51, then **RESOLVED at 04:56** (Alertmanager's 5-min group interval).

![rule](screenshots/W11-15-rule-crudpodrestarting-detail.png)
![firing](screenshots/W11-16-discord-firing-crudpodrestarting.png)
![resolved](screenshots/W11-17-discord-resolved-crudpodrestarting.png)

### Demo B: error rate (switched on through Git)
- `enableFailRoute: true` in Git → ArgoCD → the backend gets `/debug/fail` (always 500).
- In-cluster load against it → error rate ≈ **99%** (the other ~1% are health-probe 200s).

![errorrate](screenshots/W11-18-grafana-error-rate-99pct.png)
![firing b](screenshots/W11-19-discord-firing-crudhigherrorrate.png)
![resolved b](screenshots/W11-19b-discord-resolved-crudhigherrorrate.png)

*The error-rate alert carries fewer labels than the restart alert: `sum()` makes it a **service-level** alert (one number for the whole backend); the restart alert is **per pod**. Afterwards `enableFailRoute` went back to `false` via Git.*

---

## 6. Problems I hit

| Problem | Cause | Fix |
|---|---|---|
| Pipeline failed at lint in the Week 11 repo | This repo has no app code; the workflow belongs in the app repo | Run it in the Week 3 repo; keep a copy in `repo-files/` (doesn't run here) |
| `rm: Permission denied` in the frontend Dockerfile | The `rm` came **after** `USER node` | Moved above `USER node` (needs root) |
| Backend image ignored the fixes | The release stage used `package.json` + `npm install` (no lock file) | `npm ci` + `npm prune` in the build stage, copy `node_modules` |
| `npm error Exit handler never called!` | npm crashed during a slow second download | Install once (build stage) with a cache mount |
| Local Trivy timed out | Every `--rm` run re-downloaded the 137 MB database | `-v trivy-cache:/root/.cache --timeout 15m --scanners vuln` |
| TypeScript: `'Middleware' is not assignable to 'PathParams'` | express-prom-bundle's types vs newer Express types | Type-only cast `as unknown as express.RequestHandler` |
| Webhook setup in CloudShell went wrong 3 times | Commands pasted into the file, a placeholder mix-up, a bad paste | Recreated from the example; check secret input (length/prefix) before writing. The URL was exposed in chat, so it's due for rotation |
| p95 looked "stuck" at 47.5 ms | Histogram bucket resolution | Explained in section 4; next: smaller buckets |
| Error-rate threshold line not visible | Grafana auto-zoomed the Y axis to 98.95–99.15% | Next: panel min 0 / max 100 |

---

## 7. Honest gaps and next steps
- **NetworkPolicies** are written ([`monitoring/networkpolicies.yaml`](monitoring/networkpolicies.yaml): default-deny + allow ALB subnets, frontend and monitoring), and network policy enforcement was enabled on the VPC CNI, but they **weren't applied and tested** before cleanup.
- **Runbook** not yet tested with a real slow-latency incident (the latency alert never fired).
- **Image signing / SBOM** (cosign, `trivy sbom`), and **SARIF upload** to GitHub's Security tab.
- **Dashboard as code via ConfigMap** (Grafana sidecar) managed by ArgoCD, so the dashboard comes back automatically on a new cluster.
- **Open IAM findings** (root user, master-key IPs, webhook rotation): see the [audit](docs/IAM-AUDIT.md).
