# DEV Group app

Android app for DEV Group customers and staff: catalogue, multi-product enquiries, quotations, approval, manual payment proof, order tracking, documents and chat. Staff screens live in the same app and unlock only for accounts with a server-side staff role. The app is released on Google Play.

The full plan (stack, data model, screens, phases) is in the project's "Digitell Android App: End-to-End Plan" doc.

## Layout

```text
apps/mobile/            Expo (React Native + TypeScript) Android app
  src/app/              Screens (Expo Router: each file is a route)
  src/components/       Shared UI
  src/data/             Data access (Supabase, with sample data when not configured)
  src/lib/              Supabase client, helpers
  src/theme/            Design tokens (navy, orange, type scale, spacing)
supabase/
  migrations/           Database schema and access rules (row-level security)
  seed.sql              The real DEV catalogue
  tests/                Access-rule tests, run on plain Postgres
.github/workflows/      CI: lint, typecheck, unit tests, database tests, test APK
```

## Run the app

Requirements: Node 22, and an Android phone with a development build or an emulator.

```bash
cd apps/mobile
npm install
cp .env.example .env    # optional: add the Supabase URL and anon key
npx expo run:android    # builds and installs on a connected device or emulator
```

Without a `.env`, the app runs in demo mode with the sample catalogue.

Every CI run on a pull request also builds a test APK (signed with the debug key) that you can download from the run's **Artifacts** section and install on a phone.

## Checks

```bash
cd apps/mobile
npm run lint
npm run typecheck
npm test
```

Database tests need an empty Postgres 15+ database:

```bash
DATABASE_URL=postgresql://postgres@localhost/devtest ./supabase/tests/run.sh
```

## Backend: Digitell marketplace

The database is moving from one company (DEV Group) to Digitell, a marketplace where many small businesses each run their own catalogue, quotations, orders and chat. The two Digitell migrations (`20261129150000_businesses.sql`, `20261129150100_onboarding.sql`) explain the model at the top of each file. In short:

- **A person exists once.** Staff roles (`business_members`), customer links (`business_customers`) and Digitell admin rights (`platform_admins`) are separate rows tying that person to a business. The same phone number can be staff at one business and a customer of several others, and no business can see the others.
- **Businesses are first-class.** Anyone signed in can apply (`apply_for_business`); a Digitell admin approves it (`review_business`). Before approval a business can set up its catalogue and staff, but not take customers.
- **Customers can't sign themselves up.** A customer link exists only after the person accepts a business's invite (`invite_customer`, `bulk_invite_customers`, `accept_invite`) or uses its link or QR code (`create_invite_link`, `join_with_code`), with staff approval unless the link is a limited open one.
- **Businesses can buy from businesses.** An invite or code can be accepted for one of your businesses (`as_business`). Its owner, admins and staff with the `purchaser` role then buy for it. A customer who registers their own business can bring their suppliers along (`bring_suppliers`, `buy_as_business`).
- **Every business-owned row carries `business_id`**, copied from its parent by the database, with composite foreign keys so rows can't point across businesses.
- **Slow connections and Hindi:** `my_context()` loads everything the app needs at start-up in one call; `catalog_sync(business, since, locale)` sends only what changed, in English or Hindi; errors carry a short code in their hint (for example `invite.already_customer`) for the app to translate; invite messages are queued in `notification_outbox` for an SMS or WhatsApp sender.

`supabase/tests/isolation_test.sql` checks that two businesses sharing a customer and a member of staff can't read each other's rows in any table. The upgrade check in `run.sh` rebuilds a single-company database and confirms it moves in as business one.

**Release the app and the database together.** This version of the app needs these migrations, and older app builds stop working once they're applied (they read `staff_roles` and `app_config`). Don't apply them to the live DEV Group project until the new build is ready to ship.

What the app now does:

- **Start-up** makes one call, `my_context()`, for every shop the person buys from, every business they work for, and their pending invites.
- **Someone no business has onboarded** sees a start page with their invites, a box for a shop's 8-character code, and "Register your business". Nothing else is reachable until a business lets them in.
- **Switching**: the header shows the current shop (or business, for staff); tapping it switches. A person who buys for one of their businesses sees that as a separate shop ("Buying for …"). Each shop has its own basket and its own offline catalogue.
- **Catalogue** loads through `catalog_sync`, which sends only what changed since the last visit, in the person's language (Hindi names when the business has added them).
- **Staff settings** lead to **Customers** (join requests, invite by mobile number or email, the shop code, block and unblock) and, for admins, **Team** (invite staff, change roles, remove).
- **Invites are matched on a verified number or email.** The app signs people in with email today, so until phone sign-in (SMS OTP) is set up in Supabase, invite customers by the email they sign in with.

## Set up Supabase

The development project (`cprqpquftrqvohbfngvf`) runs the single-company DEV Group schema (every migration before `20261129`). For a new Digitell project:

1. Create a project at supabase.com.
2. Apply `supabase/migrations/*.sql` in order (Supabase CLI `supabase db push`, or the SQL editor). On a database that already holds DEV Group data, the first Digitell migration moves it in as business one: staff keep their roles, customers become accepted customers, super admins become Digitell admins, and numbering carries on.
3. `supabase/seed.sql` is demo data for local development and tests (DEV Group as a business with its catalogue). Don't run it on production.
4. Put the project URL and **anon** key in `apps/mobile/.env` for local runs. CI builds use the values in `.github/workflows/ci.yml`, which repository variables of the same names override.
5. Authentication: turn on phone sign-in (SMS provider such as MSG91 or Twilio, with DLT-registered templates) and keep email with "Confirm email" on. Invites match a person by their **verified** phone or email.
6. Authentication > Emails: the app asks for a 6-digit code, so the **Confirm signup** and **Reset password** templates must include `{{ .Token }}`.
7. Supabase's built-in email sender only reaches project team members and a few emails an hour. Add your own SMTP sender before real users arrive.
8. Make the first Digitell admin after they sign up: `insert into public.platform_admins (user_id) select id from public.profiles where email = '<their email>';`

Product photos live in the public `product-images` storage bucket under `<business id>/…`; business logos in `business-assets` under `<business id>/…`. Catalogue admins add photos from the product editor in the app (Staff > Catalog); the app shrinks each photo to at most 1600px before uploading.

Sign in with Google is deferred.

Never put the `service_role` key in the app or in this repository.
