# Lab pipeline

GitHub Actions deploys the `lab` Terraform root to Azure. It signs in with OIDC, so no client secret is stored anywhere. The `platform` root creates the identities below and their roles. Only the maintainer applies `platform`, from the workstation.

## Identities

| | `northtell-lab-plan` | `northtell-lab-apply` |
|---|---|---|
| Workflow | `lab-plan` | `lab-apply` |
| Trigger | Pull request that touches `infra/lab/**` | Push to `main` that touches `infra/lab/**` |
| OIDC subject | `repo:paramsandhusec@8758901/northtell@1436464908:pull_request` | `repo:paramsandhusec@8758901/northtell@1436464908:environment:production` |
| Role on `rg-northtell-lab` | Reader | Contributor |
| Role on the `tfstate` container | Storage Blob Data Contributor, with a condition | Storage Blob Data Contributor, with a condition |

Both federated credentials use issuer `https://token.actions.githubusercontent.com` and audience `api://AzureADTokenExchange`. The repository uses immutable subjects, which carry the numeric owner and repository IDs, so a renamed or re-created repository with the same name cannot sign in.

The condition on the state container limits blob read, write and delete to `lab.tfstate`. Listing blob names stays allowed, because the Terraform backend lists the container on init.

## What neither identity can do

- Hold any role at subscription scope.
- Hold a role that writes role assignments: Owner, User Access Administrator or RBAC Administrator.
- Read or change the bootstrap or platform state.
- Change Azure resources outside `rg-northtell-lab`. The only other thing either can write is `lab.tfstate`.

The resource group belongs to the `platform` root. The `lab` root reads it as a data source.

## Approval flow

1. A pull request that touches `infra/lab/**` runs `lab-plan`. It runs for same-repo pull requests only. Fork and Dependabot pull requests skip it, because they get no Actions secrets and cannot sign in to Azure. Their changes are still planned by `lab-apply` after merge, behind the approval gate.
2. The plan output stays in the job log. Nothing is written to the pull request.
3. After the squash merge to `main`, `lab-apply` starts and waits in the `production` environment. The required reviewer is the maintainer, and deployment branches are limited to `main`.
4. The job applies after approval.

Applies run one at a time in the concurrency group `lab-apply` and are never cancelled once started. Each pull request has its own plan group, and a new push cancels that pull request's older plan. A plan and an apply never change the state at the same time: both take Terraform's lock on `lab.tfstate` and wait up to five minutes for it (`-lock-timeout=5m`).

```mermaid
sequenceDiagram
    actor M as Maintainer
    participant G as GitHub
    participant P as lab-plan
    participant E as production environment
    participant A as lab-apply
    participant I as Entra ID
    participant Z as Azure (state + rg-northtell-lab)

    M->>G: Open pull request (infra/lab/**)
    G->>P: Start plan
    P->>I: OIDC token (pull_request subject)
    I-->>P: Access token (Reader)
    P->>Z: Read state, read lab
    P-->>G: Plan in job log
    M->>G: Squash merge to main
    G->>E: Start lab-apply
    E-->>M: Approval requested
    M->>E: Approve
    E->>A: Run job
    A->>I: OIDC token (environment:production subject)
    I-->>A: Access token (Contributor)
    A->>Z: Apply changes, write state
```

## Settings the workflows need

| Type | Name | Source |
|---|---|---|
| Repository variable | `AZURE_PLAN_CLIENT_ID` | `platform` output `lab_plan_client_id` |
| Repository variable | `AZURE_APPLY_CLIENT_ID` | `platform` output `lab_apply_client_id` |
| Repository secret | `AZURE_TENANT_ID` | Azure tenant |
| Repository secret | `AZURE_SUBSCRIPTION_ID` | Azure subscription |
| Repository secret | `TFSTATE_STORAGE_ACCOUNT` | Storage account that holds the state |

The tenant, subscription and storage account values are secrets so GitHub masks them in public job logs.

## How to verify

```bash
# Federated credential subjects for each app
az ad app federated-credential list --id <app-id> --query "[].subject"

# Roles on the lab resource group
az role assignment list --assignee <client-id> --scope <rg-id> --query "[].{role:roleDefinitionName, scope:scope}"

# Roles on the state container, with the condition
az role assignment list --assignee <client-id> --scope <container-id> --query "[].{role:roleDefinitionName, condition:condition}"

# Approval rules on the production environment
gh api repos/paramsandhusec/northtell/environments/production --jq '{protection_rules, deployment_branch_policy}'

# Variables and secrets (names only)
gh variable list --repo paramsandhusec/northtell
gh secret list --repo paramsandhusec/northtell
```
