# TaskBoard AWS foundation

The Sydney foundation is defined in [phase3-foundation.json](../infra/phase3-foundation.json). It models preparation on the AWS Free plan. A separate runtime change will add resources that consume credits once images, schema, account eligibility, and grading timing are verified. Use the existing `stack-of-dreams` profile, which resolves to the **DevOps-project** AWS project in `ap-southeast-2`.

AWS verified the existing stack `taskboard-phase3-foundation` at `CREATE_COMPLETE` on November 30, 2026. Inspect the existing stack before applying changes. Avoid creating another foundation or changing the ASG capacity until the release and runtime prerequisites are ready.

## Network and launch settings

| Tier | ap-southeast-2a | ap-southeast-2b | Routing |
|---|---|---|---|
| Public | 10.0.1.0/24 | 10.0.2.0/24 | Internet gateway |
| Application | 10.0.11.0/24 | 10.0.12.0/24 | S3 gateway endpoint and VPC local. Add a default route to the NAT instance only at activation. |
| Database | 10.0.21.0/24 | 10.0.22.0/24 | VPC local only |

VPC CIDR is `10.0.0.0/16`. Automatic public IPv4 assignment is off in all subnets. When activated, the ALB accepts public HTTP and forwards to private frontend port `8080` and private backend port `3000`. The target groups use `/health` and `/ready` respectively. The app security group accepts only the ALB security group on those ports. The database group accepts PostgreSQL `5432` only from the application group. Session Manager is the administration path. The launch template uses x86-64 Amazon Linux 2023, `t3.micro`, standard CPU credits, encrypted 20 GiB gp3 and required IMDSv2. The app instances have no public IPv4 addresses or SSH key pair.

The launch template contains the existing `infra/user-data.sh` content. When changing that script, synchronize the template copy and review it before activation. Bootstrap requires successful HTTPS egress, existing immutable image tags, the two SSM image-tag parameters, and a restricted `taskboard/db` secret with the shared RDS PostgreSQL endpoint. Keep the ASG at zero in all three capacity fields until these dependencies are ready.

## Registry and IAM

`taskboard-frontend` and `taskboard-backend` use AES-256 and immutable tags. Publish the same verified image digest under its commit SHA and semantic version. Retain current and rollback images. The template sets scan-on-push as defense in depth. The CI image scan remains the gate before publishing.

| Role | Trust | Scoped access |
|---|---|---|
| `taskboard-github-publish` | Exact `m-arslan009/DevOps_Project` main ref and STS audience | Upload and read metadata in the two ECR repositories |
| `taskboard-github-deploy` | Same protected main ref and audience | Read image metadata, maintain four release parameters, and refresh only `taskboard-asg` |
| `taskboard-ec2` | EC2 service | Pull project images, register with SSM, read current release parameters and the app DB secret, and write scoped logs and metrics |

The existing GitHub provider is reused. The local `Verify AWS OIDC` workflow uses only STS caller identity. It runs manually from `main` after a reviewed merge with `AWS_REGION`, `AWS_ACCOUNT_ID`, `AWS_IMAGE_PUBLISH_ROLE_ARN`, and `AWS_DEPLOY_ROLE_ARN` set. The existing deployment workflow still uses the deploy role for publishing. Update that split in Phase 4 before enabling delivery. Do not assign the publishing role to a read-only diagnostic workflow.

## Deployment and verification

Use AWS CLI in Sydney to validate the template and create a CREATE change set for stack `taskboard-phase3-foundation` with `CAPABILITY_NAMED_IAM` and `DO_NOTHING` if stack creation fails. Review the change set to confirm it only adds the foundation resources. Execute it and wait for `CREATE_COMPLETE`. Read back stack resources and verify actual subnet attributes, security group rules, ECR settings, launch template, role trust, and ASG capacity. The default VPC and any resources from other projects are outside this deployment.

The ASG intentionally uses EC2 health checks with no load balancer attachment during staging. In the runtime phase, add the ALB and its default and `/api/*` rules, attach both target groups, set ELB health checks and an observed bootstrap grace period, configure target tracking, and then set minimum and desired to two. Keep maximum at four for the short grading tests. Confirm NAT and SSM connectivity from each AZ, initialize the private RDS schema once, confirm both replicas use the same DB, and run smoke tests before publishing a live URL.

Use [nat-user-data.sh](../infra/nat-user-data.sh) for the future dedicated `t4g.micro` NAT host. Select an eligible arm64 Amazon Linux 2023 AMI, place the host in the public A subnet with one public IPv4 and the NAT security group, and disable EC2 source/destination checks on that host only. The script enables IPv4 forwarding and restricts new forwarded traffic to HTTPS from the two application subnets. Verify that the service is active and that app hosts can reach the required AWS and bootstrap endpoints before adding or relying on the private default routes. Route each application subnet to the NAT host. Leave database routing local. If the NAT host is replaced, update both application routes to the replacement after confirming forwarding is active.

The single NAT instance is an outbound availability risk. The Single-AZ PostgreSQL writer is a separate database availability risk. Reserve credits for the actual grading interval. A budget alert notifies and cannot stop spending. After grading and with approval, remove the future runtime first, keeping any approved final backup. The registry and application log groups have explicit retention on stack deletion and need a separate cleanup decision.
