-- "Played on 1 court": the match was planned for more courts than were booked, and everyone squeezed
-- onto the booked one(s). The organiser shrinks the match to its booked courts, keeps every confirmed
-- player (the ones beyond a court's size become rotating extras), and the cost is shared by all of them.
-- Run once, after 0029. Safe to run again.

do $$ begin
  if to_regprocedure('public.tag_game(uuid, uuid)') is null then
    raise exception 'Run 0029_match_tags.sql first, then this file.';
  end if;
end $$;

create or replace function public.play_on_booked_courts(p_match uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  m public.matches := public.lock_match(p_match);
  per int := public.per_court(m);
  k int;
  r record;
  i int := 0;
  map int[] := array[null, null, null, null]::int[];  -- old court → new court
begin
  perform public.require_organiser(m);
  select count(*) into k from public.match_courts where match_id = m.id;
  if k = 0 then raise exception 'Mark the court you booked first'; end if;
  if k >= m.court_count then raise exception 'All courts are booked already'; end if;

  -- Booked courts become 1..k, in order.
  for r in select court from public.match_courts where match_id = m.id order by court loop
    i := i + 1;
    map[r.court] := i;
    if r.court <> i then
      update public.match_courts set court = i where match_id = m.id and court = r.court;
      update public.expenses set court = i where match_id = m.id and kind = 'court' and court = r.court;
    end if;
  end loop;

  -- Players on a booked court move with it; the rest are placed one by one on the booked court with the fewest.
  update public.match_players
     set court = case when court is not null then map[court] end
   where match_id = m.id and status = 'confirmed';
  for r in select user_id from public.match_players
            where match_id = m.id and status = 'confirmed' and court is null order by seq loop
    update public.match_players set court = (
      select c from generate_series(1, k) c
       order by (select count(*) from public.match_players x where x.match_id = m.id and x.status = 'confirmed' and x.court = c), c
       limit 1)
     where match_id = m.id and user_id = r.user_id;
  end loop;

  -- Per court: the first `per` by sign-up order play, the rest rotate in.
  update public.match_players mp set extra = x.rn > per
    from (select user_id, row_number() over (partition by court order by extra, seq) rn
            from public.match_players where match_id = m.id and status = 'confirmed') x
   where mp.match_id = m.id and mp.user_id = x.user_id;

  -- Peg-board games on a dropped court go to court 1.
  update public.board_games set court = coalesce(map[court], 1) where match_id = m.id and court <= 4;

  update public.matches
     set court_count = k, size = k * per, courts = public.resize_courts(courts, k)
   where id = m.id;

  perform public.prune_debts(m.id);
  perform public.refresh_bookings(m.id);
  return jsonb_build_object('courts', k, 'sharing', cardinality(public.split_ids(m.id)));
end $$;

revoke all on function public.play_on_booked_courts(uuid) from public, anon;
grant execute on function public.play_on_booked_courts(uuid) to authenticated;
