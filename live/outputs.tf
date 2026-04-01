output "alb_dns_name" {
  description = "URL to reach the webserver cluster"
  value       = module.webserver_cluster.alb_dns_name
}

output "asg_name" {
  description = "Auto Scaling Group name"
  value       = module.webserver_cluster.asg_name
}

output "sns_topic_arn" {
  description = "SNS topic ARN for CloudWatch alarm notifications"
  value       = module.webserver_cluster.sns_topic_arn
}

output "log_group_name" {
  description = "CloudWatch log group name"
  value       = module.webserver_cluster.log_group_name
}
