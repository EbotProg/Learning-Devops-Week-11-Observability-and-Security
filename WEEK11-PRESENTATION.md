# Week 11 presentation sheet: Observability & Security (DevSecOps)

## Opening (say this)
> "Two goals: **know something is broken before a user tells me**, and **stop shipping vulnerable containers**. I added a security gate to the pipeline that blocked 62+ known vulnerabilities, including a critical remote-code-execution bug, and fixed them all. Then I deployed Prometheus and Grafana, built a dashboard of the four golden signals, and proved two alerts fire into Discord and resolve by themselves."

## Part 1: the security gate (DevSecOps)

| # | Say | Show |
|---|---|---|
| 1 | "The pipeline now **builds, scans, then pushes**. Before, it pushed first. Trivy fails the job on any HIGH or CRITICAL vulnerability that has a fix, so a vulnerable image **never reaches ECR**." | pipeline diagram (README §2.1) |
| 2 | "First run: **blocked**. The frontend had 15 findings, including a **critical unauthenticated remote code execution** in Next.js. The backend had 47, plus OS-level ones." | 01, 03, 04, 05, 06 |
| 3 | "Fixes: upgraded Next.js; **removed npm from the runtime image** (half the findings were in the npm tool, not my app); moved to a patched Alpine; and made the backend image actually **use the lock file**, which it hadn't been." | README §2.3 table |
| 4 | "Two findings needed a major Parse Server upgrade, but my server never exposes GraphQL, where they live. I **documented them as accepted risks** with a reason and review date, instead of turning the gate off." | `.trivyignore` |
| 5 | "Final run: all green, images pushed, tagged with the commit SHA." | W11-09, W11-11 |

**The story they'll remember:** *"In March 2026 the Trivy GitHub Action itself was hacked: attackers moved 76 of its version tags to code that stole CI secrets. So I pinned it to an exact **commit SHA**, which can't be moved. The scanner protects my images; pinning protects the scanner."*

## Part 2: observability

| # | Say | Show |
|---|---|---|
| 6 | "kube-prometheus-stack: one Helm chart for Prometheus, Alertmanager and Grafana." | — |
| 7 | "My backend didn't report request metrics, so I added a small library that times every request and serves `/metrics`. I switched scraping on **with a Git commit**: ArgoCD created the ServiceMonitor. Both pods scraped, 2/2 UP." | W11-12a, W11-12 |
| 8 | "The dashboard is the **four golden signals**: traffic (request rate), errors (5xx %), latency (p95), saturation (CPU, memory)." | W11-14 |
| 9 | "Alert 1: a pod crashing repeatedly → **FIRING in Discord at 04:46, RESOLVED at 04:56**, no human involved." | 🎥 W11-alert-demo, W11-16, W11-17 |
| 10 | "Alert 2: I switched on a failing test route through Git, sent traffic → error rate 99% → **critical alert in Discord**, then resolved." | W11-18, W11-19, W11-19b |
| 11 | "And a **runbook** for the latency alert: what to check, in order. Recent change first (roll back with git revert), then saturation, then the database, then one bad pod." | `docs/RUNBOOK-p95-latency.md` |

## Words you'll use, in one line each
- **Golden signals:** latency, traffic, errors, saturation (Google SRE).
- **p95:** 95% of requests were faster than this; shows what the slowest users feel, which an average hides.
- **Prometheus scrape:** Prometheus fetches `/metrics` from every pod every 30 s.
- **ServiceMonitor / PrometheusRule:** Kubernetes objects telling Prometheus what to scrape / when to alert.
- **Alertmanager:** groups alerts and sends them to Discord; also sends "resolved".
- **CVE:** the public ID of a known vulnerability. **Trivy** lists the CVEs inside an image.
- **Cardinality:** the number of distinct series. Never put IDs or URLs in metric labels.

## Numbers to remember
- Vulnerabilities: frontend **15 → 0**, backend **47 + OS → 0**, **2 accepted** with reasons
- Alert A: FIRING **04:46** → RESOLVED **04:56** · Alert B: error rate **~99%**, **critical**
- Prometheus targets **2/2 UP**, scrape **~7 ms**
- Load: **~330 req/s**, pod memory **~50–90 MiB**

## Two "why does it look like that?" answers (impressive if asked)
- **p95 stuck at 47.5 ms:** every request was under 50 ms, the smallest histogram bucket. Prometheus estimates inside the bucket: 0.95 × 50 = 47.5. It means "under 50 ms". Add smaller buckets to measure finer.
- **Error rate showed "No data" at first:** zero errors means nothing to divide. Correct, not broken.

## The IAM audit (extra credit)
- **Fixed:** the Week 8 GitHub role trusted **any branch**. Now it trusts one repo + one branch, and can only push to 2 ECR repos.
- **Found:** I worked as the **root user**. Next: an Identity Center user with MFA.
- **Accepted:** the Load Balancer Controller's broad policy (AWS-maintained, needed).

## Likely questions
| Q | A |
|---|---|
| Doesn't the gate slow every build? | About 12 s per image; the vulnerability database is cached |
| What if a CVE has no fix yet? | `ignore-unfixed`: nothing can be done by upgrading; tracked separately |
| Why not just ignore everything that fails? | Each exception needs a written reason and a review date, reviewed like code |
| Why route only `team=crud` to Discord? | The stack ships ~100 default rules; I kept the channel for our own alerts. In a team, defaults would go to a separate channel |
| Is `/metrics` public? | No. The Ingress only sends `/parse*` to the backend; Prometheus scrapes inside the cluster |

## Honest gaps
- **NetworkPolicies** written but not applied and tested before cleanup.
- The **latency alert** and runbook weren't exercised by a real slow incident.
- Next: image signing / SBOM, SARIF upload to GitHub Security, dashboard as code via ArgoCD, and closing the open IAM findings (root user, webhook rotation).
