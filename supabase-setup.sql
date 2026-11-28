-- =====================================================================
-- THE FRAME STUDIO: Supabase setup (run once in Dashboard > SQL Editor)
-- Safe to read top to bottom. Section 6 inserts your ORIGINAL site content.
-- =====================================================================

-- 1. helpers ----------------------------------------------------------
create schema if not exists private;
grant usage on schema private to anon, authenticated;

create or replace function private.set_updated_at() returns trigger language plpgsql as $$
begin new.updated_at = now(); return new; end $$;

-- every element 1..max_len chars, at most max_n elements
create or replace function private.text_array_ok(arr text[], max_n int, max_len int)
returns boolean language sql immutable as $$
  select arr is not null and coalesce(cardinality(arr),0) <= max_n
     and coalesce((select bool_and(x is not null and char_length(btrim(x)) between 1 and max_len) from unnest(arr) x), true)
$$;
grant execute on function private.text_array_ok(text[], int, int) to anon, authenticated;

-- 2. admins (who may use the admin panel) -------------------------------
create table if not exists public.admins (
  id uuid primary key default gen_random_uuid(),
  user_id uuid unique references auth.users(id) on delete set null,
  email text not null unique check (email = lower(email) and char_length(email) <= 254 and email ~ '^[^@[:space:]]+@[^@[:space:]]+$'),
  role text not null default 'editor' check (role in ('owner','editor')),
  is_active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create or replace function private.is_admin() returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins where user_id = auth.uid() and is_active)
$$;
create or replace function private.is_owner() returns boolean language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.admins where user_id = auth.uid() and is_active and role = 'owner')
$$;
grant execute on function private.is_admin(), private.is_owner() to anon, authenticated;

create or replace function private.guard_admins() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    -- the browser can never choose user_id: link to a verified Google account with the same email
    new.user_id := (select u.id from auth.users u where lower(u.email) = new.email and u.email_confirmed_at is not null limit 1);
    return new;
  elsif tg_op = 'UPDATE' then
    if new.id <> old.id or new.email <> old.email or new.created_at <> old.created_at then raise exception 'immutable admin column'; end if;
    if auth.uid() is not null then
      if new.user_id is distinct from old.user_id then raise exception 'immutable admin column'; end if;
      if old.user_id = auth.uid() and (new.role <> old.role or new.is_active <> old.is_active) then
        raise exception 'you cannot change your own role or status';
      end if;
    end if;
    if old.role = 'owner' and old.is_active and (new.role <> 'owner' or not new.is_active)
       and not exists (select 1 from public.admins a where a.role = 'owner' and a.is_active and a.id <> old.id) then
      raise exception 'at least one active owner is required';
    end if;
    return new;
  else
    if auth.uid() is not null and old.user_id = auth.uid() then raise exception 'you cannot remove yourself'; end if;
    if old.role = 'owner' and old.is_active
       and not exists (select 1 from public.admins a where a.role = 'owner' and a.is_active and a.id <> old.id) then
      raise exception 'at least one active owner is required';
    end if;
    return old;
  end if;
end $$;
drop trigger if exists admins_guard on public.admins;
create trigger admins_guard before insert or update or delete on public.admins for each row execute function private.guard_admins();
drop trigger if exists admins_updated on public.admins;
create trigger admins_updated before update on public.admins for each row execute function private.set_updated_at();

-- link an allowlisted admin once Google confirms the email at first sign-in
create or replace function private.link_admin() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.email_confirmed_at is not null and new.email is not null then
    update public.admins set user_id = new.id where email = lower(new.email) and user_id is null;
  end if;
  return new;
end $$;
drop trigger if exists on_auth_user_link on auth.users;
create trigger on_auth_user_link after insert or update of email_confirmed_at on auth.users
  for each row execute function private.link_admin();

-- 3. content tables -----------------------------------------------------
create table if not exists public.site_settings (
  id boolean primary key default true check (id),         -- exactly one row
  tagline text not null check (char_length(btrim(tagline)) between 1 and 80),
  hero_text text not null check (char_length(btrim(hero_text)) between 1 and 300),
  marquee_items text[] not null default '{}' check (private.text_array_ok(marquee_items, 14, 40)),
  whatsapp_number text not null check (whatsapp_number ~ '^[0-9]{8,16}$'),
  call_number text not null check (call_number ~ '^[0-9]{8,16}$'),
  call_display text not null check (char_length(call_display) between 5 and 30),
  instagram_url text not null check (char_length(instagram_url) <= 240 and instagram_url ~ '^https?://[^[:space:]]+$'),
  location_text text not null check (char_length(btrim(location_text)) between 2 and 80),
  seo_title text not null default '' check (char_length(seo_title) <= 70),
  seo_description text not null default '' check (char_length(seo_description) <= 160),
  updated_at timestamptz not null default now()
);

create table if not exists public.divisions (
  id uuid primary key default gen_random_uuid(),
  name text not null check (char_length(btrim(name)) between 1 and 80),
  description text not null check (char_length(btrim(description)) between 1 and 400),
  items text[] not null default '{}' check (private.text_array_ok(items, 15, 160)),
  note text not null default '' check (char_length(note) <= 300),
  is_active boolean not null default true,
  sort_order integer not null default 0 check (sort_order >= 0),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.packages (
  id uuid primary key default gen_random_uuid(),
  kind text not null check (kind in ('one','monthly')),
  title text not null check (char_length(btrim(title)) between 1 and 100),
  price numeric(12,2) not null default 0 check (price >= 0 and price <= 10000000),   -- 0 = "Custom quote"
  description text not null default '' check (char_length(description) <= 400),
  is_active boolean not null default true,
  sort_order integer not null default 0 check (sort_order >= 0),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.portfolio_items (
  id uuid primary key default gen_random_uuid(),
  category text not null check (char_length(btrim(category)) between 1 and 60),
  title text not null check (char_length(btrim(title)) between 1 and 120),
  description text not null default '' check (char_length(description) <= 400),
  hue integer not null default 200 check (hue between 0 and 360),
  media_type text not null default 'none' check (media_type in ('none','video','image','link')),
  media_url text not null default '' check (char_length(media_url) <= 600 and (media_url = '' or media_url ~ '^https?://[^[:space:]]+$')),
  thumbnail_url text not null default '' check (char_length(thumbnail_url) <= 600 and (thumbnail_url = '' or thumbnail_url ~ '^https?://[^[:space:]]+$')),
  is_active boolean not null default true,
  sort_order integer not null default 0 check (sort_order >= 0),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now(),
  check ((media_type = 'none') = (media_url = ''))
);
create table if not exists public.faqs (
  id uuid primary key default gen_random_uuid(),
  question text not null check (char_length(btrim(question)) between 1 and 200),
  answer text not null check (char_length(btrim(answer)) between 1 and 800),
  is_active boolean not null default true,
  sort_order integer not null default 0 check (sort_order >= 0),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);
create table if not exists public.process_steps (
  id uuid primary key default gen_random_uuid(),
  title text not null check (char_length(btrim(title)) between 1 and 80),
  description text not null check (char_length(btrim(description)) between 1 and 300),
  is_active boolean not null default true,
  sort_order integer not null default 0 check (sort_order >= 0),
  created_at timestamptz not null default now(), updated_at timestamptz not null default now()
);

create index if not exists divisions_order on public.divisions (sort_order) where is_active;
create index if not exists packages_order on public.packages (kind, sort_order) where is_active;
create index if not exists portfolio_order on public.portfolio_items (sort_order) where is_active;
create index if not exists faqs_order on public.faqs (sort_order) where is_active;
create index if not exists steps_order on public.process_steps (sort_order) where is_active;

do $$ declare t text; begin
  foreach t in array array['site_settings','divisions','packages','portfolio_items','faqs','process_steps'] loop
    execute format('drop trigger if exists %I on public.%I', t||'_updated', t);
    execute format('create trigger %I before update on public.%I for each row execute function private.set_updated_at()', t||'_updated', t);
  end loop;
end $$;

-- 4. Row Level Security ---------------------------------------------------
do $$ declare t text; begin
  foreach t in array array['admins','site_settings','divisions','packages','portfolio_items','faqs','process_steps'] loop
    execute format('alter table public.%I enable row level security', t);
    execute format('revoke all on public.%I from anon, authenticated', t);
  end loop;
end $$;

grant select on public.site_settings, public.divisions, public.packages, public.portfolio_items, public.faqs, public.process_steps to anon, authenticated;
grant insert, update, delete on public.divisions, public.packages, public.portfolio_items, public.faqs, public.process_steps to authenticated;
grant insert, update on public.site_settings to authenticated;
grant select on public.admins to authenticated;
grant insert (email, role, is_active), update (role, is_active), delete on public.admins to authenticated;

do $$ declare t text; begin
  foreach t in array array['divisions','packages','portfolio_items','faqs','process_steps'] loop
    execute format('drop policy if exists %I on public.%I', t||'_public_read', t);
    execute format('drop policy if exists %I on public.%I', t||'_admin_all', t);
    -- visitors: only visible (active) rows. admins: everything.
    execute format('create policy %I on public.%I for select to anon, authenticated using (is_active or private.is_admin())', t||'_public_read', t);
    execute format('create policy %I on public.%I for all to authenticated using (private.is_admin()) with check (private.is_admin())', t||'_admin_all', t);
  end loop;
end $$;

drop policy if exists settings_public_read on public.site_settings;
drop policy if exists settings_admin_write on public.site_settings;
create policy settings_public_read on public.site_settings for select to anon, authenticated using (id);
create policy settings_admin_write on public.site_settings for all to authenticated using (private.is_admin()) with check (id and private.is_admin());

drop policy if exists admins_read on public.admins;
drop policy if exists admins_owner_write on public.admins;
create policy admins_read on public.admins for select to authenticated using ((user_id = auth.uid() and is_active) or private.is_owner());
create policy admins_owner_write on public.admins for all to authenticated using (private.is_owner()) with check (private.is_owner());

-- 5. Storage: one public bucket "media" -------------------------------------
-- Anyone can VIEW files (needed for the public site). Only active admins can upload/replace/delete/list.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
 ('media', 'media', true, 52428800,   -- 50 MB: the Supabase free-plan maximum per file
  array['image/jpeg','image/png','image/webp','video/mp4','video/webm','video/quicktime'])
on conflict (id) do update set public = true, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

drop policy if exists "media admin read" on storage.objects;
drop policy if exists "media admin insert" on storage.objects;
drop policy if exists "media admin update" on storage.objects;
drop policy if exists "media admin delete" on storage.objects;
create policy "media admin read"   on storage.objects for select to authenticated using (bucket_id = 'media' and private.is_admin());
create policy "media admin insert" on storage.objects for insert to authenticated with check (bucket_id = 'media' and private.is_admin());
create policy "media admin update" on storage.objects for update to authenticated using (bucket_id = 'media' and private.is_admin()) with check (bucket_id = 'media' and private.is_admin());
create policy "media admin delete" on storage.objects for delete to authenticated using (bucket_id = 'media' and private.is_admin());

-- 6. ORIGINAL SITE CONTENT (only inserted into empty tables, so re-running is safe) ----------
do $$ begin
  if not exists (select 1 from public.site_settings) then insert into public.site_settings (id,tagline,hero_text,marquee_items,whatsapp_number,call_number,call_display,instagram_url,location_text,seo_title,seo_description) values (true,'Storytelling through frames','Promotional films, creator reels, Instagram services and photography for brands and people in Udupi and coastal Karnataka.',array['Promotional films','Creator reels','Instagram','Posters','Weddings','Portraits','Product & food']::text[],'917349178769','916360488679','+91 63604 88679','https://www.instagram.com/the_framestudio_/','Udupi, Karnataka','The Frame Studio | Video, Social & Photography in Udupi','Promotional films, creator reels, Instagram services and photography for brands and people. Storytelling through frames.'); end if;
  if not exists (select 1 from public.divisions) then insert into public.divisions (name,description,items,note,sort_order) values
   ('Frame Productions','Promotional, commercial and creator shoots, plus event films and weddings.',array['Promotional shoots for shops, restaurants and launches','Commercial shoots and advertisements','Creator and influencer shoots, talking-head reels','Product, food and brand story videos','Event, wedding and pre-wedding films']::text[],'',0),
   ('Frame Social','Three things, done well: Instagram handling, poster design and video shoots.',array['Instagram account handling','Monthly poster design: offers, festivals, announcements','Planned reel shoots and editing','Social Combo: all three in one monthly plan']::text[],'Frame Social does not include paid ads, SEO, websites or email marketing.',1),
   ('Frame Photography','Weddings, celebrations, portraits and product photography.',array['Wedding photography and cinematography','Pre-wedding, engagement, reception, anniversary','Birthday and family events','Portraits, model portfolios, product and food photography']::text[],'',2);
  end if;
  if not exists (select 1 from public.packages) then insert into public.packages (kind,title,price,description,sort_order) values
   ('one','Basic poster design',250,'Size, supplied content and revision limit confirmed first.',0),
   ('one','Premium promotional poster',350,'More detailed promotional layouts.',1),
   ('one','Festival / offer poster',400,'Versions and complexity can change the price.',2),
   ('one','Mobile reel shoot + edit',1500,'Duration, location and deliverables confirmed.',3),
   ('one','Camera reel shoot + edit',3000,'Equipment, crew and editing scope confirmed.',4),
   ('one','Voice-over add-on',500,'Language, script and usage scope apply.',5),
   ('one','Wedding / event coverage',0,'Photography, cinematography or both. Depends on hours, team, deliverables and travel.',6),
   ('monthly','Instagram Handling',0,'Agreed account upkeep, publishing and basic management.',0),
   ('monthly','Poster Package',0,'Monthly promotional posters, festival creatives and offers.',1),
   ('monthly','Video Package',0,'Planned shoots, reel creation and editing.',2),
   ('monthly','Social Combo',0,'Instagram handling, posters and video shoots together.',3);
  end if;
  if not exists (select 1 from public.portfolio_items) then insert into public.portfolio_items (category,title,description,hue,sort_order) values
   ('Promotional','Restaurant launch film','Sample slot: a short promotional film.',210,0),
   ('Creator Content','Talking-head reel','Sample slot: personal-brand reel.',280,1),
   ('Wedding','Wedding highlights','Sample slot: highlight film and stills.',330,2),
   ('Photography','Portrait session','Sample slot: studio or outdoor portraits.',170,3);
  end if;
  if not exists (select 1 from public.faqs) then insert into public.faqs (question,answer,sort_order) values
   ('How do I book?','Send an enquiry on WhatsApp. We discuss concept, date, location and budget, then confirm the plan and price with you.',0),
   ('Is the price final?','Starting rates apply to standard work. We confirm the final price and scope before you commit.',1),
   ('Do you travel?','Yes, for on-location shoots. Travel charges depend on distance and are confirmed in advance.',2),
   ('How many revisions are included?','Revision limits are agreed per project before the work starts.',3),
   ('How are files delivered?','Final files are delivered using the method we agree with you. Raw footage and usage rights are set out in the terms.',4),
   ('Can you promise followers or sales?','No. We create quality content and manage accounts, but we do not guarantee reach, growth or sales.',5);
  end if;
  if not exists (select 1 from public.process_steps) then insert into public.process_steps (title,description,sort_order) values
   ('Enquire','Choose a service and share the basics on WhatsApp.',0),
   ('Plan','We agree concept, budget, date, location and deliverables.',1),
   ('Shoot','We capture the agreed content or event.',2),
   ('Edit','Editing, colour grading, design and the revisions we agreed.',3),
   ('Deliver','Final files arrive by the agreed method.',4);
  end if;
end $$;
