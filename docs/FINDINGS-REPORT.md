# Findings report

One page when you export the submission PDF. Replace the blanks after the AWS guide. Do not invent times or alarm names you did not see.

## What we learned

The useful part of the project was not the task list. It was making a change wait for secret scanning, lint, tests, SonarCloud, Snyk, and Trivy before it could merge, and making `main` the only branch that can push an image. OIDC replaced a long-lived cloud key. Two instances behind a load balancer kept the site up while one instance was removed. The alarm was the thing that told us, not the browser.

The expensive surprises were the NAT gateway and the load balancer. They bill by the hour even when nobody is using the site. The budget alert is what makes that visible before the month ends.

## Problems and how we solved them

| Problem | What we did |
| --- | --- |
| CI stayed red before SonarCloud and Snyk existed | Connected both accounts and stored the token and the project keys as Actions secrets and variables. We did not skip the jobs. |
| A new instance looked unhealthy while it was still pulling images | Set the Auto Scaling health check grace period to 300 seconds and read `/var/log/taskboard-bootstrap.log` through Session Manager. |
| Smoke test failed after a deploy | Job 12 wrote the previous image tag back to SSM and started another instance refresh. The manual Rollback workflow does the same for a tag we choose. |

## Post-incident note

On ____ at ____ we stopped the backend container on one instance (or terminated one instance). The site stayed available through the other zone. Alarm `taskboard-unhealthy-targets` entered ALARM at ____ and the SNS email arrived. `UnHealthyHostCount` for the backend target group was the metric. The CloudWatch stream for that instance stopped while the other stream kept logging. We started the container again / let the Auto Scaling group replace the instance. The alarm returned to OK at ____. No code change was required. The full note is `docs/POST-INCIDENT.md`.

## Members

| Name | Roll number | Contribution |
| --- | --- | --- |
| Umer Naseer | 23L-3040 | |
| | | |
| | | |
