import fs from 'node:fs';
import { PGlite } from '@electric-sql/pglite';

export const id = (n) => `00000000-0000-0000-0000-${String(n).padStart(12, '0')}`;
export const featureSql = fs.readFileSync(new URL('../../supabase/RUN_THIS_IN_SUPABASE_PART_2.sql', import.meta.url), 'utf8')
  .split('-- AVAILABILITY_AND_SESSIONS_BEGIN')[1].split('-- AVAILABILITY_AND_SESSIONS_END')[0];

// Isolated test accounts and the existing services the feature depends on, never production data.
export async function scheduleDatabase() {
  const db = new PGlite();
  await db.exec(`
create role anon; create role authenticated;
grant usage on schema public to anon, authenticated;
create type public.user_role as enum ('player','dm');
create table public.profiles(id uuid primary key,display_name text,role public.user_role);
create table public.characters(id uuid primary key,owner_user_id uuid,kind text);
create table public.test_sessions(token text,profile_id uuid);
create function public.profile_from_campaign_session(p_token text) returns public.profiles language sql security definer as $$
 select p.* from public.profiles p join public.test_sessions s on s.profile_id=p.id where s.token=p_token $$;
create table public.campaign_notifications(id uuid default gen_random_uuid(),recipient_user_id uuid,title text,body text,notice_kind text,source_type text,source_id uuid,created_at timestamptz default now(),read_at timestamptz);
create table public.app_live_updates(scope text primary key,version integer default 0);
create function public.touch_app_live_update(p_scope text) returns void language sql as $$
 insert into public.app_live_updates values(p_scope,1) on conflict(scope)do update set version=public.app_live_updates.version+1 $$;
create function public.test_notification_live() returns trigger language plpgsql as $$ begin perform public.touch_app_live_update('notifications');return new;end $$;
create trigger notification_live after insert or update on public.campaign_notifications for each row execute function public.test_notification_live();
insert into public.profiles values ('${id(1)}','DM','dm'),('${id(2)}','Player A','player'),('${id(3)}','Player B','player'),('${id(4)}','Unrelated account','player');
insert into public.characters values ('${id(11)}','${id(2)}','player'),('${id(12)}','${id(2)}','player'),('${id(13)}','${id(3)}','player');
insert into public.test_sessions values('dm','${id(1)}'),('a','${id(2)}'),('b','${id(3)}'),('outsider','${id(4)}');
`);
  await db.exec(featureSql);
  return db;
}
