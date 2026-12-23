# Cara rilis ArchHub (dua paket)

Repo: `TsalsaCok/NadiHub`, cabang `main`.

## 1. File yang diunggah ke repo

| File di repo | Dari | Dibagikan ke |
|---|---|---|
| `Sederhana.lua` | `dist/ArchHub_Sederhana.lua` | semua orang |
| `Lengkap.lua` | `dist/ArchHub_Lengkap.lua` | hanya pembeli |
| `users.json` | `dist/users.json` | tidak dibagikan, tapi tetap terbaca publik (isinya cuma UserId) |

Nama `Lengkap.lua` gampang ditebak orang. Saat mau mulai jualan, ganti namanya jadi
acak, misalnya `l_d026976261.lua`, lalu kirim baris loadstring baru ke pembeli. Kalau
suatu saat bocor, ganti lagi dengan nama acak yang baru.

## 2. Baris loadstring

Paket Sederhana (boleh disebar bebas):

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/TsalsaCok/NadiHub/refs/heads/main/Sederhana.lua?t="..os.time()))()
```

Paket Lengkap (kirim japri ke pembeli saja):

```lua
loadstring(game:HttpGet("https://raw.githubusercontent.com/TsalsaCok/NadiHub/refs/heads/main/Lengkap.lua?t="..os.time()))()
```

`?t="..os.time()` dipakai supaya executor tidak memakai versi lama dari cache.

## 3. Menambah pelanggan

Edit `users.json` di GitHub, tambahkan UserId-nya:

```json
"1234567": { "nama": "NamaPembeli", "sampai": "" }
```

- `sampai` kosong = akses selamanya.
- `sampai` diisi `"2027-01-31"` = akses berhenti otomatis lewat tanggal itu (UTC).
- Mencabut akses: hapus barisnya, atau ganti isinya jadi `false`.

Perubahan tidak langsung terasa karena GitHub menyimpan cache beberapa menit.

## 4. Cara pembeli tahu UserId-nya

Suruh jalankan paket Sederhana, buka tab **Settings**, lihat kartu **Profil User**.
Di situ tertulis `@username · ID 1234567`. Angka itu yang dikirim ke kamu.

Alternatif tanpa masuk game: buka
`https://www.roblox.com/users/profile?username=NAMA_AKUN`, lalu lihat angka di URL
setelah halaman terbuka.

## 5. Kalau internet pembeli bermasalah

Pengecek menyimpan izin terakhir yang berhasil di file `ArchHub_gate.json` di folder
workspace executor, berlaku 7 hari. Jadi pembeli yang sah tetap bisa main walau GitHub
sedang tidak bisa diakses. Lewat 7 hari tanpa pengecekan berhasil, script berhenti.

## 6. Membangun ulang setelah mengubah script

Semua perubahan dikerjakan di `scripts/test2.lua`, lalu:

```bash
python3 build_paket.py
```

Keluarnya dua file baru di `dist/`. Jangan pernah mengedit file di `dist/` langsung.

## Batas yang perlu diingat

Pembeli yang sah tetap bisa mengunduh file Lengkap dan membuang pengecek UserId-nya.
Yang dicegah di sini adalah orang yang belum beli: mereka tidak punya URL-nya, dan kalau
URL-nya bocor pun, UserId mereka tidak ada di daftar. Untuk menutup celah itu sepenuhnya
perlu endpoint kecil (misalnya Cloudflare Workers gratis) yang baru mengirim kode setelah
UserId dicek.
