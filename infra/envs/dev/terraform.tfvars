aws_region   = "ap-south-1"
project_name = "hotelbooking"
environment  = "dev"

vpc_cidr             = "10.10.0.0/16"
public_subnet_cidrs  = ["10.10.1.0/24", "10.10.2.0/24"]
private_subnet_cidrs = ["10.10.11.0/24", "10.10.12.0/24"]
azs                  = ["ap-south-1a", "ap-south-1b"]

db_instance_class        = "db.t3.micro"
db_allocated_storage     = 20
db_backup_retention_days = 1
db_deletion_protection   = false
db_multi_az              = false
# db_password is intentionally NOT set here - pass via TF_VAR_db_password
# or a local *.auto.tfvars file that is gitignored.

container_image = "public.ecr.aws/nginx/nginx:latest"
task_cpu        = "256"
task_memory     = "512"
desired_count   = 1
