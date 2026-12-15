-- ZamNexus 067 - Live message delivery - STAGING ONLY
--
-- Adds the messages table to the realtime publication, so an open conversation
-- receives a new message (and a read receipt) the moment it is written instead
-- of waiting for the five-second poll. The app already falls back to polling
-- when realtime is unavailable, so this migration is additive and optional.
--
-- No table, column, policy or function is changed. Row-level security still
-- decides which rows a browser may receive.
--
-- Reversal:
--   alter publication supabase_realtime drop table public.messages;

do $$
begin
  if not exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'messages'
  ) then
    alter publication supabase_realtime add table public.messages;
  end if;
end $$;

select
  exists (
    select 1
    from pg_publication_tables
    where pubname = 'supabase_realtime'
      and schemaname = 'public'
      and tablename = 'messages'
  ) as messages_in_realtime;
