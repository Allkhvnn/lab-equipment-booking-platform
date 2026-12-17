variable "region"   { default = "us-east-1" }
variable "prefix"   { default = "ci-alikhan-taimas-9316" }
variable "vpc_cidr" { default = "10.37.0.0/16" }
variable "azs"      { default = ["us-east-1a", "us-east-1b"] }

variable "public_subnets" { default = ["10.37.0.0/24",  "10.37.1.0/24"] }
variable "app_subnets"    { default = ["10.37.10.0/24", "10.37.11.0/24"] }
variable "db_subnets"     { default = ["10.37.20.0/24", "10.37.21.0/24"] }