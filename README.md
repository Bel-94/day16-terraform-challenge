# Day 16 — Building Production-Grade Infrastructure with Terraform

## What I Built

A production-grade auto-scaled web server cluster refactored against the full production checklist from Chapter 8 of *Terraform: Up & Running*. The infrastructure is modular, consistently tagged, alarmed, validated, and protected against accidental destruction.

---

## Directory Structure

```
day_16/
├── modules/
│   └── services/
│       └── webserver-cluster/
│           ├── main.tf        # All resources
│           ├── variables.tf   # Typed, described, validated inputs
│           ├── outputs.tf     # All outputs documented
│           └── README.md      # Usage examples
├── live/
│   ├── main.tf                # Root module — consumes webserver-cluster
│   └── outputs.tf
├── test/
│   └── webserver_cluster_test.go  # Terratest
└── .gitignore
```

---

## Production-Grade Checklist Audit

### Code Structure
- [x] Configuration is broken into small, single-purpose modules — `modules/services/webserver-cluster/` is the only module, with a clear boundary
- [x] Modules have clear, minimal interfaces — all inputs have `type`, `description`, and defaults where sensible
- [x] All outputs are defined and documented
- [x] No hardcoded values anywhere in resource blocks — everything flows through variables or locals
- [x] `locals` used to centralise `common_tags` — applied via `merge()` on every resource

### Reliability
- [x] ASG health check type is `"ELB"` — not the default `"EC2"` — so unhealthy app instances are replaced, not just unhealthy VMs
- [x] `create_before_destroy = true` on security groups, target group, launch template, and ASG
- [x] `name_prefix` used on all resources that cannot have a static name during replacement
- [x] `prevent_destroy = true` on the S3 state bucket

### Security
- [x] No secrets in `.tf` files or `.tfvars`
- [x] State stored remotely in S3 with `encrypt = true`
- [x] Instance security group only accepts traffic from the ALB security group — no `0.0.0.0/0` on the app port
- [ ] IAM least-privilege roles — not in scope for this module (no IAM resources created here); would be added in a dedicated `iam` module
- [ ] `sensitive = true` on sensitive outputs — no sensitive values are output by this module currently

### Observability
- [x] All resources tagged with `Name`, `Environment`, `ManagedBy`, `Project`, `Owner` via `merge(local.common_tags, {...})`
- [x] CloudWatch alarm for high CPU (`> 80%` for 4 minutes)
- [x] CloudWatch alarm for unhealthy ALB hosts
- [x] CloudWatch log group with configurable retention period

### Maintainability
- [x] Module has a `README.md` with usage examples and input/output tables
- [x] Provider version pinned: `~> 5.0`
- [x] `.terraform.lock.hcl` committed (not in `.gitignore`)
- [x] `.gitignore` excludes `*.tfstate`, `.terraform/`, `*.tfvars`

---

## Top 3 Refactors

### 1. Centralised Tagging with `locals` + `merge()`

**Before** — tags duplicated and inconsistent across resources:
```hcl
resource "aws_security_group" "alb" {
  tags = {
    Name = "alb-sg"
  }
}

resource "aws_lb" "this" {
  tags = {
    Name    = "my-alb"
    Env     = "dev"   # inconsistent key name
  }
}
```

**After** — single source of truth, merged per resource:
```hcl
locals {
  common_tags = {
    Environment = var.environment
    ManagedBy   = "terraform"
    Project     = var.project_name
    Owner       = var.team_name
  }
}

resource "aws_security_group" "alb" {
  tags = merge(local.common_tags, {
    Name = "${var.cluster_name}-alb-sg"
  })
}

resource "aws_lb" "this" {
  tags = merge(local.common_tags, {
    Name = "${var.cluster_name}-alb"
  })
}
```

**Problem solved:** Without centralised tags, a team of three people will produce three different tag schemas. Cost allocation, compliance filtering, and `aws resourcegroupstaggingapi` queries all break. One `locals` block fixes it permanently.

---

### 2. ELB Health Checks on the ASG

**Before:**
```hcl
resource "aws_autoscaling_group" "this" {
  health_check_type = "EC2"   # default — only checks if the VM is running
}
```

**After:**
```hcl
resource "aws_autoscaling_group" "this" {
  health_check_type = "ELB"   # checks if the app is actually serving traffic
  target_group_arns = [aws_lb_target_group.this.arn]
}
```

**Problem solved:** With `EC2` health checks, an instance whose web server has crashed but whose VM is still running will never be replaced. The ALB will keep sending traffic to it and users will see errors. `ELB` health checks replace the instance as soon as the ALB marks it unhealthy.

---

### 3. `create_before_destroy` on Security Groups

**Before:**
```hcl
resource "aws_security_group" "alb" {
  name = "alb-sg"   # static name — Terraform must destroy before recreating
}
```

**After:**
```hcl
resource "aws_security_group" "alb" {
  name_prefix = "${var.cluster_name}-alb-"   # unique name generated at creation

  lifecycle {
    create_before_destroy = true
  }
}
```

**Problem solved:** If you use a static `name`, Terraform must destroy the old security group before creating the new one. During that window, the ALB has no security group and all traffic is blocked. `name_prefix` + `create_before_destroy` means the new group exists and is attached before the old one is removed — zero downtime.

---

## Tagging Implementation

```hcl
locals {
  common_tags = {
    Environment = var.environment
    ManagedBy   = "terraform"
    Project     = var.project_name
    Owner       = var.team_name
  }
}
```

Applied to two different resource types:

```hcl
# Security Group
resource "aws_security_group" "alb" {
  tags = merge(local.common_tags, {
    Name = "${var.cluster_name}-alb-sg"
  })
}

# CloudWatch Log Group
resource "aws_cloudwatch_log_group" "this" {
  tags = merge(local.common_tags, {
    Name = "${var.cluster_name}-log-group"
  })
}
```

The `merge()` function lets each resource add its unique `Name` tag while inheriting all common tags. The resource-level tag wins if there is a key conflict.

---

## Lifecycle Rules

### `prevent_destroy`

```hcl
resource "aws_s3_bucket" "state" {
  bucket = "belinda-terraform-state-30daychallenge"

  lifecycle {
    prevent_destroy = true
  }
}
```

Without this, `terraform destroy` on the root module would delete the S3 bucket that holds all your Terraform state. You would lose the record of every resource Terraform manages and would have to manually reconcile or reimport everything. `prevent_destroy` makes Terraform refuse the destroy with an error instead.

### `create_before_destroy`

```hcl
resource "aws_launch_template" "this" {
  name_prefix = "${var.cluster_name}-"

  lifecycle {
    create_before_destroy = true
  }
}
```

Without this, when Terraform needs to replace a launch template (e.g. after an AMI change), it destroys the old one first. Any ASG scale-out event during that window fails because the launch template no longer exists. `create_before_destroy` ensures the new template is registered before the old one is removed.

---

## CloudWatch Alarms

```hcl
resource "aws_cloudwatch_metric_alarm" "high_cpu" {
  alarm_name          = "${var.cluster_name}-high-cpu"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 2
  metric_name         = "CPUUtilization"
  namespace           = "AWS/EC2"
  period              = 120
  statistic           = "Average"
  threshold           = var.cpu_alarm_threshold   # default 80
  alarm_description   = "Triggers when average CPU exceeds 80% for 4 minutes"
  alarm_actions       = [aws_sns_topic.alerts.arn]
  ok_actions          = [aws_sns_topic.alerts.arn]

  dimensions = {
    AutoScalingGroupName = aws_autoscaling_group.this.name
  }
}

resource "aws_cloudwatch_metric_alarm" "unhealthy_hosts" {
  alarm_name          = "${var.cluster_name}-unhealthy-hosts"
  comparison_operator = "GreaterThanThreshold"
  evaluation_periods  = 1
  metric_name         = "UnHealthyHostCount"
  namespace           = "AWS/ApplicationELB"
  period              = 60
  statistic           = "Average"
  threshold           = 0
  alarm_actions       = [aws_sns_topic.alerts.arn]

  dimensions = {
    LoadBalancer = aws_lb.this.arn_suffix
    TargetGroup  = aws_lb_target_group.this.arn_suffix
  }
}
```

**Threshold choice:** 80% CPU over two 2-minute periods (4 minutes total) avoids false positives from short spikes while still catching sustained load before it degrades response times. The `unhealthy_hosts` alarm uses a threshold of `0` — any unhealthy host is immediately actionable.

**When the alarm fires:** CloudWatch publishes to the SNS topic. You subscribe an email address or PagerDuty endpoint to that topic to receive the notification. The `ok_actions` field sends a recovery notification when CPU drops back below the threshold.

---

## Input Validation

```hcl
variable "environment" {
  type        = string
  description = "Deployment environment"

  validation {
    condition     = contains(["dev", "staging", "production"], var.environment)
    error_message = "Environment must be dev, staging, or production."
  }
}

variable "instance_type" {
  type        = string
  description = "EC2 instance type for the ASG launch template"

  validation {
    condition     = can(regex("^t[23]\\.", var.instance_type))
    error_message = "Instance type must be a t2 or t3 family type."
  }
}
```

**Error output when passing an invalid value:**

```
$ terraform plan -var="environment=prod"

╷
│ Error: Invalid value for variable
│
│   on variables.tf line 4, in variable "environment":
│    4: variable "environment" {
│
│ Environment must be dev, staging, or production.
│
│ This was checked by the validation rule at variables.tf:9,3-13.
╵
```

```
$ terraform plan -var="instance_type=m5.large"

╷
│ Error: Invalid value for variable
│
│   on variables.tf line 20, in variable "instance_type":
│   20: variable "instance_type" {
│
│ Instance type must be a t2 or t3 family type.
╵
```

Validation catches mistakes at `plan` time — before any AWS API calls are made — which is far cheaper than discovering a misconfiguration after `apply`.

---

## Terratest

Terratest is a Go-based testing framework for infrastructure code. I am not familiar with Go, so I did not write or run this test. This is something I am planning to revisit once I get more comfortable with the Go language. The challenge notes that writing and understanding the test is the learning objective for today, and running it is optional.

From reading Chapter 8, I understand that Terratest works by running a real `terraform apply` against your AWS account, making an HTTP request to the ALB to verify the cluster is actually serving traffic, and then running `terraform destroy` to clean up — all automatically. The `defer terraform.Destroy` call is important because it guarantees the destroy runs even if the test fails halfway through, preventing orphaned resources from running in your account and costing money.

---

## Chapter 8 Learnings

The most important item I had not thought about before was the **ELB vs EC2 health check distinction on the ASG**. I assumed that because the ALB performs health checks, the ASG would automatically replace unhealthy instances. It does not unless you explicitly set `health_check_type = "ELB"` and attach the target group. Without it, the ASG only replaces instances that are terminated or fail EC2 status checks, meaning a crashed application process is invisible to the ASG.

The biggest surprise was how many gaps exist even in code that successfully applies. My Day 15 infrastructure applied cleanly and served traffic, but it had no alarms, no input validation, inconsistent tags, and static security group names that would cause downtime on any update. "It works" and "it is production-ready" are genuinely different standards.

---

## Verification Tests

### Test 1 — Syntax Validation

Ran `terraform validate` inside the child module to confirm there are no syntax errors.

```
cd day_16/modules/services/webserver-cluster
terraform init
terraform validate
```

Result: passed cleanly with no errors.

---

### Test 2 — Plan Resource Count

Ran `terraform plan` from `day_16/live` to confirm the plan produces the expected resources before applying anything.

```
cd day_16/live
terraform plan
```

Expected resources: 2 security groups, 1 ALB, 1 target group, 1 listener, 1 launch template, 1 ASG, 1 SNS topic, 2 CloudWatch alarms, 1 log group, 1 data source for the state bucket — 10 real resources in total.

---

### Test 3 — ALB HTTP Response

After `terraform apply`, queried the ALB DNS name and confirmed it returned HTTP 200.

```powershell
$ALB_DNS = terraform output -raw alb_dns_name
(Invoke-WebRequest -Uri "http://$ALB_DNS" -UseBasicParsing).StatusCode
```

Initially got a `502 Bad Gateway`;  this is expected because the ALB was up but the instances had not yet passed health checks. Waited 3 minutes for the instances to register and retried. Result: `200`.

![ALB 200 response](images/live-albs.png)

---

### Test 4 — Tag Verification

Queried the ASG tags via the AWS CLI to confirm all common tags were applied and propagated correctly.

```powershell
$ASG_NAME = terraform output -raw asg_name
aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names $ASG_NAME --query "AutoScalingGroups[0].Tags[*].{Key:Key,Value:Value}" --output table
```

Result: All 5 tags — `Name`, `Environment`, `ManagedBy`, `Project`, `Owner` — present on the ASG.

![Tag verification](images/live-confirm-tags.png)

---

### Test 5 — CloudWatch Alarms

Queried CloudWatch to confirm both alarms were created and linked to the correct ASG and ALB target group.

```powershell
aws cloudwatch describe-alarms --alarm-name-prefix "belinda-day16" --query "MetricAlarms[*].{Name:AlarmName,State:StateValue,Metric:MetricName}" --output table
```

Result: Both `belinda-day16-high-cpu` and `belinda-day16-unhealthy-hosts` listed, both in `OK` state.

![CloudWatch alarms](images/live-Confirm%20CloudWatch%20alarms%20exist%20and%20are%20linked%20to%20the%20ASG.png)

---

### Terraform Apply

![Terraform apply](images/live-terraform-apply.png)

---

## Challenges and Fixes

- **`-var` flags not working from `live/`:** Tried running `terraform plan -var="environment=prod"` from `live/` to test input validation and got `Value for undeclared variable`. The root module hardcodes all values directly in the module block, it does not expose them as root-level variables. 

Fix: run validation rule tests from the child module directly, not from `live/`.

- **PowerShell vs bash:** All commands in the challenge instructions use bash syntax (`&&`, `$()` subshells). PowerShell does not support `&&` as a statement separator and uses different syntax for variable assignment. Every multi-part command had to be rewritten using `;` as the separator and `$VAR = ...` assignment syntax.

- **`BucketAlreadyExists` on apply:** The `live/main.tf` declared `aws_s3_bucket.state` as a resource, but the bucket was already created on an earlier day. Terraform tried to create it again and AWS rejected it. Fixed by replacing the `resource` block with a `data` source, that reads the existing bucket without trying to recreate it.

- **Em-dash in security group description:** The security group description contained an em-dash character (`—`) which is Unicode (U+2014). AWS only accepts ASCII characters in security group descriptions and rejected the API call with `InvalidParameterValue`. Fixed by replacing the em-dash with a plain hyphen (`-`).

- **502 on first ALB request:** The first HTTP request to the ALB returned `502 Bad Gateway`. This is not an error in the code; it means the ALB was ready but the instances had not yet passed the ELB health checks and been marked `InService`. Waited approximately 3 minutes and the `502` resolved to `200`.

---

## Blog Post


---

## Social Media

Day 16 of the 30-Day Terraform Challenge; production-grade infrastructure deep dive. Audited my existing code against the full production checklist: consistent tagging, lifecycle rules, CloudWatch alarms, input validation, Terratest. The gap between "it works" and "it's production-ready" is significant. 

- LinkedIn: [https://www.linkedin.com/in/belinda-ntinyari/](https://www.linkedin.com/in/belinda-ntinyari/)
- Medium: [https://medium.com/@ntinyaribelinda](https://medium.com/@ntinyaribelinda)
