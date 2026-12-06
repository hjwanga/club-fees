-- 羽球社分帳：社員名單、每週紀錄、預設規則
-- 只有列在 club_members 裡的登入使用者能讀寫；未登入（anon）完全不能存取。

create schema if not exists private;

-- 誰可以讀寫帳本（幹部／總務）
create table public.club_members (
  user_id    uuid primary key references auth.users (id) on delete cascade,
  display_name text,
  created_at timestamptz not null default now()
);

create or replace function private.is_club_member()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1 from public.club_members where user_id = (select auth.uid())
  );
$$;

revoke all on function private.is_club_member() from public, anon;
grant usage on schema private to authenticated;
grant execute on function private.is_club_member() to authenticated;

create or replace function private.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

-- 每週一筆分帳紀錄（對應頁面的「過去紀錄」，同一天只留一筆）
create table public.sessions (
  id              bigint generated always as identity primary key,
  play_date       date not null unique,
  court_fee       numeric(10,2) not null check (court_fee >= 0),
  ball_count      integer       not null check (ball_count >= 0),
  ball_price      numeric(10,2) not null check (ball_price >= 0),
  members         integer       not null check (members >= 0),
  newbies         integer       not null check (newbies >= 0),
  discount_rate   numeric(5,2)  not null check (discount_rate between 0 and 100),
  discount_scope  text          not null check (discount_scope in ('all', 'court')),
  round_step      integer       not null check (round_step in (1, 5, 10)),
  -- 存檔當下的計算結果快照
  total           numeric(10,2) not null,
  member_pay      numeric(10,2) not null,
  newbie_pay      numeric(10,2) not null,
  collected       numeric(10,2) not null,
  club_balance    numeric(10,2) not null, -- >0 社費要補；<0 多收的進社費
  check (members + newbies > 0),
  created_by      uuid default auth.uid() references auth.users (id) on delete set null,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now()
);

create index sessions_created_by_idx on public.sessions (created_by);

create trigger sessions_set_updated_at
  before update on public.sessions
  for each row execute function private.set_updated_at();

-- 預設規則（球單價、新人折扣、進位），全社共用一列
create table public.settings (
  id             boolean primary key default true check (id),
  ball_price     numeric(10,2) not null default 0 check (ball_price >= 0),
  discount_rate  numeric(5,2)  not null default 50 check (discount_rate between 0 and 100),
  discount_scope text          not null default 'all' check (discount_scope in ('all', 'court')),
  round_step     integer       not null default 1 check (round_step in (1, 5, 10)),
  updated_at     timestamptz   not null default now()
);

insert into public.settings (id) values (true);

create trigger settings_set_updated_at
  before update on public.settings
  for each row execute function private.set_updated_at();

-- RLS
alter table public.club_members enable row level security;
alter table public.sessions     enable row level security;
alter table public.settings     enable row level security;

revoke all on public.club_members, public.sessions, public.settings from anon;

-- club_members：社員只能看名單；新增／移除社員請在 Dashboard 或 SQL 以管理者身分操作
create policy "members can read member list"
  on public.club_members for select to authenticated
  using ((select private.is_club_member()));

-- sessions：社員可完整讀寫
create policy "members can read sessions"
  on public.sessions for select to authenticated
  using ((select private.is_club_member()));

create policy "members can insert sessions"
  on public.sessions for insert to authenticated
  with check ((select private.is_club_member()));

create policy "members can update sessions"
  on public.sessions for update to authenticated
  using ((select private.is_club_member()))
  with check ((select private.is_club_member()));

create policy "members can delete sessions"
  on public.sessions for delete to authenticated
  using ((select private.is_club_member()));

-- settings：社員可讀、可改（只有一列，不開放新增／刪除）
create policy "members can read settings"
  on public.settings for select to authenticated
  using ((select private.is_club_member()));

create policy "members can update settings"
  on public.settings for update to authenticated
  using ((select private.is_club_member()))
  with check ((select private.is_club_member()));
