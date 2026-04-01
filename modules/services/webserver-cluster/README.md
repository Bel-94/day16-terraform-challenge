# webserver-cluster

A production-grade auto-scaled web server cluster behind an Application Load Balancer.

## What it creates

| Resource | Purpose |
|---|---|
| `aws_security_group.alb` | ALB — allows HTTP 80 inbound from internet |
| `aws_security_group.instance` | Instances — allows app port only from ALB |
| `aws_lb` | Application Load Balancer |
| `aws_lb_target_group` | ELB health-check target group |
| `aws_lb_listener` | HTTP listener on port 80 |
| `aws_launch_template` | Versioned instance configuration |
| `aws_autoscaling_group` | ASG with ELB health checks and rolling refresh |
| `aws_sns_topic` | Alert destination for CloudWatch alarms |
| `aws_cloudwatch_metric_alarm.high_cpu` | Fires when CPU > threshold for 4 min |
| `aws_cloudwatch_metric_alarm.unhealthy_hosts` | Fires when any ALB target is unhealthy |
| `aws_cloudwatch_log_group` | Log group with configurable retention |

## Usage

```hcl
module "webserver_cluster" {
  source = "../modules/services/webserver-cluster"

  cluster_name  = "my-cluster"
  environment   = "production"
  project_name  = "my-project"
  team_name     = "platform-team"
  ami_id        = "ami-0c55b159cbfafe1f0"
  instance_type = "t3.micro"
  vpc_id        = "vpc-xxxxxxxx"
  subnet_ids    = ["subnet-aaaa", "subnet-bbbb"]

  min_size            = 2
  max_size            = 6
  cpu_alarm_threshold = 80
  log_retention_days  = 30
}
```

## Inputs

| Name | Type | Default | Description |
|---|---|---|---|
| `cluster_name` | string | — | Name prefix for all resources |
| `environment` | string | — | `dev`, `staging`, or `production` |
| `project_name` | string | `"30-Day Terraform Challenge"` | Tag applied to all resources |
| `team_name` | string | `"Belinda Ntinyari"` | Owner tag |
| `ami_id` | string | — | AMI ID for EC2 instances |
| `instance_type` | string | `"t2.micro"` | Must be t2 or t3 family |
| `vpc_id` | string | — | VPC to deploy into |
| `subnet_ids` | list(string) | — | Subnets for ASG and ALB |
| `min_size` | number | `2` | ASG minimum capacity |
| `max_size` | number | `4` | ASG maximum capacity |
| `server_port` | number | `8080` | Port the web server listens on |
| `cpu_alarm_threshold` | number | `80` | CPU % that triggers the alarm |
| `log_retention_days` | number | `30` | CloudWatch log retention |

## Outputs

| Name | Description |
|---|---|
| `alb_dns_name` | DNS name to reach the cluster |
| `alb_arn` | ALB ARN |
| `asg_name` | Auto Scaling Group name |
| `alb_security_group_id` | ALB security group ID |
| `instance_security_group_id` | Instance security group ID |
| `sns_topic_arn` | SNS alerts topic ARN |
| `log_group_name` | CloudWatch log group name |
