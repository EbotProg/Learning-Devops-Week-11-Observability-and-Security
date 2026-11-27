#!/usr/bin/env bash
# Run in AWS CloudShell. Creates what the GitHub pipeline needs to push images:
#   1. two ECR repositories
#   2. the GitHub OIDC identity provider in IAM (if missing)
#   3. an IAM role GitHub Actions can assume, restricted to ONE repo + ONE branch
#      (fixes the Week 8 audit finding: the old trust policy used wildcards)
set -euo pipefail
REGION=eu-north-1
ACCOUNT=$(aws sts get-caller-identity --query Account --output text)
OWNER=EbotProg
REPO=Learning-Devops-Week-3-Docker-Deep-Dive
BRANCH=master
ROLE=github-actions-week11-ecr-push

echo "== 1. ECR repositories"
for r in crud-nextjs-frontend crud-parse-server-backend; do
  aws ecr describe-repositories --region $REGION --repository-names $r >/dev/null 2>&1 \
    && echo "exists: $r" \
    || aws ecr create-repository --region $REGION --repository-name $r \
         --image-scanning-configuration scanOnPush=true --query repository.repositoryUri --output text
done

echo "== 2. GitHub OIDC provider"
PROVIDER_ARN="arn:aws:iam::${ACCOUNT}:oidc-provider/token.actions.githubusercontent.com"
if aws iam get-open-id-connect-provider --open-id-connect-provider-arn "$PROVIDER_ARN" >/dev/null 2>&1; then
  echo "exists: $PROVIDER_ARN"
else
  aws iam create-open-id-connect-provider \
    --url https://token.actions.githubusercontent.com \
    --client-id-list sts.amazonaws.com \
    --thumbprint-list 6938fd4d98bab03faadb97b34396831e3780aea1 >/dev/null
  echo "created: $PROVIDER_ARN"
fi

echo "== 3. IAM role (trust = this repo + this branch only)"
cat > /tmp/trust.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [{
    "Effect": "Allow",
    "Principal": { "Federated": "${PROVIDER_ARN}" },
    "Action": "sts:AssumeRoleWithWebIdentity",
    "Condition": {
      "StringEquals": { "token.actions.githubusercontent.com:aud": "sts.amazonaws.com" },
      "StringLike": {
        "token.actions.githubusercontent.com:sub": [
          "repo:${OWNER}/${REPO}:ref:refs/heads/${BRANCH}",
          "repo:${OWNER}@*/${REPO}@*:ref:refs/heads/${BRANCH}"
        ]
      }
    }
  }]
}
EOF
# Two sub patterns: GitHub's classic format and the newer format with immutable
# owner/repo IDs (owner@id/repo@id) that your account used in Week 8. The owner,
# repo and branch are exact in both; only the numeric IDs are wildcarded.

cat > /tmp/perms.json <<EOF
{
  "Version": "2012-10-17",
  "Statement": [
    { "Effect": "Allow", "Action": "ecr:GetAuthorizationToken", "Resource": "*" },
    { "Effect": "Allow",
      "Action": [ "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage",
                  "ecr:InitiateLayerUpload", "ecr:UploadLayerPart",
                  "ecr:CompleteLayerUpload", "ecr:PutImage" ],
      "Resource": [
        "arn:aws:ecr:${REGION}:${ACCOUNT}:repository/crud-nextjs-frontend",
        "arn:aws:ecr:${REGION}:${ACCOUNT}:repository/crud-parse-server-backend"
      ] }
  ]
}
EOF

if aws iam get-role --role-name $ROLE >/dev/null 2>&1; then
  aws iam update-assume-role-policy --role-name $ROLE --policy-document file:///tmp/trust.json
else
  aws iam create-role --role-name $ROLE --assume-role-policy-document file:///tmp/trust.json >/dev/null
fi
aws iam put-role-policy --role-name $ROLE --policy-name ecr-push-two-repos --policy-document file:///tmp/perms.json

echo
echo "DONE. In the Week 3 repo → Settings → Secrets and variables → Actions → Variables set:"
echo "  AWS_ROLE_ARN = arn:aws:iam::${ACCOUNT}:role/${ROLE}"
echo "  PUSH_ENABLED = true"
echo "  PARSE_SERVER_URL = https://w9.ebotprog.ink/parse"
