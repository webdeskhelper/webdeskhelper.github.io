-- =====================================================================
--  WEBDESK HELPER — update ke versi 5
--  Status sistem, peringatan laporan mirip, pusat bantuan tanpa login,
--  catatan internal PIC, pengaturan email otomatis.
--  Jalankan SEKALI di Supabase → SQL Editor → Run (setelah update-v4.sql)
--  Tidak menghapus data.
-- =====================================================================

-- ---------- 1. STATUS SISTEM ----------
create table if not exists public.status_sistem (
  app        text primary key,
  status     text not null default 'Normal' check (status in ('Normal','Lambat','Gangguan')),
  catatan    text not null default '',
  updated_at timestamptz not null default now(),
  updated_by text
);
insert into public.status_sistem (app) values ('UFIT'), ('SFA'), ('Unifam.Today') on conflict (app) do nothing;

create or replace function public.status_ubah() returns trigger
language plpgsql security definer set search_path = public as $$
begin new.updated_at := now(); new.updated_by := my_email(); return new; end $$;
drop trigger if exists t_status_ubah on public.status_sistem;
create trigger t_status_ubah before update on public.status_sistem for each row execute function public.status_ubah();

-- ---------- 2. CATATAN INTERNAL PIC (pelapor tidak bisa melihat) ----------
create table if not exists public.catatan (
  id           bigint generated always as identity primary key,
  ticket_id    bigint not null references public.tickets(id) on delete cascade,
  akar         text not null default '',
  solusi       text not null check (length(trim(solusi)) > 0),
  author_email text not null default public.my_email(),
  created_at   timestamptz not null default now()
);
create index if not exists catatan_ticket on public.catatan(ticket_id);

-- ---------- 3. PENGATURAN EMAIL OTOMATIS ----------
alter table public.pengaturan add column if not exists email_penerima text[]  not null default '{}';
alter table public.pengaturan add column if not exists email_pagi     boolean not null default false;
alter table public.pengaturan add column if not exists email_bulanan  boolean not null default false;
alter table public.pengaturan add column if not exists email_aktif    boolean not null default false;  -- diisi true setelah Resend tersambung

-- ---------- 4. LAPORAN MIRIP (dipanggil saat pelapor mengetik) ----------
-- Hanya memberi ringkasan pendek tiket AKTIF 3 hari terakhir di kategori yang sama.
-- Nama & email pelapor lain tidak ikut dikirim.
create or replace function public.tiket_mirip(p_kategori text, p_teks text)
returns table (id bigint, ringkas text, kota text, status text, created_at timestamptz)
language sql stable security definer set search_path = public as $$
  with kata as (
    select distinct w from regexp_split_to_table(lower(coalesce(p_teks, '')), '[^a-z0-9.]+') w where length(w) > 3
  ), cocok as (
    select t.id, t.deskripsi, t.distributor_kode, t.status, t.created_at,
           (select count(*) from kata where lower(t.deskripsi) like '%' || kata.w || '%') as skor
    from tickets t
    where t.kategori = p_kategori and t.status in ('Queue','On Progress')
      and t.created_at > now() - interval '3 days'
      and t.pelapor_email <> coalesce(my_email(), '')
  )
  select c.id, left(c.deskripsi, 70) || case when length(c.deskripsi) > 70 then '…' else '' end,
         d.kota, c.status, c.created_at
  from cocok c left join distributor d on d.kode = c.distributor_kode
  where c.skor >= 2
  order by c.skor desc, c.created_at desc
  limit 3
$$;
grant execute on function public.tiket_mirip(text, text) to authenticated;

-- ---------- 5. ATURAN KUNCI ----------
alter table public.status_sistem enable row level security;
alter table public.catatan       enable row level security;
drop policy if exists "status dilihat semua" on public.status_sistem;
drop policy if exists "status diatur pic"    on public.status_sistem;
drop policy if exists "catatan dilihat staf" on public.catatan;
drop policy if exists "catatan dibuat pic"   on public.catatan;
drop policy if exists "catatan dihapus pic"  on public.catatan;
drop policy if exists "panduan dilihat publik" on public.panduan;
-- Status sistem & panduan boleh dibaca tanpa login (halaman login & pusat bantuan)
create policy "status dilihat semua" on public.status_sistem for select to anon, authenticated using (true);
create policy "status diatur pic"    on public.status_sistem for update to authenticated using (is_pic()) with check (is_pic());
create policy "panduan dilihat publik" on public.panduan for select to anon using (true);
create policy "catatan dilihat staf" on public.catatan for select to authenticated using (is_staf());
create policy "catatan dibuat pic"   on public.catatan for insert to authenticated with check (is_pic() and author_email = my_email());
create policy "catatan dihapus pic"  on public.catatan for delete to authenticated using (is_pic());
grant usage on schema public to anon;
grant select on public.status_sistem, public.panduan to anon;
grant select, update on public.status_sistem to authenticated;
grant select, insert, delete on public.catatan to authenticated;
grant usage, select on all sequences in schema public to authenticated;

do $$ begin
  alter publication supabase_realtime add table public.status_sistem, public.catatan;
exception when duplicate_object then null; end $$;
