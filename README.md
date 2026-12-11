# Human Bingo — 3×3 Blackout Edition

Mobile-first Human Bingo for small live events. Built with Next.js App Router, TypeScript, Tailwind, Supabase Postgres/Auth, and Vercel.

## Current implementation

- Eight shared prompts: four mandatory and four individually locked bonus prompts.
- Nine-square card with the FREE square fixed in the center.
- Independently shuffled prompt positions saved once per participant.
- Unique participant codes and one-time private recovery codes.
- Player rejoin tokens stored in HttpOnly, SameSite=Strict cookies.
- Server-side RPC validation for prompt locks, same-event nominee codes, self-nomination, duplicate prevention, and blackout.
- Four host-only mandatory-prompt leaderboards.
- Multiple blackout winners; a winner does not end the event.
- Host controls to start, pause, resume, and end an event.
- Manual public winner announcement with category award ties and blackout winners.
- RLS enabled and direct browser table access revoked for all hb_* tables.
- Host-only data returned by authenticated SECURITY DEFINER RPCs.
- 70-participant model simulation and Node test suite.

## Required setup

1. Create a Supabase project on the Free plan.
2. In Supabase Authentication, create the host user (email/password). Do not create player accounts.
3. In Supabase SQL Editor, apply every migration in supabase/migrations in filename order:
   - 0001_human_bingo.sql
   - 0002_harden_host_create_game.sql
   - 0003_blackout_3x3.sql
   - 0004_host_listing_and_join_hardening.sql
   - 0005_secure_rejoin_recovery.sql
   - 0006_persist_recovery_rate_limit.sql
   - 0007_host_winner_announcement.sql
   - 0008_announcement_category_awards.sql
   - 0009_idempotent_nomination_retries.sql
4. Configure the environment variables below in local .env.local and Vercel. The service-role key is not required by the player API and must never be exposed to the browser.
5. Deploy only after the migration and QA checks have passed.

## Environment variables

    NEXT_PUBLIC_SUPABASE_URL=https://YOUR_PROJECT.supabase.co
    NEXT_PUBLIC_SUPABASE_ANON_KEY=YOUR_SUPABASE_ANON_OR_PUBLISHABLE_KEY
    NEXT_PUBLIC_APP_URL=http://localhost:3000

The legacy .env.example includes a service-role placeholder for future server-only administration. This implementation does not need it. Never set a service-role key with a NEXT_PUBLIC_ prefix.

## Local development

    npm install
    npm run dev

Open http://localhost:3000.

- Player join: /join
- Host sign-in: /host
- Player card: /play
- Host event dashboard: /host/game/[event-id]
- Public reveal screen: /present/[event-code]

## QA

    npm test
    npm run simulate
    npm run typecheck
    npm run build

The simulation uses 70 virtual participants. It does not represent 70 physical phones or a production Supabase concurrency test. GitHub Actions runs the automated suite on pushes and pull requests.

## Security model

- Player APIs accept no participant ID as authority; the HttpOnly cookie carries a high-entropy token whose SHA-256 hash is stored in Postgres.
- Recovery requires event code, participant code, and a one-time private recovery code. The recovery code is stored as a hash and recovery attempts are throttled.
- Player state returns only the current player's completed prompt IDs and event/card details.
- The six hb_* tables have RLS enabled and no client table grants. Player actions and reads use narrowly scoped database functions.
- Host dashboard and leaderboard RPCs verify auth.uid() against the event's host_id.
- Public announcement RPC returns no winner names until a host explicitly announces.
- Nominations are unique per player/prompt. A retry with the same nominated code is idempotent; a different target is rejected.
- Database transactions serialize submissions on the event row, preserving progress and blackout integrity under concurrent requests.

## Operational notes and known limitations

- Supabase Free currently includes 500 MB database storage, 50,000 monthly active users, 5 GB egress, and two active projects; inactive projects may pause after seven days. Free tier terms and quotas can change.
- Vercel Hobby is restricted to personal/non-commercial use. It is not an uptime guarantee and may change limits or availability.
- Supabase Free does not include automatic database backups. Export important event data after use.
- This app uses periodic refresh on the host dashboard and public reveal screen; it does not yet use Supabase Realtime subscriptions for every view.
- Offline nomination queuing is not implemented. An unconfirmed submission must be retried when connectivity returns; committed submissions survive refresh and repeated same-target retries.
- The migration and simulation have not been applied to a real Supabase project in this workspace. Complete database integration, browser E2E, and production verification before using it at a live event.
- Do not use the event as the sole record of a high-stakes contest without exporting and independently retaining results.

## Free-tier and deployment policy

No paid add-ons, paid analytics, or paid domain are required. Do not start a paid trial or upgrade automatically. Vercel Hobby may only be used while the actual use remains personal/non-commercial under Vercel's current terms. If eligibility changes, stop and request approval before moving to a paid plan or another host.
