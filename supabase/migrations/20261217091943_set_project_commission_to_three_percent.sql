-- New projects snapshot the server-owned global commission setting.
-- Historical projects, order intents, payments, proofs and payouts are untouched.
SET LOCAL lock_timeout = '5s';

UPDATE public.platform_settings
SET value = '3', updated_at = now(), updated_by = NULL
WHERE key = 'commission_rate';

DO $check$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.platform_settings WHERE key='commission_rate' AND value='3') THEN
    RAISE EXCEPTION 'Commission setting not updated';
  END IF;
END $check$;

ALTER TABLE public.platform_settings
  ADD CONSTRAINT ax_project_commission_whole_percent
  CHECK (key IS DISTINCT FROM 'commission_rate' OR
    (value IS NOT NULL AND char_length(value)<=16 AND value ~ '^(100|[0-9]{1,2})([.]0+)?$'));

ALTER TABLE public.projects ALTER COLUMN commission_rate SET DEFAULT 3;

CREATE OR REPLACE FUNCTION public.ax_guard_project_payment_fields()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
 configured_rate text;
BEGIN
 -- Function owner never determines caller privilege; verified gateway JWT role does.
 IF auth.role() = 'service_role' THEN RETURN NEW; END IF;
 IF TG_OP = 'INSERT' THEN
  IF NEW.paid IS TRUE OR NEW.status = 'completed' THEN
   RAISE EXCEPTION 'Settlement must be verified by server';
  END IF;
  -- Authoritative whole-percent rate comes from the super-admin-controlled setting.
  -- Ignore any client-provided commission, including older clients' explicit 15.
  SELECT value INTO configured_rate FROM public.platform_settings WHERE key='commission_rate';
  IF configured_rate IS NULL OR char_length(configured_rate)>16 OR
     configured_rate !~ '^(100|[0-9]{1,2})([.]0+)?$' THEN
   RAISE EXCEPTION 'Project commission setting is unavailable or invalid';
  END IF;
  NEW.commission_rate := configured_rate::numeric::integer;
 ELSE
  IF NEW.paid IS DISTINCT FROM OLD.paid OR NEW.commission_rate IS DISTINCT FROM OLD.commission_rate THEN
   RAISE EXCEPTION 'Settlement fields are server managed';
  END IF;
  IF NEW.id IS DISTINCT FROM OLD.id THEN RAISE EXCEPTION 'Project ID is immutable'; END IF;
  IF NEW.creator_id IS DISTINCT FROM OLD.creator_id THEN RAISE EXCEPTION 'Project owner is immutable'; END IF;
  IF EXISTS (SELECT 1 FROM public.ax_project_order_intents i WHERE i.project_id = OLD.id) THEN
   IF ROW(NEW.budget,NEW.freelancer_id,NEW.status,NEW.edited_uploaded) IS DISTINCT FROM ROW(OLD.budget,OLD.freelancer_id,OLD.status,OLD.edited_uploaded) THEN
    RAISE EXCEPTION 'Payment intent exists; settlement changes require support';
   END IF;
  ELSIF OLD.paid IS TRUE AND ROW(NEW.budget,NEW.freelancer_id,NEW.status,NEW.edited_uploaded) IS DISTINCT FROM ROW(OLD.budget,OLD.freelancer_id,OLD.status,OLD.edited_uploaded) THEN
   RAISE EXCEPTION 'Historical paid project settlement is locked';
  END IF;
 END IF;
 RETURN NEW;
END;
$function$;
