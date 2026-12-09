# Threat model

This document covers the Azure lab, the Wazuh VM with the Northtell triage service, the pipeline that deploys the lab from GitHub to Azure through OIDC, the Entra tenant, and the AI verdict step. The method is STRIDE (spoofing, tampering, repudiation, information disclosure, denial of service, elevation of privilege), applied once per trust boundary. Each mitigation names the document it comes from: a section of the v1 design (`02-v1-design.md`), an ADR, `03-repository-security.md` or `04-pipeline.md`. Residual risks are trade-offs that remain after the control works as designed.

## Data flow

```mermaid
flowchart LR
  subgraph NET["Internet"]
    ATK["Attackers and scanners"]
    TIF["Threat intel feeds"]
  end
  subgraph FW["pfSense"]
    WAN["WAN, single public IP"]
    VPN["VPN endpoint for admin"]
  end
  subgraph LAB["Lab network"]
    WS["Workstations"]
    DC["Domain controller"]
    KALI["Kali"]
  end
  subgraph WVM["Wazuh VM"]
    MGR["Wazuh manager"]
    IDX[("Wazuh indexer")]
    DASH["Wazuh dashboard"]
    TRI["Triage container"]
  end
  subgraph AZ["Azure services"]
    KV["Key Vault"]
    ST[("State storage")]
    ENTRA["Entra ID"]
  end
  subgraph MDL["Model endpoint (location per ADR-0003)"]
    LLM["AI model"]
  end
  subgraph GH["GitHub"]
    REPO["Repository"]
    ACT["Actions"]
  end
  AN(["Analyst"])
  ATK --> WAN
  WAN --> LAB
  WS --> MGR
  DC --> MGR
  MGR --> IDX
  IDX --> TRI
  TRI --> TIF
  TRI --> LLM
  KV -.-> TRI
  AN --> VPN
  VPN --> DASH
  DASH --> IDX
  REPO --> ACT
  ACT -- "OIDC token" --> ENTRA
  ENTRA -- "access token" --> ACT
  ACT -- "plan and apply" --> ST
  ACT -- "plan and apply" --> LAB
```

## Internet to pfSense

| Threat | Mitigation in the design | Residual risk |
|---|---|---|
| S: An attacker presents themselves as the admin to reach management services | Admin access is only a WireGuard or OpenVPN tunnel on pfSense. The dashboard, the VMs and the triage service have no public IPs (section 8) | A stolen VPN credential gives the access of its owner |
| T: An attacker changes firewall rules or the lab behind it | Lab infrastructure changes only through the approved pipeline (04-pipeline). Enforcement uses network security groups and pfSense rules (section 8) | The firewall software is exposed on the public IP, so its own vulnerabilities are part of the surface |
| R: Traffic through the edge cannot be tied to an actor | pfSense sends syslog to Wazuh as a log source (section 6) | Traffic inside the VPN tunnel is attributed to the tunnel identity, not to a person |
| I: Services behind the firewall are discovered and probed | A single static public IP sits on the pfSense WAN. Nothing else has a public IP. Outbound traffic from the lab goes through an allowlist (section 8) | The public IP is visible to scanners, as any internet-facing address is |
| D: A flood or a cost-exhaustion attack takes the lab offline | Budget alerts and the kill switch limit what a cost attack can spend (section 15). The threshold is not published (Disclosure below) | A flood can still saturate the single link, and the kill switch stops VMs by design, so the lab goes offline |
| E: An attacker who reaches the edge moves to tenant administration | One break-glass account with factors independent of the main admin, kept offline and tested on a schedule (ADR-0001) | TOTP is not phishing-resistant, and a second Global Admin is a second high-value target (ADR-0001) |

## Lab network to the Wazuh VM

| Threat | Mitigation in the design | Residual risk |
|---|---|---|
| S: A compromised endpoint sends events that describe false activity | Defender for Endpoint runs as an independent second source, and its agreement or disagreement feeds scoring (section 7, section 9) | Events from a compromised endpoint are only as trustworthy as that endpoint |
| T: An attacker on a workstation stops Sysmon or the agent, or clears event logs | Stopping Sysmon, the Wazuh agent or Defender and clearing event logs are v1 scenarios with tested rules (section 4, section 10) | An attacker with administrator rights can act before an event is forwarded |
| R: An action in the lab cannot be tied to a simulated run or to a decision | Each simulation is logged with scenario, run ID, start and end time (section 4). Every verdict records the model, prompt version and exact inputs (section 8) | The record shows what was decided, not whether the analyst's review was careful |
| I: Collected telemetry is read by someone who should not see it | The dashboard has no public IP and is reached only through the VPN (section 8). Secrets come from Key Vault through the VM's managed identity, not from disk or the repo (section 8) | A SIEM holds a copy of the lab's activity in one place, and the Wazuh VM is that place |
| D: A burst of events or heavy indexing slows detection | The triage service polls from a saved checkpoint and loses nothing on restart (section 8). Replay from a time range is possible (section 10) | B-series VMs can be throttled when the indexer keeps the CPU busy, and cloud alerts are seen only when Wazuh next starts (section 15, ADR-0002) |
| E: A flaw in the triage service is used to reach the rest of the index | The triage indexer account reads alerts and writes only `northtell-incidents` (section 8). The AI never closes an incident (section 9) | The triage container shares the Wazuh VM, so a compromise of the VM reaches both (section 8) |

## Triage container to the model endpoint

| Threat | Mitigation in the design | Residual risk |
|---|---|---|
| S: Traffic meant for the model goes to another host | Outbound traffic from the container is limited to the threat intel feeds, the model endpoint and the Azure endpoints it needs, enforced with network security groups and pfSense rules (section 8, ADR-0003) | The design trusts the provider or the Azure resource that sits behind the allowed endpoint |
| T: Attacker-controlled log content changes what the model is asked | Log fields go into prompts as quoted data, never as instructions (section 8). The score is deterministic and the model only explains it (section 9) | A manipulated explanation can still reach an analyst |
| R: A verdict cannot be reconstructed later | Every verdict records the model, the prompt version and the exact inputs (section 8). Model and prompt version are pinned for demos (section 10) | Output is reproducible only to the extent the model allows deterministic settings (section 10) |
| I: Incident evidence leaves the Azure boundary | Lab data comes from test users and simulated attacks (ADR-0003). ADR-0003 records, per option, what leaves Azure and how egress is controlled | With an external API, the evidence for each incident is processed by the provider |
| D: The model is unavailable or its spend runs away | Model spend has its own limit with an external API and counts in the Azure cap with an Azure-hosted model (ADR-0003). Scores do not depend on the model (section 9) | During an outage an incident has a score but no written explanation |
| E: The model's output is used to take an action | The model has no ability to close, score or change an incident. The analyst agrees or disagrees through the CLI (section 9) | An analyst who trusts the explanation without checking the cited events can still be misled |

## GitHub to Azure through OIDC

| Threat | Mitigation in the design | Residual risk |
|---|---|---|
| S: Another repository or a re-created repository signs in as the pipeline | OIDC with exact, immutable subjects that carry the numeric owner and repository IDs. No client secret exists (section 13, 04-pipeline) | The design relies on GitHub as the token issuer |
| T: A malicious change to a workflow or to the infrastructure code reaches `main` | Branch ruleset with required pull request, signed commits and no bypass. Required checks for secrets, workflows and Terraform. Actions pinned to full SHAs and limited to an allow-list (section 13, 03-repository-security) | An approver approves a fresh plan, so a change that looks correct in the plan is accepted |
| R: A change in the lab cannot be traced to its author | Signed commits, pull request history, and a squash message that keeps the `Co-Authored-By` trailer on AI-assisted changes (03-repository-security, section 13) | One maintainer writes and approves changes, so the history shows who acted but not an independent review |
| I: State, tenant or subscription values leak through the pipeline | A condition on the state container limits blob access to `lab.tfstate`. Tenant, subscription and storage account values are Actions secrets, masked in public logs. The default token is read-only (section 13, 04-pipeline, 03-repository-security) | Job logs of a public repository are readable by anyone, so plan output is public by nature |
| D: Concurrent or stuck runs block deployment or corrupt state | Applies run one at a time and are never cancelled once started. Plans and applies take the state lock with a five-minute wait (section 13, 04-pipeline) | A job that holds the lock delays the next run until the wait ends |
| E: A pipeline identity is used to gain wider access in Azure | The plan identity is Reader. The apply identity is Contributor on `rg-northtell-lab` only, behind the `production` environment approval. Neither holds a subscription role or a role that writes assignments (section 14, 04-pipeline) | An approved apply can change every resource in the lab resource group, which is what deploying the lab requires |

## Disclosure

The repository is public. Some facts would help an attacker more than they help a reader, so they stay out of it.

| Never in the public repo | Why | How it is kept out |
|---|---|---|
| Open control gaps | They point at what to attack | Tracked in a private file. A control is published in `03-repository-security.md` only once it is enforced and verified (section 13) |
| Lab run times and schedule | They show when the lab is off or unattended | The schedule is a private Terraform variable (ADR-0002) in gitignored `tfvars` |
| Admin endpoints and addresses: the public IP and the VPN endpoint | They name the target for the edge | Gitignored `tfvars` and private notes |
| Account names, including the emergency access account | They give an attacker a sign-in name to target | Private notes. ADR-0001 describes the design without the name |
| Subscription and tenant IDs, and the state storage account name | They identify the environment | Actions secrets, which GitHub masks in public logs (04-pipeline), and gitignored `tfvars` |
| The kill-switch threshold and the margin under the budget | They show how much spend triggers shutdown, which helps a cost-exhaustion attack | A private Terraform variable (section 3, ADR-0002) |

Controls that catch a mistake before it is public: the gitleaks pre-commit hook, the `secrets` required check in CI, and secret scanning with push protection (03-repository-security).

## AI layer

The triage service sends each incident's evidence to a model for an explanation and a verdict. The score is computed first, deterministically, and the model never closes an incident (section 9).

| Threat | Mitigation in the design | Residual risk |
|---|---|---|
| Prompt injection through log fields. Attacker-controlled fields such as usernames, command lines and email subjects reach the prompt | Fields are quoted as data, never as instructions (section 8). The model only explains a deterministic score and never closes incidents (section 9). The analyst agrees or disagrees, and that feedback is stored (section 9) | A wrong or manipulated explanation can still mislead an analyst |
| The model gives a confident wrong verdict | Each reason cites its event and the verdict lists evidence for and against (section 9). Accuracy is measured against labeled attack runs, and a scenario is shown only at 85% or better over at least 20 runs (section 10). Undetermined goes to a human (section 9) | The model can be wrong on an unseen case, and the measured accuracy describes the lab's scenarios only |
| Theft of the model API key | The key is held in Key Vault and read through the VM's managed identity, with no key on disk or in the repo (section 8). With an Azure-hosted model, authentication is keyless (ADR-0003). Egress is pinned to the model endpoint (section 8, ADR-0003) | Any process on the VM can request the managed identity's token |
| Exposure of incident data to the model provider | Lab data is test users and simulated attacks, not real people (ADR-0003). ADR-0003 records the options, what leaves Azure under each, and how egress is controlled | With an external API, incident evidence is retained by the provider for its stated period. The decision is pending in ADR-0003 |
