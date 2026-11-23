# Week 11 Notes: Observability & Security (DevSecOps)

> **Goal:** know when something's broken **before a user tells you**, and stop shipping vulnerable containers.
>
> **Milestone:**
>
> - Deploy **Prometheus + Grafana** to the EKS cluster, and build **one dashboard** showing request rate, error rate, **p95 latency** and pod CPU/memory.
> - Configure **at least two alerts** (e.g. error rate > 5%, repeated pod restarts) that notify **Discord** (or Slack/email).
> - Add a **Trivy** scan to the Week 7 CI pipeline that **fails the build** on HIGH/CRITICAL vulnerabilities.
> - Write a **one-page incident runbook**: "p95 latency alert fires → check these things, in this order."
>
> **Deliverables:** a Grafana dashboard export, an alert-firing demo, a CI pipeline with a security gate, and the runbook.
>
> These notes replace the kube-prometheus-stack chart docs and the Trivy docs. Every new word is explained where it first appears, and **all are in the glossary (Part 12)**.

---

## Contents

0. [Words you need first](#part-0-words-you-need-first)
1. [Observability basics](#part-1-observability-basics)
2. [Prometheus and PromQL](#part-2-prometheus-and-promql)
3. [kube-prometheus-stack: install it](#part-3-kube-prometheus-stack)
4. [Make the app report its own metrics](#part-4-make-the-app-report-its-own-metrics)
5. [The Grafana dashboard](#part-5-the-grafana-dashboard)
6. [Alerts → Discord](#part-6-alerts--discord)
7. [Trivy: the CI security gate](#part-7-trivy-the-ci-security-gate)
8. [NetworkPolicies](#part-8-networkpolicies)
9. [IAM least-privilege audit](#part-9-iam-least-privilege-audit)
10. [The incident runbook](#part-10-the-incident-runbook)
11. [The milestone, step by step](#part-11-the-milestone-step-by-step)
12. [Cheat sheet, errors, glossary](#part-12-cheat-sheet-errors-glossary)

---

# PART 0: Words you need first

| Word                        | Plain meaning                                                                                                                           | Used for this week                      |
| --------------------------- | --------------------------------------------------------------------------------------------------------------------------------------- | --------------------------------------- |
| **Observability**           | Being able to tell **what's going on inside** a system from the data it gives out (numbers, logs), without logging in and poking around | The goal of the week                    |
| **Metric**                  | A number measured over time (requests per second, CPU %)                                                                                | Everything on the dashboard             |
| **Prometheus**              | Free, open-source software that **collects and stores metrics** and evaluates alert rules                                               | The metrics database                    |
| **Grafana**                 | Free, open-source software that **draws dashboards** (graphs) from data sources like Prometheus                                         | The dashboard                           |
| **Alertmanager**            | Prometheus's companion that **sends** alert notifications (Discord, Slack, email) and avoids spamming                                   | Notifications                           |
| **kube-prometheus-stack**   | A Helm chart that installs Prometheus, Grafana, Alertmanager and the Kubernetes metric collectors together, preconfigured               | One-command install                     |
| **The four golden signals** | Google's four key health numbers for any service: **latency, traffic, errors, saturation**                                              | What the dashboard shows                |
| **p95 latency**             | "95% of requests were faster than this"                                                                                                 | One of the panels and the runbook alert |
| **DevSecOps**               | Building security checks **into** the DevOps pipeline, instead of checking at the end                                                   | The Trivy gate                          |
| **Trivy**                   | A free scanner that lists known security holes in container images                                                                      | The CI gate                             |
| **Vulnerability (CVE)**     | A publicly known security flaw in some software, with an ID like `CVE-2026-12345`                                                       | What Trivy finds                        |
| **Security gate**           | A pipeline step that **stops** the pipeline when a security check fails                                                                 | The deliverable                         |
| **NetworkPolicy**           | Kubernetes firewall rules between pods                                                                                                  | Learn topic                             |
| **Least privilege**         | Give every user/program **only** the permissions it actually needs                                                                      | IAM audit                               |
| **Runbook**                 | A written step-by-step guide for handling a specific problem, so anyone can follow it under stress                                      | Deliverable                             |

---

# PART 1: Observability basics

## 1.1 Monitoring vs observability

- **Monitoring** = watching numbers you decided in advance ("is CPU above 80%?"). It answers **known questions**.
- **Observability** = having enough data to answer **new questions** you didn't plan for ("why are only checkout requests slow, and only since 14:00?").

In practice the words get mixed; the tools are the same.

## 1.2 The three types of data ("three pillars")

| Pillar      | What it is                                                              | Example                                        | Tool this week                                                  |
| ----------- | ----------------------------------------------------------------------- | ---------------------------------------------- | --------------------------------------------------------------- |
| **Metrics** | Numbers over time, cheap to store                                       | requests/sec = 42                              | **Prometheus**                                                  |
| **Logs**    | Text lines an app writes about events                                   | `ERROR cannot connect to Mongo`                | `kubectl logs` (a dedicated system like **Loki** comes later)   |
| **Traces**  | The path of **one request** through many services, with timing per step | frontend 20 ms → backend 180 ms → Mongo 150 ms | Not this week (tools: **OpenTelemetry**, **Jaeger**, **Tempo**) |

Metrics tell you **that** something is wrong, logs tell you **what** happened, and traces tell you **where** the time went.

## 1.3 The four golden signals

From Google's **SRE** book (**Site Reliability Engineering**: Google's approach to running reliable systems, now an industry job title). If you can only watch four things about a service, watch these:

| Signal         | Question                   | Our dashboard panel                          |
| -------------- | -------------------------- | -------------------------------------------- |
| **Latency**    | How long do requests take? | **p95 latency**                              |
| **Traffic**    | How much demand is there?  | **Request rate** (requests per second)       |
| **Errors**     | How many requests fail?    | **Error rate** (% of requests returning 5xx) |
| **Saturation** | How "full" is the service? | **Pod CPU and memory**                       |

The milestone's dashboard **is** the four golden signals, so say that in your presentation.

**HTTP status codes, quickly.**

- `2xx` = success; `3xx` = redirect.
- `4xx` = the **client's** fault (e.g. 404 Not Found, 401 not logged in).
- `5xx` = the **server's** fault (e.g. 500 Internal Server Error, 503 Unavailable).

**Error rate usually counts only 5xx**, because a user typing a wrong URL (404) isn't your service failing.

## 1.4 Percentiles (why "p95", not "average")

**Analogy.** 100 people queue at a bank. 94 are served in 1 minute, and 6 wait 30 minutes.

- The **average** is about 2.7 minutes. It sounds fine and hides the 6 angry customers.
- **p50** (the **median**: the middle person) is 1 minute.
- **p95** = the time that **95%** of people were faster than: here, about **30 minutes**. It reveals the bad experience.

**pXX** = "XX% of requests were at least this fast". p95 and p99 show what your **slowest users** experience, which an average hides. That's why alerts and dashboards use p95.

## 1.5 SLI, SLO, SLA (vocabulary for the presentation)

- **SLI** (Service Level **Indicator**): a measured number, e.g. "p95 latency" or "% of successful requests".
- **SLO** (Service Level **Objective**): your **internal target** for it, e.g. "p95 < 500 ms" or "99.9% successful". Alerts are usually set near SLOs.
- **SLA** (Service Level **Agreement**): a **promise to customers**, with penalties (refunds) if broken. You met 99.9% vs 99.99% in the scenario.

---

# PART 2: Prometheus and PromQL

## 2.1 How Prometheus gets data: scraping

Most monitoring tools wait for apps to _send_ data. Prometheus does the opposite: it **pulls**.

1. Each app exposes a web page, usually **`/metrics`**, listing its current numbers in a simple text format.
2. Every 15–30 seconds, Prometheus **scrapes** (downloads and records) that page from every **target** (every pod it knows about).
3. It stores each number with a timestamp in its **TSDB** (**time-series database**: a database specialised in "value at time T").

A `/metrics` page looks like this:

```
# TYPE http_request_duration_seconds histogram
http_request_duration_seconds_count{method="GET",status_code="200"} 1520
http_request_duration_seconds_count{method="POST",status_code="500"} 7
process_resident_memory_bytes 9.43e+07
```

- **Metric name**: `http_request_duration_seconds_count`.
- **Labels**: the `{key="value"}` pairs. Each unique combination is a separate **time series** (a separate line on a graph). Same idea as Kubernetes labels.
- **Value**: the number.

## 2.2 The four metric types

| Type          | Behaviour                                                                                   | Example                     | How you use it                                   |
| ------------- | ------------------------------------------------------------------------------------------- | --------------------------- | ------------------------------------------------ |
| **Counter**   | Only goes **up** (resets to 0 on restart)                                                   | total requests served       | Always wrap in `rate()` (speed of increase)      |
| **Gauge**     | Goes up **and** down                                                                        | memory in use, pods running | Use directly                                     |
| **Histogram** | Counts observations into **buckets** ("how many requests took ≤ 0.1 s, ≤ 0.25 s, ≤ 0.5 s…") | request duration            | `histogram_quantile()` → percentiles like p95    |
| **Summary**   | Like a histogram, but the percentiles are pre-calculated in the app                         |                             | Can't be combined across pods; prefer histograms |

A histogram creates three series: `_bucket{le="0.5"}` (**le** = "less than or equal to": requests taking ≤ 0.5 s), `_count` (the number of requests) and `_sum` (total seconds).

## 2.3 Where Kubernetes metrics come from

kube-prometheus-stack installs or uses these **exporters**. An **exporter** is a small program that turns some system's numbers into a `/metrics` page:

| Source                                | Gives                               | Examples                                                                      |
| ------------------------------------- | ----------------------------------- | ----------------------------------------------------------------------------- |
| **cAdvisor** (built into the kubelet) | Per-container CPU and memory        | `container_cpu_usage_seconds_total`, `container_memory_working_set_bytes`     |
| **kube-state-metrics**                | The **state** of Kubernetes objects | `kube_pod_container_status_restarts_total`, `kube_deployment_status_replicas` |
| **node-exporter** (DaemonSet)         | Per-node machine stats              | node CPU, disk, network                                                       |
| **Your app** (Part 4)                 | Requests, errors, latency           | `http_request_duration_seconds_*`                                             |

## 2.4 PromQL: the query language (the five things you need)

**PromQL** (Prometheus Query Language) is how you ask Prometheus questions. Grafana panels and alert rules are all PromQL.

**1. Select series by name and labels:**

```promql
container_memory_working_set_bytes{namespace="crud"}
```

`=` means equal, `!=` not equal, `=~` regex match (a **regex**, regular expression, is a text pattern: `"5.."` = "5 followed by any two characters", i.e. 500–599).

**2. A range of time (range vector):**

```promql
http_request_duration_seconds_count[5m]     # every sample from the last 5 minutes
```

**3. `rate()`: per-second speed of a counter over a window:**

```promql
rate(http_request_duration_seconds_count[5m])     # requests per second, averaged over 5 min
```

`rate()` also handles counters resetting when a pod restarts. `increase(x[10m])` = how much it went up in 10 minutes.

**4. Aggregation: combine series:**

```promql
sum(rate(http_request_duration_seconds_count[5m]))              # one total for all pods
sum by (pod) (rate(container_cpu_usage_seconds_total[5m]))      # one line per pod
```

**5. `histogram_quantile()`: percentiles from a histogram:**

```promql
histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket[5m])))
```

Read it inside-out:

- `rate` = how fast each bucket is filling.
- `sum by (le)` = add up across all pods, but keep the buckets separate.
- `histogram_quantile(0.95, …)` = estimate the time below which 95% of requests fall.

The estimate is only as precise as your bucket boundaries (Part 4.2).

**Where to try queries:** the Prometheus web UI (Part 3.4), under **Graph**/**Query**. Type, press Execute, and see a table or graph. Practise there before building Grafana panels.

---

# PART 3: kube-prometheus-stack

## 3.1 What's in the box

**kube-prometheus-stack** is one Helm chart from the **prometheus-community** project that installs a complete monitoring system:

| Piece                   | What it does                                                                                                                 |
| ----------------------- | ---------------------------------------------------------------------------------------------------------------------------- |
| **Prometheus Operator** | An **operator** (Week 9 glossary) that runs Prometheus and Alertmanager for you and adds CRDs for configuring them with YAML |
| **Prometheus**          | Scrapes and stores metrics; evaluates alert rules                                                                            |
| **Alertmanager**        | Receives fired alerts; groups them; sends them to Discord/Slack/email                                                        |
| **Grafana**             | Dashboards. Comes with Prometheus already connected as a **data source**, plus ~25 ready-made Kubernetes dashboards          |
| **node-exporter**       | Machine metrics (one pod per node)                                                                                           |
| **kube-state-metrics**  | Kubernetes object state                                                                                                      |
| **Default rules**       | ~100 ready-made alert rules (pods crash-looping, nodes full…)                                                                |

**The CRDs it adds** (you'll write two of them):

| CRD                    | Meaning                                                                                                                   |
| ---------------------- | ------------------------------------------------------------------------------------------------------------------------- |
| **ServiceMonitor**     | "Scrape the pods behind Services matching these labels, on this port and path." **This is how Prometheus finds your app** |
| **PodMonitor**         | The same, but selects pods directly                                                                                       |
| **PrometheusRule**     | Your **alert rules** (and recording rules) as a Kubernetes object                                                         |
| **AlertmanagerConfig** | Alert routing per namespace (we use chart values instead)                                                                 |

**Why an operator?** Without it, adding a scrape target means editing Prometheus's big config file and restarting it. With it, you apply a small ServiceMonitor next to your app, and the operator updates Prometheus's config automatically. That's the same "declare it and a controller does the work" idea as everything else in Kubernetes.

## 3.2 The values file

Save as `monitoring/monitoring-values.yaml` (in Git; no secrets in it):

```yaml
# Pick up ServiceMonitors / PodMonitors / PrometheusRules from ANY namespace and ANY labels.
# Without these 3 lines, Prometheus only watches objects labelled with this Helm release's name,
# and your app's ServiceMonitor would be silently ignored (the #1 beginner problem).
prometheus:
  prometheusSpec:
    serviceMonitorSelectorNilUsesHelmValues: false
    podMonitorSelectorNilUsesHelmValues: false
    ruleSelectorNilUsesHelmValues: false
    retention: 2d # keep 2 days of data (enough for a lab)
    resources:
      requests: { cpu: 200m, memory: 512Mi }

grafana:
  adminPassword: "change-me-locally" # lab only; for real use grafana.admin.existingSecret

# On EKS (and kind) you can't scrape the control plane's internal parts; turning these off
# avoids permanent false "target down" alerts.
kubeEtcd:
  enabled: false
kubeScheduler:
  enabled: false
kubeControllerManager:
  enabled: false
```

## 3.3 Install

```powershell
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm repo update
helm install monitoring prometheus-community/kube-prometheus-stack `
  -n monitoring --create-namespace -f monitoring/monitoring-values.yaml
kubectl get pods -n monitoring -w        # ~6–8 pods; wait for Running (2–4 min)
```

- `monitoring` is the **release name**, so service names start with `monitoring-…`. Check them with `kubectl get svc -n monitoring`.
- On your PC, `helm` is the Docker function from Week 9. Run it from the folder containing `monitoring/`, because the container only sees the current folder.
- **Memory:** the stack needs about 1.5–2.5 GB. On kind, give Docker Desktop at least **6 GB** (Settings → Resources). On EKS, use the 3-node cluster (Week 10, Part 10).

## 3.4 Open the three UIs

Port-forward each in its own window. Use ports that don't clash with your app's 3000/1337 forwards.

```powershell
kubectl port-forward -n monitoring svc/monitoring-grafana 3001:80                         # http://localhost:3001
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090:9090     # http://localhost:9090
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-alertmanager 9093:9093   # http://localhost:9093
```

- **Grafana:** log in as `admin` / your `adminPassword`. Open **Dashboards → Kubernetes / Compute Resources / Namespace (Pods)** and pick `crud`. CPU and memory work immediately.
- **Prometheus:** **Status → Targets** lists everything being scraped. **Alerts** shows the rules and their state.
- **Alertmanager:** active alerts and **silences** (Part 6.4).

---

# PART 4: Make the app report its own metrics

## 4.1 The problem

CPU and memory come for free (cAdvisor). But **request rate, error rate and latency** can only come from the app itself, and the Parse backend doesn't publish them by default. We add a small library that counts every request.

## 4.2 Add the metrics library to the backend

Parse Server runs inside **Express** (the most common Node.js web framework). **`express-prom-bundle`** is a small Express **middleware** (code that runs on every request before or after your routes) built on **`prom-client`**, the standard Prometheus library for Node.js. It times every request and serves `/metrics`.

In `CRUD-parse-server-backend`:

```powershell
npm install express-prom-bundle prom-client
```

Then in the backend's main file (where `const app = express()` is), add this **right after `app` is created and before** the Parse route (`app.use('/parse', …)`):

```js
const promBundle = require("express-prom-bundle");

app.use(
  promBundle({
    includeMethod: true, // label: GET / POST ...
    includeStatusCode: true, // label: status_code="200" / "500" (needed for error rate)
    includePath: false, // no URL label: see "cardinality" below
    buckets: [0.05, 0.1, 0.25, 0.5, 1, 2.5, 5], // histogram boundaries in seconds (for p95)
    promClient: { collectDefaultMetrics: {} }, // also Node.js memory, CPU, event-loop stats
  }),
);
```

This creates the histogram **`http_request_duration_seconds`** (`_bucket`, `_count`, `_sum`) with `method` and `status_code` labels, served at **`/metrics`** on the backend's port 1337.

**Why `includePath: false` (cardinality).** **Cardinality** = how many different time series a metric creates. Parse URLs contain object IDs (`/parse/classes/Person/a8Xk2…`). A path label would create a new series for **every object**, which can blow up Prometheus's memory. A golden rule: **never put unbounded values (IDs, emails, full URLs) in labels.**

**Why the bucket list.** p95 is estimated **between bucket boundaries**. If all requests take 80–120 ms and the boundaries are 0.05 and 0.25, the estimate is rough. The list above suits a web API (50 ms up to 5 s).

**Is `/metrics` public?** No. The Ingress sends only `/parse…` to the backend (Week 9, 11.3); `/metrics` on the backend isn't reachable from the internet. Only Prometheus inside the cluster reaches it.

**For the alert demo (Part 6.5),** also add a test route that fails on purpose, enabled only by an env var:

```js
if (process.env.ENABLE_FAIL_ROUTE === "true") {
  app.get("/debug/fail", (req, res) =>
    res.status(500).send("failing on purpose"),
  );
}
```

Rebuild and use the new image:

- **kind:** `docker build` → `kind load` → bump the tag in `values-kind.yaml` → push (ArgoCD deploys it).
- **EKS:** CI builds it, or push to ECR by hand.

**Check:**

```powershell
kubectl port-forward -n crud svc/backend 1337:1337
```

Then open http://localhost:1337/metrics. You'll see `http_request_duration_seconds_bucket…` lines once a few requests have happened.

## 4.3 Tell Prometheus to scrape it: a ServiceMonitor

**Two requirements on the backend Service** (update your chart template):

1. The Service itself needs the label `app: backend` (in `metadata.labels`), because the ServiceMonitor selects **Services by their own labels**, not by pod labels.
2. The port needs a **name** (`http`), because the ServiceMonitor refers to ports by name.

```yaml
apiVersion: v1
kind: Service
metadata:
  name: backend
  namespace: crud
  labels: { app: backend } # ← needed by the ServiceMonitor
spec:
  selector: { app: backend }
  ports:
    - name: http # ← needed by the ServiceMonitor
      port: 1337
      targetPort: 1337
```

The ServiceMonitor (add it to your chart as `templates/servicemonitor.yaml`, wrapped in `{{- if .Values.metrics.enabled }} … {{- end }}`):

```yaml
apiVersion: monitoring.coreos.com/v1
kind: ServiceMonitor
metadata:
  name: backend
  namespace: crud
spec:
  selector:
    matchLabels: { app: backend } # which Services
  endpoints:
    - port: http # Service port NAME
      path: /metrics
      interval: 30s # scrape every 30 s
```

**Install order matters:** the ServiceMonitor kind exists only **after** kube-prometheus-stack is installed (it's one of its CRDs). Install monitoring first, or ArgoCD fails with "no matches for kind ServiceMonitor" (Week 10, 9.4: sync waves).

**Check** in Prometheus → **Status → Targets**: a `serviceMonitor/crud/backend/0` group should show 2 endpoints **UP**. Then query:

```promql
sum(rate(http_request_duration_seconds_count{namespace="crud", job="backend"}[5m]))
```

(The `job` label is set to the Service name by the operator.)

---

# PART 5: The Grafana dashboard

## 5.1 The five panels (PromQL ready to paste)

| Panel            | Golden signal | Query                                                                                                                                                                                                 | Unit (Panel → Standard options → Unit) |
| ---------------- | ------------- | ----------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | -------------------------------------- |
| **Request rate** | Traffic       | `sum(rate(http_request_duration_seconds_count{namespace="crud", job="backend"}[5m]))`                                                                                                                 | requests/sec                           |
| **Error rate %** | Errors        | `100 * sum(rate(http_request_duration_seconds_count{namespace="crud", job="backend", status_code=~"5.."}[5m])) / sum(rate(http_request_duration_seconds_count{namespace="crud", job="backend"}[5m]))` | Percent (0–100)                        |
| **p95 latency**  | Latency       | `histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket{namespace="crud", job="backend"}[5m])))`                                                                             | seconds (s)                            |
| **Pod CPU**      | Saturation    | `sum by (pod) (rate(container_cpu_usage_seconds_total{namespace="crud", container!=""}[5m]))`                                                                                                         | cores (or "short")                     |
| **Pod memory**   | Saturation    | `sum by (pod) (container_memory_working_set_bytes{namespace="crud", container!=""})`                                                                                                                  | bytes (IEC)                            |

Notes on the queries:

- `container!=""` drops an extra summary series that cAdvisor adds per pod, which would otherwise double-count.
- **Working set** memory = the memory that can't be freed. It's what the OOM killer looks at, so it's the right one to watch against limits.
- With **no traffic**, error rate shows "No data" (0 ÷ 0). That's normal; generate some traffic.

## 5.2 Build it (UI steps)

1. **Dashboards → New → New dashboard → Add visualization**, then pick the **Prometheus** data source.
2. Switch the query editor from **Builder** to **Code**, paste the query, and press **Run queries**.
3. On the right: **Title**, **Unit**. For error rate and latency, add **Thresholds** (e.g. red above 5% / above 1 s) so the line changes colour.
4. **Back to dashboard**; repeat for each panel. Arrange them: the three request panels on top, CPU/memory below.
5. Set the time range (top right) to **Last 30 minutes** and **Save** (name: "CRUD – Golden Signals").
6. **Generate traffic** so the graphs move (Week 9, 12.2 load test, or the demo in 6.5).

Two useful extras:

- A **variable** (Dashboard settings → Variables) like `$namespace` lets one dashboard switch between namespaces.
- Add **requests/limits lines** to the memory panel with `kube_pod_container_resource_limits{namespace="crud", resource="memory"}`, so you can see how close pods are to being OOMKilled.

## 5.3 Export it (deliverable)

Dashboard → **Export** (or **Share → Export**) → **Export as JSON** → **Save to file**. Commit it as `monitoring/dashboards/crud-golden-signals.json`.

**Make it GitOps (bonus):** Grafana in this chart runs a **sidecar** that loads any ConfigMap labelled `grafana_dashboard: "1"` as a dashboard. Put the JSON in a ConfigMap in Git, and the dashboard comes back automatically on any new cluster.

---

# PART 6: Alerts → Discord

## 6.1 How alerting flows

```
PrometheusRule ──(Prometheus evaluates every ~30 s)──► alert state
     inactive → pending (condition true, waiting "for") → firing
                                                            │
                                                            ▼
                                     Alertmanager: group, de-duplicate, route
                                                            │
                                                            ▼
                                                  Discord channel message
                                     (+ "RESOLVED" message when it clears)
```

- **`for: 5m`** = the condition must stay true for 5 minutes before **firing**. That prevents alerts on a 10-second blip. During the wait, the state is **pending**.
- **Labels** on an alert (e.g. `severity: critical`) are used for **routing**. **Annotations** are the human text (summary, description, runbook link).

## 6.2 The alert rules

Save as `monitoring/crud-alerts.yaml`. This is a **plain YAML file, not a Helm template**: the `{{ $value }}` inside is for Prometheus. If you put it inside a Helm chart, Helm would try to fill in `{{ }}` itself and break it, unless you escape it as `{{ "{{" }} $value {{ "}}" }}`.

```yaml
apiVersion: monitoring.coreos.com/v1
kind: PrometheusRule
metadata:
  name: crud-alerts
  namespace: crud
spec:
  groups:
    - name: crud.rules
      rules:
        - alert: CrudHighErrorRate
          expr: |
            100 * sum(rate(http_request_duration_seconds_count{namespace="crud", job="backend", status_code=~"5.."}[5m]))
              / sum(rate(http_request_duration_seconds_count{namespace="crud", job="backend"}[5m])) > 5
          for: 2m
          labels:
            severity: critical
            team: crud # used to route to Discord (6.3)
          annotations:
            summary: "Backend error rate above 5%"
            description: '{{ $value | printf "%.1f" }}% of backend requests are failing (5xx).'

        - alert: CrudPodRestarting
          expr: increase(kube_pod_container_status_restarts_total{namespace="crud"}[10m]) > 2
          for: 1m
          labels:
            severity: warning
            team: crud
          annotations:
            summary: "Pod {{ $labels.pod }} is restarting repeatedly"
            description: '{{ $labels.pod }} restarted {{ $value | printf "%.0f" }} times in 10 minutes.'

        - alert: CrudHighP95Latency
          expr: |
            histogram_quantile(0.95, sum by (le) (rate(http_request_duration_seconds_bucket{namespace="crud", job="backend"}[5m]))) > 1
          for: 5m
          labels:
            severity: warning
            team: crud
          annotations:
            summary: "Backend p95 latency above 1 s"
            description: 'p95 is {{ $value | printf "%.2f" }} s.'
            runbook_url: "https://github.com/EbotProg/<repo>/blob/main/docs/RUNBOOK-p95-latency.md"
```

- `$value` = the number the expression produced; `$labels.pod` = the pod name from the result; `printf "%.1f"` = show 1 decimal place.
- The third rule is the one the **runbook** (Part 10) is for.

```powershell
kubectl apply -f monitoring/crud-alerts.yaml
```

Then check Prometheus → **Alerts**: three `Crud…` rules, all **inactive** (green).

## 6.3 Send them to Discord

**1. Create a Discord webhook:** in your server, Channel → **Edit Channel → Integrations → Webhooks → New Webhook → Copy Webhook URL**. You did this in Week 7. **The URL is a secret**: anyone with it can post to your channel.

**2. Put the routing config in a separate, git-ignored values file**, `monitoring/monitoring-secrets.yaml`, and add it to `.gitignore`:

```yaml
alertmanager:
  config:
    global:
      resolve_timeout: 5m
    route:
      receiver: "null" # default: drop (the ~100 built-in rules would spam you)
      group_by: [alertname, namespace]
      group_wait: 30s # wait 30 s to batch alerts that fire together
      group_interval: 5m
      repeat_interval: 4h # re-send a still-firing alert every 4 h
      routes:
        - receiver: discord
          matchers:
            - team = "crud" # only OUR rules go to Discord
    receivers:
      - name: "null" # a receiver with no destination = discard
      - name: discord
        discord_configs:
          - webhook_url: "https://discord.com/api/webhooks/XXXX/YYYY"
            send_resolved: true # also post when the alert clears
```

**3. Upgrade the release with both files:**

```powershell
helm upgrade monitoring prometheus-community/kube-prometheus-stack -n monitoring `
  -f monitoring/monitoring-values.yaml -f monitoring/monitoring-secrets.yaml
```

When several `-f` files are given, later files override earlier ones.

**Why route only `team="crud"`?** The stack ships ~100 default rules, and some fire on a lab cluster. In a real team, you'd route them too (often to a separate channel). For the milestone, keeping Discord to your own alerts makes the demo clean.

**Slack or email instead?** Use `slack_configs` (`api_url` = a Slack incoming-webhook URL, plus `channel`) or `email_configs` (needs an SMTP server). Same structure.

## 6.4 Alertmanager vocabulary

- **Grouping**: alerts with the same `group_by` labels arrive as **one** message, not 20.
- **Inhibition**: a rule like "if _NodeDown_ is firing, don't also send _PodNotReady_ for that node".
- **Silence**: temporarily mute matching alerts (Alertmanager UI → **New Silence**), e.g. during planned maintenance.
- **Resolved**: the notification sent when the condition stops being true.

## 6.5 The alert-firing demo (deliverable)

**Alert 1: pod restarts.** This is the easiest one. Create a pod that crashes every 20 seconds:

```powershell
kubectl run crashme -n crud --image=busybox:1.36 --restart=Always -- sh -c "sleep 20; exit 1"
kubectl get pods -n crud -w
```

`busybox` is a tiny Linux image with basic commands. The pod sleeps 20 seconds, exits with an error, and Kubernetes restarts it.

- Watch **RESTARTS** climb, then **CrashLoopBackOff**.
- In about 3–5 minutes: Prometheus → Alerts shows `CrudPodRestarting` **pending**, then **firing**, and the **Discord message arrives**.

Then clean up:

```powershell
kubectl delete pod crashme -n crud
```

After about 10 minutes, a **RESOLVED** message arrives.

**Alert 2: error rate.** Turn on the fail route (set env `ENABLE_FAIL_ROUTE=true` on the backend in your values file and push), then send failing requests from inside the cluster:

```powershell
kubectl run load -n crud --rm -it --image=httpd:2.4-alpine --restart=Never -- `
  ab -n 20000 -c 20 http://backend.crud.svc.cluster.local:1337/debug/fail
```

- The error-rate panel jumps toward 100%, and after `for: 2m` the alert fires and Discord gets the message.
- **Afterwards, turn the flag off again.**

**Record it:**

- Put the Grafana panel, Prometheus **Alerts** page and Discord side by side, using **Snipping Tool → Record**.
- Screenshot the Discord **FIRING** and **RESOLVED** messages.

---

# PART 7: Trivy: the CI security gate

## 7.1 What Trivy checks

**Trivy** (by Aqua Security, free and open source) compares what's inside your image against public databases of known vulnerabilities:

| Scans                                                                        | Example finding         |
| ---------------------------------------------------------------------------- | ----------------------- |
| **OS packages** in the base image (Alpine/Debian packages)                   | `openssl` 3.x has CVE-… |
| **Language dependencies** (`package-lock.json` for Node, `pom.xml` for Java) | `express` x.y has CVE-… |
| **Secrets** accidentally baked into the image                                | an AWS key in a file    |
| **Misconfigurations** (Dockerfiles, Kubernetes YAML, Terraform)              | container runs as root  |

Each finding has:

- **CVE ID**: **CVE** = Common Vulnerabilities and Exposures, the public ID system for known security flaws.
- **Severity**: LOW / MEDIUM / HIGH / CRITICAL, based on a **CVSS** score (Common Vulnerability Scoring System, 0–10; 9+ = critical).
- **Installed version** and **Fixed version**: the version that has the fix, if one exists.

In the scenario you ran Trivy **report-only** (it never failed the pipeline). This week it becomes a **gate**: HIGH or CRITICAL means the pipeline **fails** and the image is **never pushed**.

## 7.2 ⚠ First: the Trivy supply-chain attack (March 2026)

On **19–20 March 2026**, attackers broke into Trivy's own release process:

- They force-pushed **76 of 77 version tags** of the **`aquasecurity/trivy-action`** GitHub Action to malicious code, and also compromised **`setup-trivy`**.
- They published a malicious Trivy binary (**v0.69.4**) and Docker images **0.69.5 / 0.69.6**.
- Any pipeline that ran them could have had its secrets stolen (cloud keys, tokens).

Aqua's safe versions: trivy-action **v0.35.0**, setup-trivy **v0.2.6**, and the Trivy binary **v0.69.2–v0.69.3** (later clean releases are fine; **never 0.69.4–0.69.6**).

**The lesson (great for your presentation):**

- A Git **tag** like `@v0.35.0` is just a movable label: whoever controls the repo can point it at different code.
- A **commit SHA** (the 40-character ID of one exact commit) can never change.
- So **pin third-party actions to a full commit SHA**, with the version in a comment:

```yaml
- uses: aquasecurity/trivy-action@57a97c7e7821a5776cebc9bb87c984fa69cba8f1 # v0.35.0
```

That SHA is the example Aqua gives in its advisory. Before using it, open the action's **Releases** page on GitHub and check that the commit for v0.35.0 (or a newer safe release) matches.

It's ironic, and the perfect DevSecOps story: **the security scanner itself became the attack.** Your security gate protects you from vulnerable images, and SHA pinning protects the gate.

## 7.3 The pipeline change (Week 7/8 `deploy.yml`)

**The idea:** **build → scan → push only if the scan passed.** The old job built _and pushed_ in one step (`push: true`), so a vulnerable image would already be in ECR before any scan.

**Note on your setup:** the Week 8 ECS environment and the GitHub OIDC role were destroyed by `terraform destroy`. So in this version:

- The **scan runs without AWS**.
- The ECR push and the deploy only run if the repository variable **`DEPLOY_ENABLED`** is `true`. Leave it unset for this week, and the gate still works and can be demonstrated.

Replace the `build-and-push` job with:

```yaml
build-scan-push:
  needs: lint-test
  runs-on: ubuntu-latest
  strategy:
    fail-fast: false # scan both images even if one fails
    matrix:
      include:
        - name: frontend
          context: ./CRUD-nextjs-frontend
          repo: crud-nextjs-frontend
        - name: backend
          context: ./CRUD-parse-server-backend
          repo: crud-parse-server-backend
  steps:
    - uses: actions/checkout@v4
      with:
        submodules: true

    - uses: docker/setup-buildx-action@v3

    # 1. BUILD, but keep the image on the runner (load), do NOT push yet
    - uses: docker/build-push-action@v7
      with:
        context: ${{ matrix.context }}
        load: true
        push: false
        tags: ${{ matrix.repo }}:${{ github.sha }}
        build-args: |
          NEXT_PUBLIC_PARSE_APP_ID=${{ vars.PARSE_APP_ID }}
          NEXT_PUBLIC_PARSE_SERVER_URL=${{ vars.PARSE_SERVER_URL }}
        cache-from: type=gha
        cache-to: type=gha,mode=max

    # 2. SECURITY GATE: fail the job on HIGH/CRITICAL vulnerabilities that have a fix
    - name: Trivy scan (security gate)
      uses: aquasecurity/trivy-action@57a97c7e7821a5776cebc9bb87c984fa69cba8f1 # v0.35.0 (pinned by SHA, see 7.2)
      with:
        image-ref: ${{ matrix.repo }}:${{ github.sha }}
        version: v0.69.3 # Trivy binary version: a known-good release (never 0.69.4–0.69.6)
        severity: HIGH,CRITICAL
        ignore-unfixed: true # ignore findings with no fix available yet (you can't act on them)
        exit-code: "1" # non-zero exit = step fails = job fails = no push
        format: table
        trivyignores: .trivyignore # accepted risks, each with a reason (7.5)

    # 3. PUSH: only reached if the scan passed, and only when AWS is set up again
    - if: ${{ vars.DEPLOY_ENABLED == 'true' }}
      uses: aws-actions/configure-aws-credentials@v4
      with:
        role-to-assume: ${{ vars.AWS_ROLE_ARN }}
        aws-region: ${{ env.AWS_REGION }}
    - if: ${{ vars.DEPLOY_ENABLED == 'true' }}
      id: login-ecr
      uses: aws-actions/amazon-ecr-login@v2
    - if: ${{ vars.DEPLOY_ENABLED == 'true' }}
      run: |
        IMAGE=${{ steps.login-ecr.outputs.registry }}/${{ matrix.repo }}:${{ github.sha }}
        docker tag ${{ matrix.repo }}:${{ github.sha }} "$IMAGE"
        docker push "$IMAGE"
```

Then update the jobs that depended on the old job:

- **`deploy`**: `needs: build-scan-push`; add `if: ${{ vars.DEPLOY_ENABLED == 'true' }}`; replace `${{ needs.build-and-push.outputs.sha }}` with `${{ github.sha }}`.
- **`notify`**: `needs: [lint-test, build-scan-push, deploy]`, and report `needs.build-scan-push.result` too, so Discord says "security gate failed".

Also create an empty **`.trivyignore`** file in the repo root (Trivy errors if the file named in `trivyignores` is missing).

**Explaining the key options:**

- **`load: true`**: the built image goes into the runner's local Docker, so Trivy can scan it before anything leaves the machine.
- **`ignore-unfixed: true`**: a CVE with no fixed version yet can't be fixed by upgrading. Failing on it would block every build with nothing you can do. Teams track those separately.
- **`exit-code: "1"`**: by default Trivy just reports (exit code 0). With 1, findings at the chosen severities make it **fail**, and that's what makes it a **gate**.

## 7.4 The demo (deliverable)

**Run 1 will very likely fail.** Node.js images usually contain some HIGH findings. **That failure is your first screenshot**: the red job, and the Trivy table listing each CVE, package, installed version and fixed version.

**Then fix and re-run** (each fix teaches something):

| Fix                             | How                                                                                                               | Why it works                                                   |
| ------------------------------- | ----------------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------- |
| **Update the base image**       | In the Dockerfile, use a current patch of your Node version (e.g. `node:20-alpine` → the newest tag), and rebuild | Most OS-package CVEs are fixed in newer base images            |
| **Update dependencies**         | `npm audit fix` locally, or bump the specific package Trivy names; commit `package-lock.json`                     | Language-library CVEs are fixed in newer versions              |
| **Smaller base image**          | Alpine, or "distroless" images (no shell or package manager)                                                      | Fewer packages = fewer vulnerabilities                         |
| **Accept a risk (last resort)** | Add the CVE ID to `.trivyignore` with a comment (why it doesn't affect you, and a review date)                    | Explicit, reviewable exception instead of turning the gate off |

```
# .trivyignore
# CVE-2026-XXXXX: only affects the CLI tool 'foo', which our app never runs. Review: 2027-01-31
CVE-2026-XXXXX
```

**Run 2 passes.** That's the second screenshot: green job, "0 HIGH, 0 CRITICAL" (or only ignored ones).

**Run Trivy on your laptop first** (faster than waiting for CI):

```powershell
docker run --rm -v //var/run/docker.sock:/var/run/docker.sock aquasec/trivy:0.69.3 `
  image --severity HIGH,CRITICAL --ignore-unfixed crud-backend:dev
```

`-v //var/run/docker.sock…` lets the Trivy container use your Docker to read local images. The double slash is a Windows path quirk.

**Optional extra:** upload results to GitHub's **Security** tab with `format: sarif` and the `github/codeql-action/upload-sarif` action (needs `permissions: security-events: write`). **SARIF** is a standard file format for scanner results.

---

# PART 8: NetworkPolicies

A Learn topic, not a deliverable. Do it if you have time; understand it either way.

## 8.1 The idea

By default, **every pod can talk to every other pod** in the cluster, across all namespaces. If one pod is hacked, the attacker can reach everything. A **NetworkPolicy** is a firewall rule for pods, like Week 8's **security groups**, but chosen by **labels**.

Key rules of how they behave:

- Policies are **allow-lists**. Once **any** policy selects a pod for a direction (ingress/egress), everything in that direction **not explicitly allowed is blocked**.
- **Ingress** = traffic coming **into** the pod; **egress** = traffic going **out**.
- They only work if the **network plugin (CNI)** enforces them:
  - **EKS:** the VPC CNI enforces them only when enabled. Set `enableNetworkPolicy: "true"` in the `vpc-cni` add-on configuration. In eksctl: `addons: - name: vpc-cni` with `configurationValues: '{"enableNetworkPolicy": "true"}'`.
  - **kind:** recent versions' default plugin enforces them. Verify with the test in 8.3.
  - If the plugin doesn't enforce them, the policies are accepted but **silently do nothing**. Always test.

## 8.2 Policies for our app

```yaml
# 1. Default deny: nothing may connect INTO pods in "crud" unless allowed below
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: default-deny-ingress, namespace: crud }
spec:
  podSelector: {} # {} = every pod in the namespace
  policyTypes: [Ingress]
---
# 2. Frontend: reachable on 3000 (from the ALB, which is outside the cluster)
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: allow-frontend, namespace: crud }
spec:
  podSelector: { matchLabels: { app: frontend } }
  policyTypes: [Ingress]
  ingress:
    - ports: [{ port: 3000 }] # no "from" = from anywhere, but only this port
---
# 3. Backend: from the ALB's subnets, the frontend pods, and Prometheus only
apiVersion: networking.k8s.io/v1
kind: NetworkPolicy
metadata: { name: allow-backend, namespace: crud }
spec:
  podSelector: { matchLabels: { app: backend } }
  policyTypes: [Ingress]
  ingress:
    - from:
        - podSelector: { matchLabels: { app: frontend } } # frontend server-side calls
        - namespaceSelector:
            matchLabels: { kubernetes.io/metadata.name: monitoring } # Prometheus scraping /metrics
        - ipBlock: { cidr: <PUBLIC-SUBNET-1-CIDR> } # the ALB lives here (EKS only)
        - ipBlock: { cidr: <PUBLIC-SUBNET-2-CIDR> }
      ports: [{ port: 1337 }]
```

- `kubernetes.io/metadata.name` is a label Kubernetes puts on every namespace automatically, holding its name.
- **CIDR** (e.g. `192.168.0.0/19`) = a range of IP addresses. Find your public subnets' CIDRs in **VPC → Subnets** (eksctl names them `…Public…`).
- Several entries under `from` = OR (any of them is allowed).

**Egress** (outgoing traffic) is left open here. Restricting it means also allowing DNS (CoreDNS, port 53) and Atlas, which is a good next step to mention.

## 8.3 Test it

```powershell
# from another namespace: should now FAIL (time out)
kubectl run probe -n lab --rm -it --image=curlimages/curl --restart=Never -- `
  curl -s -m 5 http://backend.crud.svc.cluster.local:1337/parse/health

# the app through the ALB should still work
curl https://w9.ebotprog.ink/parse/health
```

`-m 5` = give up after 5 seconds. If the first command still succeeds, the network plugin isn't enforcing policies (see 8.1).

---

# PART 9: IAM least-privilege audit

## 9.1 What and why

**Least privilege**: every IAM user, role and policy should have **only the permissions it needs**, on **only the resources it needs**. If a credential leaks (like the scenario's SSH key, or a pipeline hit by the Trivy attack), the damage is limited to what that credential could do.

An **audit** = going through every role, asking "what can it do vs what does it need?", and writing down the findings and fixes.

## 9.2 The tools

| Tool                    | Where                                        | Tells you                                                                                                                                                                                                                                     |
| ----------------------- | -------------------------------------------- | --------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **Last accessed**       | IAM → Roles → (role) → **Last accessed** tab | Which AWS services the role actually used, and when. Never-used permissions are candidates for removal                                                                                                                                        |
| **IAM Access Analyzer** | IAM → Access Analyzer                        | Resources shared **outside** your account; **policy validation** (warnings like "this policy allows `*`"); can **generate a policy** from the actions a role really used (from CloudTrail). Some features (unused-access findings) cost extra |
| **CloudTrail**          | CloudTrail → Event history                   | A log of **every AWS API call**: who, what, when. The evidence for what a role really does                                                                                                                                                    |
| **Policy simulator**    | IAM → Policy simulator                       | "Would this role be allowed to do X on Y?" without actually doing it                                                                                                                                                                          |

## 9.3 Audit your own roles (a real exercise with real findings)

| Role (from)                          | Should be able to                                | Check                                                             | Likely finding                                                                                                                                                                                                            |
| ------------------------------------ | ------------------------------------------------ | ----------------------------------------------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| **GitHub OIDC role** (Week 8)        | Push to 2 ECR repos; update 2 ECS services       | Trust policy `sub` condition                                      | **Finding:** you set the IDs to `"*"` and used a wildcard `sub` to get past an error. Any branch (and possibly other repos matching the pattern) can assume it. **Fix:** exact `repo:EbotProg/<repo>:ref:refs/heads/main` |
| **ECS execution role** (Week 8)      | Pull from ECR, read 2 SSM parameters, write logs | Policy resources                                                  | Should list the **2 parameter ARNs**, not `*`                                                                                                                                                                             |
| **EKS node role** (Week 9)           | Join the cluster, pull images, VPC CNI           | Attached policies                                                 | Must **not** have extra app permissions (that's what IRSA is for)                                                                                                                                                         |
| **ESO IRSA role** (Week 9)           | Read **one** secret                              | Resource ARN `crud/backend-*`; trust `sub` = exact ServiceAccount | Good if exactly that                                                                                                                                                                                                      |
| **LB Controller IRSA role** (Week 9) | Manage ALBs                                      | Uses AWS's official policy                                        | Broad by design; acceptable, note it                                                                                                                                                                                      |
| **Your own IAM user**                | Admin (for labs)                                 | MFA on? Access keys old?                                          | Turn on **MFA** (Multi-Factor Authentication: a code from your phone as well as the password); rotate or delete old access keys                                                                                           |

Write it up as a table with **Role | Intended | Actual | Risk | Fix**. That's your audit. Mentioning the OIDC wildcard as something you found and fixed in your own work shows real understanding.

---

# PART 10: The incident runbook

## 10.1 What makes a good runbook

A **runbook** is read **at 3 a.m. by a stressed person**, possibly not you. So:

- **Ordered steps**, cheapest and most likely checks **first**.
- **Exact commands and links**, not "check the logs".
- **What "good" vs "bad" looks like** at each step, and **what to do next**.
- **Mitigate first** (stop the pain, e.g. roll back), **investigate root cause later**.
- **One page.** Linked from the alert (`runbook_url` in 6.2).

## 10.2 Template: "p95 latency alert fires"

Save as `docs/RUNBOOK-p95-latency.md` and adapt it after your own tests.

```markdown
# Runbook: CrudHighP95Latency (backend p95 > 1 s for 5 min)

Severity: warning · Owner: <you> · Dashboard: Grafana → "CRUD – Golden Signals"

## 0. Acknowledge (1 min)

Post in #alerts: "Looking at p95 latency." Note the time the alert fired.

## 1. Is it real and how bad? (2 min)

Grafana: p95, request rate, error rate (last 1 h).

- p95 back under 1 s already? → short spike; watch 15 min, note in log.
- Error rate also rising? → treat as an outage; continue quickly and consider step 3 rollback now.

## 2. Did something just change? (2 min) ← most incidents are caused by a change

- ArgoCD → crud → History: a sync in the last hour?
- `git log --oneline -5` on the deploy repo.
- `kubectl rollout history deployment/backend -n crud`
  If a release matches the start time → go to 3.

## 3. Mitigate: roll back the change (5 min)

`git revert <commit> && git push` → ArgoCD redeploys the previous version.
Watch p95 for 10 min. Recovered → open a follow-up issue for the bad change. Stop here.

## 4. Is the backend saturated? (3 min)

- Grafana CPU/memory panels: pods near their CPU request / memory limit?
- `kubectl get hpa -n crud` — REPLICAS at MAXPODS? → raise maxReplicas (Git) or check nodes.
- `kubectl get pods -n crud` — any Pending / restarting / OOMKilled?
- `kubectl top pods -n crud`
  Saturated → scale (HPA max / node group) and continue to find why load grew (traffic panel).

## 5. Is a dependency slow? (3 min)

- MongoDB Atlas → Metrics: query time / connections spiking?
- Backend logs: `kubectl logs -n crud deploy/backend --since=15m | Select-String -Pattern "timeout|ECONN|slow"`
  Atlas slow → check Atlas status page, recent index changes, slow-query log.

## 6. Is it one pod or all? (2 min)

`sum by (pod) (rate(http_request_duration_seconds_sum[5m])) / sum by (pod) (rate(http_request_duration_seconds_count[5m]))`
One pod slow → `kubectl delete pod <pod> -n crud` (Deployment replaces it).

## 7. Escalate

No cause after 30 min, or error rate > 5% → escalate to <name/channel>, share what you checked.

## 8. After

Resolved message posted. Write a short post-incident review: timeline, cause, fix, prevention.
```

The order follows a real principle: **changes cause most incidents, so check recent deploys first, and roll back before investigating** (as in the scenario's fire drill). Then saturation, then dependencies, then individual pods.

---

# PART 11: The milestone, step by step

### Tonight (independent of any cluster)

1. **Trivy gate** in `deploy.yml` (Part 7.3), with `DEPLOY_ENABLED` unset. Push, screenshot the **failed** run (Trivy table), fix (7.4), and screenshot the **passing** run.

### Practise on kind (free; needs ~6 GB for Docker)

2. Install kube-prometheus-stack (3.2–3.3), open Grafana and Prometheus (3.4).
3. Backend metrics (4.2) + ServiceMonitor (4.3); confirm the target is UP.
4. Build the dashboard (Part 5).
5. Alerts + Discord (Part 6); run the crash demo (6.5).

### EKS session (after Weeks 9–10, same day)

6. Install monitoring on EKS (same values files).
7. Deploy the metrics-enabled backend image via Git/ArgoCD; check the target is UP.
8. Import your dashboard JSON (Dashboards → New → **Import**), or apply it via the ConfigMap.
9. Apply `crud-alerts.yaml`; run both alert demos while recording.
10. Optional: NetworkPolicies (Part 8) with the vpc-cni setting.
11. Screenshots, then delete everything (Week 9 cleanup; `helm uninstall monitoring -n monitoring`).

### Write (any time)

12. IAM audit table (Part 9.3), and the runbook (Part 10.2, adapted).

### Deliverables checklist

- [ ] `monitoring/dashboards/crud-golden-signals.json` (export)
- [ ] Recording/screenshots: alert **pending → firing**, Discord **FIRING** + **RESOLVED**
- [ ] `deploy.yml` with the Trivy gate (SHA-pinned): a failed run and a passing run
- [ ] `docs/RUNBOOK-p95-latency.md`
- [ ] (Learn) NetworkPolicies + IAM audit table

### Screenshots worth taking

- Grafana dashboard with all 5 panels moving under load
- Prometheus **Targets** (backend UP) and **Alerts** (firing)
- Discord FIRING and RESOLVED messages
- GitHub Actions: failed Trivy step (table) and passing run
- (optional) the NetworkPolicy test: blocked from `lab`, working via the ALB

---

# PART 12: Cheat sheet, errors, glossary

## 12.1 Commands

```powershell
# install / upgrade monitoring
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts
helm upgrade --install monitoring prometheus-community/kube-prometheus-stack -n monitoring --create-namespace `
  -f monitoring/monitoring-values.yaml -f monitoring/monitoring-secrets.yaml

# UIs
kubectl port-forward -n monitoring svc/monitoring-grafana 3001:80
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-prometheus 9090:9090
kubectl port-forward -n monitoring svc/monitoring-kube-prometheus-alertmanager 9093:9093

# what's being monitored
kubectl get servicemonitors,prometheusrules -A

# alert demo
kubectl run crashme -n crud --image=busybox:1.36 --restart=Always -- sh -c "sleep 20; exit 1"
kubectl delete pod crashme -n crud

# local Trivy scan
docker run --rm -v //var/run/docker.sock:/var/run/docker.sock aquasec/trivy:0.69.3 image --severity HIGH,CRITICAL --ignore-unfixed crud-backend:dev
```

## 12.2 Common problems

| Symptom                                               | Cause                                                                                           | Fix                                                                                                       |
| ----------------------------------------------------- | ----------------------------------------------------------------------------------------------- | --------------------------------------------------------------------------------------------------------- |
| Backend not in Prometheus **Targets**                 | ServiceMonitor ignored, or the Service lacks the label / named port                             | The 3 `…NilUsesHelmValues: false` lines (3.2); Service `labels: {app: backend}` + port `name: http` (4.3) |
| Target is **DOWN**                                    | `/metrics` not served (old image), wrong port name/path, or a NetworkPolicy blocks monitoring   | Check the image tag; `curl` /metrics via port-forward; allow the `monitoring` namespace (8.2)             |
| Error-rate panel "No data"                            | No traffic (0 ÷ 0)                                                                              | Generate requests                                                                                         |
| p95 looks "stepped" or rounded                        | Bucket boundaries too coarse                                                                    | Adjust `buckets` (4.2)                                                                                    |
| HPA/metrics-server vs Prometheus confusion            | They're separate systems                                                                        | metrics-server feeds the HPA/`kubectl top`; Prometheus feeds dashboards and alerts                        |
| Alert **firing** in Prometheus but nothing in Discord | Routing doesn't match (`team="crud"` missing), wrong webhook, or the secrets file wasn't passed | Check Alertmanager UI (is the alert there?); re-run `helm upgrade` with **both** `-f` files               |
| Rule upload fails with template errors                | `{{ $value }}` inside a Helm template                                                           | Keep rules as plain YAML, or escape (6.2)                                                                 |
| Lots of default alerts firing on kind                 | Control-plane targets aren't reachable on kind                                                  | Disabled in 3.2; the rest are routed to "null"                                                            |
| Monitoring pods **Pending**                           | Not enough memory or pod slots                                                                  | Docker ≥ 6 GB (kind); 3 nodes (EKS)                                                                       |
| Trivy step: "file not found: .trivyignore"            | File named in `trivyignores` doesn't exist                                                      | Commit an empty `.trivyignore`                                                                            |
| Trivy fails on a CVE with no fix                      | `ignore-unfixed` missing                                                                        | `ignore-unfixed: true`                                                                                    |
| NetworkPolicy has no effect                           | CNI not enforcing                                                                               | EKS: `enableNetworkPolicy: "true"` on vpc-cni                                                             |

## 12.3 Glossary (A–Z)

_(Week 8/9/10)_ marks earlier words, included so nothing is missing.

- **Alert rule**: a PromQL condition + duration that produces an alert when true. _Used for:_ the 3 `Crud…` alerts.
- **Alertmanager**: receives alerts from Prometheus, then groups, silences and routes them to receivers (Discord, Slack, email).
- **Annotation (alert)**: human-readable text on an alert (summary, description, runbook_url).
- **Bucket (histogram)**: a counter of observations ≤ some value (`le`). Used to estimate percentiles.
- **cAdvisor**: the container-metrics collector built into the kubelet (CPU, memory per container).
- **Cardinality**: the number of distinct time series a metric creates. High cardinality (IDs in labels) overloads Prometheus.
- **CIDR**: notation for an IP range, e.g. `10.0.0.0/16`.
- **CloudTrail**: AWS's log of every API call in your account. Evidence for audits.
- **Counter**: a metric that only increases (resets on restart). Use with `rate()`/`increase()`.
- **CVE (Common Vulnerabilities and Exposures)**: the public ID for a known security flaw.
- **CVSS (Common Vulnerability Scoring System)**: a 0–10 severity score behind LOW/MEDIUM/HIGH/CRITICAL.
- **Data source (Grafana)**: where Grafana reads data from (here: Prometheus).
- **DevSecOps**: putting security checks inside the DevOps workflow.
- **Discord webhook**: a secret URL that posts messages to a Discord channel.
- **Distroless image**: a container image with only the app and its runtime (no shell or package manager); fewer vulnerabilities.
- **Egress / ingress (NetworkPolicy)**: traffic leaving / entering a pod.
- **Error rate**: % of requests that failed (5xx). Golden signal "errors".
- **Exporter**: a program that publishes some system's numbers as a `/metrics` page.
- **Express**: the most common Node.js web framework; Parse Server runs inside it.
- **express-prom-bundle**: Express middleware that records HTTP metrics and serves `/metrics`.
- **`for` (alert)**: how long a condition must stay true before the alert fires.
- **Four golden signals**: latency, traffic, errors, saturation.
- **Gauge**: a metric that goes up and down.
- **Gate (security gate)**: a pipeline step that stops the pipeline when a check fails.
- **Grafana**: the dashboard tool.
- **Grouping (Alertmanager)**: batching related alerts into one notification.
- **Histogram**: a metric type counting observations into buckets; enables percentiles.
- **`histogram_quantile()`**: the PromQL function that estimates a percentile from histogram buckets.
- **IAM Access Analyzer**: the AWS tool that finds external access, validates policies, and can generate least-privilege policies.
- **`ignore-unfixed`**: a Trivy option to skip vulnerabilities with no available fix.
- **Inhibition**: suppressing some alerts while a related bigger alert fires.
- **ipBlock**: a NetworkPolicy rule allowing an IP range (CIDR).
- **Jaeger / Tempo / OpenTelemetry**: tracing tools (the third pillar); not used this week.
- **kube-prometheus-stack**: the Helm chart installing Prometheus, Alertmanager, Grafana, exporters and default rules.
- **kube-state-metrics**: exports the state of Kubernetes objects (restarts, replicas…).
- **Label (metric)**: a key="value" pair on a metric; each combination is a separate series.
- **Last accessed (IAM)**: shows which services a role really used, and when.
- **Latency**: how long a request takes. Golden signal.
- **`le`**: "less than or equal": the bucket boundary label in histograms.
- **Least privilege**: only the permissions actually needed.
- **Loki**: a log storage system from the Grafana project; a later topic.
- **Median (p50)**: the middle value: half are faster, half slower.
- **MFA (Multi-Factor Authentication)**: a second proof (phone code) as well as the password.
- **Metric**: a number measured over time.
- **`/metrics`**: the conventional URL where apps publish Prometheus metrics.
- **Middleware**: code that runs on every request in a web framework.
- **Monitoring vs observability**: answering known questions vs being able to answer new ones.
- **namespaceSelector**: a NetworkPolicy rule selecting whole namespaces by label.
- **NetworkPolicy**: Kubernetes firewall rules between pods.
- **node-exporter**: a DaemonSet exporting machine-level metrics.
- **Observability**: understanding a system's inside from its outputs.
- **Operator (Prometheus Operator)** _(Week 9)_: manages Prometheus/Alertmanager from CRDs.
- **Percentile (pXX)**: the value XX% of observations are at or below (p95, p99).
- **Pin (by SHA)**: reference an exact commit so the code can't change underneath you.
- **Policy simulator (IAM)**: tests whether a role would be allowed an action.
- **PodMonitor**: like a ServiceMonitor but selects pods directly.
- **Prometheus**: the metrics collector, time-series database and rule engine.
- **PrometheusRule**: the CRD holding alert rules.
- **PromQL**: Prometheus's query language.
- **`prom-client`**: the standard Prometheus client library for Node.js.
- **Pull model (scraping)**: Prometheus fetches `/metrics` from targets on a schedule.
- **Range vector**: a series over a time window, e.g. `[5m]`.
- **`rate()` / `increase()`**: per-second rate / total increase of a counter over a window.
- **Receiver**: an Alertmanager destination (Discord, Slack, email, or "null" to discard).
- **Regex (regular expression)**: a text pattern (`"5.."` = 500–599).
- **Request rate**: requests per second. Golden signal "traffic".
- **Resolved**: the notification sent when an alert stops firing.
- **Retention**: how long Prometheus keeps data.
- **Route (Alertmanager)**: rules deciding which receiver gets which alerts (by label matchers).
- **Runbook**: step-by-step response guide for a specific alert.
- **SARIF**: a standard file format for scanner results (GitHub's Security tab reads it).
- **Saturation**: how full a resource is (CPU, memory). Golden signal.
- **Scrape / scrape interval / target**: fetching `/metrics` / how often / what's fetched.
- **ServiceMonitor**: the CRD telling Prometheus which Services to scrape.
- **Severity**: how serious a finding or alert is (LOW…CRITICAL; warning/critical).
- **Sidecar (Grafana dashboards)** _(Week 9 sidecar)_: a helper container loading dashboards from labelled ConfigMaps.
- **Silence**: a temporary mute for matching alerts.
- **SLI / SLO / SLA**: measured indicator / internal target / customer promise.
- **SRE (Site Reliability Engineering)**: Google's discipline for running reliable services.
- **Supply-chain attack**: compromising a tool or dependency that others use, to attack them (e.g. the Trivy action, March 2026).
- **Time series**: one metric + one label combination, as values over time.
- **`.trivyignore`**: the file of accepted CVEs (with reasons) that Trivy skips.
- **Trivy**: Aqua Security's open-source vulnerability and misconfiguration scanner.
- **TSDB (time-series database)**: a database optimised for timestamped values.
- **Vulnerability**: a security flaw that could be exploited.
- **Working set (memory)**: memory in active use that can't be reclaimed. What OOM decisions use.

## Sources

- [kube-prometheus-stack chart (prometheus-community)](https://github.com/prometheus-community/helm-charts/tree/main/charts/kube-prometheus-stack)
- [Prometheus documentation: PromQL, metric types, alerting rules](https://prometheus.io/docs/)
- [Alertmanager configuration (incl. discord_configs)](https://prometheus.io/docs/alerting/latest/configuration/)
- [Trivy documentation](https://trivy.dev/) and [trivy-action](https://github.com/aquasecurity/trivy-action)
- [Aqua: Trivy supply chain attack, what you need to know](https://www.aquasec.com/blog/trivy-supply-chain-attack-what-you-need-to-know/) and [GHSA-69fq-xp46-6x23](https://github.com/aquasecurity/trivy/security/advisories/GHSA-69fq-xp46-6x23)
- [Google SRE book: Monitoring Distributed Systems (four golden signals)](https://sre.google/sre-book/monitoring-distributed-systems/)
- [Kubernetes NetworkPolicies](https://kubernetes.io/docs/concepts/services-networking/network-policies/) and [EKS network policies with the VPC CNI](https://docs.aws.amazon.com/eks/latest/userguide/cni-network-policy.html)
- [IAM Access Analyzer](https://docs.aws.amazon.com/IAM/latest/UserGuide/what-is-access-analyzer.html)
