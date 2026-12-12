-- One-off fix: Friday 11 Dec's match was set up for 2 courts, but only 1 was booked and everyone played on it.
-- Makes it a 1-court match with all confirmed players on that court, so the cost is shared by all of them.
-- All or nothing: it stops (and changes nothing) unless there's exactly one 2-court match that day
-- with exactly one booked court. Run 2026-12-11_check.sql first.
do $$
declare
  m public.matches;
  n int;
  b public.match_courts;
  who text;
begin
  select count(*) into n from public.matches
   where (starts_at at time zone timezone)::date = date '2026-12-11' and court_count = 2;
  if n <> 1 then raise exception 'Expected one 2-court match on Fri 11 Dec, found %. Nothing changed.', n; end if;
  select * into m from public.matches
   where (starts_at at time zone timezone)::date = date '2026-12-11' and court_count = 2;

  select count(*) into n from public.match_courts where match_id = m.id;
  if n <> 1 then raise exception 'Expected exactly one booked court, found %. Nothing changed.', n; end if;
  select * into b from public.match_courts where match_id = m.id;

  -- The booked court becomes court 1.
  if b.court <> 1 then
    update public.match_courts set court = 1 where match_id = m.id;
    update public.expenses set court = 1 where match_id = m.id and kind = 'court';
  end if;

  -- Everyone confirmed on court 1: first 4 by sign-up order play, the rest rotate in as extras.
  update public.match_players mp
     set court = 1, extra = r.rn > case m.format when 'singles' then 2 else 4 end
    from (select user_id, row_number() over (order by court nulls last, seq) as rn
            from public.match_players where match_id = m.id and status = 'confirmed') r
   where mp.match_id = m.id and mp.user_id = r.user_id;

  update public.matches
     set court_count = 1, size = case format when 'singles' then 2 else 4 end,
         courts = public.resize_courts(courts, 1)
   where id = m.id;

  perform public.prune_debts(m.id);
  perform public.refresh_bookings(m.id);

  select string_agg(p.full_name, ', ') into who
    from unnest(public.split_ids(m.id)) s(id) join public.profiles p on p.id = s.id;
  raise notice 'Done: "%" is now 1 court. Cost % shared by % people: %',
    m.title, (select sum(amount) from public.expenses where match_id = m.id),
    cardinality(public.split_ids(m.id)), who;
end $$;
