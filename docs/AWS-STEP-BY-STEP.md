# AWS step by step

> For the current staged Sydney deployment, use [Phase 4 runtime and release](AWS-PHASE4.md). This document describes the earlier setup.

This is the part that has to be done in your own AWS account. The repo already contains the application, the pipeline, the IAM policies, the launch script, and the rollback scripts. Follow the sections in order. Each name below is the name to type into AWS. Changing a name means the scripts will not find the resource.

Region for every step: **US East (N. Virginia) / us-east-1**. Check the region menu in the top right before you create anything. A resource created in the wrong region is invisible to the pipeline.

Account example: GitHub owner `UmerNaseer1525`, repo `taskboard`. Use your real owner and repo in the trust policies.

## What you are building

A user hits an internet-facing load balancer in two public subnets. The balancer sends `/` to the frontend container and `/api/*` to the backend container. Those containers run on at least two instances, one subnet in each of two Availability Zones, and the instances are private. The backend talks to RDS Postgres, also private. GitHub Actions assumes a deploy role with OIDC, pushes immutable image tags to ECR, writes the tag to SSM, and replaces the instances. If the smoke test then fails, it writes the previous tag back and replaces them again.

The picture is `docs/architecture.svg`.

## What this costs if you leave it running

| Piece | Rough cost | Free tier? |
| --- | --- | --- |
| NAT Gateway | about $0.045 per hour, plus data | No |
| Load balancer | about $0.023 per hour | No |
| Two `t3.micro` instances | about $0.01 per hour each | Yes, for a new account, 750 hours per month |
| RDS `db.t3.micro`, single AZ, 20 GB | about $0.018 per hour | Yes, for a new account, 750 hours per month |
| Public IPv4 addresses | about $0.005 per hour each | No |

A full month left on is on the order of $60�$90, mostly the NAT gateway and the load balancer. Do the grading screenshots in one sitting if you can. Do not delete the stack until the instructor has graded it. Do delete it the day grades are posted. Section 20 is the teardown.

## 0. Safety rules

1. Turn on MFA for the AWS account root user, and for your IAM user if you have one. Search for **IAM**, open **Root user**, and enable an authenticator app.
2. Search for **Billing and Cost Management**, then **Budgets**, then **Create budget**.
   - Choose **Use a template** if you see it, otherwise **Customize**.
   - Budget type: **Cost**.
   - Name: `taskboard-monthly`.
   - Period: Monthly.
   - Amount: `20` USD.
   - Email: your own address.
   - Alert at 80% and at 100% forecasted, if the form asks.
3. Never create an access key for this project. The pipeline uses OIDC. If a tutorial tells you to run `aws configure` and paste a key, stop.
4. The RDS password must be 20 or more characters and only letters and digits. A `$`, `#`, quote, or space will break the file the instance writes at boot.
5. Search the top bar whenever a menu has moved. The service names in this guide are stable even when the console layout is not.

## 1. Network plan

VPC `taskboard-vpc`, CIDR `10.0.0.0/16`.

| Name | CIDR | Zone | Type | Why |
| --- | --- | --- | --- | --- |
| `taskboard-public-a` | `10.0.1.0/24` | `us-east-1a` | Public | Load balancer and the NAT gateway |
| `taskboard-public-b` | `10.0.2.0/24` | `us-east-1b` | Public | Second load balancer node |
| `taskboard-private-a` | `10.0.11.0/24` | `us-east-1a` | Private | Instances and RDS |
| `taskboard-private-b` | `10.0.12.0/24` | `us-east-1b` | Private | Instances and RDS |

One NAT gateway, in `taskboard-public-a`, serves both private subnets. A second NAT would be more resilient and about twice the NAT bill. The assignment asks for two zones and for low cost, so the group uses one NAT and says so.

Private instances have no public IP and no path in from the internet. They reach ECR, SSM, Secrets Manager, and package mirrors by going out through the NAT. The load balancer is the only inbound path, and only on ports 80 to the balancer, then 8080 and 3000 from the balancer to the instances.

## 2. Create the VPC and subnets

1. Search **VPC** and open it. Confirm **us-east-1**.
2. **Your VPCs ? Create VPC**.
3. VPC only. Name: `taskboard-vpc`. IPv4 CIDR: `10.0.0.0/16`. No IPv6. Create.
4. Open the VPC. **Actions ? Edit VPC settings**. Enable **DNS hostnames**. Save. DNS resolution is already on. Hostnames are required so the RDS endpoint resolves inside the VPC.
5. **Subnets ? Create subnet**. Pick `taskboard-vpc`. Create all four subnets from the table above. For each one set the name, the Availability Zone, and the CIDR.

## 3. Internet gateway and NAT

1. **Internet gateways ? Create**. Name: `taskboard-igw`.
2. Select it. **Actions ? Attach to VPC**. Choose `taskboard-vpc`.
3. **Elastic IPs ? Allocate**. Use Amazon's pool, the default region scope. Name the address `taskboard-nat-eip` with the tag editor if you see it.
4. **NAT gateways ? Create NAT gateway**.
   - Name: `taskboard-nat`.
   - Subnet: `taskboard-public-a`.
   - Connectivity: Public.
   - Elastic IP: the one you just allocated.
5. Create it and wait until the state is **Available**. This is the resource that starts costing money immediately.

## 4. Route tables

1. **Route tables ? Create**. Name: `taskboard-public-rt`. VPC: `taskboard-vpc`.
2. Open it. **Routes ? Edit routes ? Add route**. Destination `0.0.0.0/0`. Target: the internet gateway `taskboard-igw`. Save.
3. **Subnet associations ? Edit**. Associate `taskboard-public-a` and `taskboard-public-b`. Do not associate the private subnets.
4. Create a second route table named `taskboard-private-rt` in the same VPC.
5. Add a route `0.0.0.0/0` whose target is the NAT gateway `taskboard-nat`.
6. Associate `taskboard-private-a` and `taskboard-private-b` with this private table.

The main route table can stay associated with nothing important. Traffic follows the table explicitly associated with the subnet.

## 5. Security groups

Create all three in `taskboard-vpc`. Remove any rule you did not mean to add. **Do not add port 22 to anything.**

### `taskboard-alb-sg`

Inbound:

| Type | Port | Source |
| --- | --- | --- |
| HTTP | 80 | `0.0.0.0/0` |

Outbound: leave the default allow-all. The balancer must reach the instances.

### `taskboard-app-sg`

Inbound. For the source, choose the security group `taskboard-alb-sg`, not an IP.

| Type | Port | Source |
| --- | --- | --- |
| Custom TCP | 8080 | `taskboard-alb-sg` |
| Custom TCP | 3000 | `taskboard-alb-sg` |

Outbound: allow all, so the instance can use NAT for HTTPS and can reach RDS. There is still no inbound SSH.

### `taskboard-rds-sg`

Inbound:

| Type | Port | Source |
| --- | --- | --- |
| PostgreSQL | 5432 | `taskboard-app-sg` |

No other inbound rule.

## 6. Create the database

1. Search **RDS ? Create database**.
2. Standard create. Engine: **PostgreSQL**. Version: **16** (any 16.x the console offers).
3. Template: **Free tier** if it is available, otherwise **Dev/Test**.
4. DB instance identifier: `taskboard`.
5. Master username: `taskboard`.
6. Credentials: **Self managed**. Turn off "Manage master credentials in AWS Secrets Manager" for this screen. You will store the secret yourself in the next section so the name is exactly `taskboard/db`.
7. Master password: 20 or more letters and digits. Save it in a password manager. Do not put it in git, Slack, or a screenshot.
8. Instance: `db.t3.micro`. Storage: **20 GiB gp3**. Turn **off** storage autoscaling.
9. Connectivity:
   - Do not connect to an EC2 compute resource.
   - VPC: `taskboard-vpc`.
   - DB subnet group: create a new one if asked. Name `taskboard-db-subnets`. It must include `taskboard-private-a` and `taskboard-private-b` only.
   - Public access: **No**.
   - Security group: choose `taskboard-rds-sg` and remove `default`.
10. Availability Zone: No preference. Multi-AZ: **No**. Single-AZ keeps the bill down. The application tier is still in two zones. Say this in the report.
11. Monitoring: leave Enhanced monitoring and Performance Insights off if they add a charge.
12. Additional configuration:
    - Initial database name: `taskboard`. This box is easy to miss. If you skip it, the instance only has a `postgres` database and the app will not start.
    - Backup retention: 1 day.
    - Deletion protection: off, so section 20 can delete it.
13. Create the database. Wait until the status is **Available**. This often takes 10 minutes. Copy the **Endpoint**. It looks like `taskboard.xxxxxxxxxxxx.us-east-1.rds.amazonaws.com`.

## 7. Store the database secret

1. Search **Secrets Manager ? Store a new secret**.
2. Secret type: **Other type of secret**.
3. Open the **Plaintext** tab and replace the sample with this JSON. Use your endpoint and your password.

```json
{
  "username": "taskboard",
  "password": "PASTE_THE_RDS_PASSWORD",
  "host": "taskboard.xxxxxxxxxxxx.us-east-1.rds.amazonaws.com",
  "port": 5432,
  "dbname": "taskboard"
}
```

4. Encryption key: the default `aws/secretsmanager` key.
5. Secret name: `taskboard/db`. No extra prefix and no slash.
6. Rotation: disable automatic rotation.
7. Store.

The instance role is allowed to read a secret whose name starts with `taskboard/db`. A different name will fail at boot with `AccessDenied`.

## 8. Create the two image repositories

Search **ECR ? Create repository**. Create a **private** repository. Repeat so you have both names.

| Setting | Value |
| --- | --- |
| Name | `taskboard-backend`, then `taskboard-frontend` |
| Tag immutability | **Immutable** |
| Scan on push | On is fine. Trivy in GitHub is still the scan that gates the pipeline. |

Immutable means a tag can be pushed once. The pipeline tags every build `sha-<full git commit>` and, the first time it sees that version, `v1.0.0` from `backend/package.json`. It does not push `latest`. When you bump the app version, the new `v` tag is pushed. The old one stays.

## 9. Let GitHub assume roles

### Identity provider

1. Search **IAM ? Identity providers ? Add provider**.
2. Type: **OpenID Connect**.
3. Provider URL: `https://token.actions.githubusercontent.com`
4. Audience: `sts.amazonaws.com`
5. Add. The console fetches the thumbprint. You do not paste a thumbprint by hand.

### Deploy role

This role pushes images and rolls the fleet. Only `main` may assume it.

1. **IAM ? Roles ? Create role**.
2. Trusted entity: **Custom trust policy**.
3. Open `infra/iam/github-oidc-trust-deploy.json`. Replace `ACCOUNT_ID` and `REPOSITORY_OIDC_SUBJECT` with the exact subject issued to the protected main branch. For an immutable subject use the owner and repository IDs from GitHub Actions OIDC settings.
4. Skip attaching a managed policy. Click through to the name.
5. Role name: `taskboard-github-deploy`.
6. Create the role. Open it. **Add permissions ? Create inline policy ? JSON**. Paste `infra/iam/deploy-policy.json` with `ACCOUNT_ID` and `REGION` (`us-east-1`) replaced. Name the policy `taskboard-deploy`.

`ACCOUNT_ID` is the 12-digit number under your account name in the top right. It is not a secret, but it is specific to you.

### CI role

This role can look at ECR and cannot deploy. The pipeline's scan jobs do not need AWS at all. This role exists so CI and deploy are not the same permission.

1. Create a role the same way, using `infra/iam/github-oidc-trust-ci.json` as the trust policy.
2. Role name: `taskboard-github-ci`.
3. Inline policy from `infra/iam/ci-policy.json`, named `taskboard-ci-read`.
4. Copy both role ARNs. An ARN looks like `arn:aws:iam::123456789012:role/taskboard-github-deploy`.

### Instance role

1. **Create role**. Trusted entity: **AWS service ? EC2**.
2. Attach these managed policies:
   - `AmazonSSMManagedInstanceCore`
   - `CloudWatchAgentServerPolicy`
3. Role name: `taskboard-ec2`.
4. After it exists, add an inline policy from `infra/iam/ec2-policy.json`. Name it `taskboard-ec2-inline`.
5. Creating an EC2 role also creates an instance profile with the same name. You will select that profile on the launch template.

Screenshot the trust policy of `taskboard-github-deploy` for the submission. The `sub` condition should show your repo and `refs/heads/main`.

## 10. Tell GitHub who to assume

In the GitHub repo: **Settings ? Secrets and variables ? Actions ? Variables**. Add:

| Name | Value |
| --- | --- |
| `AWS_REGION` | `us-east-1` |
| `AWS_ACCOUNT_ID` | your 12-digit account id |
| `AWS_DEPLOY_ROLE_ARN` | ARN of `taskboard-github-deploy` |
| `AWS_CI_ROLE_ARN` | ARN of `taskboard-github-ci` |

Leave `ASG_NAME` and `ALB_URL` unset until the load balancer exists. If they are set too early, the deploy will refresh a group that is not there.

These values are not secrets. The role can only be assumed by this repo's `main` branch, which is what the trust policy enforces.

## 11. Push the first images

The instances cannot boot until ECR has a real tag. Push images before you create the Auto Scaling group.

1. On GitHub, open **Actions ? CD ? Run workflow**. Branch: `main`.
2. Wait for **11 Push image** to succeed. **12 Rolling deploy** also runs. With `ASG_NAME` empty it stores the SSM parameters and skips the refresh. That is the message in the log: `ASG_NAME is not set`.
3. In ECR, open both repositories. You should see a tag `sha-` plus 40 hex characters, and a tag `v1.0.0`.
4. In **Systems Manager ? Parameter Store** you should see:
   - `/taskboard/backend/image-tag`
   - `/taskboard/frontend/image-tag`

If the CD job fails on credentials, the usual cause is a trust policy `sub` that does not match `repo:<owner>/<repo>:ref:refs/heads/main`, or `ACCOUNT_ID` still sitting in the JSON.

Optional check of the CI role: **Actions ? CI read-only AWS check ? Run workflow**. It should print the caller identity and the two repositories. It should not be a required status check.

## 12. Launch template

1. Search **EC2 ? Launch templates ? Create**.
2. Name: `taskboard`. Check **Provide guidance** only if you want the warnings. Auto Scaling guidance can stay on.
3. AMI: **Amazon Linux 2023 AMI**, 64-bit (x86). Not the minimal AMI and not Amazon Linux 2. The user-data script uses `dnf install docker`.
4. Instance type: `t3.micro`.
5. Key pair: **Proceed without a key pair**.
6. Network settings: select security group `taskboard-app-sg`. Do not put a public IP setting that assigns one. The Auto Scaling group will launch into private subnets.
7. Storage: 8 GiB gp3 is enough.
8. Advanced details:
   - IAM instance profile: `taskboard-ec2`.
   - Metadata version: **V2 only** (required). Metadata hop limit: `1`.
   - User data: open `infra/user-data.sh` in Cursor and paste the whole file, from `#!/bin/bash` through the last line. The file must use LF line endings. If the bootstrap log later says `$'\r': command not found`, the paste converted to CRLF. Convert the file to LF and create a new template version.
9. Create the template.

What the script does, so you can debug it:

1. Installs Docker, the Compose plugin, Python, and the CloudWatch agent.
2. Reads the region and instance id from IMDSv2.
3. Logs in to ECR with the instance role.
4. Reads the image tags from SSM.
5. Reads `taskboard/db` and writes `/opt/taskboard/.env` as root-only.
6. Starts the compose stack and the memory metric.

The database table is created by the backend when it connects. You do not run SQL by hand.

## 13. Target groups

Search **EC2 ? Target groups ? Create**. Create two. Do not register instances. The Auto Scaling group will.

| Field | Frontend | Backend |
| --- | --- | --- |
| Target type | Instances | Instances |
| Name | `taskboard-frontend` | `taskboard-backend` |
| Protocol | HTTP | HTTP |
| Port | `8080` | `3000` |
| VPC | `taskboard-vpc` | `taskboard-vpc` |
| Protocol version | HTTP1 | HTTP1 |
| Health check protocol | HTTP | HTTP |
| Health check path | `/health` | `/ready` |
| Healthy threshold | 2 | 2 |
| Unhealthy threshold | 2 | 2 |
| Timeout | 5 seconds | 5 seconds |
| Interval | 30 seconds | 30 seconds |
| Success codes | `200` | `200` |

`/health` only proves the process is up. `/ready` runs `SELECT 1` against RDS, so a backend that cannot reach the database is taken out of rotation.

## 14. Load balancer

1. **EC2 ? Load balancers ? Create ? Application Load Balancer**.
2. Name: `taskboard-alb`. Scheme: **Internet-facing**. IP type: IPv4.
3. VPC: `taskboard-vpc`. Mappings: select `us-east-1a` and `us-east-1b`, and pick the **public** subnet in each.
4. Security group: `taskboard-alb-sg`. Remove `default`.
5. Listener: HTTP, port **80**. Default action: **Forward to** `taskboard-frontend`.
6. Create.

Then add the API rule:

1. Open `taskboard-alb`. **Listeners and rules ? HTTP:80**.
2. **Add rule**. Name: `api`. Priority: `10`.
3. Condition: **Path**. Value: `/api/*`.
4. Action: **Forward to** `taskboard-backend`.
5. Save.

Copy the load balancer **DNS name**. It looks like `taskboard-alb-123456789.us-east-1.elb.amazonaws.com`. The site URL is `http://` plus that name. There is no HTTPS certificate in this setup. Add one later only if the instructor requires a domain. HTTP is enough for the lab and avoids the certificate cost.

In GitHub variables, set:

| Name | Value |
| --- | --- |
| `ALB_URL` | `http://taskboard-alb-....elb.amazonaws.com` |

No trailing slash.

## 15. Auto Scaling group

1. **EC2 ? Auto Scaling groups ? Create**.
2. Name: `taskboard-asg`. Launch template: `taskboard`, latest version.
3. VPC: `taskboard-vpc`. Subnets: `taskboard-private-a` and `taskboard-private-b` only.
4. Load balancing: **Attach to an existing load balancer**. Pick both `taskboard-frontend` and `taskboard-backend`.
5. Health checks: turn **ELB** health checks on. Health check grace period: **300** seconds. The grace period covers image pull and the first database connection. A shorter grace period kills instances that are still booting.
6. Size: desired `2`, minimum `2`, maximum `4`.
7. Scaling policy: if the wizard forces a target-tracking policy, you will replace it in the next section. Skip instance scale-in protection.
8. Do not enable a capacity reservation or a warm pool.
9. Create. Wait until both instances are **InService** and both target groups show **healthy**. The first boot can take several minutes.

If an instance stays unhealthy:

1. **Systems Manager ? Session Manager ? Start session** on that instance. This is the remote shell. There is no SSH.
2. Run `sudo tail -n 80 /var/log/taskboard-bootstrap.log`.
3. Typical lines and what they mean:
   - `AccessDenied` on ECR: the instance role is missing the inline policy, or the repository name differs.
   - `AccessDenied` on Secrets Manager: the secret is not named `taskboard/db`.
   - `ParameterNotFound`: section 11 did not run, so no image tag exists.
   - `password authentication failed`: the secret password does not match RDS.
   - `database "taskboard" does not exist`: the initial database name was left blank.
   - Container exits on TLS: the secret host must be the RDS endpoint, and `DB_SSL` is set by the compose file.

In GitHub variables, set `ASG_NAME` to `taskboard-asg`.

## 16. Scaling policy

1. Open `taskboard-asg` ? **Automatic scaling**.
2. Delete a default CPU policy if the wizard added one and you are using the request policy below. One policy is enough.
3. **Create dynamic scaling policy**.
   - Type: **Target tracking**.
   - Name: `taskboard-requests`.
   - Metric type: **Application Load Balancer request count per target**.
   - Target group: `taskboard-frontend`.
   - Target value: `50`.
   - Instance warmup: `180` seconds.
4. Create.

Disable scale-in is left off, so the group shrinks after the load test.

## 17. Open the site

Visit `ALB_URL` in a browser. You should see Taskboard. Add a task, mark it done, remove it. The line under the title shows the running commit (`sha-...`). That string is how you prove which image is live.

The backend created the `tasks` table on startup. Both instances share that one RDS database, so a task created through either instance shows up on the other.

## 18. Monitoring, a failure, and the write-up

### Dashboard

1. Search **CloudWatch ? Dashboards ? Create**. Name: `taskboard`.
2. Add these widgets. For each one: **Add widget ? Line**. The metric browser is on the **Browse** tab.

| Widget | Namespace | Metric | Statistic | Dimension |
| --- | --- | --- | --- | --- |
| Request rate | `AWS/ApplicationELB` | `RequestCount` | Sum | this load balancer |
| Latency | `AWS/ApplicationELB` | `TargetResponseTime` | Average | this load balancer |
| Errors | `AWS/ApplicationELB` | `HTTPCode_Target_5XX_Count` | Sum | this load balancer |
| CPU | `AWS/EC2` | `CPUUtilization` | Average | `AutoScalingGroupName` = `taskboard-asg` |
| Memory | `CWAgent` | `mem_used_percent` | Average | `AutoScalingGroupName` = `taskboard-asg` |
| Healthy targets | `AWS/ApplicationELB` | `HealthyHostCount` | Minimum | the backend target group |

Memory appears only after an instance has finished user-data. Give it a few minutes. If `CWAgent` is missing, read the bootstrap log from Session Manager.

Logs: **CloudWatch ? Log groups**. You want `/taskboard/backend` and `/taskboard/frontend`. Each stream is an instance id. Open a backend stream and show a JSON request line.

### Alarms

Create both under **CloudWatch ? Alarms ? Create alarm**.

Alarm `taskboard-unhealthy-targets`:

- Metric: `AWS/ApplicationELB` ? `UnHealthyHostCount`.
- Dimension: the **backend** target group and this load balancer. The metric picker shows "Per AppELB, per TG".
- Statistic: Maximum. Period: 1 minute.
- Threshold: **Greater/Equal** than `1`, for **2** datapoints out of 2.
- Missing data: treat as missing, not breaching.
- Notification: create a new topic `taskboard-alarms` and subscribe your email. You must click the confirmation link in that email or the alarm will have nobody to tell.

Alarm `taskboard-target-5xx`:

- Metric: `HTTPCode_Target_5XX_Count` for this load balancer.
- Statistic: Sum. Period: 1 minute.
- Threshold: **Greater/Equal** than `5`, for 1 datapoint.
- Same SNS topic.

### Fire one alarm on purpose

1. Session Manager into one of the two instances.
2. `sudo docker ps` and note the backend container.
3. `sudo docker stop <backend-container>`.
4. Keep refreshing the public site from your laptop. The other instance should still serve it.
5. Within a few minutes the unhealthy-target alarm goes to **ALARM** and the email arrives. Screenshot the alarm, the email, the healthy-host graph, and the log stream that stopped.
6. Restore it: `sudo docker start <backend-container>`, or terminate that instance and let the group replace it.
7. Wait until the alarm is **OK**.
8. Fill in `docs/POST-INCIDENT.md` with the real times, then quote it in the findings report.

## 19. The four demonstrations

Take the screenshots in section 21 as you do these.

### High availability

While the site is open, **EC2 ? Instances**, select one `InService` instance, **Instance state ? Terminate instance**. Reload the site. It keeps working. The Auto Scaling activity history shows a replacement launching in the surviving capacity and then a new instance. Screenshot the activity history and the site during the gap.

### Load test, scale out, scale in

From `project\taskboard`, with Docker running:

```powershell
docker run --rm -v "${PWD}/load:/scripts" -e BASE_URL="http://YOUR_ALB_DNS" grafana/k6 run /scripts/scale.js
```

Use the real `http://` URL. k6 runs for about five minutes. Then:

1. **Auto Scaling groups ? taskboard-asg ? Activity** shows a scale-out launch.
2. **CloudWatch ? taskboard** shows request count up, then down.
3. After the test, wait. Scale-in is slower than scale-out, often 10 to 15 minutes. Screenshot the activity history once an instance is terminated by the policy and the group is back at 2.

If it never scales out, the request count per target stayed under 50. Edit the policy target value to `20`, run k6 again, and put the target back to `50` afterwards.

### A commit becomes the live site

1. On a feature branch, change the sentence under the title in `frontend/index.html`.
2. Open a pull request. Wait for checks 2 through 10. A teammate approves. Merge.
3. **Actions ? CI** goes green, then **Actions ? CD** runs **11 Push image** and **12 Rolling deploy**.
4. When CD is green, reload the site. The sentence and the `Running sha-...` line match the merge commit.
5. ECR shows the new `sha-` tag. The old tag is still there because tags are immutable.

### Rollback

Automatic path, once:

1. Copy the current `ALB_URL` into a note.
2. Change the GitHub variable `ALB_URL` to `http://127.0.0.1:9`.
3. **Actions ? CD ? Run workflow** on `main`.
4. Job 11 pushes. Job 12 deploys, the smoke test fails, and the step **Roll back after a failed smoke test** runs. The job then fails on purpose. Screenshot that step.
5. Put the real `ALB_URL` back immediately.
6. Run the CD workflow once more so the latest image is what the group is serving.

Manual path, which the rubric also asks for:

1. In ECR, copy an older `sha-` tag.
2. **Actions ? Rollback ? Run workflow**. Paste that tag. The input must be `sha-` plus 40 hex characters, or `v1.0.0`.
3. When it is green, the site's `Running` line shows that older commit.
4. Run CD once more if you want `main` deployed again.

## 20. Tear this down

Do this only after grading. Order matters. Deleting the VPC first is how NAT gateways and load balancers get stuck and keep billing.

1. Auto Scaling group `taskboard-asg`: set desired and minimum to `0`. Wait until the instances are gone. Delete the group.
2. Delete the load balancer `taskboard-alb`. Then delete both target groups.
3. Delete the launch template `taskboard`.
4. RDS instance `taskboard`: delete, and turn off "create final snapshot" unless you want to keep the data. Uncheck deletion protection if you turned it on.
5. Delete the NAT gateway `taskboard-nat`. Wait until it is deleted. **Release** the Elastic IP. An unattached Elastic IP costs money.
6. Delete the secret `taskboard/db`.
7. Delete the SSM parameters under `/taskboard/`.
8. Delete the CloudWatch alarms, the dashboard, and the log groups if you do not need them. Delete the SNS topic after the alarms are gone.
9. Delete the RDS subnet group, then the subnets, route tables, internet gateway (detach first), security groups, and the VPC.
10. ECR: delete the images, then the two repositories, if the instructor does not want them kept.
11. Leave the budget. Open **Billing ? Bills** the next day and confirm the NAT, balancer, and RDS lines have stopped growing.
12. You can leave the IAM roles and the OIDC provider. They cost nothing. Delete them if you are closing the account.

## 21. Screenshots to put in the PDF

| Submission item | Where it comes from |
| --- | --- |
| Each CI stage as its own job | Actions run of CI on a pull request |
| A security stage blocking a pull request | Section 8 of `docs/GITHUB-AND-SCANNERS.md` |
| Branch protection | GitHub ruleset for `main` |
| Registry with tags | ECR, both repos, `sha-` and `v1.0.0` |
| OIDC trust policy | IAM role `taskboard-github-deploy`, Trust relationships |
| Two zones | VPC subnet list, and the two instances in different zones |
| Failure recovery | Section 19, terminate one instance, site still up, ASG activity |
| Load test, scale out, scale in | k6 output, ASG activity, CloudWatch request graph |
| Automatic deploy and rollback | CD run, Rollback run, the site's commit line |
| Dashboard and a fired alarm | `taskboard` dashboard, alarm in ALARM, the email |

Also include:

- The architecture SVG, exported or screenshotted so it is readable on a page.
- A clickable GitHub link and a clickable `http://<alb-dns>` link.
- The one-page findings note, using `docs/FINDINGS-REPORT.md`, with the real post-incident times.
- A table of each member's name, roll number, and what they committed.

The PDF name in the brief is `GroupX.pdf`. Put the member list on page 1.

## If a boot fails after you already did everything

Session Manager, then `sudo cat /var/log/taskboard-bootstrap.log`. Fix the one resource the log names. Then **Instance refresh** on the Auto Scaling group (or just terminate the bad instance) so user-data runs again. User-data does not re-run on an instance that is already up.
