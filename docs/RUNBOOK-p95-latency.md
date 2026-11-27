# Runbook: `CrudHighP95Latency`

**Alert:** backend p95 latency > **1 s** for **5 min** · **Severity:** warning · **Owner:** Ebot
**Dashboard:** Grafana → *CRUD – Golden Signals* · **Alert channel:** Discord #alerts

> **Rule of thumb:** *stop the pain first, find the cause second.* Most incidents come from a recent change, so check that **before** anything else, and roll back if it matches.

---

### 0. Acknowledge (1 min)
- Post in Discord: "Looking at p95 latency, <your name>". Note the time the alert fired.

### 1. Is it real, and how bad? (2 min)
Grafana → *CRUD – Golden Signals*, last 1 h:

| Look at | If… | Then |
|---|---|---|
| **p95 latency** | already back under 1 s | Short spike → watch 15 min, note it, stop |
| **Error rate %** | also rising (> 5%) | Treat as an outage → go straight to step 3 (rollback) |
| **Request rate** | jumped up | Load spike → step 4 (saturation) first |

### 2. Did something just change? (2 min)
Most incidents start with a change.
- ArgoCD → `crud` → **History and Rollback**: a sync in the last hour?
- `git log --oneline -5` in the Week 9 repo (chart / `values-prod.yaml`).
- `kubectl rollout history deployment/backend -n crud`

**A change lines up with when the latency rose → step 3.** Otherwise → step 4.

### 3. Mitigate: roll back the change (5 min)
```bash
git revert <bad-commit> --no-edit && git push     # ArgoCD redeploys the previous version
```
- Click **Refresh** in ArgoCD → wait for **Synced + Healthy**.
- Watch p95 for 10 min. **Back under 1 s → done**: open an issue for the bad change and stop here.

### 4. Is the backend saturated? (3 min)
```bash
kubectl top pods -n crud
kubectl get hpa -n crud
kubectl get pods -n crud
```

| Sign | Meaning | Action |
|---|---|---|
| Grafana pod CPU near/above its request, or memory near its limit (512 Mi) | Pods are overloaded | Scale: raise replicas/HPA max **in Git**, push |
| Frontend HPA `REPLICAS = MAXPODS` | The autoscaler has hit its ceiling | Raise `maxReplicas` in Git |
| Pods `Pending` | No room on the nodes | Add a node (node group max / Karpenter) |
| `RESTARTS` rising or `OOMKilled` | Crashes or memory limit | `kubectl describe pod`, check logs, raise the limit in Git if justified |

### 5. Is a dependency slow? (3 min)
- **MongoDB Atlas** → Metrics: query time, connections, CPU spiking?
- Backend logs:
  ```bash
  kubectl logs -n crud deploy/backend --since=15m | grep -iE "timeout|ECONN|slow|error"
  ```
- Atlas is slow → check the Atlas status page, recent index or schema changes, and the slow-query log.
- Connection errors → was the NAT IP removed from the Atlas allow-list?

### 6. One pod or all of them? (2 min)
Prometheus / Grafana Explore, average latency **per pod**:
```promql
sum by (pod) (rate(http_request_duration_seconds_sum{namespace="crud",job="backend"}[5m]))
  / sum by (pod) (rate(http_request_duration_seconds_count{namespace="crud",job="backend"}[5m]))
```
- **One pod is much slower** → delete it; the Deployment replaces it:
  ```bash
  kubectl delete pod <pod> -n crud
  ```
  The other pod keeps serving (`maxUnavailable: 0`).

### 7. Escalate
- No cause after **30 min**, or error rate > 5% → escalate to <name / channel>. Share what you checked and the timeline.

### 8. After the incident
- Post "resolved" in Discord. The alert's own RESOLVED message confirms it.
- Write a short post-incident review: **timeline · cause · fix · how to prevent it** (e.g. a new alert, a test, a capacity change).

---

**Known measurement limit:** the latency histogram's smallest bucket is 50 ms, so anything faster shows as ~47.5 ms. That doesn't affect this alert (threshold 1 s), but add smaller buckets before using p95 for fine-grained performance work.
