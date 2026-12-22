-- orion-allow-destructive
-- Intended: this only swaps three foreign keys for the same keys with
-- ON DELETE CASCADE. No table, column or row is removed.
--
-- design_proposal_handoffs (20261115152741) pointed at messages, design_screens
-- and ai_tasks with ON DELETE RESTRICT. Deleting a chat cascades to its
-- messages, screens and tasks, and RESTRICT is checked at once, so any chat in
-- which a design proposal was ever started could not be deleted. Deleting a
-- project deletes its chats first, which is why "We could not delete the
-- project." came back for every project with Bloom-made screens.
-- The mapping only means something while its message, screen and task exist,
-- so it goes with them.

-- Adding the keys briefly locks messages, design_screens and ai_tasks. Give up
-- rather than queue behind a long transaction and stall every chat; the failed
-- deploy is simply run again (the migration is not recorded until it succeeds).
-- SET LOCAL keeps the limit to this migration's transaction; outside one it is a no-op.
set local lock_timeout = '10s';

alter table public.design_proposal_handoffs
  drop constraint design_proposal_handoffs_message_id_fkey,
  drop constraint design_proposal_handoffs_screen_id_fkey,
  drop constraint design_proposal_handoffs_task_id_fkey,
  add constraint design_proposal_handoffs_message_id_fkey
    foreign key (message_id) references public.messages(id) on delete cascade,
  add constraint design_proposal_handoffs_screen_id_fkey
    foreign key (screen_id) references public.design_screens(id) on delete cascade,
  add constraint design_proposal_handoffs_task_id_fkey
    foreign key (task_id) references public.ai_tasks(id) on delete cascade;
