# ADR-0001: Emergency access account for the Entra tenant

- **Status:** Accepted
- **Date:** 2026-10-31
- **Deciders:** Paramveer Sandhu

## Context
The Entra tenant is Entra ID Free with Security Defaults on. One main Global Admin does the day-to-day administration. SMS was removed from it as a factor, and "Access management for Azure resources" (elevated access) is off.

If that admin loses its sign-in factors (phone, authenticator or the passkey sync account), nobody can administer the tenant or the Azure subscriptions.

## Decision
Create one break-glass (emergency access) Global Admin account. It is cloud-only, and its sign-in factors are independent of the main admin's.

- Factors: password plus TOTP in an authenticator on a separate phone that the main admin does not use.
- The synced passkey that was registered on it was removed. A synced passkey lives in the same sync account as the main admin's devices, so losing or compromising that account would hit both admins at once.
- The credential is stored offline.
- Use: only when the main admin cannot sign in. Not for daily work.
- Testing: sign-in last tested 2026-10-31. Re-test every 90 days; the next re-test is due by 2027-01-29. A test is: sign in with the break-glass account, confirm the Global Admin role, sign out.

## Consequences
**Positive**
- A lost factor on the main admin no longer locks everyone out of the tenant and subscriptions.
- The two admins share no sign-in factor, so one failure cannot take out both.

**Negative**
- A second Global Admin is a second high-value target.
- TOTP is not phishing-resistant.
- The 90-day re-test is manual and relies on the maintainer remembering it.
- The separate phone must be kept charged and working.

## Alternatives considered
| Option | Rejected because |
|--------|------------------|
| No break-glass account, rely on the main admin's recovery options | A lost factor locks out the tenant |
| Keep the synced passkey on the break-glass account | It shares the sync account with the main admin, so the factors are not independent |
| SMS as the second factor | SIM swap risk; SMS was removed from the main admin for the same reason |

## Follow-ups
- Re-test by 2027-01-29 and record the date in this ADR.
- Review the factor choice if the tenant gets Entra ID P1/P2 (licensing decision pending, ADR-0004).
