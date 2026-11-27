# IAM least-privilege audit (Weeks 8–11)

**Question for every identity:** *what can it do, versus what does it need to do?*
**Tools used:** IAM console (Trust relationships / Permissions / Last accessed), CloudFormation (what eksctl created), `aws sts get-caller-identity`.

| # | Identity | Should be able to | Finding | Risk | Fix / status |
|---|---|---|---|---|---|
| 1 | **GitHub Actions OIDC role (Week 8)** | Push to 2 ECR repos, update 2 ECS services | Trust policy used wildcards: repo/owner IDs `"*"` and `sub` `repo:EbotProg@*/…@*:*` → **any branch, tag or pull request** could assume it | High: a workflow on any branch could deploy to production | ✅ **Fixed (Week 11):** new role `github-actions-week11-ecr-push`. Trust = `aud sts.amazonaws.com` + `sub` = **this repo, branch `master` only**. Permissions = `ecr:GetAuthorizationToken` + push actions on **the 2 repository ARNs only** (no ECS: ArgoCD deploys now) |
| 2 | **Root user** | Account-level tasks only (billing, account settings) | CloudShell sessions ran as `arn:aws:iam::110566986807:root`, so **all cluster work was done as root** | High: root can't be restricted by IAM policies; a stolen session = the whole account | ⏳ **Open:** create an IAM Identity Center (or IAM) user with **MFA** and an admin/power-user permission set; keep root for account tasks only, with MFA |
| 3 | **My PC's IAM identity** | Lab admin | Given `AmazonEKSClusterAdminPolicy` (whole cluster) via an EKS access entry, to use port-forward | Medium (acceptable for a personal lab) | ⏳ In a team: namespace-scoped access policies (e.g. `AmazonEKSEditPolicy` on `crud`) instead of cluster admin |
| 4 | **External Secrets IRSA role (Week 9)** | Read **one** secret | `secretsmanager:GetSecretValue` + `DescribeSecret` on `arn:aws:secretsmanager:eu-north-1:*:secret:crud/backend-*`. Trust limited to `system:serviceaccount:external-secrets:external-secrets` | Low | ✅ Good. Possible tightening: replace `*` (account) with the account ID |
| 5 | **AWS Load Balancer Controller IRSA role (Week 9)** | Manage ALBs, target groups, listeners, security groups | AWS's official, well-known policy: broad by design (EC2/ELB actions on `*`) | Medium, accepted | ✅ Accepted: needed by the controller, maintained by AWS. Trust limited to `kube-system/aws-load-balancer-controller` |
| 6 | **EKS node role (Week 9)** | Join the cluster, pull from ECR, VPC CNI | Only the standard node policies. **No app permissions** on the nodes: the apps that need AWS use IRSA | Low | ✅ Good: this is exactly why IRSA was used |
| 7 | **Parse master key (app level)** | Admin API calls from trusted places | `MASTER_KEY_IPS = 0.0.0.0/0` (any IP may use the master key) | Medium | ⏳ Restrict to the cluster's pod/VPC range, or `127.0.0.1` if only server-side code uses it |
| 8 | **Discord webhook URL (secret)** | Post alerts | Exposed in a chat transcript during setup | Low–medium (spam or fake alerts) | ⏳ Rotate the webhook (delete and recreate in Discord), then update `monitoring-secrets.yaml` |

## Before and after: the GitHub OIDC trust policy

**Before (Week 8):**
```json
"StringLike": { "token.actions.githubusercontent.com:sub": "repo:EbotProg@*/Learning-Devops-Week-3-Docker-Deep-Dive@*:*" }
```
The final `:*` = any ref (any branch, tag, pull request).

**After (Week 11):**
```json
"StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com" },
"StringLike": { "token.actions.githubusercontent.com:sub": [
  "repo:EbotProg/Learning-Devops-Week-3-Docker-Deep-Dive:ref:refs/heads/master",
  "repo:EbotProg@*/Learning-Devops-Week-3-Docker-Deep-Dive@*:ref:refs/heads/master" ] }
```
Exact owner, repo and branch. The only wildcard is GitHub's numeric owner/repo IDs, in the newer token format. Evidence: `screenshots/W11-10a-oidc-role-trust-policy-repo-branch-only.png`.

## Recommended next steps
1. Stop using root: Identity Center user + MFA (finding 2).
2. Turn on **IAM Access Analyzer** (free external-access findings plus policy validation), and review **Last accessed** on each role every quarter.
3. Delete the old Week 8 GitHub role (wildcard trust) if it still exists.
4. Narrow the master-key IPs (finding 7) and rotate the webhook (finding 8).
