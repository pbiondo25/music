-- Hearworm backend schema. Paste this whole file into Supabase > SQL Editor > Run.
-- Every table has row level security on: people can only touch their own rows,
-- and a friend's albums are readable only after the friend request is accepted.

-- 1) Usernames --------------------------------------------------------------
create table if not exists profiles (
  id uuid primary key references auth.users on delete cascade,
  username text unique not null check (username ~ '^[a-z0-9_]{3,20}$'),
  created_at timestamptz not null default now()
);
alter table profiles enable row level security;

create policy "signed-in users can look up usernames"
  on profiles for select to authenticated using (true);
create policy "create own profile"
  on profiles for insert to authenticated with check (auth.uid() = id);

-- 2) Friend requests --------------------------------------------------------
create table if not exists friendships (
  id bigint generated always as identity primary key,
  requester uuid not null references auth.users on delete cascade,
  addressee uuid not null references auth.users on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz not null default now(),
  check (requester <> addressee)
);
-- one friendship per pair, whichever direction it was requested
create unique index if not exists friendships_pair
  on friendships (least(requester, addressee), greatest(requester, addressee));
alter table friendships enable row level security;

create policy "see own friendships"
  on friendships for select to authenticated using (auth.uid() in (requester, addressee));
create policy "send a request"
  on friendships for insert to authenticated
  with check (auth.uid() = requester and status = 'pending');
create policy "accept a request sent to me"
  on friendships for update to authenticated
  using (auth.uid() = addressee) with check (auth.uid() = addressee and status = 'accepted');
create policy "remove a friendship or decline a request"
  on friendships for delete to authenticated using (auth.uid() in (requester, addressee));

create or replace function are_friends(a uuid, b uuid)
returns boolean language sql security definer stable set search_path = public as $$
  select exists (
    select 1 from friendships
    where status = 'accepted'
      and ((requester = a and addressee = b) or (requester = b and addressee = a))
  )
$$;
revoke all on function are_friends(uuid, uuid) from public, anon;
grant execute on function are_friends(uuid, uuid) to authenticated;

-- 3) Albums and ratings (one row per album per person) ----------------------
create table if not exists user_albums (
  user_id uuid not null references auth.users on delete cascade,
  album_id text not null,
  u bigint not null,            -- last-edited time (ms), used to settle conflicts
  doc jsonb not null,           -- title, artist, cover, tracks with ratings and points
  primary key (user_id, album_id)
);
alter table user_albums enable row level security;

create policy "manage own albums"
  on user_albums for all to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
create policy "friends can read albums"
  on user_albums for select to authenticated
  using (are_friends(auth.uid(), user_id));

-- 4) Folders and settings (private) -----------------------------------------
create table if not exists user_prefs (
  user_id uuid primary key references auth.users on delete cascade,
  u bigint not null,
  folders jsonb not null default '[]'::jsonb,
  weighted boolean not null default true
);
alter table user_prefs enable row level security;

create policy "manage own prefs"
  on user_prefs for all to authenticated
  using (auth.uid() = user_id) with check (auth.uid() = user_id);
