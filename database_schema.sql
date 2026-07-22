-- ============================================================
--  LIBRARY WEBSITE — SUPABASE DATABASE SCHEMA
--  Run this whole file once in: Supabase Dashboard → SQL Editor
--  Project: https://veizdsbewsidhpqkfdhl.supabase.co
-- ============================================================

-- Needed for gen_random_uuid()
create extension if not exists pgcrypto;

-- ------------------------------------------------------------
-- 1. PROFILES  (one row per user, public username + avatar)
-- ------------------------------------------------------------
create table if not exists public.profiles (
  id          uuid primary key references auth.users(id) on delete cascade,
  username    text unique not null,
  avatar_url  text,
  created_at  timestamptz default now()
);

alter table public.profiles enable row level security;

create policy "Profiles are viewable by everyone"
  on public.profiles for select using (true);

create policy "Users can insert their own profile"
  on public.profiles for insert with check (auth.uid() = id);

create policy "Users can update their own profile"
  on public.profiles for update using (auth.uid() = id);

create policy "Users can delete their own profile"
  on public.profiles for delete using (auth.uid() = id);

-- Auto-create a profile row whenever someone signs up
-- (username comes from the sign-up form's metadata, falls back to email prefix)
create or replace function public.handle_new_user()
returns trigger as $$
declare
  base_username text;
  final_username text;
  n int := 0;
begin
  base_username := coalesce(new.raw_user_meta_data->>'username', split_part(new.email,'@',1));
  final_username := base_username;
  while exists (select 1 from public.profiles where username = final_username) loop
    n := n + 1;
    final_username := base_username || n::text;
  end loop;

  insert into public.profiles (id, username)
  values (new.id, final_username)
  on conflict (id) do nothing;

  return new;
end;
$$ language plpgsql security definer set search_path = public;

drop trigger if exists on_auth_user_created on auth.users;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- Lets the "login with username" screen find the email for a username,
-- WITHOUT exposing every user's email publicly.
create or replace function public.get_email_by_username(uname text)
returns text as $$
  select u.email
  from auth.users u
  join public.profiles p on p.id = u.id
  where lower(p.username) = lower(uname)
  limit 1;
$$ language sql security definer stable set search_path = public;

grant execute on function public.get_email_by_username(text) to anon, authenticated;

-- Function to allow authenticated users to delete their own auth account safely
create or replace function public.delete_user_account()
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  -- Deleting from auth.users triggers ON DELETE CASCADE down to profiles, books, comments, etc.
  delete from auth.users where id = auth.uid();
end;
$$;

grant execute on function public.delete_user_account() to authenticated;

-- ------------------------------------------------------------
-- 2. BOOKS  (a "post": one book/poet with a cover + description)
-- ------------------------------------------------------------
create table if not exists public.books (
  id           uuid primary key default gen_random_uuid(),
  owner_id     uuid not null references public.profiles(id) on delete cascade,
  title        text not null,
  poet         text not null,
  cover_url    text,
  description  text,
  parts_count  int not null default 1,
  created_at   timestamptz default now(),
  updated_at   timestamptz default now()
);

alter table public.books enable row level security;

create policy "Books are viewable by everyone"
  on public.books for select using (true);

create policy "Authenticated users can post books"
  on public.books for insert with check (auth.uid() = owner_id);

create policy "Owners can update their books"
  on public.books for update using (auth.uid() = owner_id);

create policy "Owners can delete their books"
  on public.books for delete using (auth.uid() = owner_id);

-- ------------------------------------------------------------
-- 3. BOOK PARTS  (one PDF per part: Part 1, Part 2, ...)
-- ------------------------------------------------------------
create table if not exists public.book_parts (
  id           uuid primary key default gen_random_uuid(),
  book_id      uuid not null references public.books(id) on delete cascade,
  part_number  int not null,
  pdf_url      text not null,
  pdf_path     text not null,
  created_at   timestamptz default now(),
  unique (book_id, part_number)
);

alter table public.book_parts enable row level security;

create policy "Parts are viewable by everyone"
  on public.book_parts for select using (true);

create policy "Owners can insert parts"
  on public.book_parts for insert with check (
    auth.uid() = (select owner_id from public.books where id = book_id)
  );

create policy "Owners can update parts"
  on public.book_parts for update using (
    auth.uid() = (select owner_id from public.books where id = book_id)
  );

create policy "Owners can delete parts"
  on public.book_parts for delete using (
    auth.uid() = (select owner_id from public.books where id = book_id)
  );

-- ------------------------------------------------------------
-- 4. LIKES
-- ------------------------------------------------------------
create table if not exists public.likes (
  id          uuid primary key default gen_random_uuid(),
  book_id     uuid not null references public.books(id) on delete cascade,
  user_id     uuid not null references public.profiles(id) on delete cascade,
  created_at  timestamptz default now(),
  unique (book_id, user_id)
);

alter table public.likes enable row level security;

create policy "Likes are viewable by everyone"
  on public.likes for select using (true);

create policy "Users can like a book"
  on public.likes for insert with check (auth.uid() = user_id);

create policy "Users can remove their own like"
  on public.likes for delete using (auth.uid() = user_id);

-- ------------------------------------------------------------
-- 5. COMMENTS
-- ------------------------------------------------------------
create table if not exists public.comments (
  id          uuid primary key default gen_random_uuid(),
  book_id     uuid not null references public.books(id) on delete cascade,
  user_id     uuid not null references public.profiles(id) on delete cascade,
  content     text not null,
  created_at  timestamptz default now()
);

alter table public.comments enable row level security;

create policy "Comments are viewable by everyone"
  on public.comments for select using (true);

create policy "Users can add comments"
  on public.comments for insert with check (auth.uid() = user_id);

create policy "Users can edit their own comment"
  on public.comments for update using (auth.uid() = user_id);

create policy "Users can delete their own comment"
  on public.comments for delete using (auth.uid() = user_id);

-- ------------------------------------------------------------
-- 6. RATINGS  (1-5 stars, one rating per user per book)
-- ------------------------------------------------------------
create table if not exists public.ratings (
  id          uuid primary key default gen_random_uuid(),
  book_id     uuid not null references public.books(id) on delete cascade,
  user_id     uuid not null references public.profiles(id) on delete cascade,
  rating      int not null check (rating between 1 and 5),
  created_at  timestamptz default now(),
  unique (book_id, user_id)
);

alter table public.ratings enable row level security;

create policy "Ratings are viewable by everyone"
  on public.ratings for select using (true);

create policy "Users can rate a book"
  on public.ratings for insert with check (auth.uid() = user_id);

create policy "Users can update their own rating"
  on public.ratings for update using (auth.uid() = user_id);

create policy "Users can delete their own rating"
  on public.ratings for delete using (auth.uid() = user_id);

-- ------------------------------------------------------------
-- 7. STATS VIEW  (likes / comments / average rating per book)
-- ------------------------------------------------------------
create or replace view public.book_stats as
select
  b.id as book_id,
  coalesce(l.likes_count, 0)      as likes_count,
  coalesce(c.comments_count, 0)   as comments_count,
  coalesce(r.avg_rating, 0)       as avg_rating,
  coalesce(r.ratings_count, 0)    as ratings_count
from public.books b
left join (select book_id, count(*) likes_count from public.likes group by book_id) l
  on l.book_id = b.id
left join (select book_id, count(*) comments_count from public.comments group by book_id) c
  on c.book_id = b.id
left join (
  select book_id, avg(rating)::numeric(10,2) avg_rating, count(*) ratings_count
  from public.ratings group by book_id
) r on r.book_id = b.id;

grant select on public.book_stats to anon, authenticated;

-- ------------------------------------------------------------
-- 8. STORAGE BUCKETS  (public read, so anyone can download PDFs)
-- ------------------------------------------------------------
insert into storage.buckets (id, name, public)
values ('covers', 'covers', true)
on conflict (id) do nothing;

insert into storage.buckets (id, name, public)
values ('pdfs', 'pdfs', true)
on conflict (id) do nothing;

-- Storage policies
create policy "Public can read covers"
  on storage.objects for select using (bucket_id = 'covers');

create policy "Authenticated users can upload covers"
  on storage.objects for insert with check (bucket_id = 'covers' and auth.role() = 'authenticated');

create policy "Owners can update their cover files"
  on storage.objects for update using (bucket_id = 'covers' and owner = auth.uid());

create policy "Owners can delete their cover files"
  on storage.objects for delete using (bucket_id = 'covers' and owner = auth.uid());

create policy "Public can read pdfs"
  on storage.objects for select using (bucket_id = 'pdfs');

create policy "Authenticated users can upload pdfs"
  on storage.objects for insert with check (bucket_id = 'pdfs' and auth.role() = 'authenticated');

create policy "Owners can update their pdf files"
  on storage.objects for update using (bucket_id = 'pdfs' and owner = auth.uid());

create policy "Owners can delete their pdf files"
  on storage.objects for delete using (bucket_id = 'pdfs' and owner = auth.uid());