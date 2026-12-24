-- Runs against a throwaway local Postgres, never the live database.
\set ON_ERROR_STOP on
create role anon; create role authenticated;
create schema auth; create schema private;
create function auth.uid() returns uuid language sql stable as $$ select nullif(current_setting('t.uid', true),'')::uuid $$;
create table public.profiles(id uuid primary key, name text);
create table public.shifts(id uuid primary key default gen_random_uuid(), user_id uuid not null references public.profiles, started_at timestamptz not null default now(), ended_at timestamptz, check (ended_at is null or ended_at >= started_at));
create unique index one_open on public.shifts(user_id) where ended_at is null;
create function private.is_member() returns boolean language sql stable security definer set search_path to '' as $$ select exists(select 1 from public.profiles where id = auth.uid()) $$;
grant usage on schema auth, private to authenticated, anon; grant execute on function private.is_member() to authenticated;
insert into public.profiles values ('00000000-0000-0000-0000-000000000001','L'),('00000000-0000-0000-0000-000000000002','I');
\i supabase/migrations/20261224210000_editable_shifts.sql
create function pg_temp.fails(q text, want text) returns void language plpgsql as $$
begin begin execute q; exception when others then
  if sqlerrm like '%'||want||'%' then return; end if; raise exception 'wrong error for %: %', q, sqlerrm; end;
  raise exception 'should have failed: %', q; end $$;
grant execute on all functions in schema pg_temp to authenticated, anon;
select set_config('t.uid','00000000-0000-0000-0000-000000000001',false);
set role authenticated;
do $$ declare a public.shifts; b public.shifts; o public.shifts; t timestamptz := now(); begin
  a := public.save_shift(null, t - interval '5h', t - interval '4h');
  b := public.save_shift(null, t - interval '4h', t - interval '3h'); -- touching is fine
  a := public.save_shift(a.id, t - interval '6h', t - interval '4h');
  assert a.ended_at - a.started_at = interval '2h', 'edit';
  perform pg_temp.fails(format('select public.save_shift(null,%L,%L)', t-interval '4h30m', t-interval '2h'), 'overlaps');
  perform pg_temp.fails(format('select public.save_shift(null,%L,null)', t-interval '5h'), 'overlaps');
  perform pg_temp.fails(format('select public.save_shift(null,%L,%L)', t-interval '1h', t-interval '2h'), 'after the start');
  perform pg_temp.fails(format('select public.save_shift(null,%L,%L)', t-interval '1h', t+interval '2h'), 'future');
  perform pg_temp.fails(format('select public.save_shift(null,%L,%L)', t-interval '60h', t-interval '30h'), '24 hours');
  o := public.save_shift(null, t - interval '2h', null);
  o := public.save_shift(o.id, t - interval '3h', null); -- started earlier
  assert public.end_shift(o.id, t - interval '1h'), 'end';
  assert not public.end_shift(o.id, t), 'already ended stays put';
  o := public.save_shift(o.id, o.started_at, null); -- keep going
  assert o.ended_at is null, 'reopen';
  assert public.end_shift(o.id, t - interval '9h'), 'end before start clamps';
  assert public.delete_shift(o.id) and not public.delete_shift(o.id), 'delete';
  perform set_config('t.uid','00000000-0000-0000-0000-000000000002',false);
  assert not public.delete_shift(a.id), 'other person cannot delete';
  assert not public.end_shift(a.id, t), 'other person cannot end';
  perform pg_temp.fails(format('select public.save_shift(%L,%L,%L)', a.id, t-interval '6h', t-interval '5h'), 'gone');
  perform set_config('t.uid','',false);
  perform pg_temp.fails(format('select public.delete_shift(%L)', a.id), 'Not a team member');
end $$;
reset role; set role anon;
select pg_temp.fails('select public.delete_shift(null)', 'permission denied');
\echo ALL PASSED
