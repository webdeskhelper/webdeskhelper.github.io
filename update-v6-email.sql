-- =====================================================================
--  WEBDESK HELPER — kolom pencatat email otomatis (Google Apps Script)
--  Jalankan di Supabase → SQL Editor → Run (setelah update-v5.sql). Tidak menghapus data.
-- =====================================================================
alter table public.pengaturan add column if not exists email_terakhir_pagi  date;
alter table public.pengaturan add column if not exists email_terakhir_bulan text;
alter table public.pengaturan add column if not exists email_tes_at         timestamptz;
