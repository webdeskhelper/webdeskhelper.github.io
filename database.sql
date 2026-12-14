-- =====================================================================
--  WEBDESK HELPER: isi database
--  Jalankan sekali di Supabase → SQL Editor → Run
-- =====================================================================

-- ---------- 1. LEMARI PIC ----------
create table if not exists public.pic (
  email      text primary key,
  nama       text not null,
  status     text not null default 'Siap' check (status in ('Siap','Sibuk','Libur')),
  last_seen  timestamptz            -- kapan terakhir buka website (untuk "online")
);

-- ---------- 2. LEMARI TIKET ----------
create table if not exists public.tickets (
  id            bigint generated always as identity primary key,  -- nomor tiket (tampil: TKT-001)
  created_at    timestamptz not null default now(),
  pelapor_email text not null,
  pelapor_nama  text,
  kategori      text not null check (kategori in ('UFIT','SFA','Sistem / aplikasi lain','Hardware & jaringan','Akses & akun')),
  deskripsi     text not null,
  prioritas     text check (prioritas in ('Tinggi','Sedang','Rendah')),
  status        text not null default 'Open' check (status in ('Open','In Progress','Waiting','Resolved','Closed')),
  pic_email     text references public.pic(email) on update cascade on delete set null,
  solusi        text not null default '',
  resolved_at   timestamptz,
  closed_at     timestamptz
);

-- ---------- 3. LEMARI KOMENTAR ----------
create table if not exists public.comments (
  id           bigint generated always as identity primary key,
  ticket_id    bigint not null references public.tickets(id) on delete cascade,
  author_email text,                 -- kosong = pesan dari sistem
  isi          text not null,
  is_system    boolean not null default false,
  created_at   timestamptz not null default now()
);

-- ---------- 4. ALAT BANTU ----------
-- Email orang yang sedang login
create or replace function public.my_email() returns text
language sql stable as $$ select lower(auth.jwt() ->> 'email') $$;

-- Apakah orang yang login ini PIC?
create or replace function public.is_pic() returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from pic where email = my_email())
$$;

-- Catat pesan sistem di kolom komentar
create or replace function public.catat(p_ticket bigint, p_isi text) returns void
language sql security definer set search_path = public as $$
  insert into comments (ticket_id, isi, is_system) values (p_ticket, p_isi, true)
$$;

-- ---------- 5. OTAK PENUGASAN OTOMATIS ----------
-- Siap → utamakan online (2 menit terakhir) → tiket aktif paling sedikit → urut nama
create or replace function public.pilih_pic() returns text
language sql stable security definer set search_path = public as $$
  select p.email from pic p
  where p.status = 'Siap'
  order by (coalesce(p.last_seen, 'epoch') > now() - interval '2 minutes') desc,
           (select count(*) from tickets t where t.pic_email = p.email and t.status in ('Open','In Progress','Waiting')),
           p.nama
  limit 1
$$;

-- Saat tiket baru dibuat: isi pelapor otomatis + pilih PIC
create or replace function public.tiket_baru() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  new.pelapor_email := my_email();
  new.pelapor_nama  := coalesce(auth.jwt() -> 'user_metadata' ->> 'full_name', my_email());
  new.status := 'Open'; new.prioritas := null; new.solusi := '';
  new.pic_email := pilih_pic();
  return new;
end $$;
drop trigger if exists t_tiket_baru on public.tickets;
create trigger t_tiket_baru before insert on public.tickets
  for each row execute function public.tiket_baru();

create or replace function public.tiket_baru_catat() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  perform catat(new.id, case when new.pic_email is null
    then 'Belum ada PIC yang Siap. Masuk antrean.'
    else 'Ditugaskan otomatis ke ' || (select nama from pic where email = new.pic_email) end);
  return null;
end $$;
drop trigger if exists t_tiket_baru_catat on public.tickets;
create trigger t_tiket_baru_catat after insert on public.tickets
  for each row execute function public.tiket_baru_catat();

-- Saat tiket diubah: catat jam beres/tutup + pesan sistem
create or replace function public.tiket_ubah() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status is distinct from old.status then
    new.resolved_at := case when new.status = 'Resolved' then now()
                            when new.status = 'Closed'   then coalesce(old.resolved_at, now())
                            else null end;
    new.closed_at   := case when new.status = 'Closed' then now() else null end;
  end if;
  return new;
end $$;
drop trigger if exists t_tiket_ubah on public.tickets;
create trigger t_tiket_ubah before update on public.tickets
  for each row execute function public.tiket_ubah();

create or replace function public.tiket_ubah_catat() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.pic_email is distinct from old.pic_email then
    perform catat(new.id, 'Tiket dipindahkan ke ' || coalesce((select nama from pic where email = new.pic_email), 'antrean'));
  end if;
  if new.status is distinct from old.status then
    perform catat(new.id, case new.status
      when 'Resolved' then 'PIC menandai sudah beres. Menunggu konfirmasi pelapor (otomatis ditutup setelah 5 hari).'
      when 'Closed'   then 'Tiket ditutup.'
      else 'Status diubah ke ' || new.status end);
  end if;
  return null;
end $$;
drop trigger if exists t_tiket_ubah_catat on public.tickets;
create trigger t_tiket_ubah_catat after update on public.tickets
  for each row execute function public.tiket_ubah_catat();

-- Saat ada PIC berubah jadi Siap: bagikan tiket yang antre
create or replace function public.bagikan_antrean() returns trigger
language plpgsql security definer set search_path = public as $$
declare t record; p text;
begin
  if new.status = 'Siap' and (tg_op = 'INSERT' or old.status is distinct from 'Siap') then
    for t in select id from tickets where pic_email is null and status in ('Open','In Progress','Waiting') order by created_at loop
      p := pilih_pic();
      exit when p is null;
      update tickets set pic_email = p where id = t.id;
    end loop;
  end if;
  return null;
end $$;
drop trigger if exists t_bagikan_antrean on public.pic;
create trigger t_bagikan_antrean after insert or update of status on public.pic
  for each row execute function public.bagikan_antrean();

-- ---------- 6. TOMBOL-TOMBOL KHUSUS ----------
-- Pelapor konfirmasi: beres = true → Closed, false → kembali ke PIC
create or replace function public.konfirmasi(p_ticket bigint, p_beres boolean, p_alasan text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from tickets where id = p_ticket and pelapor_email = my_email() and status = 'Resolved') then
    raise exception 'Tiket ini tidak bisa dikonfirmasi';
  end if;
  if p_beres then
    update tickets set status = 'Closed' where id = p_ticket;
  else
    if coalesce(trim(p_alasan), '') = '' then raise exception 'Tulis kendalanya'; end if;
    insert into comments (ticket_id, author_email, isi) values (p_ticket, my_email(), p_alasan);
    update tickets set status = 'In Progress' where id = p_ticket;
  end if;
end $$;

-- PIC "absen": dipanggil website tiap 1 menit supaya kelihatan online
create or replace function public.ping() returns void
language sql security definer set search_path = public as $$
  update pic set last_seen = now() where email = my_email()
$$;

-- Tutup otomatis tiket Resolved yang 5 hari tidak dikonfirmasi
create or replace function public.tutup_otomatis() returns void
language sql security definer set search_path = public as $$
  update tickets set status = 'Closed'
  where status = 'Resolved' and resolved_at < now() - interval '5 days'
$$;

-- ---------- 7. ATURAN KUNCI (siapa boleh apa) ----------
alter table public.pic      enable row level security;
alter table public.tickets  enable row level security;
alter table public.comments enable row level security;

drop policy if exists "pic dilihat semua"  on public.pic;
drop policy if exists "pic diatur pic"     on public.pic;
create policy "pic dilihat semua" on public.pic for select to authenticated using (true);
create policy "pic diatur pic"    on public.pic for all    to authenticated using (is_pic()) with check (is_pic());

drop policy if exists "tiket dilihat"  on public.tickets;
drop policy if exists "tiket dibuat"   on public.tickets;
drop policy if exists "tiket diubah"   on public.tickets;
drop policy if exists "tiket dihapus"  on public.tickets;
create policy "tiket dilihat" on public.tickets for select to authenticated using (is_pic() or pelapor_email = my_email());
create policy "tiket dibuat"  on public.tickets for insert to authenticated with check (true);  -- pelapor & PIC diisi otomatis
create policy "tiket diubah"  on public.tickets for update to authenticated using (is_pic()) with check (is_pic());
create policy "tiket dihapus" on public.tickets for delete to authenticated using (is_pic());

drop policy if exists "komentar dilihat" on public.comments;
drop policy if exists "komentar dibuat"  on public.comments;
create policy "komentar dilihat" on public.comments for select to authenticated
  using (exists (select 1 from tickets t where t.id = ticket_id and (is_pic() or t.pelapor_email = my_email())));
create policy "komentar dibuat" on public.comments for insert to authenticated
  with check (not is_system and author_email = my_email()
              and exists (select 1 from tickets t where t.id = ticket_id and (is_pic() or t.pelapor_email = my_email())));

-- Izin dasar untuk orang yang sudah login (aturan kunci di atas tetap menyaring isinya)
grant usage on schema public to authenticated;
grant select, insert, update, delete on public.pic, public.tickets, public.comments to authenticated;
grant usage, select on all sequences in schema public to authenticated;

grant execute on function public.konfirmasi(bigint, boolean, text), public.ping() to authenticated;
revoke execute on function public.tutup_otomatis(), public.catat(bigint, text) from public, anon, authenticated;

-- ---------- 8. LAYAR IKUT BERUBAH TANPA REFRESH ----------
do $$ begin
  alter publication supabase_realtime add table public.tickets, public.comments, public.pic;
exception when duplicate_object then null; end $$;

-- ---------- 9. JADWAL TUTUP OTOMATIS (tiap jam) ----------
create extension if not exists pg_cron;
select cron.schedule('tutup-otomatis', '0 * * * *', 'select public.tutup_otomatis()');

-- ---------- 10. PIC AWAL ----------
insert into public.pic (email, nama, status) values
  ('dondony48@gmail.com', 'Dony', 'Siap'),
  ('taptony438@gmail.com', 'Tony', 'Siap')
on conflict (email) do nothing;
