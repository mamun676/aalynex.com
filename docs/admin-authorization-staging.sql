-- STAGING ONLY. Do not apply to production until role-based QA is complete.
-- Exact live definitions were inspected on 2026-12-10; fail if drifted.
-- CREATE OR REPLACE preserves existing ACLs and owners. No role grants are widened.
BEGIN;
DO $preflight$
BEGIN
  IF md5(pg_get_functiondef('public.ax_admin_manual_premium(text,jsonb)'::regprocedure)) IS DISTINCT FROM 'fd4a6e2cc396b1d244434048a568190b' THEN RAISE EXCEPTION 'Function changed since review: ax_admin_manual_premium'; END IF;
  IF md5(pg_get_functiondef('public.ax_admin_read(text)'::regprocedure)) IS DISTINCT FROM 'fca4803c0c41ba1a7d18759ece45e712' THEN RAISE EXCEPTION 'Function changed since review: ax_admin_read'; END IF;
  IF md5(pg_get_functiondef('public.ax_admin_write(text,text,text,text,jsonb)'::regprocedure)) IS DISTINCT FROM 'e9240a627d84e5e4b7fd6ef3eafdd7ab' THEN RAISE EXCEPTION 'Function changed since review: ax_admin_write'; END IF;
  IF md5(pg_get_functiondef('public.ax_claim_invite(text)'::regprocedure)) IS DISTINCT FROM '5df3e26216bd5eb774a0d30e0b7e23d7' THEN RAISE EXCEPTION 'Function changed since review: ax_claim_invite'; END IF;
  IF md5(pg_get_functiondef('public.ax_record_manual_payout(text,numeric,text,text,text)'::regprocedure)) IS DISTINCT FROM '71660e2db41512bee4a9773958a979e9' THEN RAISE EXCEPTION 'Function changed since review: ax_record_manual_payout'; END IF;
END;
$preflight$;

CREATE OR REPLACE FUNCTION public.ax_admin_manual_premium(p_action text, p_payload jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE
  v_actor uuid := auth.uid();
  v_user uuid;
  v_months integer;
  v_reason text;
  v_grant public.ax_manual_premium_grants%ROWTYPE;
  v_response jsonb;
BEGIN
  IF v_actor IS NULL OR NOT EXISTS (
    SELECT 1 FROM public.admin_users
    WHERE auth_id = v_actor AND role = 'super_admin'
  ) THEN
    RAISE EXCEPTION 'Super Admin required for Premium grants' USING ERRCODE='42501';
  END IF;
  IF p_action = 'list' THEN
    IF jsonb_typeof(p_payload->'user_ids') IS DISTINCT FROM 'array' THEN
      RAISE EXCEPTION 'Pass an array of user IDs' USING ERRCODE='22023';
    END IF;
    IF jsonb_array_length(p_payload->'user_ids') > 25 THEN
      RAISE EXCEPTION 'Pass up to 25 user IDs' USING ERRCODE='22023';
    END IF;
    SELECT coalesce(jsonb_agg(jsonb_build_object(
      'user_id',g.user_id, 'status',g.status,
      'expires_at',g.expires_at, 'granted_at',g.granted_at,
      'is_active',g.status='active' AND g.expires_at>now(),
      'revoked_at',g.revoked_at
    ) ORDER BY g.granted_at DESC),'[]'::jsonb)
    INTO v_response
    FROM public.ax_manual_premium_grants g
    WHERE g.user_id IN (
      SELECT id.value::uuid FROM jsonb_array_elements_text(p_payload->'user_ids') AS id(value)
    );
    RETURN v_response;
  END IF;
  IF p_action IS NULL OR p_action NOT IN ('grant','revoke') THEN
    RAISE EXCEPTION 'Unsupported Premium grant operation' USING ERRCODE='22023';
  END IF;
  IF NULLIF(btrim(coalesce(p_payload->>'user_id','')),'') IS NULL THEN
    RAISE EXCEPTION 'User ID required' USING ERRCODE='22023';
  END IF;
  v_user := (p_payload->>'user_id')::uuid;
  IF NOT EXISTS (SELECT 1 FROM public.profiles WHERE id = v_user) THEN
    RAISE EXCEPTION 'User profile not found' USING ERRCODE='22023';
  END IF;
  PERFORM pg_advisory_xact_lock(hashtextextended('ax-premium-manual-'||v_user::text,0));
  IF p_action = 'grant' THEN
    v_months := (p_payload->>'months')::integer;
    IF v_months IS NULL OR v_months NOT IN (1,3,6,12,24,120) THEN
      RAISE EXCEPTION 'Invalid grant duration' USING ERRCODE='22023';
    END IF;
    v_reason := NULLIF(btrim(coalesce(p_payload->>'reason','')),'');
    IF length(coalesce(v_reason,'')) > 240 THEN
      RAISE EXCEPTION 'Reason too long' USING ERRCODE='22023';
    END IF;
    INSERT INTO public.ax_manual_premium_grants AS g (
      user_id,status,granted_at,expires_at,granted_by,revoked_at,revoked_by,reason,updated_at
    ) VALUES (
      v_user,'active',now(),now()+make_interval(months=>v_months),v_actor,NULL,NULL,v_reason,now()
    )
    ON CONFLICT (user_id) DO UPDATE SET
      status='active', granted_at=now(), expires_at=now()+make_interval(months=>v_months),
      granted_by=v_actor, revoked_at=NULL, revoked_by=NULL,
      reason=v_reason, updated_at=now()
    RETURNING * INTO v_grant;
    INSERT INTO public.ax_admin_audit(actor_user_id,resource,operation,record_id,details)
    VALUES(v_actor,'manual_premium','grant',v_user::text,
      jsonb_build_object('months',v_months,'expires_at',v_grant.expires_at));
  ELSE
    UPDATE public.ax_manual_premium_grants
    SET status='revoked', revoked_at=now(), revoked_by=v_actor, updated_at=now()
    WHERE user_id=v_user AND status='active'
    RETURNING * INTO v_grant;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'No active manual grant to revoke' USING ERRCODE='P0002';
    END IF;
    INSERT INTO public.ax_admin_audit(actor_user_id,resource,operation,record_id,details)
    VALUES(v_actor,'manual_premium','revoke',v_user::text,
      jsonb_build_object('revoked_at',v_grant.revoked_at));
  END IF;
  RETURN jsonb_build_object('user_id',v_grant.user_id,'status',v_grant.status,
    'expires_at',v_grant.expires_at,'is_active',v_grant.status='active' AND v_grant.expires_at>now());
END;
$function$;

CREATE OR REPLACE FUNCTION public.ax_admin_read(p_resource text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE role0 text:=coalesce(public.ax_console_role(),''); q text; answer jsonb; BEGIN
 IF auth.uid() IS NULL OR role0 NOT IN ('super_admin','finance_admin','marketing_admin','support_admin') THEN RAISE EXCEPTION 'Admin access required'; END IF;
 IF p_resource IN ('payments','freelancer_payout','manual_payouts','invoices') AND role0 NOT IN ('super_admin','finance_admin') THEN RAISE EXCEPTION 'Finance access required'; END IF;
 IF p_resource IN ('admin_users','admin_invite_codes','ax_admin_audit') AND role0<>'super_admin' THEN RAISE EXCEPTION 'Super admin required'; END IF;
 IF p_resource IN ('profiles','projects') AND role0 NOT IN ('super_admin','finance_admin','marketing_admin','support_admin') THEN RAISE EXCEPTION 'Not allowed'; END IF;
 IF p_resource IN ('managed_editors','service_commissions','subscription_plans') AND role0 NOT IN ('super_admin','finance_admin','marketing_admin') THEN RAISE EXCEPTION 'Not allowed'; END IF;
 IF p_resource IN ('subscriptions') AND role0 NOT IN ('super_admin','finance_admin','marketing_admin') THEN RAISE EXCEPTION 'Not allowed'; END IF;
 IF p_resource IN ('marketing_notes','ai_usage') AND role0 NOT IN ('super_admin','marketing_admin') THEN RAISE EXCEPTION 'Marketing access required'; END IF;
 IF p_resource='disputes' AND role0 NOT IN ('super_admin','support_admin') THEN RAISE EXCEPTION 'Support access required'; END IF;
 IF p_resource='platform_settings' AND role0 NOT IN ('super_admin','finance_admin') THEN RAISE EXCEPTION 'Not allowed'; END IF;
 CASE p_resource
 WHEN 'profiles' THEN
  IF role0 IN ('super_admin','finance_admin') THEN q:='SELECT to_jsonb(t) x FROM public.profiles t';
  ELSE q:='SELECT jsonb_build_object(''id'',id,''name'',name,''role'',role,''profession'',profession,''platform'',platform,''created_at'',created_at) x FROM public.profiles'; END IF;
 WHEN 'projects' THEN
  IF role0 IN ('super_admin','finance_admin') THEN q:='SELECT to_jsonb(t)||jsonb_build_object(''profiles'',jsonb_build_object(''name'',c.name),''freelancer'',to_jsonb(f)) x FROM public.projects t LEFT JOIN public.profiles c ON c.id=t.creator_id LEFT JOIN public.profiles f ON f.id=t.freelancer_id';
  ELSE q:='SELECT jsonb_build_object(''id'',id,''title'',title,''status'',status,''deadline'',deadline,''creator_id'',creator_id,''freelancer_id'',freelancer_id,''created_at'',created_at) x FROM public.projects'; END IF;
 WHEN 'payments' THEN q:='SELECT to_jsonb(t)||jsonb_build_object(''projects'',to_jsonb(p),''creator'',to_jsonb(c),''freelancer'',to_jsonb(f)) x FROM public.payments t LEFT JOIN public.projects p ON p.id=t.project_id LEFT JOIN public.profiles c ON c.id=t.creator_id LEFT JOIN public.profiles f ON f.id=t.freelancer_id';
 WHEN 'managed_editors' THEN q:='SELECT to_jsonb(t)||jsonb_build_object(''freelancer'',jsonb_build_object(''id'',f.id,''name'',f.name,''profession'',f.profession,''skills'',f.skills),''promoter'',jsonb_build_object(''name'',a.name)) x FROM public.managed_editors t LEFT JOIN public.profiles f ON f.id=t.freelancer_id LEFT JOIN public.admin_users a ON a.id=t.promoted_by';
 WHEN 'disputes' THEN q:='SELECT to_jsonb(t)||jsonb_build_object(''projects'',jsonb_build_object(''id'',p.id,''title'',p.title),''reporter'',jsonb_build_object(''id'',r.id,''name'',r.name,''role'',r.role),''against'',jsonb_build_object(''id'',a.id,''name'',a.name,''role'',a.role)) x FROM public.disputes t LEFT JOIN public.projects p ON p.id=t.project_id LEFT JOIN public.profiles r ON r.id=t.reported_by LEFT JOIN public.profiles a ON a.id=t.against_user_id';
 WHEN 'subscriptions' THEN
  IF role0='marketing_admin' THEN q:='SELECT jsonb_build_object(''status'',status,''current_period_end'',current_period_end,''trial_ends_at'',trial_ends_at) x FROM public.subscriptions';
  ELSE q:='SELECT to_jsonb(s)||jsonb_build_object(''plan_key'',p.plan_key) x FROM public.subscriptions s LEFT JOIN public.subscription_plans p ON p.id=s.plan_id'; END IF;
 WHEN 'admin_users','admin_invite_codes','freelancer_payout','manual_payouts','invoices','service_commissions','subscription_plans','marketing_notes','ai_usage','ax_admin_audit' THEN q:=format('SELECT to_jsonb(t) x FROM public.%I t',p_resource);
 WHEN 'platform_settings' THEN q:='SELECT to_jsonb(t) x FROM public.platform_settings t WHERE key=''commission_rate''';
 ELSE RAISE EXCEPTION 'Unknown resource'; END CASE;
 EXECUTE 'SELECT coalesce(jsonb_agg(x),''[]''::jsonb) FROM ('||q||') rows0' INTO answer; RETURN answer;
END $function$;

CREATE OR REPLACE FUNCTION public.ax_admin_write(p_resource text, p_operation text, p_match text DEFAULT NULL::text, p_field text DEFAULT 'id'::text, p jsonb DEFAULT '{}'::jsonb)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE a public.admin_users; r jsonb; mid uuid; rate0 numeric; plan0 uuid; token text; n integer; managed_code text; BEGIN
 SELECT * INTO a FROM public.admin_users WHERE auth_id=auth.uid(); IF NOT FOUND OR auth.uid() IS NULL OR a.role IS NULL OR a.role NOT IN ('super_admin','finance_admin','marketing_admin','support_admin') THEN RAISE EXCEPTION 'Admin access required'; END IF;
 IF p_resource='admin_users' AND p_operation='update' THEN
  IF p_match IS DISTINCT FROM a.id::text AND a.role<>'super_admin' THEN RAISE EXCEPTION 'Not allowed'; END IF;
  IF p ? 'role' THEN
   IF a.role<>'super_admin' OR p->>'role' IS NULL OR p->>'role' NOT IN ('super_admin','finance_admin','marketing_admin','support_admin') THEN RAISE EXCEPTION 'Super admin required'; END IF;
   PERFORM pg_advisory_xact_lock(hashtextextended('ax-admin-role-change',0));
   IF p_match=a.id::text AND p->>'role'<>'super_admin' AND (SELECT count(*) FROM public.admin_users WHERE role='super_admin')<=1 THEN RAISE EXCEPTION 'Cannot remove the last super admin'; END IF;
   UPDATE public.admin_users SET role=p->>'role',position=initcap(replace(p->>'role','_',' ')) WHERE id=p_match::uuid RETURNING to_jsonb(admin_users.*) INTO r;
  ELSE UPDATE public.admin_users SET name=coalesce(nullif(trim(p->>'name'),''),name),phone=coalesce(p->>'phone',phone) WHERE id=p_match::uuid RETURNING to_jsonb(admin_users.*) INTO r; END IF;
 ELSIF p_resource='marketing_notes' THEN
  IF a.role NOT IN ('super_admin','marketing_admin') THEN RAISE EXCEPTION 'Marketing access required'; END IF;
  IF p_operation='insert' THEN
   IF length(trim(coalesce(p->>'title','')))=0 THEN RAISE EXCEPTION 'Title required'; END IF;
   INSERT INTO public.marketing_notes(title,body,created_by,created_by_name) VALUES(p->>'title',p->>'body',auth.uid(),a.name) RETURNING to_jsonb(marketing_notes.*) INTO r;
  ELSIF p_operation='update' AND a.role='super_admin' THEN UPDATE public.marketing_notes SET seen_by_super=true WHERE id=p_match::uuid RETURNING to_jsonb(marketing_notes.*) INTO r;
  ELSE RAISE EXCEPTION 'Not allowed'; END IF;
 ELSIF p_resource='disputes' THEN
  IF a.role NOT IN ('super_admin','support_admin') OR p_operation<>'update' OR p->>'status' NOT IN ('resolved','dismissed') THEN RAISE EXCEPTION 'Not allowed'; END IF;
  UPDATE public.disputes SET status=p->>'status',resolved_at=now(),resolved_by=a.id WHERE id=p_match::uuid RETURNING to_jsonb(disputes.*) INTO r;
 ELSE
  IF a.role<>'super_admin' THEN RAISE EXCEPTION 'Super admin required'; END IF;
  CASE p_resource
  WHEN 'platform_settings' THEN
   IF p_operation<>'update' OR p_field<>'key' OR p_match<>'commission_rate' THEN RAISE EXCEPTION 'Unsupported setting'; END IF;
   rate0:=(p->>'value')::numeric; IF rate0<0 OR rate0>100 OR rate0 IS NULL THEN RAISE EXCEPTION 'Rate must be 0–100'; END IF;
   INSERT INTO public.platform_settings(key,value,updated_by,updated_at) VALUES('commission_rate',rate0::text,a.id,now()) ON CONFLICT(key) DO UPDATE SET value=excluded.value,updated_by=a.id,updated_at=now() RETURNING to_jsonb(platform_settings.*) INTO r;
  WHEN 'service_commissions' THEN
   IF p ? 'commission_rate' AND ((p->>'commission_rate')::numeric<0 OR (p->>'commission_rate')::numeric>100) THEN RAISE EXCEPTION 'Rate must be 0–100'; END IF;
   IF p_operation='insert' THEN INSERT INTO public.service_commissions(service_key,service_label,commission_rate,updated_by,updated_at) VALUES(p->>'service_key',p->>'service_label',(p->>'commission_rate')::numeric,a.id,now()) RETURNING to_jsonb(service_commissions.*) INTO r;
   ELSIF p_operation='update' THEN UPDATE public.service_commissions SET commission_rate=coalesce((p->>'commission_rate')::numeric,commission_rate),is_active=coalesce((p->>'is_active')::boolean,is_active),updated_by=a.id,updated_at=now() WHERE id=p_match::uuid RETURNING to_jsonb(service_commissions.*) INTO r;
   ELSE RAISE EXCEPTION 'Not allowed'; END IF;
  WHEN 'subscription_plans' THEN
   IF (p ? 'price' AND (p->>'price')::numeric<0) OR (p ? 'trial_days' AND (p->>'trial_days')::int<0) THEN RAISE EXCEPTION 'Nonnegative price/trial required'; END IF;
   IF p_operation='insert' THEN
    IF p->>'interval' NOT IN ('month','year','one_time') THEN RAISE EXCEPTION 'Invalid interval'; END IF;
    INSERT INTO public.subscription_plans(plan_key,name,description,price,interval,trial_days) VALUES(p->>'plan_key',p->>'name',p->>'description',(p->>'price')::numeric,p->>'interval',coalesce((p->>'trial_days')::int,0)) RETURNING to_jsonb(subscription_plans.*) INTO r;
   ELSIF p_operation='update' THEN UPDATE public.subscription_plans SET price=coalesce((p->>'price')::numeric,price),trial_days=coalesce((p->>'trial_days')::int,trial_days),is_active=coalesce((p->>'is_active')::boolean,is_active),updated_at=now() WHERE id=p_match::uuid RETURNING to_jsonb(subscription_plans.*) INTO r;
   ELSE RAISE EXCEPTION 'Not allowed'; END IF;
  WHEN 'managed_editors' THEN
   IF p_operation='insert' THEN
    PERFORM pg_advisory_xact_lock(hashtextextended('ax-managed-id',0)); SELECT count(*)+1 INTO n FROM public.managed_editors;
    LOOP managed_code:='AX-ME-'||lpad(n::text,greatest(4,length(n::text)),'0'); EXIT WHEN NOT EXISTS(SELECT 1 FROM public.managed_editors WHERE unique_id=managed_code); n:=n+1; END LOOP;
    IF NOT EXISTS(SELECT 1 FROM public.profiles WHERE id=(p->>'freelancer_id')::uuid AND role='freelancer') THEN RAISE EXCEPTION 'Choose a freelancer'; END IF;
    INSERT INTO public.managed_editors(freelancer_id,unique_id,promoted_by,notes) VALUES((p->>'freelancer_id')::uuid,managed_code,a.id,'Promoted by '||a.name) RETURNING to_jsonb(managed_editors.*) INTO r;
   ELSIF p_operation='delete' THEN DELETE FROM public.managed_editors WHERE id=p_match::uuid RETURNING to_jsonb(managed_editors.*) INTO r;
   ELSE RAISE EXCEPTION 'Not allowed'; END IF;
  WHEN 'admin_invite_codes' THEN
   IF p_operation<>'insert' THEN RAISE EXCEPTION 'Not allowed'; END IF;
   token:='AXA-'||upper(replace(gen_random_uuid()::text,'-',''));
   INSERT INTO public.admin_invite_codes(code,expires_at) VALUES(token,now()+interval '7 days') RETURNING to_jsonb(admin_invite_codes.*) INTO r;
  WHEN 'free_premium' THEN
   IF p_operation='grant' THEN
    n:=(p->>'months')::int; IF n NOT IN (1,6,12,120) THEN RAISE EXCEPTION 'Invalid grant duration'; END IF;
    SELECT id INTO plan0 FROM public.subscription_plans WHERE plan_key='aalynex_premium'; IF plan0 IS NULL THEN RAISE EXCEPTION 'Premium plan not found'; END IF;
    PERFORM pg_advisory_xact_lock(hashtextextended('ax-premium-'||p_match,0));
    SELECT id INTO mid FROM public.subscriptions WHERE user_id=p_match::uuid AND plan_id=plan0 AND razorpay_subscription_id IS NULL AND autopay=false ORDER BY created_at DESC LIMIT 1 FOR UPDATE;
    IF mid IS NULL THEN INSERT INTO public.subscriptions(user_id,plan_id,status,autopay,current_period_start,current_period_end) VALUES(p_match::uuid,plan0,'active',false,now(),now()+make_interval(months=>n)) RETURNING to_jsonb(subscriptions.*) INTO r;
    ELSE UPDATE public.subscriptions SET status='active',cancelled_at=NULL,current_period_start=now(),current_period_end=now()+make_interval(months=>n),updated_at=now() WHERE id=mid RETURNING to_jsonb(subscriptions.*) INTO r; END IF;
   ELSIF p_operation='revoke' THEN
    WITH changed AS (UPDATE public.subscriptions SET status='cancelled',cancelled_at=now(),updated_at=now() WHERE user_id=p_match::uuid AND razorpay_subscription_id IS NULL AND autopay=false AND plan_id IN(SELECT id FROM public.subscription_plans WHERE plan_key='aalynex_premium') RETURNING *) SELECT coalesce(jsonb_agg(to_jsonb(changed)),'[]') INTO r FROM changed;
   ELSE RAISE EXCEPTION 'Not allowed'; END IF;
  ELSE RAISE EXCEPTION 'Unsupported admin mutation'; END CASE;
 END IF;
 IF r IS NULL THEN RAISE EXCEPTION 'Record not found or no changes applied'; END IF;
 INSERT INTO public.ax_admin_audit(actor_user_id,resource,operation,record_id,details) VALUES(auth.uid(),p_resource,p_operation,p_match,p-'phone'); RETURN r;
END $function$;

CREATE OR REPLACE FUNCTION public.ax_claim_invite(p_code text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE inv public.ax_team_invites; old public.admin_invite_codes; em text; nm text; confirmed timestamptz; BEGIN
 IF auth.uid() IS NULL THEN RAISE EXCEPTION 'Verify your email and sign in first'; END IF;
 SELECT lower(email),coalesce(raw_user_meta_data->>'name','Team member'),email_confirmed_at INTO em,nm,confirmed FROM auth.users WHERE id=auth.uid();
 IF confirmed IS NULL OR em IS NULL OR length(trim(em))=0 THEN RAISE EXCEPTION 'Email verification required'; END IF;
 SELECT * INTO inv FROM public.ax_team_invites WHERE token_hash=encode(sha256(convert_to(upper(trim(p_code)),'UTF8')),'hex') FOR UPDATE;
 IF FOUND THEN
  IF inv.used_at IS NOT NULL OR inv.expires_at IS NULL OR inv.expires_at<=now() OR lower(inv.email) IS DISTINCT FROM em THEN RAISE EXCEPTION 'Invalid, expired or already used invitation'; END IF;
  INSERT INTO public.ax_team_members(user_id,display_name,team,reporting_role,manager_id) VALUES(auth.uid(),inv.display_name,inv.team,inv.reporting_role,inv.manager_id);
  UPDATE public.ax_team_invites SET used_by=auth.uid(),used_at=now() WHERE id=inv.id;
 ELSE
  SELECT * INTO old FROM public.admin_invite_codes WHERE upper(code)=upper(trim(p_code)) FOR UPDATE;
  IF NOT FOUND OR old.is_used IS DISTINCT FROM false OR old.expires_at IS NULL OR old.expires_at<=now() THEN RAISE EXCEPTION 'Invalid, expired or already used invitation'; END IF;
  INSERT INTO public.admin_users(auth_id,name,email,role,position) VALUES(auth.uid(),nm,em,'support_admin','Support Admin');
  UPDATE public.admin_invite_codes SET is_used=true,used_by=auth.uid() WHERE id=old.id;
 END IF;
 RETURN public.ax_console_session();
END $function$;

CREATE OR REPLACE FUNCTION public.ax_record_manual_payout(p_project text, p_amount numeric, p_method text, p_reference text, p_proof_path text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public'
AS $function$
DECLARE pr public.projects; pay public.payments; net0 numeric; fee0 numeric; rate0 numeric; result0 jsonb; BEGIN
 IF auth.uid() IS NULL OR coalesce(public.ax_console_role(),'') NOT IN ('super_admin','finance_admin') THEN RAISE EXCEPTION 'Finance access required'; END IF;
 IF p_method IS NULL OR p_method NOT IN ('upi','bank') OR length(trim(coalesce(p_reference,'')))<3 THEN RAISE EXCEPTION 'Transfer method and transaction reference required'; END IF;
 SELECT * INTO pr FROM public.projects WHERE id=p_project FOR UPDATE;
 IF NOT FOUND OR pr.status<>'completed' OR pr.paid IS NOT TRUE OR pr.freelancer_id IS NULL THEN RAISE EXCEPTION 'Completed, client-paid project with an assigned editor required'; END IF;
 IF EXISTS(SELECT 1 FROM public.manual_payouts WHERE project_id=p_project AND status='paid') THEN RAISE EXCEPTION 'A paid payout already exists for this project'; END IF;
 IF (SELECT count(*) FROM public.payments WHERE project_id=p_project AND status IN ('paid','captured','succeeded'))<>1 THEN RAISE EXCEPTION 'Exactly one successful payment record required; reconcile this project first'; END IF;
 SELECT * INTO pay FROM public.payments WHERE project_id=p_project AND status IN ('paid','captured','succeeded') FOR UPDATE;
 IF pay.release_status='released' THEN RAISE EXCEPTION 'Legacy released payment must be reconciled before recording a new payout'; END IF;
 IF pay.freelancer_id<>pr.freelancer_id OR pay.amount<=0 OR pay.currency<>'INR' THEN RAISE EXCEPTION 'Payment/editor/currency mismatch'; END IF;
 IF pay.freelancer_amount>=0 AND pay.platform_fee>=0 AND pay.freelancer_amount+pay.platform_fee=pay.amount THEN fee0:=pay.platform_fee; net0:=pay.freelancer_amount;
 ELSE
  SELECT coalesce(pr.commission_rate,(SELECT value::numeric FROM public.platform_settings WHERE key='commission_rate')) INTO rate0;
  IF rate0 IS NULL OR rate0<0 OR rate0>100 THEN RAISE EXCEPTION 'Valid project commission required'; END IF;
  fee0:=round(pay.amount*rate0/100); net0:=pay.amount-fee0;
 END IF;
 IF p_amount IS NULL OR p_amount<>net0 OR p_amount<=0 THEN RAISE EXCEPTION 'Amount must equal the reconciled editor entitlement (%)',net0; END IF;
 IF p_proof_path IS NOT NULL AND (p_proof_path NOT LIKE p_project||'/%' OR p_proof_path LIKE '%..%' OR p_proof_path LIKE '%://%') THEN RAISE EXCEPTION 'Invalid proof path'; END IF;
 INSERT INTO public.manual_payouts(freelancer_id,project_id,amount,method,proof_url,status,notes,paid_by,paid_at) VALUES(pr.freelancer_id,pr.id,net0,p_method,p_proof_path,'paid',trim(p_reference),auth.uid(),now()) RETURNING to_jsonb(manual_payouts.*) INTO result0;
 UPDATE public.payments SET platform_fee=fee0,freelancer_amount=net0,release_status='released',released_by=(SELECT id FROM public.admin_users WHERE auth_id=auth.uid()),released_at=now() WHERE id=pay.id;
 INSERT INTO public.ax_admin_audit(actor_user_id,resource,operation,record_id,details) VALUES(auth.uid(),'manual_payouts','record_external_transfer',result0->>'id',jsonb_build_object('project_id',p_project,'amount',net0,'method',p_method));
 RETURN result0;
END $function$;

COMMIT;
