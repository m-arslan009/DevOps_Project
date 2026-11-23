# Post-incident note

Fill this in after section 18 of `docs/AWS-STEP-BY-STEP.md`. Keep it short. This is the note the findings report quotes.

## Summary

One Taskboard instance stopped serving the backend. The site stayed up on the other instance. The unhealthy-target alarm fired. The instance was replaced / the container was started again, and the alarm returned to OK.

## Timeline

| Time (local) | What happened |
| --- | --- |
| | Started the failure (stopped the backend container, or terminated one instance). |
| | Alarm `taskboard-unhealthy-targets` entered ALARM. SNS email arrived. |
| | Read CloudWatch logs and the ALB healthy-host metric. |
| | Restored the instance. |
| | Alarm returned to OK. |

## What we saw

- Metric: `UnHealthyHostCount` on the backend target group went to at least 1.
- Logs: the affected instance stopped writing to `/taskboard/backend`. The other instance kept writing.
- The load balancer kept sending `/api/*` to the healthy instance, so the site still loaded.

## Cause

The failure was started on purpose, to prove the alarm and the second Availability Zone.

## Fix

The Auto Scaling group launched a replacement, or the stopped container was started again. No application code change was required.

## What we would change

Leave the alarm and the two-zone group in place. The grace period on the group is long enough for a new instance to pull its images before it is marked unhealthy.
