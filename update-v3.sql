-- =====================================================================
--  WEBDESK HELPER: update ke versi 3 (lampiran di Percakapan)
--  Jalankan SEKALI di Supabase → SQL Editor → Run
--  (setelah database.sql dan update-v2.sql)
-- =====================================================================

-- ---------- 1. LEMARI FILE (Supabase Storage) ----------
-- Privat: file hanya bisa dibuka lewat link sementara oleh orang yang berhak
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('lampiran', 'lampiran', false, 52428800, array[
  'image/*', 'video/*', 'application/pdf',
  'application/msword', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
  'application/vnd.ms-excel', 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
  'application/vnd.ms-powerpoint', 'application/vnd.openxmlformats-officedocument.presentationml.presentation',
  'text/csv', 'text/plain', 'application/zip', 'application/x-zip-compressed'])
on conflict (id) do update set public = false, file_size_limit = excluded.file_size_limit, allowed_mime_types = excluded.allowed_mime_types;

-- ---------- 2. PESAN BISA MEMBAWA LAMPIRAN ----------
-- Isinya daftar: [{"path": "...", "nama": "...", "tipe": "...", "ukuran": 123}]
alter table public.comments add column if not exists lampiran jsonb not null default '[]'::jsonb;

-- ---------- 3. ALAT BANTU ----------
-- Nomor tiket dari nama file: "<id tiket>/<nama file>"
create or replace function public.tiket_dari_path(p_name text) returns bigint
language sql immutable as $$
  select case when split_part(p_name, '/', 1) ~ '^[0-9]{1,18}$' then split_part(p_name, '/', 1)::bigint end
$$;

create or replace function public.boleh_lihat_tiket(p_ticket bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from tickets where id = p_ticket and (is_staf() or pelapor_email = my_email()))
$$;

create or replace function public.boleh_kirim_ke_tiket(p_ticket bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from tickets where id = p_ticket and status <> 'Closed' and (is_pic() or pelapor_email = my_email()))
$$;

-- ---------- 4. SATPAM LEMARI FILE ----------
drop policy if exists "lampiran dilihat"   on storage.objects;
drop policy if exists "lampiran diunggah"  on storage.objects;
create policy "lampiran dilihat" on storage.objects for select to authenticated
  using (bucket_id = 'lampiran' and public.boleh_lihat_tiket(public.tiket_dari_path(name)));
create policy "lampiran diunggah" on storage.objects for insert to authenticated
  with check (bucket_id = 'lampiran' and public.boleh_kirim_ke_tiket(public.tiket_dari_path(name)));
-- Tidak ada aturan ubah/hapus: lampiran yang sudah terkirim tidak bisa diganti dari website.

grant execute on function public.tiket_dari_path(text), public.boleh_lihat_tiket(bigint), public.boleh_kirim_ke_tiket(bigint) to authenticated;
