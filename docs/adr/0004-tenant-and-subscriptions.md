# ADR-0004: Licensing, tenant and subscription layout

- **Status:** Accepted
- **Date:** 2026-12-08
- **Deciders:** Paramveer Sandhu

## Context
The lab needs Microsoft 365 and Entra licensing for the log sources in section 6 of the v1 design:
- Entra sign-in and audit logs, which need Entra ID P1 or P2.
- The Exchange Online audit log.
- Defender for Office 365 alerts.
- Defender for Endpoint alerts.

It also needs licensing for Attack Simulation Training, which runs the phishing scenario (section 4).

Section 16 lists three options, A, B and C. Section 17 lists licensing and the tenant and subscription layout as open.

## Decision
Option B: buy licenses one by one for the 2 target users, in the existing Entra tenant. Licenses are bought when the lab is deployed, not before.

Per user per month, US list prices:

| License | Price (US$) | Why |
|---|---|---|
| Exchange Online Plan 1 | 4 | Mailbox and audit log |
| Defender for Office 365 Plan 2 | 5 | Plan 2 because Attack Simulation Training needs it |
| Entra ID P2 | 10 | Sign-in and audit logs |
| Defender for Business | about 3 | Endpoint alerts |

That is about US$22 per user and about US$44 a month for both. License costs sit outside the Azure budget, because they are separate from the Azure cap (section 15).

**Layout**
- One Entra tenant holds the Azure subscription and the Microsoft 365 licenses.
- One Azure subscription, the existing pay-as-you-go one, holds Wazuh and all lab VMs.
- There is no Visual Studio subscription, so no subscription split, no VNet peering and no second budget. The section 15 split applies only to option A.
- The existing budget and the kill switch keep checking this one subscription. The kill switch's extra-subscriptions list stays empty.
- Test users are synced from the lab domain controller with Entra Cloud Sync (section 5).

**Cost note.** Section 15 estimates about 206 CAD a month for the lab at retail price. With option B all of it is paid, since there is no Azure credit. The 250 CAD cap already counts retail usage, so the cap does not change.

## Consequences
**Positive**
- No upfront yearly cost of CAD 1,602 (Visual Studio Professional, Microsoft Store Canada, 2026-12-08).
- Licenses are paid for only while they are held.
- One tenant and one subscription keep Terraform, OIDC and the kill switch as built.
- Attack Simulation Training stays in scope through Defender for Office 365 Plan 2.

**Negative**
- There is no US$50 monthly Azure credit, so the whole lab is paid at retail.
- Defender for Business replaces Defender for Endpoint P2. Whether its alerts reach Wazuh through the Graph security API the same way is to verify, before the endpoint rows in section 6 depend on it.
- Lab test users and attack simulations live in the same tenant as the Azure subscription and its admins. Test users must hold no Azure roles, and lab activity runs in the same tenant as real administration.
- With Entra ID P2 the tenant may move from Security Defaults to Conditional Access. That is a separate decision at build time.

## Alternatives considered
| Option | Rejected because |
|---|---|
| A: Visual Studio Professional with the E5 developer sandbox | CAD 1,602 a year new, renewal probably about CAD 1,067 (to confirm). It brings 25 E5 licenses and a US$50 monthly Azure credit, but also a separate sandbox tenant, a second subscription, a second budget and a large upfront cost. |
| C: 30-day trials | Enough to record a demo, not enough to run the lab. |

## Follow-ups
- Verify that Defender for Business alerts reach Wazuh through the ms-graph module.
- Confirm the Canadian prices and billing terms (monthly or annual commitment) when buying.
- Review this ADR if the lab needs more than 2 licensed users.
- Revisit option A if the Azure credit would outweigh its cost.
