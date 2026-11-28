# The Frame Studio: dynamic website + admin panel (Supabase)

Four files that matter. No server, no build step, no Node needed.

| File | What it is |
|---|---|
| `index.html` | Your client-approved website. Looks and behaves exactly the same; it now reads its content from Supabase. |
| `admin.html` | The new admin panel (separate design, works on phone, tablet, desktop). |
| `supabase-setup.sql` | Creates the database, security rules, storage, and loads your ORIGINAL content. |
| `bootstrap-owner.sql` | Makes your login the first owner. |

## Step 1. Create the Supabase project (5 min)
1. Go to **supabase.com** → sign in → **New project**. Pick a name, a strong database password (save it), and region **Mumbai (ap-south-1)**. Free plan is fine.
2. Wait about 2 minutes until the project is ready.

## Step 2. Create the database
1. Left menu → **SQL Editor** → **New query**.
2. Open `supabase-setup.sql` in Notepad, copy everything, paste, press **Run**. You should see "Success". (Safe to run twice.)
3. Check **Table Editor**: you should see `divisions` (3 rows), `packages` (11), `portfolio_items` (4), `faqs` (6), `process_steps` (5), `site_settings` (1). That is your current website content.

## Step 3. Create your admin login (no Google needed)
1. Supabase → **Authentication → Users → Add user → Create new user**.
2. Enter your email and a strong password (12+ characters), tick **Auto Confirm User**, click Create.
3. Supabase → **Authentication → Sign In / Providers → Email**: turn **OFF** "Allow new users to sign up". This stops strangers from creating accounts. (Even if someone did, the database gives them no rights.)
4. Supabase → **Authentication → URL Configuration**: set **Site URL** to your website address (for testing `http://localhost:8000`).

## Step 4. Make that login the owner
Open `bootstrap-owner.sql`, replace `YOUR_GOOGLE_EMAIL@gmail.com` with the SAME email you used in Step 3, paste into SQL Editor, **Run**. Only logins listed in the `admins` table can use the admin panel.
To add an editor later: Administrators page → add their email, then create their login in Supabase (Authentication → Users → Add user, Auto Confirm). Forgot a password? Reset it there (Users → the user → Send password recovery, or delete and recreate).

## Step 5. Connect the two pages to your project
Supabase → **Project Settings → API**. Copy **Project URL** and the **anon public** key. In BOTH `index.html` (search `CFG`) and `admin.html` (top of the script) replace:
```
url:"https://YOUR-PROJECT-REF.supabase.co", key:"YOUR-ANON-PUBLIC-KEY"
```
Use only the **anon public** key. Never paste the `service_role` key anywhere. The anon key is meant to be public; the database rules (RLS) are what protect your data.

## Step 6. Try it on your PC
Open PowerShell in the folder with the files and run: `py -m http.server 8000` (or `npx serve -l 8000`).
- Website: http://localhost:8000/index.html
- Admin: http://localhost:8000/admin.html → sign in with your email and password

(Open it through the `http://localhost` address above rather than double-clicking the file.)

## Step 7. Put it online
Upload the files to any static host (Netlify Drop, Cloudflare Pages, Vercel, GitHub Pages). Keep both in the same folder. Then set the Supabase **Site URL** to your domain.

## Using the admin panel
- **Portfolio & Videos**: Add work → type a category + title → **Upload file** (video or image) or **Paste link** (YouTube/Vimeo play inside the site). A thumbnail is created from the video automatically. Use **Publish/Hide**, arrows to reorder, **Preview**, **Edit**, **Delete**.
- **Services, Packages, FAQs, Process**: same controls. Packages: price `0` shows "Custom quote".
- **Website settings**: tagline, hero text, WhatsApp/call numbers, Instagram, location, scrolling band, SEO.
- **Media library**: every uploaded file; files in use can't be deleted.
- **Administrators** (owner only): add a person's login email as Editor/Owner, disable or remove them.
Changes appear on the website within about a minute (or on the next page load).

## Videos: limits and tips
- Supabase free plan allows **50 MB per file** and **1 GB total**. The panel stops bigger files with a clear message.
- Use **MP4 (H.264)**; it plays everywhere. Compress with HandBrake (preset "Fast 1080p30", or 720p for long videos).
- For long films, upload to YouTube (unlisted) and **Paste link**.

## Security (what protects you)
- Visitors can only read published/active rows. They cannot read hidden rows, the admin list, or write anything.
- Only logins in the `admins` table (checked inside the database, not in the browser) can edit or upload. Owners can manage admins; nobody can change their own role, and there is always at least one owner.
- Uploads: file type is verified from the file's real contents, 50 MB limit and image/video types enforced by the storage bucket.
- All admin text is displayed as plain text (no HTML injection); the public site also escapes content.
- Not included (needs a server): per-minute upload rate limits and per-admin quotas. For a small studio with a few trusted editors this is normally fine.

## What was and wasn't tested
Tested here: the SQL (`tests/rls_tests.sql`, 49 checks pass on PostgreSQL 16 with simulated Supabase roles); the public page rendering vs your original in a simulated browser (identical HTML output with the database, without it, and when it is down); the admin screens, validation, save/delete/hide/reorder calls and role handling in a simulated browser with a fake Supabase.
NOT tested here (needs your real project and a real browser): real sign-in, real file uploads/video playback, the GSAP animations with the loaded data, real Supabase Storage policies. Please click through Step 6 once before going live, and tell me about anything odd.
To re-run the SQL tests use a separate, empty Supabase test project: paste `tests/rls_tests.sql` into its SQL Editor (it rolls back; do not run it on your live project).

## If something goes wrong
| Problem | Fix |
|---|---|
| Website shows the original content but admin changes don't appear | The URL/key in `index.html` is still the placeholder or wrong. Check the browser console. |
| "This login is not authorised" | Run `bootstrap-owner.sql` with the exact login email. |
| "Wrong email or password" | Check the user exists in Authentication → Users and was created with Auto Confirm. |
| Upload fails with "permission" | You are not in the admins table, or the SQL setup wasn't fully run. |
| A section looks empty | Every item in it is hidden. Publish at least one. |
