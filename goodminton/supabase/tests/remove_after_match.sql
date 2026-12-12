-- Removing a no-show from a finished match (0031): waive their share, or leave them owing it.
\set ON_ERROR_STOP on
set client_min_messages = warning;
\pset tuples_only on
\o /dev/null

create function pg_temp.as_user(u text) returns void language plpgsql security definer as $$
begin perform set_config('request.jwt.claim.sub', coalesce((select id::text from public.profiles where email = u || '@ra.test'), ''), false); end $$;
create function pg_temp.check(ok boolean, what text) returns void language plpgsql as $$
begin if ok is not true then raise exception 'FAILED: %', what; end if; end $$;
create function pg_temp.fails(q text) returns text language plpgsql as $$
begin execute q; return ''; exception when others then return sqlerrm; end $$;
create function pg_temp.uid(u text) returns uuid language sql security definer as $$ select id from public.profiles where email = u || '@ra.test' $$;

insert into auth.users (id, email, raw_user_meta_data)
select gen_random_uuid(), n || '@ra.test', jsonb_build_object('full_name', initcap(n))
from unnest(array['org','a','b','c','w']) n;

-- 1 court: org, a, b, c confirmed; w waitlisted; court booked; then the match is played.
select pg_temp.as_user('org'); set role authenticated;
select public.create_match('No show', 'doubles', 1, 'Hall', (now() + interval '3 days')::date, '20:00', 'Asia/Dubai', 90, 6) as slug \gset
reset role;
select id as mid from public.matches where slug = :'slug' \gset
select pg_temp.as_user(u), public.join_match(:'mid') from unnest(array['a','b','c','w']) u;
select pg_temp.check((select status = 'waitlist' from public.match_players where match_id = :'mid' and user_id = pg_temp.uid('w')), 'w waits');

-- Before it ends: refused.
select pg_temp.as_user('org'); set role authenticated;
select public.book_court(:'mid', 1, 'Hall', 'Court 2', '', 120);
select pg_temp.check(pg_temp.fails(format('select public.remove_after_match(%L, %L)', :'mid', pg_temp.uid('c'))) like '%hasn''t ended%', 'not before it ends');
reset role;
update public.matches set starts_at = now() - interval '1 day' where id = :'mid';
select pg_temp.check(cardinality(public.split_ids(:'mid')) = 4, 'four share');

-- Old remove on a played match: refused (it used to pull w in from the waitlist).
select pg_temp.as_user('org'); set role authenticated;
select pg_temp.check(pg_temp.fails(format('select public.remove_player(%L, %L)', :'mid', pg_temp.uid('c'))) like '%has been played%', 'remove_player refused after the match');
reset role;
-- Only the organiser; never the organiser.
select pg_temp.as_user('a'); set role authenticated;
select pg_temp.check(pg_temp.fails(format('select public.remove_after_match(%L, %L)', :'mid', pg_temp.uid('c'))) like '%organiser%', 'players can''t');
reset role;
select pg_temp.as_user('org'); set role authenticated;
select pg_temp.check(pg_temp.fails(format('select public.remove_after_match(%L, %L)', :'mid', pg_temp.uid('org'))) like '%organiser can''t be removed%', 'not the organiser');

-- c didn't come and still pays.
select public.remove_after_match(:'mid', pg_temp.uid('c'), false) as r \gset
reset role;
select pg_temp.check((:'r'::jsonb ->> 'still_owes')::boolean and (:'r'::jsonb ->> 'sharing')::int = 4, 'c still owes: split by 4');
select pg_temp.check(not exists (select 1 from public.match_players where match_id = :'mid' and user_id = pg_temp.uid('c')), 'c is out');
select pg_temp.check(exists (select 1 from public.match_liable where match_id = :'mid' and user_id = pg_temp.uid('c')), 'c in the still-owe list');
select pg_temp.check((select status = 'waitlist' from public.match_players where match_id = :'mid' and user_id = pg_temp.uid('w')), 'w not promoted');
-- Later waived.
select pg_temp.as_user('org'); set role authenticated;
select public.waive_share(:'mid', pg_temp.uid('c'));
reset role;
select pg_temp.check(cardinality(public.split_ids(:'mid')) = 3, 'waived later: split by 3');

-- b didn't come, share waived straight away.
select pg_temp.as_user('org'); set role authenticated;
select public.remove_after_match(:'mid', pg_temp.uid('b')) as r \gset
reset role;
select pg_temp.check((:'r'::jsonb ->> 'waived')::boolean and not (:'r'::jsonb ->> 'still_owes')::boolean and (:'r'::jsonb ->> 'sharing')::int = 2, 'b waived: split by 2');
select pg_temp.check(not exists (select 1 from public.match_liable where match_id = :'mid' and user_id = pg_temp.uid('b')), 'b owes nothing');
select pg_temp.check((select status = 'waitlist' from public.match_players where match_id = :'mid' and user_id = pg_temp.uid('w')), 'w still not promoted');
select pg_temp.as_user('org'); set role authenticated;
select pg_temp.check(pg_temp.fails(format('select public.remove_after_match(%L, %L)', :'mid', pg_temp.uid('b'))) like '%isn''t in%', 'already removed');
reset role;

select pg_temp.check(not has_function_privilege('anon', 'public.remove_after_match(uuid, uuid, boolean)', 'execute'), 'anon can''t');

\o
\echo REMOVE AFTER MATCH CHECKS PASSED
