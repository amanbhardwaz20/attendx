import { PGlite } from '@electric-sql/pglite';
import { readFile, readdir } from 'node:fs/promises';

const db = new PGlite();
const migrations = new URL('../../supabase/migrations/', import.meta.url);
const tests = new URL('../../supabase/tests/', import.meta.url);

try {
  // Mimic the small surface PostgreSQL migrations use from Supabase Auth.
  // GoTrue, PostgREST, email, and Realtime require the full Supabase suite.
  await db.exec(`
    create role anon;
    create role authenticated;
    create role service_role bypassrls;
    create schema auth;
    create table auth.users(
      id uuid primary key, email text unique,
      raw_user_meta_data jsonb, raw_app_meta_data jsonb,
      email_confirmed_at timestamptz, banned_until timestamptz, updated_at timestamptz
    );
    create function auth.uid() returns uuid language sql stable as $$
      select nullif(current_setting('request.jwt.claim.sub', true), '')::uuid
    $$;
    create table auth.mfa_factors(
      id uuid primary key, user_id uuid references auth.users(id),
      friendly_name text, factor_type text, status text, secret text,
      created_at timestamptz default now(), updated_at timestamptz default now()
    );
    create function auth.jwt() returns jsonb language sql stable as $$
      select coalesce(nullif(current_setting('request.jwt.claims', true), '')::jsonb, '{}'::jsonb)
    $$;
    grant usage on schema auth to anon,authenticated;
    create publication supabase_realtime;
  `);
  for (const directory of [migrations, tests]) {
    for (const file of (await readdir(directory)).filter((name) => name.endsWith('.sql')).sort()) {
      try {
        const sql = (await readFile(new URL(file, directory), 'utf8')).replace(/^\\set .*\n/gm, '');
        await db.exec(sql);
        console.log(`${file} passed`);
      } catch (error) {
        console.error(file, error.message, error.where ?? '');
        process.exitCode = 1;
        break;
      }
    }
    if (process.exitCode) break;
  }
} finally {
  await db.close();
}
