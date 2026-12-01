-- WhenWeGo database setup. Paste this whole file into the Supabase SQL Editor and press Run. Safe to run again.
--
-- What it stores: one row per trip (first names, the days people marked, expenses, rides and items). No emails, phones or accounts.
-- Who can reach it: nobody can read or list the table. The web page can only call the five functions below,
-- and each one needs the trip's own 16-character id from the link. There is no function that lists trips.
-- Spending limits ("the most I'd spend") sit in a separate column that is never sent to the group. Only the
-- organizer's private key, which lives in the organizer's browser, can read them. Locking dates needs the same key.

create table if not exists public.trips (
  id         text primary key check (id ~ '^[a-z0-9]{16,24}$'),
  data       jsonb not null,
  budgets    jsonb not null default '{}',
  org_hash   text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table public.trips enable row level security;          -- no policies on purpose: direct access is denied
revoke all on public.trips from anon, authenticated, public;

create or replace function public.get_trip(p_id text) returns jsonb
language sql stable security definer set search_path = '' as
$$ select t.data from public.trips t where t.id = p_id and p_id ~ '^[a-z0-9]{16,24}$' $$;

create or replace function public.create_trip(p_id text, p_data jsonb, p_secret text) returns void
language plpgsql security definer set search_path = '' as $$
declare s text;
begin
  if p_id is null or p_id !~ '^[a-z0-9]{16,24}$' then raise exception 'bad id'; end if;
  if p_secret is null or p_secret !~ '^[a-z0-9]{20,40}$' then raise exception 'bad key'; end if;
  if p_data is null or jsonb_typeof(p_data) <> 'object' or length(p_data::text) > 20000 then raise exception 'bad data'; end if;
  foreach s in array array['meta','people','must','confirm','expenses','items','rides','seats'] loop
    if jsonb_typeof(p_data -> s) is distinct from 'object' then raise exception 'bad data'; end if;
  end loop;
  if (select count(*) from jsonb_object_keys(p_data)) <> 8 then raise exception 'bad data'; end if;
  -- housekeeping: trips nobody has touched for 18 months are deleted
  delete from public.trips t where t.updated_at < now() - interval '18 months';
  if (select count(*) from public.trips) >= 5000 then raise exception 'full'; end if;
  -- only a fingerprint of the organizer key is stored, never the key itself
  insert into public.trips(id, data, org_hash) values (p_id, p_data, encode(sha256(convert_to(p_secret, 'UTF8')), 'hex'));
end $$;

-- Changes one entry (one person, one expense, one item...) so two people saving at once never overwrite each other.
-- p_value null removes the entry. Trip settings, locking dates and "must be there" need the organizer key.
create or replace function public.patch_trip(p_id text, p_section text, p_key text, p_value jsonb, p_secret text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare cur jsonb; nxt jsonb; h text;
begin
  if p_id is null or p_id !~ '^[a-z0-9]{16,24}$' then raise exception 'bad id'; end if;
  if p_section is null or p_section not in ('meta','people','must','confirm','expenses','items','rides','seats') then raise exception 'bad section'; end if;
  if p_key is null or p_key !~ '^[A-Za-z0-9_-]{1,40}$' then raise exception 'bad key'; end if;
  if p_value is not null and length(p_value::text) > 8000 then raise exception 'too big'; end if;
  select t.data, t.org_hash into cur, h from public.trips t where t.id = p_id for update;
  if cur is null then raise exception 'no such trip'; end if;
  if p_section in ('meta','must') and (p_secret is null or h is null or encode(sha256(convert_to(p_secret, 'UTF8')), 'hex') <> h) then raise exception 'organizer only'; end if;
  if p_value is null or jsonb_typeof(p_value) = 'null' then
    nxt := cur #- array[p_section, p_key];
  else
    nxt := jsonb_set(cur, array[p_section], coalesce(cur -> p_section, '{}'::jsonb) || jsonb_build_object(p_key, p_value));
  end if;
  if length(nxt::text) > 300000 then raise exception 'trip too big'; end if;
  update public.trips t set data = nxt, updated_at = now() where t.id = p_id;
end $$;

-- Anyone on the trip can save a spending limit, but no function ever returns one without the organizer key.
create or replace function public.set_budget(p_id text, p_person text, p_cents integer) returns void
language plpgsql security definer set search_path = '' as $$
declare cur jsonb;
begin
  if p_id is null or p_id !~ '^[a-z0-9]{16,24}$' then raise exception 'bad id'; end if;
  if p_person is null or p_person !~ '^[A-Za-z0-9_-]{1,40}$' then raise exception 'bad person'; end if;
  if p_cents is not null and (p_cents < 1 or p_cents > 10000000) then raise exception 'bad amount'; end if;
  select t.data into cur from public.trips t where t.id = p_id for update;
  if cur is null or not (cur -> 'people' ? p_person) then raise exception 'no such person'; end if;
  if p_cents is null then update public.trips t set budgets = t.budgets - p_person where t.id = p_id;
  else update public.trips t set budgets = t.budgets || jsonb_build_object(p_person, p_cents) where t.id = p_id; end if;
end $$;

create or replace function public.get_budgets(p_id text, p_secret text) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
declare b jsonb; h text;
begin
  select t.budgets, t.org_hash into b, h from public.trips t where t.id = p_id;
  if h is null or p_secret is null or encode(sha256(convert_to(p_secret, 'UTF8')), 'hex') <> h then raise exception 'organizer only'; end if;
  return b;
end $$;

revoke execute on function public.get_trip(text), public.create_trip(text, jsonb, text), public.patch_trip(text, text, text, jsonb, text), public.set_budget(text, text, integer), public.get_budgets(text, text) from public;
grant  execute on function public.get_trip(text), public.create_trip(text, jsonb, text), public.patch_trip(text, text, text, jsonb, text), public.set_budget(text, text, integer), public.get_budgets(text, text) to anon;
