-- Preserve all previous payout eligibility logic. Permit an explicitly audited,
-- operator-authorized whole-rupee fee waiver only after validating original proof.
CREATE OR REPLACE FUNCTION aalynex_private.ax_payout_evidence_valid(p_project text, p_payment uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path TO ''
AS $function$
 SELECT EXISTS(
 SELECT 1 FROM public.projects p JOIN public.payments v ON v.project_id=p.id
 WHERE p.id=p_project AND v.id=p_payment
 AND p.status='completed' AND p.paid IS TRUE AND p.freelancer_id IS NOT NULL
 AND v.status IN ('paid','captured','succeeded') AND v.release_status='pending'
 AND v.creator_id=p.creator_id AND v.freelancer_id=p.freelancer_id
 AND v.currency='INR' AND v.amount>0 AND v.amount=p.budget
 AND v.freelancer_amount>0 AND v.platform_fee>=0
 AND v.freelancer_amount::bigint+v.platform_fee::bigint=v.amount
 AND NOT EXISTS(SELECT 1 FROM public.ax_project_order_intents i JOIN public.ax_project_payment_holds h ON h.intent_id=i.id WHERE i.project_id=p.id AND h.active IS TRUE)
 AND (
  NOT EXISTS(SELECT 1 FROM public.ax_project_order_intents i WHERE i.project_id=p.id)
  OR (
   (SELECT count(*) FROM public.ax_project_order_intents i WHERE i.project_id=p.id)=1
   AND EXISTS(SELECT 1 FROM public.ax_project_order_intents i JOIN public.ax_project_payment_proofs z ON z.intent_id=i.id
    WHERE i.project_id=p.id AND i.state='verified' AND i.creator_id=p.creator_id AND i.freelancer_id=p.freelancer_id
    AND i.budget_rupees=v.amount AND i.freelancer_rupees=v.freelancer_amount AND i.platform_rupees=v.platform_fee
    AND i.currency=v.currency AND z.project_id=p.id AND z.payment_row_id=v.id AND z.verified_at IS NOT NULL
    AND z.provider_order_id=i.provider_order_id AND z.provider_order_id=v.razorpay_order_id
    AND z.provider_payment_id=v.razorpay_payment_id AND z.amount_paise=i.amount_paise AND z.currency=i.currency)
  )
 )
 )
 OR EXISTS (
 SELECT 1 FROM public.projects p
 JOIN public.payments v ON v.project_id=p.id
 JOIN public.ax_project_order_intents i ON i.project_id=p.id
 JOIN public.ax_project_payment_proofs z ON z.intent_id=i.id AND z.payment_row_id=v.id
 JOIN public.ax_admin_audit a ON a.record_id=v.id::text
 WHERE p.id=p_project AND v.id=p_payment
 AND p.status='completed' AND p.paid IS TRUE AND p.freelancer_id IS NOT NULL
 AND v.status IN ('paid','captured','succeeded') AND v.release_status='pending'
 AND v.creator_id=p.creator_id AND v.freelancer_id=p.freelancer_id
 AND i.state='verified' AND i.creator_id=p.creator_id AND i.freelancer_id=p.freelancer_id
 AND i.budget_rupees=p.budget AND i.commission_rate=p.commission_rate
 AND v.currency='INR' AND i.currency=v.currency AND z.currency=v.currency
 AND v.amount>0 AND i.amount_paise=v.amount::bigint*100
 AND i.freelancer_rupees>0 AND i.platform_rupees>=0
 AND i.freelancer_rupees::bigint+i.platform_rupees::bigint=v.amount
 AND z.project_id=p.id AND z.verified_at IS NOT NULL
 AND z.provider_order_id=i.provider_order_id AND z.provider_order_id=v.razorpay_order_id
 AND z.provider_payment_id=v.razorpay_payment_id AND z.amount_paise=i.amount_paise
 AND (SELECT count(*) FROM public.ax_project_order_intents j WHERE j.project_id=p.id)=1
 AND NOT EXISTS(SELECT 1 FROM public.ax_project_order_intents j JOIN public.ax_project_payment_holds h ON h.intent_id=j.id WHERE j.project_id=p.id AND h.active IS TRUE)
 AND v.platform_fee=round(v.amount::numeric*3/100)::integer
 AND v.platform_fee<i.platform_rupees
 AND v.freelancer_amount>0 AND v.freelancer_amount::bigint+v.platform_fee::bigint=v.amount
 AND a.actor_user_id IS NULL AND a.resource='payments' AND a.operation='operator_approved_gross_fee_waiver'
 AND a.details @> pg_catalog.jsonb_build_object(
  'project_id',p.id,'intent_id',i.id,'gross_rupees',v.amount,'old_fee_rupees',i.platform_rupees,
  'old_editor_rupees',i.freelancer_rupees,'new_fee_rupees',v.platform_fee,
  'new_editor_rupees',v.freelancer_amount,'gross_fee_percent',3,'rounding','whole_rupee',
  'authorization','owner_requested_single_transaction')
 );
$function$;
