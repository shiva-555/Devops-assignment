# Remote state for the PROD environment.
# Each environment gets its own state file/key so environments can never
# collide or accidentally overwrite each other's state.
terraform {
  backend "s3" {
    bucket         = "hotelbooking-terraform-state"      # pre-created S3 bucket
    key            = "prod/terraform.tfstate"
    region         = "ap-south-1"
    dynamodb_table = "hotelbooking-terraform-locks"       # pre-created DynamoDB table for state locking
    encrypt        = true
  }
}
