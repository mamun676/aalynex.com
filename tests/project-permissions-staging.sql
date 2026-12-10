-- STAGING ONLY, after docs/project-permissions-staging.sql.
-- No production data mutations. Temporary synthetic projects exercise the
-- actual deployed trigger; API-level RLS and other triggers need separate QA.
BEGIN;
CREATE TEMP TABLE ax_phase1_fixture (LIKE public.projects INCLUDING DEFAULTS) ON COMMIT DROP;

DO $test$
DECLARE
  owner_id uuid;
  editor_id uuid;
  other_id uuid;
  stmt text;
  affected integer;
BEGIN
  SELECT id INTO owner_id FROM public.profiles
  WHERE role='creator' AND NOT EXISTS (SELECT 1 FROM public.admin_users a WHERE a.auth_id=profiles.id) LIMIT 1;
  SELECT id INTO editor_id FROM public.profiles
  WHERE role='freelancer' AND NOT EXISTS (SELECT 1 FROM public.admin_users a WHERE a.auth_id=profiles.id) LIMIT 1;
  SELECT id INTO other_id FROM public.profiles
  WHERE role='freelancer' AND id<>editor_id
    AND NOT EXISTS (SELECT 1 FROM public.admin_users a WHERE a.auth_id=profiles.id) LIMIT 1;
  IF owner_id IS NULL OR editor_id IS NULL OR other_id IS NULL THEN
    RAISE EXCEPTION 'Stage one creator and two non-admin freelancer accounts first';
  END IF;

  INSERT INTO ax_phase1_fixture(id,creator_id,freelancer_id,status,invited_freelancers,open_market,market_ready,budget,title)
  VALUES ('assigned',owner_id,editor_id,'ongoing',ARRAY[editor_id::text],false,false,100,'Fixture'),
         ('invite',owner_id,NULL,'open',ARRAY[editor_id::text],false,false,100,'Fixture'),
         ('decline',owner_id,NULL,'open',ARRAY[editor_id::text,other_id::text],false,false,100,'Fixture'),
         ('market',owner_id,NULL,'open',ARRAY[]::text[],true,true,100,'Fixture'),
         ('unready',owner_id,NULL,'open',ARRAY[]::text[],true,false,100,'Fixture');

  CREATE TRIGGER ax_fixture_guard BEFORE UPDATE ON ax_phase1_fixture
    FOR EACH ROW EXECUTE FUNCTION public.ax_phase1_guard_project_participant_update();

  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',editor_id,'role','authenticated')::text,true);
  PERFORM set_config('request.jwt.claim.sub',editor_id::text,true);
  PERFORM set_config('request.jwt.claim.role','authenticated',true);

  UPDATE ax_phase1_fixture SET budget=120,deadline=current_date+5,edited_uploaded=true WHERE id='assigned';
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'Expected allowed delivery/negotiation update'; END IF;

  FOREACH stmt IN ARRAY ARRAY[
    'UPDATE ax_phase1_fixture SET title=''changed'' WHERE id=''assigned''',
    'UPDATE ax_phase1_fixture SET rating=5 WHERE id=''assigned''',
    'UPDATE ax_phase1_fixture SET freelancer_id=NULL WHERE id=''assigned''',
    'UPDATE ax_phase1_fixture SET status=''open'' WHERE id=''assigned''',
    'UPDATE ax_phase1_fixture SET open_market=true WHERE id=''assigned''',
    'UPDATE ax_phase1_fixture SET freelancer_id=auth.uid(),status=''ongoing'',budget=1 WHERE id=''invite''',
    'UPDATE ax_phase1_fixture SET freelancer_id=auth.uid(),status=''ongoing'' WHERE id=''unready'''
  ] LOOP
    BEGIN
      EXECUTE stmt;
      RAISE EXCEPTION 'Expected denial: %',stmt;
    EXCEPTION WHEN insufficient_privilege THEN NULL;
    END;
  END LOOP;

  BEGIN
    UPDATE ax_phase1_fixture SET invited_freelancers=ARRAY[]::text[] WHERE id='decline';
    RAISE EXCEPTION 'Expected denial of removal of another invitee';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;
  UPDATE ax_phase1_fixture SET invited_freelancers=array_remove(invited_freelancers,editor_id::text) WHERE id='decline';
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'Expected allowed own-invite decline'; END IF;

  UPDATE ax_phase1_fixture SET freelancer_id=editor_id,status='ongoing' WHERE id='invite';
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'Expected allowed invite claim'; END IF;
  UPDATE ax_phase1_fixture SET freelancer_id=editor_id,status='ongoing' WHERE id='market';
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'Expected allowed market trigger path'; END IF;

  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',other_id,'role','authenticated')::text,true);
  PERFORM set_config('request.jwt.claim.sub',other_id::text,true);
  BEGIN
    UPDATE ax_phase1_fixture SET budget=1 WHERE id='assigned';
    RAISE EXCEPTION 'Expected unrelated actor denial';
  EXCEPTION WHEN insufficient_privilege THEN NULL;
  END;

  PERFORM set_config('request.jwt.claims',jsonb_build_object('sub',owner_id,'role','authenticated')::text,true);
  PERFORM set_config('request.jwt.claim.sub',owner_id::text,true);
  UPDATE ax_phase1_fixture SET title='Creator edit' WHERE id='assigned';
  GET DIAGNOSTICS affected=ROW_COUNT;
  IF affected<>1 THEN RAISE EXCEPTION 'Expected allowed creator edit'; END IF;
END
$test$;

ROLLBACK;
