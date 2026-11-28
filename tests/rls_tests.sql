-- Run: psql "$DB_URL" -v ON_ERROR_STOP=1 -f rls_tests.sql  (transactional; only against a test/local database)
-- RLS / constraint tests. Run with:  psql "$DB_URL" -v ON_ERROR_STOP=1 -f supabase/tests/rls_tests.sql
-- Everything runs inside one transaction that is rolled back; it never keeps data. Use ONLY on a local/test database.
begin;
create schema testlib;
grant usage on schema testlib to public;
create function testlib.as_user(uid uuid) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claim.sub', coalesce(uid::text,''), true);
  perform set_config('request.jwt.claims', case when uid is null then '' else json_build_object('sub',uid,'role','authenticated')::text end, true);
  execute case when uid is null then 'set local role anon' else 'set local role authenticated' end;
end $$;
create function testlib.expect_error(sql text, label text) returns void language plpgsql as $$
begin
  begin execute sql; exception when others then raise notice 'PASS  % (%)', label, sqlerrm; return; end;
  raise exception 'FAIL  %: expected an error', label;
end $$;
create function testlib.expect_count(sql text, expected bigint, label text) returns void language plpgsql as $$
declare got bigint;
begin
  begin execute 'select count(*) from (' || sql || ') q' into got;
  exception when others then raise exception 'FAIL  %: unexpected error %', label, sqlerrm; end;
  if got <> expected then raise exception 'FAIL  %: expected % rows, got %', label, expected, got; end if;
  raise notice 'PASS  %', label;
end $$;
create function testlib.expect_dml(sql text, expected bigint, label text) returns void language plpgsql as $$
declare got bigint;
begin
  begin execute sql; get diagnostics got = row_count;
  exception when insufficient_privilege then
    if expected = 0 then raise notice 'PASS  % (denied: %)', label, sqlerrm; return; end if;
    raise exception 'FAIL  %: denied %', label, sqlerrm;
  when others then raise exception 'FAIL  %: unexpected error %', label, sqlerrm; end;
  if got <> expected then raise exception 'FAIL  %: expected % rows affected, got %', label, expected, got; end if;
  raise notice 'PASS  %', label;
end $$;
grant execute on all functions in schema testlib to public;

insert into auth.users (id, email, email_confirmed_at) values
 ('00000000-0000-0000-0000-0000000000a1','owner@t.dev', now()),
 ('00000000-0000-0000-0000-0000000000a3','editor@t.dev', now()),
 ('00000000-0000-0000-0000-0000000000a4','gone@t.dev', now()),
 ('00000000-0000-0000-0000-0000000000a5','random@t.dev', now()),
 ('00000000-0000-0000-0000-0000000000a6','unverified@t.dev', null);
insert into public.admins (email, role, is_active) values
 ('owner@t.dev','owner',true),('editor@t.dev','editor',true),('gone@t.dev','editor',false),('unverified@t.dev','editor',true);
-- existing seed rows come from supabase-setup.sql; add one hidden row of each kind
insert into public.portfolio_items (id,category,title,is_active) values ('22222222-2222-2222-2222-222222222222','Film','HIDDEN',false);
insert into public.faqs (question,answer,is_active) values ('hidden q','hidden a',false);
insert into public.divisions (name,description,is_active) values ('hidden div','d',false);

select testlib.as_user(null);
select testlib.expect_count('select 1 from public.portfolio_items', 4, 'anon sees only active portfolio items');
select testlib.expect_count($$select 1 from public.portfolio_items where id='22222222-2222-2222-2222-222222222222'$$, 0, 'anon cannot fetch a hidden item by id');
select testlib.expect_count($$select 1 from public.faqs where question='hidden q'$$, 0, 'anon cannot see hidden FAQ');
select testlib.expect_count($$select 1 from public.divisions where name='hidden div'$$, 0, 'anon cannot see hidden division');
select testlib.expect_count('select 1 from public.site_settings', 1, 'anon reads settings');
select testlib.expect_error($$insert into public.faqs (question,answer) values ('x','y')$$, 'anon cannot create');
select testlib.expect_dml($$update public.portfolio_items set title='hacked'$$, 0, 'anon cannot update');
select testlib.expect_dml($$delete from public.faqs$$, 0, 'anon cannot delete');
select testlib.expect_dml($$update public.site_settings set tagline='hacked'$$, 0, 'anon cannot edit settings');
select testlib.expect_error('select * from public.admins', 'anon cannot read admins');
select testlib.expect_error($$insert into public.admins (email, role) values ('x@t.dev','owner')$$, 'anon cannot create admins');
select testlib.expect_error($$insert into storage.objects (bucket_id, name) values ('media','x.png')$$, 'anon cannot upload');

reset role; select testlib.as_user('00000000-0000-0000-0000-0000000000a5');
select testlib.expect_error($$insert into public.faqs (question,answer) values ('x','y')$$, 'non-admin user cannot create');
select testlib.expect_count('select 1 from public.portfolio_items', 4, 'non-admin user sees only active');
select testlib.expect_count('select 1 from public.admins', 0, 'non-admin user cannot read admins');
select testlib.expect_error($$insert into public.admins (email, role) values ('random@t.dev','owner')$$, 'user cannot self-register as owner');

reset role; select testlib.as_user('00000000-0000-0000-0000-0000000000a4');
select testlib.expect_error($$insert into public.faqs (question,answer) values ('x','y')$$, 'inactive admin cannot create');
select testlib.expect_count('select 1 from public.portfolio_items', 4, 'inactive admin cannot see hidden rows');

reset role; select testlib.as_user('00000000-0000-0000-0000-0000000000a6');
select testlib.expect_error($$insert into public.faqs (question,answer) values ('x','y')$$, 'admin row never linked to an unverified email: no access');

reset role; select testlib.as_user('00000000-0000-0000-0000-0000000000a3');
select testlib.expect_count('select 1 from public.portfolio_items', 5, 'editor sees hidden and active');
select testlib.expect_dml($$insert into public.portfolio_items (category,title,media_type,media_url) values ('Wedding','New film','video','https://x.supabase.co/storage/v1/object/public/media/a.mp4')$$, 1, 'editor can add portfolio video');
select testlib.expect_dml($$update public.portfolio_items set is_active=false where title='New film'$$, 1, 'editor can unpublish');
select testlib.expect_dml($$update public.site_settings set tagline='Edited tagline'$$, 1, 'editor can edit settings');
select testlib.expect_dml($$delete from public.faqs where question='hidden q'$$, 1, 'editor can delete content');
select testlib.expect_error($$insert into public.admins (email, role) values ('x@t.dev','editor')$$, 'editor cannot add admins');
select testlib.expect_dml($$update public.admins set role='owner'$$, 0, 'editor cannot change roles');
select testlib.expect_count('select 1 from public.admins', 1, 'editor sees only own admin row');
select testlib.expect_dml($$insert into storage.objects (bucket_id, name) values ('media','ok.png')$$, 1, 'editor can upload to media bucket');
select testlib.expect_error($$insert into storage.objects (bucket_id, name) values ('other','x.png')$$, 'editor cannot upload to other buckets');
-- validation
select testlib.expect_error($$update public.site_settings set marquee_items = array[repeat('x',41)]$$, 'marquee element too long rejected');
select testlib.expect_error($$update public.site_settings set marquee_items = array(select 'm'||g from generate_series(1,15) g)$$, 'more than 14 marquee items rejected');
select testlib.expect_error($$update public.site_settings set marquee_items = array['ok','']$$, 'empty marquee element rejected');
select testlib.expect_error($$update public.site_settings set whatsapp_number='+917349178769'$$, 'phone with + rejected');
select testlib.expect_error($$insert into public.divisions (name,description,items) values ('n','d',array[repeat('x',161)])$$, 'division item too long rejected');
select testlib.expect_error($$insert into public.divisions (name,description,items) values ('n','d',array(select 'i'||g from generate_series(1,16) g))$$, 'more than 15 division items rejected');
select testlib.expect_error($$insert into public.packages (kind,title,price) values ('one','p',-1)$$, 'negative price rejected');
select testlib.expect_error($$insert into public.packages (kind,title,price) values ('weekly','p',1)$$, 'unknown package kind rejected');
select testlib.expect_error($$insert into public.portfolio_items (category,title,hue) values ('x','y',400)$$, 'hue out of range rejected');
select testlib.expect_error($$insert into public.portfolio_items (category,title,media_type,media_url) values ('x','y','link','javascript:alert(1)')$$, 'javascript: URL rejected');
select testlib.expect_error($$insert into public.portfolio_items (category,title,media_type) values ('x','y','video')$$, 'video type without a URL rejected');
select testlib.expect_error($$insert into public.site_settings (id,tagline,hero_text,whatsapp_number,call_number,call_display,instagram_url,location_text) values (false,'t','h','911234567890','911234567890','+91 12345','https://a.bc/x','Udupi')$$, 'second settings row rejected');

reset role; select testlib.as_user('00000000-0000-0000-0000-0000000000a1');
select testlib.expect_dml($$insert into public.admins (email, role) values ('new@t.dev','editor')$$, 1, 'owner can add admins');
select testlib.expect_error($$insert into public.admins (email, role, user_id) values ('n2@t.dev','editor','00000000-0000-0000-0000-0000000000a5')$$, 'client cannot set admins.user_id');
select testlib.expect_dml($$update public.admins set is_active=false where email='new@t.dev'$$, 1, 'owner can deactivate another admin');
select testlib.expect_error($$update public.admins set role='editor' where email='owner@t.dev'$$, 'owner cannot demote self');
select testlib.expect_error($$update public.admins set is_active=false where email='owner@t.dev'$$, 'owner cannot deactivate self');
select testlib.expect_error($$delete from public.admins where email='owner@t.dev'$$, 'owner cannot delete self');
select testlib.expect_error($$update public.admins set email='evil@t.dev' where email='new@t.dev'$$, 'admin email is immutable');
select testlib.expect_dml($$delete from public.admins where email='new@t.dev'$$, 1, 'owner can remove another admin');
reset role;
rollback;
