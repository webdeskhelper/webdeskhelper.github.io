# WebDesk Helper

Website kecil untuk mencatat error (tiket) dan siapa yang membereskannya.

## Ini apa? (versi gampang)

Bayangkan kotak keluhan di kantor:

- **Pelapor** = siapa saja yang **memasukkan surat keluhan** ke kotak. Masuknya pakai akun Google.
- **PIC** = 9 orang tim yang **membereskan** keluhan. Semuanya setara, tidak ada bos.
- **Sistem** = petugas yang membagi surat ke PIC yang lagi longgar.

## Alurnya

1. Pelapor masuk dengan Google, pilih **kategori**, lalu tulis **error-nya apa**.
2. Sistem langsung **memilih PIC** dengan urutan:
   1. PIC harus berstatus **Siap** (bukan Sibuk atau Libur)
   2. Utamakan yang **sedang online**
   3. Lalu yang **tiket aktifnya paling sedikit**
   4. Kalau tidak ada yang Siap → tiket **antre**, lalu dibagikan begitu ada PIC yang Siap
3. PIC mengerjakan: isi prioritas, status, dan solusi. Bisa tanya-jawab lewat **komentar**.
4. PIC menandai **Resolved** (sudah beres).
5. Pelapor **konfirmasi**:
   - **Sudah beres** → tiket **Closed**
   - **Masih ada kendala** → tiket kembali ke PIC yang sama (**In Progress**)

## Siapa bisa apa?

| | Pelapor | PIC |
|---|---|---|
| Bikin tiket (kategori + error) | ✅ | ❌ |
| Lihat tiket | Miliknya saja | Semua |
| Komentar | ✅ | ✅ |
| Ubah kategori, prioritas, status, solusi | ❌ | ✅ |
| Pindahkan tiket ke PIC lain | ❌ | ✅ |
| Konfirmasi sudah beres / masih kendala | ✅ | ❌ |
| Atur status diri (Siap / Sibuk / Libur) | ❌ | ✅ |
| Tambah / hapus PIC | ❌ | ✅ |
| Hapus tiket | ❌ | ✅ |
| Download CSV (Excel) | ❌ | ✅ |

## Status tiket

1. **Open**: baru masuk
2. **In Progress**: lagi dikerjakan
3. **Waiting**: nunggu pihak lain (vendor, tim IT, dll)
4. **Resolved**: PIC bilang beres, menunggu konfirmasi pelapor
5. **Closed**: pelapor sudah konfirmasi beres

## Sekarang sudah sampai mana?

- [x] **Tahap 1: Model.** Tampilan dan alur disepakati (`model-data-contoh.html`).
- [x] **Tahap 2: Database.** Supabase, server Singapore (`database.sql`).
- [x] **Tahap 3: Login Google asli** dan deteksi online sungguhan.
- [ ] **Tahap 4: Online.** Website dipasang di GitHub Pages → `https://webdeskhelper.github.io`

## Pengaturan yang dipakai (untuk diingat)

| Apa | Nilai |
|---|---|
| Alamat website | https://webdeskhelper.github.io |
| Supabase project | WebDesk Helper (`zanbvsndrexowhfkqquj`, Singapore) |
| Google Cloud project | `webdesk-helper` (OAuth, In production) |
| PIC awal | Dony, Tony |
| Tutup otomatis | Tiket Resolved yang 5 hari tidak dikonfirmasi |

**Rahasia yang TIDAK ada di folder ini (dan jangan pernah dimasukkan):** password database Supabase, Client Secret Google, secret key Supabase.

## Cara memakai (setelah online)

1. Buka **https://webdeskhelper.github.io**
2. Klik **Masuk dengan Google**.
   - Kalau email kamu ada di daftar PIC → tampilan **PIC**
   - Selain itu → tampilan **Pelapor**
3. Menambah PIC baru: masuk sebagai PIC → panel **Beban PIC** → isi nama & Gmail → **Tambah**.

## Isi folder

```
index.html              ← website asli (tersambung ke Supabase)
privacy.html            ← kebijakan privasi (diwajibkan Google)
database.sql            ← kode penataan database
model-data-contoh.html  ← model lama dengan data contoh
README.md               ← file penjelasan ini
```
