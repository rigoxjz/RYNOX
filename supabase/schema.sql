-- Apolo Music · respaldo en la nube (Supabase)
-- Pega TODO este archivo en Supabase → SQL Editor → Run.
--
-- Una sola tabla guarda, por usuario, tres "bloques" de datos:
--   profile   → nombre y foto de perfil
--   playlists → Favoritos + todas las playlists locales
--   history   → historial de reproducción
-- Cada usuario solo puede ver y modificar SUS filas (RLS).

create table if not exists public.cloud_data (
  user_id    uuid        not null default auth.uid()
                         references auth.users (id) on delete cascade,
  kind       text        not null check (kind in ('profile', 'playlists', 'history')),
  payload    jsonb       not null default '{}'::jsonb,
  updated_at timestamptz not null default now(),
  primary key (user_id, kind)
);

alter table public.cloud_data enable row level security;

drop policy if exists "cloud_data_select_own" on public.cloud_data;
drop policy if exists "cloud_data_insert_own" on public.cloud_data;
drop policy if exists "cloud_data_update_own" on public.cloud_data;
drop policy if exists "cloud_data_delete_own" on public.cloud_data;

create policy "cloud_data_select_own" on public.cloud_data
  for select to authenticated
  using ((select auth.uid()) = user_id);

create policy "cloud_data_insert_own" on public.cloud_data
  for insert to authenticated
  with check ((select auth.uid()) = user_id);

create policy "cloud_data_update_own" on public.cloud_data
  for update to authenticated
  using ((select auth.uid()) = user_id)
  with check ((select auth.uid()) = user_id);

create policy "cloud_data_delete_own" on public.cloud_data
  for delete to authenticated
  using ((select auth.uid()) = user_id);

-- La hora la pone el servidor (evita problemas con relojes de teléfonos).
create or replace function public.cloud_data_touch()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at := now();
  return new;
end;
$$;

drop trigger if exists cloud_data_touch on public.cloud_data;
create trigger cloud_data_touch
  before insert or update on public.cloud_data
  for each row execute function public.cloud_data_touch();

-- Sin sesión iniciada nadie puede tocar la tabla.
revoke all on public.cloud_data from anon;
grant select, insert, update, delete on public.cloud_data to authenticated;
