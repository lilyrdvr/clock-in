-- Lets people fix their own hours. Only adds functions, so older versions of the app keep working.

-- Add (p_id null) or change one of your own shifts. p_ended_at null means "still working".
create function public.save_shift(p_id uuid, p_started_at timestamptz, p_ended_at timestamptz)
returns public.shifts language plpgsql security definer set search_path to '' as $$
declare me uuid := auth.uid(); s public.shifts;
begin
  if me is null or not private.is_member() then raise exception 'Not a team member' using errcode = '42501'; end if;
  if p_started_at is null then raise exception 'Pick a start time' using errcode = '22023'; end if;
  if p_started_at > now() + interval '1 minute' then raise exception 'The start is in the future' using errcode = '22023'; end if;
  if p_ended_at > now() + interval '1 minute' then raise exception 'The end is in the future' using errcode = '22023'; end if;
  if p_ended_at <= p_started_at then raise exception 'The end has to be after the start' using errcode = '22023'; end if;
  if coalesce(p_ended_at, now()) - p_started_at > interval '24 hours' then raise exception 'That is longer than 24 hours' using errcode = '22023'; end if;
  perform pg_advisory_xact_lock(hashtextextended(me::text, 0)); -- One change at a time per person.
  if exists (select 1 from public.shifts o where o.user_id = me and o.id is distinct from p_id
      and tstzrange(o.started_at, coalesce(o.ended_at, 'infinity')) && tstzrange(p_started_at, coalesce(p_ended_at, 'infinity')))
  then raise exception 'That overlaps with other hours you logged' using errcode = '22023'; end if;
  if p_id is null then
    insert into public.shifts (user_id, started_at, ended_at) values (me, p_started_at, p_ended_at) returning * into s;
  else
    update public.shifts set started_at = p_started_at, ended_at = p_ended_at where id = p_id and user_id = me returning * into s;
    if not found then raise exception 'That entry is gone' using errcode = '22023'; end if;
  end if;
  return s;
end $$;

-- Delete one of your own shifts. True if there was something to delete.
create function public.delete_shift(p_id uuid)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is null or not private.is_member() then raise exception 'Not a team member' using errcode = '42501'; end if;
  delete from public.shifts where id = p_id and user_id = auth.uid();
  return found;
end $$;

-- End one particular shift, if it is still running. The Mac app uses this when the Mac goes to sleep,
-- possibly long afterwards, so it must never touch a newer shift or one that was already ended.
create function public.end_shift(p_id uuid, p_ended_at timestamptz)
returns boolean language plpgsql security definer set search_path to '' as $$
begin
  if auth.uid() is null or not private.is_member() then raise exception 'Not a team member' using errcode = '42501'; end if;
  update public.shifts set ended_at = greatest(started_at, least(coalesce(p_ended_at, now()), now()))
    where id = p_id and user_id = auth.uid() and ended_at is null;
  return found;
end $$;

revoke all on function public.save_shift(uuid, timestamptz, timestamptz), public.delete_shift(uuid), public.end_shift(uuid, timestamptz) from public, anon;
grant execute on function public.save_shift(uuid, timestamptz, timestamptz), public.delete_shift(uuid), public.end_shift(uuid, timestamptz) to authenticated;
