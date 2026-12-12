-- Remove a no-show from a finished match. The organiser either waives their share (the others split it)
-- or leaves them owing it. Nobody is promoted from the waitlist and nobody is notified.
-- Run once, after 0030. Safe to run again.

do $$ begin
  if to_regprocedure('public.play_on_booked_courts(uuid)') is null then
    raise exception 'Run 0030_played_on_booked_courts.sql first, then this file.';
  end if;
end $$;

create or replace function public.remove_after_match(p_match uuid, p_user uuid, p_waive boolean default true) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  m public.matches := public.lock_match(p_match);
  v_status text;
begin
  perform public.require_organiser(m);
  if not public.match_past(m) then raise exception 'This match hasn''t ended yet: remove them on the match page'; end if;
  if p_user = m.organiser_id then raise exception 'The organiser can''t be removed'; end if;
  select status into v_status from public.match_players where match_id = m.id and user_id = p_user;
  if v_status is null then raise exception 'That player isn''t in this match'; end if;

  delete from public.match_players where match_id = m.id and user_id = p_user;
  if p_waive or v_status <> 'confirmed' then
    delete from public.match_liable where match_id = m.id and user_id = p_user;
  else
    insert into public.match_liable (match_id, user_id) values (m.id, p_user)
    on conflict (match_id, user_id) do update set created_at = now();
  end if;
  perform public.prune_debts(m.id);
  return jsonb_build_object('waived', p_waive or v_status <> 'confirmed',
    'still_owes', p_user = any (public.split_ids(m.id)), 'sharing', cardinality(public.split_ids(m.id)));
end $$;

-- Before the match: unchanged, except a played match is refused (it used to promote from the waitlist).
create or replace function public.remove_player(p_match uuid, p_user uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  me uuid := public.require_user();
  m public.matches := public.lock_match(p_match);
  v_status text;
  v_court int;
  v_added_by uuid;
  promoted uuid[];
begin
  -- A played match goes through remove_after_match (no waitlist promotion, organiser decides the share).
  if public.match_past(m) then raise exception 'This match has been played'; end if;
  if p_user = m.organiser_id then raise exception 'The organiser can''t be removed'; end if;
  select status, court, added_by into v_status, v_court, v_added_by from public.match_players where match_id = m.id and user_id = p_user;
  if v_status is null then raise exception 'That player isn''t in this match'; end if;
  if me <> m.organiser_id and me is distinct from v_added_by then
    raise exception 'Only the organiser or whoever added them can remove a player';
  end if;
  delete from public.match_players where match_id = m.id and user_id = p_user;
  if v_status = 'confirmed' and public.court_booked(m.id, v_court) then
    insert into public.match_liable (match_id, user_id) values (m.id, p_user)
    on conflict (match_id, user_id) do update set created_at = now();
  end if;
  if v_status = 'confirmed' then promoted := public.fill_from_waitlist(m); end if;
  return jsonb_build_object('status', v_status, 'still_owes', p_user = any (public.share_holders(m.id)),
    'promoted', (select full_name from public.profiles where id = promoted[1]));
end $$;


revoke all on function public.remove_after_match(uuid, uuid, boolean) from public, anon;
grant execute on function public.remove_after_match(uuid, uuid, boolean) to authenticated;
