resource "aws_cloudwatch_metric_alarm" "ops_status" {
  alarm_name          = "${var.name}-ops-status"
  alarm_description   = "Operations host failed an EC2 status check."
  namespace           = "AWS/EC2"
  metric_name         = "StatusCheckFailed"
  statistic           = "Maximum"
  period              = 60
  evaluation_periods  = 2
  threshold           = 1
  comparison_operator = "GreaterThanOrEqualToThreshold"
  treat_missing_data  = "missing"
  dimensions          = { InstanceId = aws_instance.ops.id }
}
