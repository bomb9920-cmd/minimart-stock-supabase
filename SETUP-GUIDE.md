# MiniMart Stock: setup guide

Setup takes about 20 minutes and is free. When you finish, you'll have a link like `https://my-minimart.netlify.app` that anyone can open. Each person signs in with an email and password that you create.

## What is in this folder

| File | What it is |
| --- | --- |
| `site/index.html` | The app (Lao and English) |
| `site/config.js` | Where you paste your 2 Supabase values (step 3) |
| `supabase-setup.sql` | Creates the database, security rules and example products (step 2) |

---

## Step 1: Create the database (Supabase)

1. Go to https://supabase.com and click **Start your project**. Sign up with your email or GitHub.
2. Click **New project**.
   - Name: `minimart`
   - Database password: click **Generate**, then save it somewhere safe. The app doesn't use it.
   - Region: **Southeast Asia (Singapore)**. This is the closest region to Laos.
3. Wait about 2 minutes until the project is ready.

## Step 2: Run the setup script

1. In the left menu, click **SQL Editor**, then **New query**.
2. Open `supabase-setup.sql` in Notepad, copy everything (Ctrl+A, Ctrl+C), and paste it into the editor.
3. Click **Run**. You should see "Success. No rows returned."

## Step 3: Connect the app to the database

1. In Supabase, go to **Project Settings** (gear icon), then **API** (some versions call it **Data API**).
2. Copy the **Project URL** and the **anon public** key.
3. Open `site/config.js` in Notepad and replace the two `YOUR-...` values:

```js
SUPABASE_URL: 'https://abcdefgh.supabase.co',
SUPABASE_ANON_KEY: 'eyJhbGciOi...long key...',
```

4. Save the file.

The **anon public** key is safe to put in the website. Never put the **service_role** key in the website: it bypasses all security.

## Step 4: Block strangers from signing up

1. Go to **Authentication**, then **Sign In / Providers** (older versions: **Providers**, then **Email**).
2. Turn **OFF** "Allow new users to sign up". Leave Email sign-in turned on.
3. Click **Save**.

After this, only people you create can sign in.

## Step 5: Create your admin login

1. Go to **Authentication**, then **Users**, then **Add user**, then **Create new user**.
2. Enter your email and a strong password (at least 8 characters, not used anywhere else).
3. Tick **Auto Confirm User** and click **Create user**.
4. Go back to **SQL Editor**, then **New query**. Paste this line, put your email in it, and click **Run**:

```sql
update public.profiles set role = 'admin', name = 'Owner'
where id = (select id from auth.users where email = 'your-email@example.com');
```

## Step 6: Create staff logins

For each staff member:

1. Go to **Authentication**, then **Users**, then **Add user**, then **Create new user**.
2. Enter their email and a password, tick **Auto Confirm User**, and click **Create**.
3. They are automatically **Staff**. They can sell, receive goods and see reports, but they can't change products or prices.
4. Optional: set their display name in **SQL Editor**:

```sql
update public.profiles set name = 'Noy'
where id = (select id from auth.users where email = 'noy@example.com');
```

To remove someone, delete their user in **Authentication**, then **Users**.

If a staff member has no real email, you can use a made-up one like `noy@minimart.local`. It's only used as a login name, because Auto Confirm skips the email check.

## Step 7: Put the website online (Netlify)

1. Go to https://app.netlify.com/drop and sign up (free).
2. Drag the **`site`** folder onto the page. Drag only `site`, not the whole `minimart-stock-web` folder.
3. After a few seconds you get a link like `https://random-name-123.netlify.app`.
4. Optional: rename it in **Site configuration**, then **Change site name**, for example `my-minimart`.

Send this link to your staff. They open it on any phone or computer and sign in.

### Changing the website later

If you edit `index.html` or `config.js`, go to your site in Netlify, open **Deploys**, and drag the `site` folder onto the upload area again. Your link stays the same, and your data stays safe in Supabase.

---

## Good to know

- **The example products** have an "Example" label. Delete them on the Products page (Admin only) once you've added your real products.
- **Time zone:** receipt numbers use Laos time (Asia/Vientiane).
- **Free plan limits:** Supabase pauses a free project after about 1 week with no use. Opening the app regularly keeps it active. If it pauses, click **Restore** in Supabase. For daily shop use, this is normally fine.
- **Backups:** Supabase's free plan has no automatic backups you can download. Once a month, you can export a table as a CSV from **Table Editor** (for example `products` or `receipts`).
- **Forgot a password:** go to **Authentication**, then **Users**, click the user, and choose **Send password recovery**. If the email is made up, delete the user and create them again.
