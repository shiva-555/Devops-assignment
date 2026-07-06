aws_region   = "ap-south-1"
project_name = "hotelbooking"
environment  = "prod"

vpc_cidr             = "10.20.0.0/16"
public_subnet_cidrs  = ["10.20.1.0/24", "10.20.2.0/24"]
private_subnet_cidrs = ["10.20.11.0/24", "10.20.12.0/24"]
azs                  = ["ap-south-1a", "ap-south-1b"]

db_instance_class        = "db.r6g.large"
db_allocated_storage     = 100
db_backup_retention_days = 7
db_deletion_protection   = true
db_multi_az              = true
# db_password is intentionally NOT set here - pass via TF_VAR_db_password
# from a CI secret or a secrets manager, never committed to git.

container_image = "public.ecr.aws/nginx/nginx:latest"
task_cpu        = "1024"
task_memory     = "2048"
desired_count   = 3
