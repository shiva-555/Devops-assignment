variable "aws_region" {
  type    = string
  default = "ap-south-1" # Mumbai
}

variable "project_name" {
  type    = string
  default = "hotelbooking"
}

variable "environment" {
  type    = string
  default = "dev"
}

variable "vpc_cidr" {
  type    = string
  default = "10.10.0.0/16"
}

variable "public_subnet_cidrs" {
  type    = list(string)
  default = ["10.10.1.0/24", "10.10.2.0/24"]
}

variable "private_subnet_cidrs" {
  type    = list(string)
  default = ["10.10.11.0/24", "10.10.12.0/24"]
}

variable "azs" {
  type    = list(string)
  default = ["ap-south-1a", "ap-south-1b"]
}

# --- RDS sizing (dev: small + cheap + disposable) ---
variable "db_instance_class" {
  type    = string
  default = "db.t3.micro"
}

variable "db_allocated_storage" {
  type    = number
  default = 20
}

variable "db_name" {
  type    = string
  default = "bookings"
}

variable "db_username" {
  type    = string
  default = "app_user"
}

variable "db_password" {
  type      = string
  sensitive = true
  # Provide via TF_VAR_db_password env var or a tfvars file excluded from git.
}

variable "db_backup_retention_days" {
  type    = number
  default = 1
}

variable "db_deletion_protection" {
  type    = bool
  default = false
}

variable "db_multi_az" {
  type    = bool
  default = false
}

# --- ECS sizing (dev: single small task) ---
variable "container_image" {
  type    = string
  default = "public.ecr.aws/nginx/nginx:latest"
}

variable "container_port" {
  type    = number
  default = 80
}

variable "task_cpu" {
  type    = string
  default = "256"
}

variable "task_memory" {
  type    = string
  default = "512"
}

variable "desired_count" {
  type    = number
  default = 1
}
