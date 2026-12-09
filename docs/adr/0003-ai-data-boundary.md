# ADR-0003: AI data boundary for the triage service

- **Status:** Accepted
- **Date:** 2026-12-08
- **Deciders:** Paramveer Sandhu

## Context
In step 6 (verdict) of the triage service, a model receives the evidence of each correlated incident (v1 design, section 8). The input is normalized events (user, host, IP, time, ATT&CK ID), threat intel results, Entra user details, asset criticality and the deterministic score. The model explains the score and lists evidence for and against. It never sets the score or closes an incident (v1 design, section 9). Every verdict records the model, the prompt version and the inputs. Log fields go into prompts as quoted data, not as instructions.

This ADR decides where that model runs and so what data leaves the Azure lab. The lab data comes from lab test users and simulated attacks, not real people. The choice still sets the egress rules, the cost and what the project demonstrates.

Constraints:
- The triage container runs on the Wazuh VM (B4as_v2, 8 h a day). Its outbound traffic is limited to threat intel feeds, the model endpoint and the Azure endpoints it needs (Key Vault, managed identity). Enforcement uses network security groups and pfSense rules; Azure Firewall is out of budget (v1 design, section 8).
- Azure budget: 250 CAD a month cap, with a kill switch below it at a private threshold (v1 design, section 15). The lab's estimated cost already sits close to the cap.
- The ADR is listed as an open decision in v1 design, section 17.

Volume assumption, to measure in the first month:
- About 20 incidents a day on normal days, up to 100 on attack-simulation days.
- Up to 3 model calls per incident, because incidents are re-scored as related alerts arrive.
- About 6,000 input tokens and 800 output tokens per call.
- About 1,800 calls in a normal month and about 9,000 in a heavy month (every day at 100 incidents).

Model prices below are in USD. The budget is in CAD.

## Options

### Option A: External model API (Anthropic Claude API, called directly)
- **Cost:** list prices per million tokens: Claude Haiku 5.5 at 0.10 input and 0.50 output, Claude Sonnet 5.5 at 2 input and 10 output. That is about US$0.001 a call for Haiku and about US$0.02 for Sonnet. Haiku costs about US$2 in a normal month and US$9 in a heavy month. Sonnet costs about US$36 and US$180.
- **Billing:** outside Azure, so the Azure budget and kill switch do not see it. It needs its own monthly spend limit on the API account.
- **Data leaving Azure:** the incident evidence above goes to Anthropic over TLS. Under Anthropic's commercial API terms, inputs and outputs are deleted within 30 days and are not used for training without permission. Zero data retention is available only by agreement and not for every model.
- **Egress control:** an NSG outbound rule on the triage path allowing TCP 443 only to Anthropic's published fixed inbound ranges, 160.79.104.0/23 and 153.61.224.0/22 (platform.claude.com/docs/en/api/ip-addresses), plus the existing Key Vault and threat intel rules. The API key is stored in Key Vault.
- **Realism:** many security tools and SOC teams call external model APIs. This option shows handling of data that leaves the cloud boundary, key management and spend control.

### Option B: Azure-hosted model only (Azure OpenAI in Microsoft Foundry, Canada East)
- **Model:** a mini-class model such as GPT-5 mini or GPT-5.4 mini.
- **Cost:** indicative prices from third-party trackers, to verify with the Azure retail price list. GPT-5 mini is about US$0.25 input and 2.00 output per million tokens: about US$0.003 a call, US$6 in a normal month, US$28 in a heavy month. GPT-5.4 mini is about US$0.75 and 4.50: about US$0.008 a call, US$15 normal, US$73 heavy.
- **Billing:** through Azure, so it counts toward the 250 CAD cap and the kill switch sees it. It also competes with the lab for the margin under the kill switch.
- **Data leaving Azure:** none to a third party. Microsoft stays the processor. A Global Standard deployment may process prompts in any Azure region. Keeping processing in Canada needs a regional or data zone deployment, and its availability in Canada East is to verify.
- **Egress control:** a private endpoint for the Azure OpenAI resource in the Wazuh VNet, and an NSG rule allowing only that endpoint, with no public route. A private endpoint costs about 10 CAD a month (to verify), which is a large share of that margin. A cheaper alternative is the NSG service tag for Cognitive Services, which is coarser because it allows every Azure AI endpoint. Authentication uses the VM's managed identity, with no key.
- **Realism:** matches Microsoft-centric SOCs (Sentinel and Security Copilot run on Azure OpenAI). It shows private networking and keyless auth.

### Option C: Claude through Microsoft Foundry (considered)
- Billed through the Azure Marketplace, so it counts toward the Azure cap. Per-token prices are the same as Option A.
- Sources say Hosted on Azure deployments are offered in Global and US data zones only, and Anthropic stays the data processor. If so, it keeps data neither in Canada nor with Microsoft, which removes the main reason to prefer it over Option A or B. To verify.

## Comparison
| Option | Monthly model cost (normal / heavy) | What leaves Azure | Counts in Azure cap | Egress control | Realism |
|---|---|---|---|---|---|
| A: Claude API, direct | Haiku US$2 / US$9; Sonnet US$36 / US$180 | Incident evidence to Anthropic, over TLS | No; separate spend limit needed | NSG allow rule for two fixed ranges; key in Key Vault | Common in SOC tooling; shows key and spend control |
| B: Azure OpenAI, Canada East | GPT-5 mini US$6 / US$28; GPT-5.4 mini US$15 / US$73 (all to verify) | Nothing to a third party; region depends on deployment type (to verify) | Yes | Private endpoint (about 10 CAD, to verify) or the coarser service tag; managed identity | Matches Microsoft SOCs; shows private networking and keyless auth |
| C: Claude in Foundry | Same per-token prices as A | Evidence to Anthropic as processor, outside Canada (to verify) | Yes, through the Marketplace | Same as B | Not assessed |

## Decision
Option A: call the Anthropic Claude API directly, with Claude Haiku 5.5 (model ID `claude-haiku-5-5`).

Reasons:
- It has the lowest cost at the assumed volume, about US$2 in a normal month and US$9 in a heavy one.
- It is billed outside Azure, so it does not compete with the lab for the Azure budget.
- Egress is pinned to two published fixed ranges with an NSG rule.
- The lab data is test users and simulated attacks.

Sonnet 5.5 or an Azure-hosted model can replace Haiku later, through a new ADR or an update to this one, if measured verdict quality or the data boundary calls for it.

## Consequences
**Positive**
- Cheapest option.
- Model spend takes nothing from the Azure budget.
- No private endpoint cost.
- The verdict record names the model, so a later switch is visible.

**Negative**
- Incident evidence leaves Azure for Anthropic. It is deleted within 30 days and not used for training.
- The Azure budget and kill switch do not see model spend, so the API account needs its own monthly spend limit.
- An API key exists. It must live in Key Vault and be read through the VM's managed identity.
- The egress rule depends on Anthropic's published ranges staying current.
- Haiku is the smallest model, so verdict quality must be measured against the section 10 gate before demos.

## Follow-ups
- Set a monthly spend limit on the API account before the first call.
- Add the NSG egress rule and the Key Vault entry with the triage service.
- Measure real calls and tokens per incident in the first month and update the cost.
- The verdict record keeps the model name.
- Revisit this decision if the measured accuracy misses the section 10 gate.
