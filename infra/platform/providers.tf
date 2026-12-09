# Provider settings for the platform root. Same login as bootstrap: the
# subscription you are signed in to with az login.

provider "azurerm" {
  features {}
}

# Entra ID: the pipeline apps and their federated credentials. Same az login;
# the signed-in user needs rights to create app registrations.
provider "azuread" {}
