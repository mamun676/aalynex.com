-- REVIEW/STAGING ONLY. Generate a tracked migration after staging QA.
-- Do not apply directly to production before the release checklist is complete.
BEGIN;

-- Existing permissive policies remain intact. These restrictions must also pass.
CREATE POLICY ax_phase1_project_insert_owner
ON public.projects AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (creator_id = (SELECT auth.uid()));

CREATE POLICY ax_phase1_attachment_insert_owner
ON public.project_attachments AS RESTRICTIVE FOR INSERT TO authenticated
WITH CHECK (
  creator_id = (SELECT auth.uid())
  AND EXISTS (
    SELECT 1 FROM public.projects p
    WHERE p.id = project_attachments.project_id
      AND p.creator_id = (SELECT auth.uid())
  )
);

CREATE POLICY ax_phase1_attachment_delete_owner
ON public.project_attachments AS RESTRICTIVE FOR DELETE TO authenticated
USING (
  creator_id = (SELECT auth.uid())
  AND EXISTS (
    SELECT 1 FROM public.projects p
    WHERE p.id = project_attachments.project_id
      AND p.creator_id = (SELECT auth.uid())
  )
);

-- Keep existing creator workflows, settlement guards and managed-editor checks.
-- The trigger also sees the verified end-user identity inside the market RPC.
CREATE FUNCTION public.ax_phase1_guard_project_participant_update()
RETURNS trigger
LANGUAGE plpgsql
SECURITY INVOKER
SET search_path = ''
AS $guard$
DECLARE
  actor uuid := auth.uid();
  jwt_role text := coalesce(auth.role(), '');
BEGIN
  IF jwt_role = 'service_role' OR
     (jwt_role = '' AND actor IS NULL AND session_user IN ('postgres','supabase_admin'))
  THEN RETURN NEW; END IF;

  IF actor IS NULL THEN
    RAISE EXCEPTION 'Sign in required' USING ERRCODE = '42501';
  END IF;

  IF public.is_admin() OR actor = OLD.creator_id THEN
    RETURN NEW;
  END IF;

  IF OLD.freelancer_id = actor THEN
    -- Legacy negotiation writes budget/deadline directly. Retain until a
    -- server-verified offer acceptance RPC is deployed.
    -- Delivery writes edited_uploaded; payment/status guards remain active.
    IF (to_jsonb(NEW) - ARRAY['budget','deadline','edited_uploaded']::text[])
       IS DISTINCT FROM
       (to_jsonb(OLD) - ARRAY['budget','deadline','edited_uploaded']::text[])
    THEN
      RAISE EXCEPTION 'Project fields are not editable by this participant'
        USING ERRCODE = '42501';
    END IF;
    RETURN NEW;
  END IF;

  -- The existing axv8_decline_project_invite RPC removes only the caller's
  -- invitation. Preserve that mobile workflow without permitting other edits.
  IF OLD.freelancer_id IS NULL AND OLD.status = 'open'
     AND actor::text = ANY(OLD.invited_freelancers)
     AND NEW.invited_freelancers IS NOT DISTINCT FROM array_remove(OLD.invited_freelancers, actor::text)
     AND (to_jsonb(NEW) - 'invited_freelancers')
         IS NOT DISTINCT FROM (to_jsonb(OLD) - 'invited_freelancers')
  THEN RETURN NEW; END IF;

  -- Private invitation or verified Open Market claim: only assignment/status.
  -- Existing RLS and the market RPC still decide which row may be claimed.
  IF OLD.freelancer_id IS NULL AND OLD.status = 'open'
     AND OLD.creator_id IS DISTINCT FROM actor
     AND NEW.freelancer_id = actor AND NEW.status = 'ongoing'
     AND EXISTS (SELECT 1 FROM public.profiles pf WHERE pf.id = actor AND pf.role = 'freelancer')
     AND (
       (OLD.open_market IS FALSE AND actor::text = ANY(OLD.invited_freelancers))
       OR (OLD.open_market IS TRUE AND OLD.market_ready IS TRUE)
     )
     AND (to_jsonb(NEW) - ARRAY['freelancer_id','status']::text[])
         IS NOT DISTINCT FROM
         (to_jsonb(OLD) - ARRAY['freelancer_id','status']::text[])
  THEN RETURN NEW; END IF;

  RAISE EXCEPTION 'Project assignment or update not authorized'
    USING ERRCODE = '42501';
END
$guard$;

CREATE TRIGGER ax_phase1_project_participant_update
BEFORE UPDATE ON public.projects
FOR EACH ROW EXECUTE FUNCTION public.ax_phase1_guard_project_participant_update();

REVOKE ALL ON FUNCTION public.ax_phase1_guard_project_participant_update() FROM PUBLIC, anon, authenticated;

-- The existing RESTRICTIVE update policy requires the creator for EVERY
-- update, intersecting even with the invited/assigned freelancer policies.
-- Restore the intended direct invitation acceptance and assigned delivery/
-- negotiation paths, but only together with the field guard above.
-- The existing permissive policies still have to pass.
ALTER POLICY projects_open_market_creator_update ON public.projects
USING (
  creator_id = (SELECT auth.uid())
  OR (
    freelancer_id = (SELECT auth.uid())
    AND EXISTS (SELECT 1 FROM public.profiles pf
      WHERE pf.id = (SELECT auth.uid()) AND pf.role = 'freelancer')
  )
  OR (
    freelancer_id IS NULL AND status = 'open' AND open_market IS FALSE
    AND (SELECT auth.uid())::text = ANY(invited_freelancers)
    AND EXISTS (SELECT 1 FROM public.profiles pf
      WHERE pf.id = (SELECT auth.uid()) AND pf.role = 'freelancer')
  )
)
WITH CHECK (
  (
    creator_id = (SELECT auth.uid())
    AND (open_market IS FALSE OR EXISTS (
      SELECT 1 FROM public.profiles pf
      WHERE pf.id = projects.creator_id AND pf.role = 'creator'
    ))
  )
  OR (
    freelancer_id = (SELECT auth.uid())
    AND EXISTS (SELECT 1 FROM public.profiles pf
      WHERE pf.id = (SELECT auth.uid()) AND pf.role = 'freelancer')
  )
);

COMMIT;
