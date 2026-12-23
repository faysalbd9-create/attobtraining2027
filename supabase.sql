-- ATTOB Registration & Admin Portal Schema (Supabase / PostgreSQL)
-- Run this SQL inside Supabase SQL Editor.

create extension if not exists pgcrypto;

-- 1. Groups table
create table if not exists public.groups (
  id uuid primary key default gen_random_uuid(),
  name text unique not null,
  created_at timestamptz not null default now()
);

insert into public.groups (name)
values ('গৃহত্যাগী ট্যুর এন্ড ট্রাভেল')
on conflict (name) do nothing;

-- 2. Registrations table
create table if not exists public.registrations (
  id uuid primary key default gen_random_uuid(),
  reg_code text unique not null,
  created_at timestamptz not null default now(),
  group_name text not null,
  admin_name text not null,
  admin_phone text not null,
  admin_blood text not null,
  password_hash text not null,
  leader_count int not null default 0 check (leader_count between 0 and 10),
  leaders jsonb not null default '[]'::jsonb,
  total_fee int not null,
  pay_method text not null,
  sender_info text not null,
  trx_id text not null default 'দেওয়া হয়নি',
  status text not null default 'Pending' check (status in ('Pending', 'Confirmed', 'Rejected')),
  action_by text not null default '',
  action_at timestamptz
);

create index if not exists idx_registrations_phone on public.registrations (admin_phone);
create index if not exists idx_registrations_status on public.registrations (status);

-- 3. Sequence helper RPC for atomic ATTOB-001, ATTOB-002... generation
create or replace function public.next_reg_code()
returns text
language plpgsql
security definer
set search_path = public
as $$
declare
  max_num int;
begin
  select coalesce(max(substring(reg_code from 'ATTOB-(\d+)')::int), 0)
    into max_num
    from public.registrations;
  return 'ATTOB-' || lpad((max_num + 1)::text, 3, '0');
end;
$$;

-- 4. RPC for public registration (returns safe invoice record without password_hash)
create or replace function public.create_registration(
  p_group_name text,
  p_admin_name text,
  p_admin_phone text,
  p_admin_blood text,
  p_password_hash text,
  p_leader_count int,
  p_leaders jsonb,
  p_pay_method text,
  p_sender_info text,
  p_trx_id text
)
returns table (
  reg_code text,
  created_at timestamptz,
  group_name text,
  admin_name text,
  admin_phone text,
  admin_blood text,
  leader_count int,
  leaders jsonb,
  total_fee int,
  pay_method text,
  sender_info text,
  trx_id text,
  status text,
  action_by text,
  action_at timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_code text;
  v_fee int;
begin
  if p_leader_count < 0 or p_leader_count > 10 then
    raise exception 'Invalid leader count';
  end if;
  v_code := public.next_reg_code();
  v_fee := 1300 + (p_leader_count * 700);

  return query
  insert into public.registrations (
    reg_code, group_name, admin_name, admin_phone, admin_blood,
    password_hash, leader_count, leaders, total_fee,
    pay_method, sender_info, trx_id, status
  )
  values (
    v_code,
    trim(p_group_name),
    trim(p_admin_name),
    regexp_replace(trim(p_admin_phone), '[^0-9+]', '', 'g'),
    trim(p_admin_blood),
    trim(p_password_hash),
    p_leader_count,
    coalesce(p_leaders, '[]'::jsonb),
    v_fee,
    trim(p_pay_method),
    trim(p_sender_info),
    coalesce(nullif(trim(p_trx_id), ''), 'দেওয়া হয়নি'),
    'Pending'
  )
  returning
    registrations.reg_code,
    registrations.created_at,
    registrations.group_name,
    registrations.admin_name,
    registrations.admin_phone,
    registrations.admin_blood,
    registrations.leader_count,
    registrations.leaders,
    registrations.total_fee,
    registrations.pay_method,
    registrations.sender_info,
    registrations.trx_id,
    registrations.status,
    registrations.action_by,
    registrations.action_at;
end;
$$;

-- 5. RPC for user login & invoice fetch (verifies phone + password_hash)
create or replace function public.user_login_invoices(
  p_phone text,
  p_password_hash text
)
returns table (
  reg_code text,
  created_at timestamptz,
  group_name text,
  admin_name text,
  admin_phone text,
  admin_blood text,
  leader_count int,
  leaders jsonb,
  total_fee int,
  pay_method text,
  sender_info text,
  trx_id text,
  status text,
  action_by text,
  action_at timestamptz
)
language plpgsql
security definer
set search_path = public
as $$
begin
  return query
  select
    r.reg_code, r.created_at, r.group_name, r.admin_name, r.admin_phone, r.admin_blood,
    r.leader_count, r.leaders, r.total_fee, r.pay_method, r.sender_info, r.trx_id,
    r.status, r.action_by, r.action_at
  from public.registrations r
  where regexp_replace(r.admin_phone, '[^0-9+]', '', 'g') = regexp_replace(trim(p_phone), '[^0-9+]', '', 'g')
    and r.password_hash = trim(p_password_hash)
  order by r.created_at desc;
end;
$$;

-- 6. RPC for Super Admin to append additional trek leaders later & recalculate fee
create or replace function public.add_trek_leaders(
  p_reg_code text,
  p_new_leaders jsonb
)
returns table (
  id uuid,
  reg_code text,
  leader_count int,
  leaders jsonb,
  total_fee int
)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_existing jsonb;
  v_merged jsonb;
  v_count int;
  v_added int;
begin
  if auth.role() <> 'authenticated'
     or coalesce(auth.jwt() -> 'user_metadata' ->> 'role', '') <> 'super' then
    raise exception 'Only super admin can add trek leaders';
  end if;

  if jsonb_typeof(coalesce(p_new_leaders, '[]'::jsonb)) <> 'array' then
    raise exception 'Invalid leaders payload';
  end if;

  v_added := jsonb_array_length(p_new_leaders);
  if v_added <= 0 then
    raise exception 'At least one leader is required';
  end if;

  select r.leaders into v_existing
  from public.registrations r
  where r.reg_code = p_reg_code
  for update;

  if not found then
    raise exception 'Registration not found';
  end if;

  v_merged := coalesce(v_existing, '[]'::jsonb) || p_new_leaders;
  v_count := jsonb_array_length(v_merged);

  if v_count > 10 then
    raise exception 'Maximum 10 trek leaders allowed per registration';
  end if;

  return query
  update public.registrations r
     set leaders = v_merged,
         leader_count = v_count,
         total_fee = 1300 + (v_count * 700)
   where r.reg_code = p_reg_code
  returning r.id, r.reg_code, r.leader_count, r.leaders, r.total_fee;
end;
$$;


-- 6b. Payment settings table (editable by super admin, readable by public)
create table if not exists public.payment_settings (
  id int primary key default 1 check (id = 1),
  bkash text not null default '',
  nagad text not null default '',
  rocket text not null default '',
  dbbl text not null default '',
  city_bank text not null default '',
  updated_at timestamptz not null default now(),
  updated_by text not null default ''
);

insert into public.payment_settings (id, bkash, nagad, rocket, dbbl, city_bank)
values (1, '', '', '', '', '')
on conflict (id) do nothing;

alter table public.payment_settings enable row level security;

drop policy if exists "payment_settings_select_public" on public.payment_settings;
create policy "payment_settings_select_public" on public.payment_settings
  for select using (true);

drop policy if exists "payment_settings_super_update" on public.payment_settings;
create policy "payment_settings_super_update" on public.payment_settings
  for update to authenticated
  using (coalesce(auth.jwt() -> 'user_metadata' ->> 'role', '') = 'super')
  with check (coalesce(auth.jwt() -> 'user_metadata' ->> 'role', '') = 'super');

drop policy if exists "payment_settings_super_insert" on public.payment_settings;
create policy "payment_settings_super_insert" on public.payment_settings
  for insert to authenticated
  with check (coalesce(auth.jwt() -> 'user_metadata' ->> 'role', '') = 'super');

-- 7. Enable RLS
alter table public.groups enable row level security;
alter table public.registrations enable row level security;

drop policy if exists "groups_select_public" on public.groups;
create policy "groups_select_public" on public.groups for select using (true);

drop policy if exists "groups_admin_all" on public.groups;
create policy "groups_admin_all" on public.groups
  for all to authenticated
  using (coalesce(auth.jwt() -> 'user_metadata' ->> 'role', '') = 'super')
  with check (coalesce(auth.jwt() -> 'user_metadata' ->> 'role', '') = 'super');

drop policy if exists "registrations_admin_select" on public.registrations;
create policy "registrations_admin_select" on public.registrations
  for select to authenticated
  using (true);

drop policy if exists "registrations_admin_update" on public.registrations;
create policy "registrations_admin_update" on public.registrations
  for update to authenticated
  using (true)
  with check (true);

drop policy if exists "registrations_admin_delete" on public.registrations;
create policy "registrations_admin_delete" on public.registrations
  for delete to authenticated
  using (
    coalesce(auth.jwt() -> 'user_metadata' ->> 'role', '') = 'super'
  );

grant execute on function public.create_registration(text,text,text,text,text,int,jsonb,text,text,text) to anon, authenticated;
grant execute on function public.user_login_invoices(text,text) to anon, authenticated;
grant execute on function public.add_trek_leaders(text,jsonb) to authenticated;
