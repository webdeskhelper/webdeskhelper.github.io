/* =====================================================================
   WEBDESK HELPER — email otomatis lewat Google Apps Script
   Dikirim dari Gmail pemilik script (dondony48@gmail.com), gratis.
   Penerima & on/off diatur dari website: menu Pengaturan → Email otomatis.

   CARA PASANG (sekali saja):
   1. script.google.com → New project → hapus isi, tempel file ini → Save.
   2. Project Settings (ikon gerigi) → Script Properties → Add property:
        Nama  : SUPABASE_SECRET_KEY
        Nilai : secret key dari Supabase (Settings → API Keys → Secret keys, diawali sb_secret_)
   3. Pilih fungsi "kirimTes" → Run → izinkan akses (Review permissions).
   4. Kalau email tes masuk, pilih fungsi "pasangJadwal" → Run. Selesai.
   ===================================================================== */

const SUPABASE_URL = "https://zanbvsndrexowhfkqquj.supabase.co";
const WEB = "https://webdeskhelper.github.io";
const TZ = "Asia/Jakarta";
const JAM = 3600000;

/* ---------- yang dijalankan jadwal ---------- */
function kirimPagi()    { kirim_("pagi"); }
function kirimBulanan() { if (Utilities.formatDate(new Date(), TZ, "d") === "1") kirim_("bulanan"); }   // pemicu harian, hanya jalan tanggal 1
function kirimTes()     { kirim_("tes"); }

/* Pasang jadwal: ringkasan pagi tiap hari ±07.30 (Minggu dilewati), cek laporan bulanan tiap pagi ±08.00 */
function pasangJadwal() {
  ScriptApp.getProjectTriggers().forEach(t => ScriptApp.deleteTrigger(t));
  ScriptApp.newTrigger("kirimPagi").timeBased().everyDays(1).atHour(7).nearMinute(30).inTimezone(TZ).create();
  ScriptApp.newTrigger("kirimBulanan").timeBased().everyDays(1).atHour(8).nearMinute(0).inTimezone(TZ).create();
  Logger.log("Jadwal terpasang: kirimPagi ±07.30, kirimBulanan ±08.00 (hanya tanggal 1).");
}

/* ---------- akses Supabase (pakai secret key, hanya tersimpan di Script Properties) ---------- */
function key_() {
  const k = PropertiesService.getScriptProperties().getProperty("SUPABASE_SECRET_KEY");
  if (!k) throw new Error("Isi dulu Script Property SUPABASE_SECRET_KEY (lihat langkah 2 di atas).");
  return k;
}
function ambil_(path) {
  const r = UrlFetchApp.fetch(SUPABASE_URL + "/rest/v1/" + path, { headers: { apikey: key_(), Authorization: "Bearer " + key_() }, muteHttpExceptions: true });
  if (r.getResponseCode() >= 300) throw new Error("Supabase " + r.getResponseCode() + ": " + r.getContentText());
  return JSON.parse(r.getContentText());
}
function ubahSetelan_(isi) {
  UrlFetchApp.fetch(SUPABASE_URL + "/rest/v1/pengaturan?id=eq.1", { method: "patch", contentType: "application/json", payload: JSON.stringify(isi),
    headers: { apikey: key_(), Authorization: "Bearer " + key_(), Prefer: "return=minimal" }, muteHttpExceptions: true });
}

/* ---------- alat bantu ---------- */
const tgl_ = d => Utilities.formatDate(d, TZ, "yyyy-MM-dd");
const ms_ = v => new Date(v).getTime();
const aman_ = x => String(x == null ? "" : x).replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const noT_ = id => "TKT-" + String(id).padStart(3, "0");
const lama_ = m => m < JAM ? Math.max(1, Math.round(m / 60000)) + " mnt" : m < 24 * JAM ? Math.round(m / JAM) + " jam" : (m / 24 / JAM).toFixed(1).replace(".", ",") + " hari";

/* Batas waktu SLA penyelesaian, dihitung dengan jam kerja & hari libur (sama seperti website) */
function batas_(t, SLA, set, libur) {
  const a = SLA[t.prioritas] || { selesai_jam: 45, jam_kerja: true };
  let sisa = a.selesai_jam * JAM, mulai = ms_(t.created_at);
  if (!a.jam_kerja) return mulai + sisa;
  const d = new Date(mulai);
  for (let i = 0; i < 800; i++) {
    const key = tgl_(d), hari = Number(Utilities.formatDate(d, TZ, "u"));   // 1 = Senin … 7 = Minggu
    if (set.hari_kerja.indexOf(hari) >= 0 && libur.indexOf(key) < 0) {
      const m = Math.max(new Date(key + "T" + String(set.jam_mulai).padStart(2, "0") + ":00:00+07:00").getTime(), mulai);
      const s = new Date(key + "T" + String(set.jam_selesai).padStart(2, "0") + ":00:00+07:00").getTime();
      if (s > m) { if (s - m >= sisa) return m + sisa; sisa -= s - m; }
    }
    d.setTime(new Date(key + "T00:00:00+07:00").getTime() + 24 * JAM);
  }
  return mulai + a.selesai_jam * JAM;
}

/* ---------- inti: susun & kirim ---------- */
function kirim_(jenis) {
  const set = ambil_("pengaturan?id=eq.1&select=*")[0];
  const now = new Date(), hariIni = tgl_(now), bulanIni = hariIni.slice(0, 7);
  if (jenis === "pagi" && (!set.email_pagi || set.email_terakhir_pagi === hariIni || Utilities.formatDate(now, TZ, "u") === "7")) return Logger.log("Lewati: nonaktif / sudah terkirim / hari Minggu");
  if (jenis === "bulanan" && (!set.email_bulanan || set.email_terakhir_bulan === bulanIni)) return Logger.log("Lewati: nonaktif / sudah terkirim bulan ini");
  const ke = jenis === "tes" ? [Session.getActiveUser().getEmail() || Session.getEffectiveUser().getEmail()] : (set.email_penerima || []);
  if (!ke.length || !ke[0]) return Logger.log("Belum ada penerima. Isi di website → Pengaturan → Email otomatis.");

  const tiket = ambil_("tickets?select=*"), PIC = ambil_("pic?select=email,nama"), libur = ambil_("libur?select=tanggal").map(x => x.tanggal);
  const SLA = {}; ambil_("sla?select=*").forEach(r => SLA[r.prioritas] = r);
  const status = ambil_("status_sistem?select=*");
  const nama = e => { const p = PIC.filter(x => x.email === e)[0]; return p ? p.nama : (e ? e.split("@")[0] : "Belum ada"); };
  const aktif = tiket.filter(t => t.status === "Queue" || t.status === "On Progress");
  const lewat = aktif.filter(t => now.getTime() > batas_(t, SLA, set, libur));
  const kotak = (l, v) => `<td style="padding:10px;background:#EEF3FF;border-radius:10px;text-align:center"><div style="font-size:22px;font-weight:800;color:#1E4FBF">${v}</div><div style="font-size:12px;color:#555">${l}</div></td>`;
  let judul, isi, lampiran = [];

  if (jenis === "bulanan") {
    const k = new Date(now.getFullYear(), now.getMonth() - 1, 15), bln = Utilities.formatDate(k, TZ, "yyyy-MM"), namaBln = Utilities.formatDate(k, TZ, "MMMM yyyy");
    const list = tiket.filter(t => tgl_(new Date(t.created_at)).indexOf(bln) === 0);
    const beres = list.filter(t => t.resolved_at && t.status !== "Cancelled"), tepat = beres.filter(t => ms_(t.resolved_at) <= batas_(t, SLA, set, libur));
    const rt = list.filter(t => t.rating), rating = rt.length ? (rt.reduce((a, t) => a + t.rating, 0) / rt.length).toFixed(1).replace(".", ",") : "–";
    const top = PIC.map(p => [p.nama, beres.filter(t => t.pic_email === p.email).length]).sort((a, b) => b[1] - a[1])[0];
    judul = "Laporan bulanan WebDesk Helper · " + namaBln;
    isi = `<h2 style="margin:0 0 4px">Laporan bulanan WebDesk Helper</h2><p style="color:#555;margin:0 0 16px">${namaBln}</p>
      <table width="100%" cellspacing="6"><tr>${kotak("tiket masuk", list.length)}${kotak("selesai", beres.length)}${kotak("sesuai SLA", beres.length ? Math.round(tepat.length / beres.length * 100) + "%" : "–")}${kotak("rating", rating === "–" ? "–" : "★ " + rating)}</tr></table>
      <p style="margin-top:16px">PIC paling banyak menyelesaikan: <b>${top && top[1] ? aman_(top[0]) + " (" + top[1] + " tiket)" : "–"}</b></p>
      <p>Daftar lengkap tiket ada di lampiran (CSV, bisa dibuka di Excel).</p>`;
    const sel = v => '"' + String(v == null ? "" : v).replace(/"/g, '""') + '"';
    const baris = [["No", "Tanggal", "Pelapor", "Jabatan", "Kategori", "Masalah", "Prioritas", "Status", "PIC", "Selesai", "Sesuai SLA", "Rating"]].concat(list.map(t => [noT_(t.id), tgl_(new Date(t.created_at)), t.pelapor_nama, t.jabatan, t.kategori, t.deskripsi, t.prioritas, t.status, nama(t.pic_email),
      t.resolved_at ? tgl_(new Date(t.resolved_at)) : "", t.resolved_at && t.status !== "Cancelled" ? (ms_(t.resolved_at) <= batas_(t, SLA, set, libur) ? "Ya" : "Tidak") : "", t.rating || ""]));
    lampiran = [Utilities.newBlob("\uFEFF" + baris.map(r => r.map(sel).join(";")).join("\r\n"), "text/csv", "webdesk-" + bln + ".csv")];
  } else {
    const kmr = new Date(now.getTime() - 24 * JAM), k = tgl_(kmr);
    const masuk = tiket.filter(t => tgl_(new Date(t.created_at)) === k).length, beres = tiket.filter(t => t.resolved_at && tgl_(new Date(t.resolved_at)) === k).length;
    judul = (jenis === "tes" ? "[TES] " : "") + "Ringkasan pagi WebDesk Helper · " + lewat.length + " lewat SLA";
    isi = (jenis === "tes" ? '<p style="background:#FFF4D6;padding:8px 12px;border-radius:8px">Ini email percobaan. Kalau kamu menerimanya, email otomatis sudah tersambung ✅</p>' : "") +
      `<h2 style="margin:0 0 4px">Ringkasan pagi WebDesk Helper</h2><p style="color:#555;margin:0 0 16px">Kemarin, ${Utilities.formatDate(kmr, TZ, "EEEE, d MMMM yyyy")}</p>
      <table width="100%" cellspacing="6"><tr>${kotak("masuk kemarin", masuk)}${kotak("selesai kemarin", beres)}${kotak("aktif sekarang", aktif.length)}${kotak("lewat SLA", lewat.length)}</tr></table>
      <h3 style="margin:18px 0 6px">Perlu dikejar hari ini</h3>${lewat.length ? "<ul>" + lewat.slice(0, 10).map(t => `<li><b>${noT_(t.id)}</b> · ${aman_(String(t.deskripsi).slice(0, 70))} · PIC ${aman_(nama(t.pic_email))} · lewat ${lama_(now.getTime() - batas_(t, SLA, set, libur))}</li>`).join("") + "</ul>" : "<p>Tidak ada tiket lewat SLA. 👏</p>"}
      <h3 style="margin:18px 0 6px">Status sistem</h3><p>${status.map(r => aman_(r.app) + ": <b>" + aman_(r.status) + "</b>").join(" · ") || "–"}</p>`;
  }
  const html = `<div style="font-family:Arial,sans-serif;padding:24px;line-height:1.5;color:#111">${isi}
    <p style="margin-top:22px"><a href="${WEB}" style="background:#1E4FBF;color:#fff;padding:10px 16px;border-radius:999px;text-decoration:none">Buka WebDesk Helper</a></p>
    <p style="color:#888;font-size:12px;margin-top:20px">Email otomatis dari WebDesk Helper. Atur penerima di menu Pengaturan.</p></div>`;

  MailApp.sendEmail({ to: ke.join(","), subject: judul, htmlBody: html, name: "WebDesk Helper", attachments: lampiran });

  const tandai = { email_aktif: true };
  if (jenis === "pagi") tandai.email_terakhir_pagi = hariIni;
  if (jenis === "bulanan") tandai.email_terakhir_bulan = bulanIni;
  if (jenis === "tes") tandai.email_tes_at = now.toISOString();
  ubahSetelan_(tandai);
  Logger.log("Terkirim (" + jenis + ") ke: " + ke.join(", ") + " · sisa kuota hari ini: " + MailApp.getRemainingDailyQuota());
}
