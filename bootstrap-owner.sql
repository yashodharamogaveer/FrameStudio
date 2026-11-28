-- Run ONCE in SQL Editor AFTER supabase-setup.sql. Put the email you used when creating your login in Authentication > Users.
insert into public.admins (email, role, is_active) values (lower('YOUR_GOOGLE_EMAIL@gmail.com'), 'owner', true) on conflict (email) do nothing;
