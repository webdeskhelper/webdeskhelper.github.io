-- =====================================================================
--  WEBDESK HELPER — update ke versi 4 (SLA, Papan, Pengumuman,
--  PIC catat tiket dari WA/telepon, prioritas Kritis, status Cancelled)
--  Jalankan SEKALI di Supabase → SQL Editor → Run
--  (setelah database.sql, update-v2.sql, dan update-v3.sql)
--  Tidak menghapus data. Hanya menambah kolom, tabel, dan aturan.
-- =====================================================================

-- ---------- 1. KOLOM BARU DI TIKET ----------
alter table public.tickets add column if not exists respon_at    timestamptz;          -- kapan PIC pertama kali membalas
alter table public.tickets add column if not exists sumber       text not null default 'Web';
alter table public.tickets add column if not exists dibuat_oleh  text;                 -- email PIC yang mencatat (dari WA/telepon)
alter table public.tickets add column if not exists alasan_batal text;

alter table public.tickets drop constraint if exists tickets_status_check;
alter table public.tickets add constraint tickets_status_check check (status in ('Queue','On Progress','Resolved','Closed','Cancelled'));
alter table public.tickets drop constraint if exists tickets_prioritas_check;
alter table public.tickets add constraint tickets_prioritas_check check (prioritas in ('Kritis','Tinggi','Sedang','Rendah'));
alter table public.tickets drop constraint if exists tickets_sumber_check;
alter table public.tickets add constraint tickets_sumber_check check (sumber in ('Web','WhatsApp','Telepon','Email','Langsung'));

-- Isi data lama: jam respon pertama = balasan PIC pertama di Percakapan
update public.tickets t set respon_at = x.w
from (select c.ticket_id, min(c.created_at) w from public.comments c
      where not c.is_system and c.author_email in (select email from public.pic) group by c.ticket_id) x
where x.ticket_id = t.id and t.respon_at is null;
update public.tickets set closed_at = coalesce(resolved_at, created_at) where status = 'Closed' and closed_at is null;

-- ---------- 2. TABEL PENGATURAN SLA ----------
create table if not exists public.sla (
  prioritas   text primary key check (prioritas in ('Kritis','Tinggi','Sedang','Rendah')),
  respon_jam  numeric not null check (respon_jam > 0),
  selesai_jam numeric not null check (selesai_jam > 0),
  jam_kerja   boolean not null default true          -- false = dihitung 24 jam
);
create table if not exists public.pengaturan (
  id          int primary key default 1 check (id = 1),
  jam_mulai   int not null default 8  check (jam_mulai between 0 and 23),
  jam_selesai int not null default 17 check (jam_selesai between 1 and 24),
  hari_kerja  int[] not null default '{1,2,3,4,5,6}'  -- 1 = Senin … 7 = Minggu
);
create table if not exists public.libur (
  tanggal date primary key,
  nama    text not null
);
create table if not exists public.pengumuman (
  id          bigint generated always as identity primary key,
  isi         text not null check (length(trim(isi)) > 0),
  jenis       text not null default 'Info' check (jenis in ('Info','Penting')),
  aktif       boolean not null default true,
  dibuat_oleh text default public.my_email(),
  created_at  timestamptz not null default now()
);

-- ---------- 3. PRIORITAS OTOMATIS (tambah Kritis) ----------
create or replace function public.tebak_prioritas(p text) returns text
language sql immutable as $$
  select case
    when lower(p) ~ '(semua user|semua cabang|tidak bisa transaksi|down|total)' then 'Kritis'
    when lower(p) ~ '(tidak bisa input|invoice|faktur|data hilang|harga salah|stok|closing)' then 'Tinggi'
    when lower(p) ~ '(printer|tampilan|tanya|cara|training|minta|request)' then 'Rendah'
    else 'Sedang' end
$$;

-- ---------- 4. TIKET BARU: dari pelapor (web) atau dicatat PIC ----------
create or replace function public.tiket_baru() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.distributor_kode is null or not exists (select 1 from distributor where kode = new.distributor_kode) then
    raise exception 'Pilih distributor dari daftar';
  end if;
  if not kategori_boleh(new.jabatan, new.kategori) then
    raise exception 'Kategori % tidak tersedia untuk jabatan %', new.kategori, coalesce(new.jabatan, '-');
  end if;
  new.rating := null; new.ulasan := null; new.resolved_at := null; new.closed_at := null; new.alasan_batal := null;
  if is_pic() and new.pelapor_email is not null and lower(new.pelapor_email) <> my_email() then
    -- PIC mencatat laporan dari WA / telepon atas nama pelapor
    if coalesce(trim(new.pelapor_nama), '') = '' then raise exception 'Isi nama pelapor'; end if;
    new.pelapor_email := lower(trim(new.pelapor_email));
    new.dibuat_oleh   := my_email();
    if new.sumber is null or new.sumber = 'Web' then new.sumber := 'WhatsApp'; end if;
    new.prioritas := coalesce(new.prioritas, tebak_prioritas(new.deskripsi));
    if new.pic_email is not null and not exists (select 1 from pic where email = new.pic_email) then new.pic_email := null; end if;
    new.pic_email := coalesce(new.pic_email, pilih_pic());
    if new.pic_email = my_email() then new.status := 'On Progress'; new.respon_at := now();
    else new.status := 'Queue'; new.respon_at := null; end if;
  else
    -- Pelapor melapor sendiri lewat website
    new.pelapor_email := my_email();
    new.pelapor_nama  := coalesce(auth.jwt() -> 'user_metadata' ->> 'full_name', my_email());
    new.status := 'Queue'; new.sumber := 'Web'; new.dibuat_oleh := null; new.respon_at := null;
    new.prioritas := tebak_prioritas(new.deskripsi);
    new.pic_email := pilih_pic();
  end if;
  return new;
end $$;

create or replace function public.tiket_baru_catat() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform catat(new.id, case
    when new.dibuat_oleh is not null then 'Dicatat oleh ' || coalesce((select nama from pic where email = new.dibuat_oleh), new.dibuat_oleh)
         || ' dari ' || new.sumber || '. PIC: ' || coalesce((select nama from pic where email = new.pic_email), 'antrean')
    when new.pic_email is null then 'Belum ada PIC yang Siap. Masuk antrean.'
    else 'Ditugaskan otomatis ke ' || (select nama from pic where email = new.pic_email) end);
  return null;
end $$;

-- ---------- 5. SAAT TIKET DIUBAH ----------
create or replace function public.tiket_ubah() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    if old.status in ('Closed','Cancelled') then raise exception 'Tiket yang sudah % tidak bisa diubah statusnya', old.status; end if;
    if new.status = 'Cancelled' and coalesce(trim(new.alasan_batal), '') = '' then raise exception 'Isi alasan pembatalan'; end if;
    new.resolved_at := case when new.status = 'Resolved' then now()
                            when new.status = 'Closed'   then coalesce(old.resolved_at, now())
                            else null end;
    new.closed_at   := case when new.status in ('Closed','Cancelled') then now() else null end;
  end if;
  return new;
end $$;

create or replace function public.tiket_ubah_catat() returns trigger
language plpgsql security definer set search_path = public as $$
declare siapa text := coalesce((select nama from pic where email = my_email()), (select nama from pic where email = new.pic_email), 'PIC');
begin
  if new.pic_email is distinct from old.pic_email then
    perform catat(new.id, 'Tiket dipindahkan ke ' || coalesce((select nama from pic where email = new.pic_email), 'antrean'));
  end if;
  if new.prioritas is distinct from old.prioritas then
    perform catat(new.id, 'Prioritas diubah dari ' || coalesce(old.prioritas, '-') || ' ke ' || new.prioritas);
  end if;
  if new.status is distinct from old.status then
    if new.status = 'On Progress' and old.status = 'Queue' then return null; end if;   -- dicatat oleh balasan_pic
    perform catat(new.id, case new.status
      when 'On Progress' then case when old.status = 'Resolved' and exists (select 1 from pic where email = my_email()) then siapa || ' membuka lagi tiket. Status: On Progress.'
                                   when old.status = 'Resolved' then 'Pelapor menyampaikan masih ada kendala. Tiket kembali ke On Progress.'
                                   else 'Status: On Progress.' end
      when 'Resolved'  then siapa || ' menandai selesai. Menunggu konfirmasi pelapor (otomatis ditutup setelah 5 hari).'
      when 'Cancelled' then siapa || ' membatalkan tiket: ' || new.alasan_batal
      when 'Closed'    then case when old.status = 'Resolved' and new.resolved_at < now() - interval '5 days' then 'Tiket ditutup otomatis karena 5 hari tidak dikonfirmasi.'
                                 else 'Pelapor mengonfirmasi. Tiket ditutup.' end
      else 'Status diubah ke ' || new.status end);
  end if;
  return null;
end $$;

-- Balasan PIC: catat jam respon pertama + Queue → On Progress
create or replace function public.balasan_pic() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not new.is_system and exists (select 1 from pic where email = new.author_email) then
    update tickets set respon_at = now() where id = new.ticket_id and respon_at is null;
    update tickets set status = 'On Progress' where id = new.ticket_id and status = 'Queue';
    if found then perform catat(new.ticket_id, (select nama from pic where email = new.author_email) || ' merespons. Status: On Progress.'); end if;
  end if;
  return null;
end $$;

-- Tiket Cancelled juga tertutup untuk pesan & lampiran baru
drop policy if exists "komentar dibuat" on public.comments;
create policy "komentar dibuat" on public.comments for insert to authenticated
  with check (not is_system and author_email = my_email()
              and exists (select 1 from tickets t where t.id = ticket_id and t.status not in ('Closed','Cancelled') and (is_pic() or t.pelapor_email = my_email())));
create or replace function public.boleh_kirim_ke_tiket(p_ticket bigint) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from tickets where id = p_ticket and status not in ('Closed','Cancelled') and (is_pic() or pelapor_email = my_email()))
$$;

-- ---------- 6. ATURAN KUNCI TABEL BARU ----------
alter table public.sla        enable row level security;
alter table public.pengaturan enable row level security;
alter table public.libur      enable row level security;
alter table public.pengumuman enable row level security;
drop policy if exists "sla dilihat" on public.sla;               drop policy if exists "sla diatur" on public.sla;
drop policy if exists "pengaturan dilihat" on public.pengaturan; drop policy if exists "pengaturan diatur" on public.pengaturan;
drop policy if exists "libur dilihat" on public.libur;           drop policy if exists "libur diatur" on public.libur;
drop policy if exists "pengumuman dilihat" on public.pengumuman; drop policy if exists "pengumuman diatur" on public.pengumuman;
create policy "sla dilihat"        on public.sla        for select to authenticated using (true);
create policy "sla diatur"         on public.sla        for all    to authenticated using (is_pic()) with check (is_pic());
create policy "pengaturan dilihat" on public.pengaturan for select to authenticated using (true);
create policy "pengaturan diatur"  on public.pengaturan for all    to authenticated using (is_pic()) with check (is_pic());
create policy "libur dilihat"      on public.libur      for select to authenticated using (true);
create policy "libur diatur"       on public.libur      for all    to authenticated using (is_pic()) with check (is_pic());
create policy "pengumuman dilihat" on public.pengumuman for select to authenticated using (true);
create policy "pengumuman diatur"  on public.pengumuman for all    to authenticated using (is_pic()) with check (is_pic());
grant select, insert, update, delete on public.sla, public.pengaturan, public.libur, public.pengumuman to authenticated;
grant usage, select on all sequences in schema public to authenticated;

-- Layar ikut berubah tanpa refresh
do $$ begin
  alter publication supabase_realtime add table public.sla, public.pengaturan, public.libur, public.pengumuman;
exception when duplicate_object then null; end $$;

-- ---------- 7. ISI AWAL (bisa diubah di menu Pengaturan) ----------
insert into public.sla (prioritas, respon_jam, selesai_jam, jam_kerja) values
  ('Kritis', 0.5, 4,  false),
  ('Tinggi', 2,   9,  true),
  ('Sedang', 4,   27, true),
  ('Rendah', 9,   45, true)
on conflict (prioritas) do nothing;
insert into public.pengaturan (id, jam_mulai, jam_selesai, hari_kerja) values (1, 8, 17, '{1,2,3,4,5,6}')
on conflict (id) do nothing;
insert into public.libur (tanggal, nama) values
  ('2026-12-25', 'Hari Raya Natal'),
  ('2027-01-01', 'Tahun Baru Masehi')
on conflict (tanggal) do nothing;
