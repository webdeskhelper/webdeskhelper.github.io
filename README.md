# WebDesk Helper

Website untuk melaporkan dan menangani error **UFIT, SFA, Unifam.Today, sistem, hardware, dan akun**.
Alamat: **https://webdeskhelper.github.io**

## Ini apa? (versi gampang)

Bayangkan kotak keluhan di kantor:

- **Pelapor** = Admin Distributor, Salesman, atau Supervisor yang **memasukkan keluhan**. Masuknya pakai akun Google.
- **PIC** = tim yang **membereskan** keluhan. Semuanya setara.
- **Manager** = atasan yang **hanya melihat** kinerja tim.
- **Sistem** = petugas otomatis yang membagi keluhan ke PIC yang lagi longgar.

## Alur tiket

| Status | Kapan |
|---|---|
| **Queue** | Tiket masuk, langsung ditugaskan ke PIC (Siap → online → tiket aktif paling sedikit) |
| **On Progress** | Otomatis saat PIC membalas pertama kali di **Percakapan** |
| **Resolved** | PIC klik **Selesai**, menunggu konfirmasi pelapor |
| **Closed** | Pelapor klik **Sudah beres** (+ rating bintang 1–5), atau otomatis setelah **5 hari** |

- Pelapor klik **Masih ada kendala** → kembali ke **On Progress**.
- Tiket **Closed** tidak bisa dibuka ulang. Masalah baru = tiket baru.
- **Prioritas** ditebak otomatis dari kata kunci di laporan. PIC bisa mengubahnya.

## Kategori per jabatan

| Jabatan | Kategori |
|---|---|
| Admin Distributor | UFIT · Hardware & jaringan · Akses & akun · Sistem / aplikasi lain |
| Salesman | SFA · Akses & akun · Hardware & jaringan |
| Supervisor | SFA · UFIT · Unifam.Today · Akses & akun |

## Menu

| Menu | PIC | Manager |
|---|---|---|
| Dashboard (angka, beban PIC, rating) | ✅ | ✅ |
| Tiket (kartu, ubah PIC & prioritas langsung) | ✅ | lihat saja |
| Panduan (FAQ, muncul sebagai saran saat pelapor mengetik) | ✅ | ❌ |
| Template balasan (`{nama}`, `{pic}` terisi otomatis) | ✅ | ❌ |
| Laporan bulanan (Excel & PDF) | ✅ | ✅ |
| Tim PIC (tambah/hapus PIC & manager) | ✅ | lihat saja |

Pelapor punya satu halaman: form lapor, daftar tiket miliknya, dan tombol **Panduan**.

## Isi folder

```
index.html     ← website (tersambung ke Supabase)
privacy.html   ← kebijakan privasi (diwajibkan Google)
database.sql   ← database versi 1 (dijalankan pertama kali)
update-v2.sql  ← update database ke versi 2 (dijalankan setelah versi 1)
update-v3.sql  ← lampiran file/foto/video di Percakapan (dijalankan setelah versi 2)
update-v4.sql  ← SLA, tampilan Papan, Pengumuman, PIC catat tiket WA/telepon, prioritas Kritis, Cancelled
update-v5.sql  ← status sistem, laporan mirip, pusat bantuan tanpa login, catatan internal PIC, pengaturan email
bantuan.html   ← pusat bantuan (bisa dibuka tanpa login)
sw.js, manifest.webmanifest, icon-*.png ← supaya bisa dipasang seperti aplikasi & notifikasi
README.md      ← file ini
```

Untuk membuat database dari nol: jalankan `database.sql`, lalu `update-v2.sql`, lalu `update-v3.sql`, lalu `update-v4.sql`, lalu `update-v5.sql`.

## Pengaturan yang dipakai

| Apa | Nilai |
|---|---|
| Supabase project | WebDesk Helper (`zanbvsndrexowhfkqquj`, Singapore) |
| Google Cloud project | `webdesk-helper` (OAuth, In production) |
| Distributor | 50 data **contoh**, ganti dengan daftar asli |
| Panduan | 5 panduan **contoh**, perlu dicek tim PIC |

**Rahasia yang TIDAK ada di folder ini (dan jangan pernah dimasukkan):** password database Supabase, Client Secret Google, secret key Supabase.
