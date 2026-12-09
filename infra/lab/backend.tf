# Where this root keeps its state: the same storage as bootstrap and platform,
# its own file. The pipeline identities can only touch lab.tfstate.
#
# The storage account name is left out on purpose, so it stays out of the
# public repo. Pass it at init time:
#   terraform init -backend-config=lab.tfbackend                (workstation)
#   terraform init -backend-config="storage_account_name=..."   (pipeline, from a secret)

terraform {
  backend "azurerm" {
    resource_group_name = "rg-northtell-tfstate"
    container_name      = "tfstate"
    key                 = "lab.tfstate"
    use_azuread_auth    = true
  }
}
