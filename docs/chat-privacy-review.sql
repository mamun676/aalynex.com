-- REVIEW CANDIDATE ONLY. Apply to staging first; not an automatically applied migration.
-- No existing conversation or message rows are rewritten.
BEGIN;
SET LOCAL lock_timeout = '5s';
CREATE OR REPLACE FUNCTION public.ax_guard_conversation_identity()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $guard$
BEGIN
  IF NEW.id IS DISTINCT FROM OLD.id OR NEW.user1_id IS DISTINCT FROM OLD.user1_id
     OR NEW.user2_id IS DISTINCT FROM OLD.user2_id THEN
    RAISE EXCEPTION 'Conversation identity cannot be changed' USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$guard$;
REVOKE ALL ON FUNCTION public.ax_guard_conversation_identity() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS ax_guard_conversation_identity_trg ON public.conversations;
CREATE TRIGGER ax_guard_conversation_identity_trg BEFORE UPDATE ON public.conversations
FOR EACH ROW EXECUTE FUNCTION public.ax_guard_conversation_identity();

CREATE OR REPLACE FUNCTION public.ax_guard_message_participants()
RETURNS trigger LANGUAGE plpgsql SECURITY INVOKER SET search_path = ''
AS $guard$
DECLARE
  member1 uuid;
  member2 uuid;
  expected_receiver uuid;
BEGIN
  SELECT c.user1_id, c.user2_id INTO member1, member2
  FROM public.conversations c WHERE c.id = NEW.conversation_id;
  IF NOT FOUND OR NEW.sender_id IS NULL OR
     (NEW.sender_id IS DISTINCT FROM member1 AND NEW.sender_id IS DISTINCT FROM member2) THEN
    RAISE EXCEPTION 'Invalid message participants' USING ERRCODE = '42501';
  END IF;
  expected_receiver := CASE WHEN NEW.sender_id = member1 THEN member2 ELSE member1 END;
  IF NEW.receiver_id IS NOT NULL AND NEW.receiver_id IS DISTINCT FROM expected_receiver THEN
    RAISE EXCEPTION 'Invalid message receiver' USING ERRCODE = '42501';
  END IF;
  NEW.receiver_id := expected_receiver;
  RETURN NEW;
END;
$guard$;
REVOKE ALL ON FUNCTION public.ax_guard_message_participants() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS ax_guard_message_participants_trg ON public.messages;
CREATE TRIGGER ax_guard_message_participants_trg BEFORE INSERT ON public.messages
FOR EACH ROW EXECUTE FUNCTION public.ax_guard_message_participants();
COMMIT;
