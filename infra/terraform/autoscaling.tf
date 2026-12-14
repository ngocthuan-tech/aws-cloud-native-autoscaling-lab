# Autoscaling cho ui (ECS Fargate) bằng Application Auto Scaling.
# Ba chế độ để so sánh trong thí nghiệm:
#   none     : không autoscaling, giữ cố định 1 task (baseline)
#   cpu      : target tracking theo CPU trung bình của service
#   requests : target tracking theo số request mỗi task trên ALB (ALBRequestCountPerTarget)
# Chỉ tạo khi enable_runtime = true, nên lúc hạ tầng tắt thì không phát sinh gì.

variable "ui_scaling_mode" {
  description = "Chế độ autoscaling của ui: none | cpu | requests"
  type        = string
  default     = "cpu"

  validation {
    condition     = contains(["none", "cpu", "requests"], var.ui_scaling_mode)
    error_message = "ui_scaling_mode chỉ nhận none, cpu hoặc requests."
  }
}

variable "ui_min_tasks" {
  description = "Số task tối thiểu của ui"
  type        = number
  default     = 1
}

variable "ui_max_tasks" {
  description = "Số task tối đa của ui (giới hạn chi phí)"
  type        = number
  default     = 4
}

variable "ui_cpu_target" {
  description = "Mức CPU trung bình (%) mà target tracking cố giữ"
  type        = number
  default     = 50
}

variable "ui_requests_per_target" {
  description = "Số request mỗi task trong 1 phút mà target tracking cố giữ"
  type        = number
  default     = 1500
}

variable "ui_scale_out_cooldown" {
  description = "Số giây chờ sau một lần scale out"
  type        = number
  default     = 60
}

variable "ui_scale_in_cooldown" {
  description = "Số giây chờ sau một lần scale in (ngắn để kịp quan sát trong buổi thí nghiệm)"
  type        = number
  default     = 120
}

locals {
  ui_autoscaling = var.enable_runtime && var.ui_scaling_mode != "none" ? 1 : 0
}

resource "aws_appautoscaling_target" "ui" {
  count              = local.ui_autoscaling
  service_namespace  = "ecs"
  scalable_dimension = "ecs:service:DesiredCount"
  resource_id        = "service/${aws_ecs_cluster.main.name}/${module.ui_service[0].service_name}"
  min_capacity       = var.ui_min_tasks
  max_capacity       = var.ui_max_tasks
}

resource "aws_appautoscaling_policy" "ui_cpu" {
  count              = var.ui_scaling_mode == "cpu" ? local.ui_autoscaling : 0
  name               = "${var.project}-ui-cpu"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.ui[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.ui[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.ui[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = var.ui_cpu_target
    scale_out_cooldown = var.ui_scale_out_cooldown
    scale_in_cooldown  = var.ui_scale_in_cooldown

    predefined_metric_specification {
      predefined_metric_type = "ECSServiceAverageCPUUtilization"
    }
  }
}

resource "aws_appautoscaling_policy" "ui_requests" {
  count              = var.ui_scaling_mode == "requests" ? local.ui_autoscaling : 0
  name               = "${var.project}-ui-requests"
  policy_type        = "TargetTrackingScaling"
  service_namespace  = aws_appautoscaling_target.ui[0].service_namespace
  scalable_dimension = aws_appautoscaling_target.ui[0].scalable_dimension
  resource_id        = aws_appautoscaling_target.ui[0].resource_id

  target_tracking_scaling_policy_configuration {
    target_value       = var.ui_requests_per_target
    scale_out_cooldown = var.ui_scale_out_cooldown
    scale_in_cooldown  = var.ui_scale_in_cooldown

    predefined_metric_specification {
      predefined_metric_type = "ALBRequestCountPerTarget"
      resource_label         = "${aws_lb.main[0].arn_suffix}/${aws_lb_target_group.ui[0].arn_suffix}"
    }
  }
}

output "ui_scaling_mode" {
  value = var.enable_runtime ? var.ui_scaling_mode : "runtime tắt"
}

output "ui_service_name" {
  value = try(module.ui_service[0].service_name, null)
}

output "ui_scaling_config" {
  value = {
    mode                = var.ui_scaling_mode
    min_tasks           = var.ui_min_tasks
    max_tasks           = var.ui_max_tasks
    cpu_target          = var.ui_cpu_target
    requests_per_target = var.ui_requests_per_target
    scale_out_cooldown  = var.ui_scale_out_cooldown
    scale_in_cooldown   = var.ui_scale_in_cooldown
  }
}
