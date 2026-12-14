-- =====================================================================
--  WEBDESK HELPER: update ke versi 2
--  Jalankan SEKALI di Supabase → SQL Editor → Run
--  (setelah database.sql versi 1 sudah pernah dijalankan)
-- =====================================================================

-- ---------- 1. LEMARI BARU ----------
create table if not exists public.manager (
  email text primary key,
  nama  text not null
);

create table if not exists public.distributor (
  kode text primary key,
  nama text not null,
  kota text not null
);

create table if not exists public.panduan (
  id         bigint generated always as identity primary key,
  judul      text not null,
  kategori   text not null,
  isi        text not null,
  updated_at timestamptz not null default now()
);

create table if not exists public.template (
  id    bigint generated always as identity primary key,
  judul text not null,
  isi   text not null
);

-- ---------- 2. UBAH LEMARI TIKET ----------
alter table public.tickets add column if not exists distributor_kode text references public.distributor(kode) on update cascade on delete set null;
alter table public.tickets add column if not exists jabatan text;
alter table public.tickets add column if not exists rating smallint check (rating between 1 and 5);
alter table public.tickets add column if not exists ulasan text;
alter table public.tickets drop column if exists solusi;

-- Status baru: Queue → On Progress → Resolved → Closed
alter table public.tickets drop constraint if exists tickets_status_check;
update public.tickets set status = 'Queue'       where status = 'Open';
update public.tickets set status = 'On Progress' where status in ('In Progress', 'Waiting');
alter table public.tickets alter column status set default 'Queue';
alter table public.tickets add constraint tickets_status_check check (status in ('Queue','On Progress','Resolved','Closed'));

-- Kategori baru: tambah Unifam.Today
alter table public.tickets drop constraint if exists tickets_kategori_check;
alter table public.tickets add constraint tickets_kategori_check
  check (kategori in ('UFIT','SFA','Unifam.Today','Sistem / aplikasi lain','Hardware & jaringan','Akses & akun'));
alter table public.tickets drop constraint if exists tickets_jabatan_check;
alter table public.tickets add constraint tickets_jabatan_check
  check (jabatan is null or jabatan in ('Admin Distributor','Salesman','Supervisor'));

-- Percakapan bisa melampirkan panduan
alter table public.comments add column if not exists panduan_id bigint references public.panduan(id) on delete set null;

-- ---------- 3. ALAT BANTU ----------
create or replace function public.is_manager() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from manager where email = my_email())
$$;
create or replace function public.is_staf() returns boolean
language sql stable security definer set search_path = public as $$
  select is_pic() or is_manager()
$$;

-- Kategori yang boleh dipilih tiap jabatan
create or replace function public.kategori_boleh(p_jabatan text, p_kategori text) returns boolean
language sql immutable as $$
  select case p_jabatan
    when 'Admin Distributor' then p_kategori in ('UFIT','Hardware & jaringan','Akses & akun','Sistem / aplikasi lain')
    when 'Salesman'          then p_kategori in ('SFA','Akses & akun','Hardware & jaringan')
    when 'Supervisor'        then p_kategori in ('SFA','UFIT','Unifam.Today','Akses & akun')
    else false end
$$;

-- Prioritas otomatis dari kata kunci
create or replace function public.tebak_prioritas(p text) returns text
language sql immutable as $$
  select case
    when lower(p) ~ '(semua user|semua cabang|tidak bisa transaksi|tidak bisa input|invoice|faktur|data hilang|harga salah|stok|closing|down|total)' then 'Tinggi'
    when lower(p) ~ '(printer|tampilan|tanya|cara|training|minta|request)' then 'Rendah'
    else 'Sedang' end
$$;

-- ---------- 4. OTAK PENUGASAN (status aktif baru) ----------
create or replace function public.pilih_pic() returns text
language sql stable security definer set search_path = public as $$
  select p.email from pic p
  where p.status = 'Siap'
  order by (coalesce(p.last_seen, 'epoch') > now() - interval '2 minutes') desc,
           (select count(*) from tickets t where t.pic_email = p.email and t.status in ('Queue','On Progress')),
           p.nama
  limit 1
$$;

create or replace function public.tiket_baru() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.distributor_kode is null or not exists (select 1 from distributor where kode = new.distributor_kode) then
    raise exception 'Pilih distributor dari daftar';
  end if;
  if not kategori_boleh(new.jabatan, new.kategori) then
    raise exception 'Kategori % tidak tersedia untuk jabatan %', new.kategori, coalesce(new.jabatan, '-');
  end if;
  new.pelapor_email := my_email();
  new.pelapor_nama  := coalesce(auth.jwt() -> 'user_metadata' ->> 'full_name', my_email());
  new.status := 'Queue'; new.rating := null; new.ulasan := null;
  new.prioritas := tebak_prioritas(new.deskripsi);
  new.pic_email := pilih_pic();
  return new;
end $$;

create or replace function public.tiket_ubah_catat() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.pic_email is distinct from old.pic_email then
    perform catat(new.id, 'Tiket dipindahkan ke ' || coalesce((select nama from pic where email = new.pic_email), 'antrean'));
  end if;
  if new.status is distinct from old.status then
    if new.status = 'On Progress' and old.status = 'Queue' then return null; end if;
    perform catat(new.id, case new.status
      when 'On Progress' then case when old.status = 'Resolved' then 'Pelapor menyampaikan masih ada kendala. Tiket kembali ke On Progress.'
                                   when old.status = 'Queue' then null   -- dicatat oleh balasan_pic
                                   else 'Status: On Progress.' end
      when 'Resolved' then coalesce((select nama from pic where email = my_email()), (select nama from pic where email = new.pic_email), 'PIC') || ' menandai selesai. Menunggu konfirmasi pelapor (otomatis ditutup setelah 5 hari).'
      when 'Closed'   then case when old.status = 'Resolved' and new.resolved_at < now() - interval '5 days' then 'Tiket ditutup otomatis karena 5 hari tidak dikonfirmasi.'
                                else 'Pelapor mengonfirmasi. Tiket ditutup.' end
      else 'Status diubah ke ' || new.status end);
  end if;
  return null;
end $$;

create or replace function public.bagikan_antrean() returns trigger
language plpgsql security definer set search_path = public as $$
declare t record; p text;
begin
  if new.status = 'Siap' and (tg_op = 'INSERT' or old.status is distinct from 'Siap') then
    for t in select id from tickets where pic_email is null and status in ('Queue','On Progress') order by created_at loop
      p := pilih_pic();
      exit when p is null;
      update tickets set pic_email = p where id = t.id;
    end loop;
  end if;
  return null;
end $$;

-- Balasan pertama PIC → otomatis On Progress
create or replace function public.balasan_pic() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not new.is_system and exists (select 1 from pic where email = new.author_email) then
    update tickets set status = 'On Progress' where id = new.ticket_id and status = 'Queue';
    if found then perform catat(new.ticket_id, (select nama from pic where email = new.author_email) || ' merespons. Status: On Progress.'); end if;
  end if;
  return null;
end $$;
drop trigger if exists t_balasan_pic on public.comments;
create trigger t_balasan_pic after insert on public.comments
  for each row execute function public.balasan_pic();

-- ---------- 5. KONFIRMASI PELAPOR + RATING ----------
drop function if exists public.konfirmasi(bigint, boolean, text);
create or replace function public.konfirmasi(p_ticket bigint, p_beres boolean, p_alasan text default null,
                                             p_rating smallint default null, p_ulasan text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from tickets where id = p_ticket and pelapor_email = my_email() and status = 'Resolved') then
    raise exception 'Tiket ini tidak bisa dikonfirmasi';
  end if;
  if p_beres then
    if p_rating is not null and p_rating not between 1 and 5 then raise exception 'Rating harus 1 sampai 5'; end if;
    update tickets set status = 'Closed', rating = p_rating, ulasan = nullif(trim(p_ulasan), '') where id = p_ticket;
  else
    if coalesce(trim(p_alasan), '') = '' then raise exception 'Tulis kendalanya'; end if;
    insert into comments (ticket_id, author_email, isi) values (p_ticket, my_email(), p_alasan);
    update tickets set status = 'On Progress' where id = p_ticket;
  end if;
end $$;

-- ---------- 6. ATURAN KUNCI ----------
alter table public.manager     enable row level security;
alter table public.distributor enable row level security;
alter table public.panduan     enable row level security;
alter table public.template    enable row level security;

drop policy if exists "manager dilihat"  on public.manager;
drop policy if exists "manager diatur"   on public.manager;
create policy "manager dilihat" on public.manager for select to authenticated using (true);
create policy "manager diatur"  on public.manager for all to authenticated using (is_pic()) with check (is_pic());

drop policy if exists "distributor dilihat" on public.distributor;
drop policy if exists "distributor diatur"  on public.distributor;
create policy "distributor dilihat" on public.distributor for select to authenticated using (true);
create policy "distributor diatur"  on public.distributor for all to authenticated using (is_pic()) with check (is_pic());

drop policy if exists "panduan dilihat" on public.panduan;
drop policy if exists "panduan diatur"  on public.panduan;
create policy "panduan dilihat" on public.panduan for select to authenticated using (true);
create policy "panduan diatur"  on public.panduan for all to authenticated using (is_pic()) with check (is_pic());

drop policy if exists "template dilihat" on public.template;
drop policy if exists "template diatur"  on public.template;
create policy "template dilihat" on public.template for select to authenticated using (is_staf());
create policy "template diatur"  on public.template for all to authenticated using (is_pic()) with check (is_pic());

-- Manager boleh melihat semua tiket & percakapan, tapi tidak mengubah
drop policy if exists "tiket dilihat" on public.tickets;
create policy "tiket dilihat" on public.tickets for select to authenticated using (is_staf() or pelapor_email = my_email());

drop policy if exists "komentar dilihat" on public.comments;
drop policy if exists "komentar dibuat"  on public.comments;
create policy "komentar dilihat" on public.comments for select to authenticated
  using (exists (select 1 from tickets t where t.id = ticket_id and (is_staf() or t.pelapor_email = my_email())));
create policy "komentar dibuat" on public.comments for insert to authenticated
  with check (not is_system and author_email = my_email()
              and exists (select 1 from tickets t where t.id = ticket_id and t.status <> 'Closed' and (is_pic() or t.pelapor_email = my_email())));

-- Izin dasar tabel baru
grant select, insert, update, delete on public.manager, public.distributor, public.panduan, public.template to authenticated;
grant usage, select on all sequences in schema public to authenticated;
grant execute on function public.konfirmasi(bigint, boolean, text, smallint, text) to authenticated;

-- ---------- 7. ISI AWAL ----------
-- 50 distributor CONTOH (nama karangan). Ganti dengan daftar asli nanti.
insert into public.distributor (kode, nama, kota)
select 'D' || lpad(i::text, 3, '0'),
       'PT ' || (array['Sinar','Cahaya','Mitra','Sumber','Karya','Mega','Bintang','Jaya','Prima','Tunas'])[((i-1) % 10) + 1]
       || ' ' || (array['Abadi','Makmur','Sejahtera','Mandiri','Sentosa','Utama','Lestari','Perkasa'])[(((i-1) * 3 + (i-1) / 10) % 8) + 1]
       || ' ' || (array['Distribusi','Niaga','Logistik','Pangan','Retail'])[((i-1) % 5) + 1],
       kota
from unnest(array['Jakarta','Bogor','Depok','Tangerang','Bekasi','Serang','Bandung','Cirebon','Tasikmalaya','Sukabumi',
                  'Semarang','Solo','Yogyakarta','Magelang','Purwokerto','Tegal','Surabaya','Malang','Kediri','Jember',
                  'Madiun','Banyuwangi','Denpasar','Mataram','Kupang','Medan','Pematangsiantar','Padang','Bukittinggi','Pekanbaru',
                  'Batam','Jambi','Palembang','Bengkulu','Bandar Lampung','Pangkalpinang','Pontianak','Palangka Raya','Banjarmasin','Balikpapan',
                  'Samarinda','Tarakan','Manado','Gorontalo','Palu','Makassar','Kendari','Ambon','Ternate','Jayapura']) with ordinality as k(kota, i)
on conflict (kode) do nothing;

insert into public.template (judul, isi)
select * from (values
  ('Salam pembuka',    'Halo {nama}, terima kasih sudah melapor. Saya {pic} akan bantu cek ya.'),
  ('Minta screenshot', 'Halo {nama}, boleh kirim screenshot error-nya beserta jam kejadiannya? Supaya bisa saya telusuri.'),
  ('Sedang eskalasi',  'Kendala ini sedang saya eskalasi ke tim IT pusat. Saya kabari lagi begitu ada perkembangan.'),
  ('Sudah diperbaiki', 'Halo {nama}, kendalanya sudah diperbaiki. Silakan dicoba lagi, lalu konfirmasi di tiket ini ya.')
) v where not exists (select 1 from public.template);

-- 5 panduan CONTOH (perlu dicek tim PIC)
insert into public.panduan (judul, kategori, isi)
select * from (values
  ('Cara reset password SFA', 'SFA', E'1. Buka aplikasi SFA, klik ''Lupa password''.\n2. Masukkan email yang terdaftar.\n3. Buka email, klik link reset, buat password baru.\n4. Login ulang dengan password baru.\n\nJika email tidak masuk dalam 10 menit, laporkan lewat WebDesk Helper.'),
  ('Cara export data kunjungan salesman', 'SFA', E'1. Masuk ke menu Laporan > Kunjungan.\n2. Pilih rentang tanggal dan salesman.\n3. Klik tombol Export, pilih format Excel.\n4. File akan terunduh otomatis.'),
  ('Printer invoice tidak terbaca di UFIT', 'Hardware & jaringan', E'1. Pastikan printer menyala dan kabel USB terpasang.\n2. Di komputer, buka Settings > Printers, pastikan printer jadi default.\n3. Di UFIT, buka Pengaturan > Printer, pilih ulang printer invoice.\n4. Coba cetak ulang. Jika masih gagal, kirim screenshot pengaturannya.'),
  ('Cara membuat akun salesman baru', 'Akses & akun', E'1. Admin distributor mengisi formulir pengajuan akun.\n2. Kirim lewat WebDesk Helper dengan kategori ''Akses & akun''.\n3. PIC akan membuat akun dan mengirim username lewat percakapan.\n4. Salesman login dan wajib mengganti password.'),
  ('Harga di invoice berbeda dengan master data', 'UFIT', E'1. Cek master item: menu Master > Item, pastikan harga terbaru sudah tersimpan.\n2. Cek tanggal berlaku harga.\n3. Batalkan invoice yang salah, lalu buat ulang.\n4. Jika master sudah benar tapi invoice tetap salah, laporkan ke PIC.')
) v(judul, kategori, isi) where not exists (select 1 from public.panduan);
update public.panduan set isi = isi || E'\n\n(Panduan contoh, perlu dicek tim PIC.)' where isi not like '%Panduan contoh%';

-- Layar ikut berubah tanpa refresh
do $$ begin
  alter publication supabase_realtime add table public.panduan, public.template, public.manager;
exception when duplicate_object then null; end $$;
