-- "Played on 1 court" (0030): shrink a match to its booked courts; everyone shares the cost.
\set ON_ERROR_STOP on
set client_min_messages = warning;
\pset tuples_only on
\o /dev/null

create function pg_temp.as_user(u text) returns void language plpgsql security definer as $$
begin perform set_config('request.jwt.claim.sub', coalesce((select id::text from public.profiles where email = u || '@bc.test'), ''), false); end $$;
create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'FAILED: %', what; end if; end $$;
create function pg_temp.fails(q text) returns text language plpgsql as $$
begin execute q; return ''; exception when others then return sqlerrm; end $$;

insert into auth.users (id, email, raw_user_meta_data)
select gen_random_uuid(), n || '@bc.test', jsonb_build_object('full_name', initcap(n))
from unnest(array['org','p1','p2','p3','p4','p5','p6','p7','p8','p9','p10','p11']) n;

-- Match A: 2 courts, 7 players, only court 2 booked.
select pg_temp.as_user('org'); set role authenticated;
select public.create_match('Two planned', 'doubles', 2, 'Hall', (now() + interval '3 days')::date, '20:00', 'Asia/Dubai', 90, 6) as sa \gset
reset role;
select id as ma from public.matches where slug = :'sa' \gset
select pg_temp.as_user(u), public.join_match(:'ma') from unnest(array['p1','p2','p3','p4','p5','p6']) u;
select pg_temp.as_user('org'); set role authenticated;
select pg_temp.check(pg_temp.fails(format('select public.play_on_booked_courts(%L)', :'ma')) like '%Mark the court%', 'needs a booked court');
select public.book_court(:'ma', 2, 'Hall', 'Court 7', '', 140);
reset role;
update public.matches set starts_at = now() - interval '2 hours' where id = :'ma';
select pg_temp.check(cardinality(public.split_ids(:'ma')) = 3, 'before: only court 2 shares');

select pg_temp.as_user('p1'); set role authenticated;
select pg_temp.check(pg_temp.fails(format('select public.play_on_booked_courts(%L)', :'ma')) like '%organiser%', 'only the organiser');
reset role;
select pg_temp.as_user('org'); set role authenticated;
select public.play_on_booked_courts(:'ma') as res \gset
reset role;
select pg_temp.check((:'res'::jsonb ->> 'sharing')::int = 7 and (:'res'::jsonb ->> 'courts')::int = 1, 'everyone shares now');
select pg_temp.check((select court_count = 1 and size = 4 from public.matches where id = :'ma'), 'one court, size 4');
select pg_temp.check((select court = 1 and cost = 140 from public.match_courts where match_id = :'ma'), 'booked court renumbered to 1');
select pg_temp.check((select court = 1 from public.expenses where match_id = :'ma' and kind = 'court'), 'court expense follows');
select pg_temp.check((select count(*) filter (where court = 1) = 7 and count(*) filter (where extra) = 3
                        from public.match_players where match_id = :'ma' and status = 'confirmed'), '7 on court 1, 3 rotating');
select pg_temp.check((public.get_match(:'sa') -> 'split_ids') is not null, 'get_match still works');
select pg_temp.as_user('org'); set role authenticated;
select pg_temp.check(pg_temp.fails(format('select public.play_on_booked_courts(%L)', :'ma')) like '%All courts%', 'nothing to do the second time');
reset role;

-- Match B: 3 courts, 11 players, courts 1 and 3 booked → 2 courts, everyone on them, balanced.
select pg_temp.as_user('org'); set role authenticated;
select public.create_match('Three planned', 'doubles', 3, 'Hall', (now() + interval '3 days')::date, '20:00', 'Asia/Dubai', 90, 6) as sb \gset
reset role;
select id as mb from public.matches where slug = :'sb' \gset
select pg_temp.as_user(u), public.join_match(:'mb') from unnest(array['p1','p2','p3','p4','p5','p6','p7','p8','p9','p10']) u;
select pg_temp.as_user('org'); set role authenticated;
select public.book_court(:'mb', 1, 'Hall', 'Court 1', '', 100);
select public.book_court(:'mb', 3, 'Hall', 'Court 3', '', 100);
select public.play_on_booked_courts(:'mb') as res \gset
reset role;
select pg_temp.check((:'res'::jsonb ->> 'sharing')::int = 11, 'all 11 share');
select pg_temp.check((select array_agg(court order by court) = '{1,2}' from public.match_courts where match_id = :'mb'), 'courts 1,3 → 1,2');
select pg_temp.check((select count(*) filter (where court = 1) between 5 and 6 and count(*) filter (where court = 2) between 5 and 6
                        from public.match_players where match_id = :'mb' and status = 'confirmed'), 'spread evenly');
select pg_temp.check((select court_count = 2 and size = 8 from public.matches where id = :'mb'), 'two courts, size 8');

select pg_temp.check(not has_function_privilege('anon', 'public.play_on_booked_courts(uuid)', 'execute'), 'anon can''t');

\o
\echo BOOKED COURTS CHECKS PASSED
