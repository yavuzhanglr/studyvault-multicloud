terraform {
  backend "s3" {
    bucket       = "studyvault-tfstate-c1c04c99"
    key          = "studyvault/azure/terraform.tfstate"
    region       = "eu-north-1"
    encrypt      = true
    use_lockfile = true
  }
}