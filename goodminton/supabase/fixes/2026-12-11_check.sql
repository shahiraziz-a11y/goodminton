-- READ-ONLY. Shows Friday 11 Dec's two-court match(es) before the one-court fix.
-- Supabase → SQL Editor → paste → Run. Nothing is changed.
select m.title,
       m.court_count as courts,
       (select string_agg('court ' || c.court || ' booked, cost ' || c.cost, '; ') from public.match_courts c where c.match_id = m.id) as booked,
       (select string_agg(p.full_name || ' (court ' || coalesce(mp.court::text, '-') || ')', ', ' order by mp.court, mp.seq)
          from public.match_players mp join public.profiles p on p.id = mp.user_id
         where mp.match_id = m.id and mp.status = 'confirmed') as confirmed_players,
       (select string_agg(p.full_name, ', ') from unnest(public.split_ids(m.id)) s(id) join public.profiles p on p.id = s.id) as sharing_cost_now
  from public.matches m
 where (m.starts_at at time zone m.timezone)::date = date '2026-12-11'
   and m.court_count = 2;
