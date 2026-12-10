# Phase 1.4 — privileged RPC authorization audit (2026-12-10)

Base main: c7e35f3. Live public SECURITY DEFINER catalog inspection: 17 functions executable by authenticated, none of those executable by anon. This is not 17 confirmed vulnerabilities.

| Function | Existing authorization / decision |
|---|---|
| ax_admin_read | Console role and resource allowlists; stage explicit valid-role gate |
| ax_admin_write | Admin record and per-operation role checks; stage null/unknown-role rejection |
| ax_admin_manual_premium | Super admin check and audit trail; reject null action |
| ax_record_manual_payout | Finance or super admin, verified payment and amount checks; reject null method, require actor |
| ax_claim_invite | Verified email, one-time locked invitation; stage fail-closed expiry/identity checks; legacy bearer invite compatibility retained |
| ax_console_session | Active team/admin identity; preserve |
| ax_can_review | Caller role, reporting relationship; preserve |
| ax_run_work_reminders | Reporting owner or super admin; preserve |
| ax_work | Active membership and action-specific checks; preserve |
| ax_claim_open_market_project | Authenticated freelancer, atomic claim, Premium checks; preserve |
| axv8_decline_project_invite | Removes caller's own open invite; preserve, update Phase 1.3 staged guard and tests |
| axv8_register_push | Caller ownership of registered token, platform validation; preserve current device-transfer behavior pending mobile QA |
| axv8_set_active_chat | Conversation membership; preserve |
| axv8_set_typing | Conversation membership; preserve |
| ax_my_profile_phone | Own phone only; preserve |
| has_verified_premium | Own user or service role; preserve; cross-user managed-editor eligibility needs separate review |
| is_admin | Caller membership lookup used by policies; preserve |

Live read-only regression checks using an ordinary profile identity simulated through JWT claims: all seven rejected as expected (admin read, admin write, manual Premium, manual payout, reminders, reporting work, console session). No data returned, no payout or grant performed. These are database simulations, not API/browser tests.

Current admin records have known roles; no malformed legacy invitation records were found. Thus the null checks are preventive hardening, not proof of an active compromise. Existing restrictive policies block direct writes to admin_users and direct access to admin_invite_codes. Team and manual Premium tables are not directly granted to browser roles. Finance/admin direct manual_payouts writes, legacy bearer admin invites, role lifecycle, Premium cross-user checks, push-token transfer and full role matrix require separate review; no grants revoked blindly.

## Candidate and release gates

- `docs/admin-authorization-staging.sql` contains five exact CREATE OR REPLACE candidates with fingerprint preflight and transaction. Existing ACLs, owners and other body logic preserved.
- Phase 1.3 staging guard now explicitly permits only self-invitation removal (the existing decline RPC); test fixture added. No production project rules were installed.
- Stage on a matching non-production database with test roles. Verify normal Creator/Freelancer denials; super/finance/support/marketing allowed and denied operations; valid/expired/used invitations; null inputs; real admin console and mobile invite decline; existing payment and Premium flows. Use synthetic accounts and sandbox payments only.
- Verify function ACLs and run advisors after staging. Generate reviewed tracked migration; back up exact prior function definitions and ACLs for rollback. Apply to production separately only after tests pass.
- Do not treat merging this documentation branch as database activation. Production candidate SQL and Phase 1.3 tests were not executed here.
