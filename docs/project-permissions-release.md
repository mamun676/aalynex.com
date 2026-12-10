# Phase 1.3 — project permissions (staged, not deployed)

Base: upstream main 4300ea0. Live schema inspection found 0 mismatched attachment owner/project rows, 0 self-assignments and 0 Open Market projects with explicit invitations. Existing project ID/owner immutability, payment settlement and managed-editor guards were confirmed; none are replaced.

## Proposed changes
- Restrictive INSERT policy for projects: authenticated actor must own the new project, even if another permissive INSERT policy allows it.
- Restrictive INSERT/DELETE policies for attachments: both attachment owner and referenced project owner must match the actor. Existing SELECT policy is unchanged.
- Participant UPDATE trigger: an unassigned freelancer may only claim an eligible open project by changing assignment and status. Existing market RPC remains responsible for atomic first acceptance and Premium eligibility. Assigned freelancers may only change legacy negotiation budget/deadline and delivery flag. Creator/admin and trusted service paths retain existing capabilities; existing settlement triggers still apply.
- Restrictive UPDATE compatibility: the existing `projects_open_market_creator_update` policy requires the creator on every direct update, even for assigned freelancers or private invite acceptance. A read-only production simulation confirmed that an assigned freelancer can read their project but fails this owner gate. The staged SQL changes that policy only alongside the participant field guard; the creator-side Open Market role restriction and original permissive policies remain in effect. Direct Open Market claiming stays outside this allowance and uses the existing RPC. Test both direct invite acceptance and assigned delivery/negotiation with authenticated JWTs, not only temporary trigger fixtures. This is not yet a deployed fix.
- No frontend or live database changes in this branch. Budget/deadline mutual consent, creator reassignment/status constraints, and server media signer access are deferred until their full workflows are verified; do not claim these are fixed.

## Release gates
1. Create a staging database/branch with matching schema and non-production Creator, Freelancer and unrelated accounts. Verify app clients, including any mobile clients, use the permitted mutations. Verify current policy and trigger definitions match the audited schema. Generate a tracked migration using Supabase CLI and the reviewed SQL candidate (not yet a migration).
2. Apply `docs/project-permissions-staging.sql` on staging only. If any statement fails, roll back the transaction. Do not apply to production from a GitHub merge.
3. Run `tests/project-permissions-staging.sql` using the staging SQL editor. It uses synthetic project rows in a temporary table to exercise the actual trigger and rolls back. Also run the following API/RLS matrix with real staging JWTs and fixtures:
   - Creator creates and edits own project; inserts/deletes own attachment; rating workflow still works.
   - Actor cannot insert project for another owner or attach own file metadata to another creator's project (including a project visible as an invite).
   - Invited freelancer claims open project normally; additional changes in the same claim fail.
   - Unrelated freelancer cannot claim private project; Open Market first-winner claim succeeds once, Premium guard remains effective.
   - Assigned freelancer cannot change title/description/rating/invitations/assignment/status; existing budget/deadline negotiation and edited_uploaded writes still work before settlement lock.
   - Server settlement, paid download, admin operations, account deletion and source attachment preview work normally. Check payment-intent locks still reject changes.
   - Test both Mamun/Vasu roles using staging equivalents, and verify existing chat privacy and file cache fixes.
4. Check advisors, confirm production schema unchanged since inspection, take backup/rollback plan, then deploy tracked migration separately and repeat authorized two-account QA. No real payments or customer records in tests.

## Rollback
Remove only this change (do not remove existing guards):
```sql
BEGIN;
-- Restore the exact audited restrictive gate before removing the new field guard.
ALTER POLICY projects_open_market_creator_update ON public.projects
USING ((SELECT auth.uid()) = creator_id)
WITH CHECK (
  (SELECT auth.uid()) = creator_id
  AND (open_market IS FALSE OR EXISTS (
    SELECT 1 FROM public.profiles pf
    WHERE pf.id = projects.creator_id AND pf.role = 'creator'
  ))
);
DROP TRIGGER IF EXISTS ax_phase1_project_participant_update ON public.projects;
DROP FUNCTION IF EXISTS public.ax_phase1_guard_project_participant_update();
DROP POLICY IF EXISTS ax_phase1_attachment_delete_owner ON public.project_attachments;
DROP POLICY IF EXISTS ax_phase1_attachment_insert_owner ON public.project_attachments;
DROP POLICY IF EXISTS ax_phase1_project_insert_owner ON public.projects;
COMMIT;
```
