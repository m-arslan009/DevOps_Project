# TaskBoard release and runtime

## GitHub

[Pull request #1](https://github.com/m-arslan009/DevOps_Project/pull/1) is the Phase 4 review. Protected main requires one approval and existing checks 2 through 10. Check 1 validates the commit and changed whitespace before Gitleaks, so a failure blocks every downstream required check. SonarCloud and Snyk still fail the pipeline on their configured thresholds. Dependabot is unchanged.

A push to protected main runs the same gates. Stage 11 downloads the exact build artifact that stage 10 scanned, verifies both archive checksums and converts each archive to a registry manifest without rebuilding its filesystem or image configuration. It publishes `sha-<commit>` and `v<package-version>-ci.g<commit>` to the same digest and compares the registry digest with the local manifest digest. The SemVer prerelease suffix makes each version tag unique for an immutable per-merge release. Rerun failed jobs to reuse a successful build artifact. If a full rebuild of the same commit produces a different digest, immutability rejects the collision. The publish job also saves a 90-day GitHub receipt with both digests.

Stage 11 assumes `taskboard-github-publish` through GitHub OIDC. Stage 12 and manual rollback assume `taskboard-github-deploy`. The trust policies require `sts.amazonaws.com` and the exact `repo:m-arslan009@95533812/DevOps_Project@1476345428:ref:refs/heads/main` subject. GitHub includes the immutable owner and repository IDs. Confirm the current prefix with the GitHub Actions OIDC customization API before rebuilding. The EC2 role `taskboard-ec2` pulls the resulting digests using its instance profile. The deployment role can refresh the existing group and cannot launch a runtime stack or publish images.

Repository variables are `AWS_REGION`, `AWS_ACCOUNT_ID`, `AWS_IMAGE_PUBLISH_ROLE_ARN`, `AWS_DEPLOY_ROLE_ARN`, `ECR_REGISTRY`, `BACKEND_REPO`, `FRONTEND_REPO`, `ASG_NAME`, `RUNTIME_ENABLED` and, once available, `ALB_URL`. Existing SonarCloud and Snyk settings remain required. AWS credentials and database passwords require no GitHub secrets.

## Sydney runtime

| Item | Configuration |
| --- | --- |
| Region and stack | `ap-southeast-2`, `taskboard-phase3-foundation` |
| Registry repositories | `taskboard-backend`, `taskboard-frontend` |
| Launch template and group | `taskboard-app`, `taskboard-asg` |
| ALB targets | `taskboard-frontend` on 8080 at `/health`, `taskboard-backend` on 3000 at `/ready` |
| Parameter Store | `/taskboard/backend/image-tag` is the desired release and `/taskboard/backend/previous-tag` is the last verified release. Each holds a JSON object with tag and both digests. |
| Database and logs | Secrets Manager `taskboard/db`, retained RDS snapshots, and existing `/taskboard/backend` and `/taskboard/frontend` log groups |

The renderer augments the existing foundation template. It embeds the source-controlled production Compose and launch scripts. The prepared stage adds a NAT host, private application routes, an internet-facing ALB, and private encrypted Single-AZ PostgreSQL with a generated secret. The active stage uses the existing ASG across both application subnets with min 2 and max 4, ELB health checks and CPU target tracking. The frontend target serves the site and the backend target serves `/api` and `/api/*`. App hosts have no public IP or SSH. The backend applies migrations before reporting ready and connects to RDS over verified TLS. The database owner is scoped to this dedicated instance. The single NAT host and Single-AZ database are availability limits.

## First release and activation

1. Confirm the selected Region in AWS Settings, the Free plan, amount due, shared credit balance and eligible services. Review the project budget and estimated runtime for the intended grading window. The $35 budget is an alert. [AWS Free plan](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/free-tier-plans.html) · [Available services](https://docs.aws.amazon.com/accounts/latest/reference/supported-services-sign-up-new.html#supported-services-free-tier)
2. Keep `RUNTIME_ENABLED=false` as the first successful main CI run authenticates and publishes. Verify both ECR repositories and tags, the published receipt, and the actual digest readbacks. Existing ASG capacity should still be zero.
3. In an AWS-authenticated shell with Node, AWS CLI and jq, run the renderer from the repository root. Pass an issued regional ACM certificate if one exists. Use the ALB's HTTP address only with disposable grading data because the demonstration API is public and unauthenticated.

   ```bash
   export AWS_PROFILE=stack-of-dreams AWS_REGION=ap-southeast-2 AWS_DEFAULT_REGION=ap-southeast-2
   node infra/render-runtime.mjs > /tmp/taskboard-runtime.json
   cfn-lint -r "$AWS_REGION" -t /tmp/taskboard-runtime.json
   aws cloudformation validate-template --template-body file:///tmp/taskboard-runtime.json
   aws cloudformation deploy --stack-name taskboard-phase3-foundation \
     --template-file /tmp/taskboard-runtime.json --capabilities CAPABILITY_NAMED_IAM \
     --parameter-overrides RuntimeStage=prepared --no-execute-changeset
   ```

   Inspect the change set. Confirm the 38 foundation resources are preserved and capacity stays zero. Execute it only after the financial check and the first successful Stage 11. Wait for `UPDATE_COMPLETE` before the next update. Check that NAT routing, the ALB listeners, the RDS instance, and the secret attachment are ready. The `prepared` stage has billable resources, so proceed promptly.
4. Seed the release using the digests from Stage 11. The script refuses to seed a group with nonzero capacity.

   ```bash
   export ASG_NAME=taskboard-asg BACKEND_REPO=taskboard-backend FRONTEND_REPO=taskboard-frontend
   export EXPECTED_BACKEND=<verified-backend-digest> EXPECTED_FRONTEND=<verified-frontend-digest>
   SEED_RELEASE=true bash scripts/deploy.sh sha-<verified-main-commit>
   ```

5. Create and inspect the next change set with `RuntimeStage=active` and the same template and certificate setting. Execute it, wait for both target groups, and verify SSM and the public ALB. Set `ALB_URL` to the verified base URL, then set `RUNTIME_ENABLED=true`. Rerun the rolling-deploy job of the corresponding latest-main release. Initial activation verifies the seeded release without an unnecessary second refresh. If this fails, investigate or return to `prepared` to take the instance fleet down. An initial failure has no verified release to restore.
6. Verify two private instances, health in both target groups, SSM Online, frontend and backend health, API version, and task create/read/delete. Use SSM without displaying the secret or dumping the environment. Confirm both instances read the same disposable task against the shared DB, then delete it. Preserve evidence outside the Git repository.

## Rollouts and teardown

Stage 12 serializes against manual rollback. It verifies the two published digests before setting the desired release and starts a launch-before-terminate instance refresh. It requires healthy ASG members in both target groups, SSM Online, and a smoke test before recording the release as verified. If the refresh or tests fail, the last verified release is restored through a second refresh and checked. A recovery leaves the failed workflow red. Manual rollback accepts a release SHA or semantic version tag and verifies its GitHub publishing receipt and both ECR digests before using the same path. The selected receipt must still be available. The database schema must remain compatible with the known-good application version.

After two releases have been verified, dispatch the Rollback workflow with the earlier release tag and **Verify automatic restore** selected. It verifies the candidate's real health and then deliberately fails the release check before promotion. The workflow should report failure and verify restoration of the current release. Dispatch the same earlier tag with the test option cleared to verify manual rollback. Both paths reuse published digests and leave shared database data in place.

For teardown, set `RUNTIME_ENABLED=false` and wait for any in-progress deployment. Change to `prepared` to remove app capacity, then inspect the `inactive` change set to remove working NAT, ALB, database and secret resources while retaining the foundation. CloudFormation creates and retains a DB snapshot. Decide whether to keep that snapshot and ECR images before removing billable retained data. If reactivating after database removal, verify desired and last-verified release parameters against the new database and use a reviewed restoration plan for any data the user chose to retain.

Where screenshots are still needed, use the GitHub PR and Actions pages, [AWS Settings Billing](https://settings.aws.com/billing), [AWS Budgets](https://console.aws.amazon.com/costmanagement/home#/budgets), [Sydney CloudFormation](https://ap-southeast-2.console.aws.amazon.com/cloudformation/home?region=ap-southeast-2#/stacks) and [Sydney ECR](https://ap-southeast-2.console.aws.amazon.com/ecr/repositories?region=ap-southeast-2). Crop unrelated tabs and redact identifiers and notification addresses in evidence shared outside the project.

## First deployment record

On November 30, 2026, protected main release `3b911550b408076b427cb9b34836d43ac7063886` passed all twelve pipeline stages. The deployment job verified both private hosts, both target groups, SSM, frontend and backend health, the released commit, and a PostgreSQL-backed task write and deletion. The runtime runs in the existing Sydney stack. [First live main workflow](https://github.com/m-arslan009/DevOps_Project/actions/runs/46401340668/attempts/3)

The commissioning endpoint is [TaskBoard on the Sydney ALB](http://taskbo-Publi-oYMn3dqomT4r-1297122177.ap-southeast-2.elb.amazonaws.com). No regional ACM certificate was configured for commissioning. The public HTTP demo is for disposable grading data. Removing the runtime removes this endpoint.
