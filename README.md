# BMS Mitra Online

## Garis Ketat RHPP
- **Sumber RHPP hanya Logistik dan Marketing.**
- **Logistik menjadi sumber Chick-In dan seluruh sapronak real: pengiriman, retur, tambah sapronak, transfer/alih barang, serta nilai biayanya.**
- **Marketing menjadi sumber panen real: Chick-Out/ekor panen, berat, harga, nilai panen, serta tambah daging bila ada.**
- **Mortalitas/Deplesi RHPP dihitung dari data real Chick-In Logistik dibanding Chick-Out/Panen Marketing.**
- **Recording PPL tidak boleh masuk, mengubah, mengoreksi, atau menjadi pembanding RHPP.**
- **Recording PPL tetap boleh dipakai untuk monitoring produksi dan sebagai acuan kematian/culling pada modul Estimasi saja.**
- **Estimasi tidak boleh membaca atau menulis RHPP. Estimasi memakai Panen aktual Marketing + kematian/culling dari Recording untuk menghitung sisa ayam simulasi.**
- **Liga ABK berdiri sendiri dan tidak boleh menjadi sumber, koreksi, bonus, atau komponen RHPP.**
- Perubahan kode, SQL, view, RPC, laporan, atau rekonsiliasi yang membuat Recording PPL, Estimasi, atau Liga ABK memengaruhi RHPP dianggap melanggar aturan ini dan tidak boleh diterapkan tanpa instruksi eksplisit Administrator.

## Peta Sumber Data Performa — WAJIB DIIKUTI
Aturan rinci dan terkunci: [LOCKED_BUSINESS_RULES.md](./LOCKED_BUSINESS_RULES.md), LOCK-011 s.d. LOCK-017.

| Menu | Sumber perhitungan yang wajib dipakai |
|---|---|
| Recording | Recording kandang dan sampel penimbangan terkait |
| Dashboard Performa Kandang Terbaru | Recording terakhir pada kandang/siklus aktif yang sama |
| Rekap Produksi PROSES | Akumulasi hasil ABK pada kandang/siklus yang dipilih |
| Liga ABK | Hasil masing-masing ABK secara individual |
| RHPP | Sumber operasional RHPP dan snapshot final sesuai aturan RHPP |
| Estimasi | Data proyeksi/simulasi, terpisah dari angka aktual |

**Larangan:** jangan menukar sumber antar-menu, jangan menggunakan IP Liga ABK untuk mengisi IP Recording/Dashboard, dan jangan menggunakan IP Recording untuk menggantikan IP Rekap Produksi. Jika sumber yang semestinya belum tersedia, tampilkan belum tersedia/`-`; jangan mengambil angka dari menu lain.

Perubahan aturan ini hanya boleh dilakukan dengan persetujuan eksplisit Owner dan wajib memperbarui dokumen aturan serta pengujian pengamannya.


## Modul Expedisi BRU (terpisah)
- Menu **Expedisi BRU** adalah modul baru yang berdiri sendiri; tidak memakai atau mengubah tabel `finance_expedition_*` milik Expedisi lama.
- Data operasional, master area/tarif, INV, rincian INV, dan pembayaran BRU memakai tabel `expedisi_bru_*` tersendiri.
- Dasar tarif INV hanya **area terakhir** yang dipilih pada perjalanan. Nama tujuan/kandang tidak menjadi dasar tarif dan tidak disimpan sebagai field tarif.
- Kode area PKS yang disiapkan: 138 Dukupuntang/Rajagaluh, 144 Cingambul, 150 Bantarujeg/Malausma/Lemahsugih, 161 Wado/Ciamis. Nominal Rupiah belum diisi otomatis; Admin harus memasukkan nilai resmi PKS sebelum pengiriman dapat dibuat.
- Nominal tarif disalin sebagai snapshot pada saat pengiriman dicatat; perubahan tarif master tidak mengubah transaksi lama.
- Tonase dicatat untuk validasi. Rumus final INV menunggu verifikasi standar muatan 8 ton dan aturan muatan kurang/lebih dari PKS; nominal tarif dibiarkan kosong agar tidak menerbitkan INV dengan asumsi yang belum terbukti.
- Hak akses: Admin mengelola area/tarif dan seluruh proses; Logistik input pengiriman; Keuangan membuat INV dan mencatat pembayaran; Owner hanya melihat.
- Migration: `supabase/migrations/20261209074100_expedisi_bru_module.sql`; test guard: `tests/expedisi-bru.test.cjs`.


## Catatan Perbaikan Expedisi — Lanjutan Audit 2026-12-11

Dokumen ini menjadi daftar kerja untuk sesi perbaikan Expedisi berikutnya. **Pengerjaan wajib satu menu per satu menu**, bukan merombak seluruh menu sekaligus. Selesaikan audit, perbaikan, dan pengujian satu menu sebelum berpindah ke menu berikutnya. Ikuti aturan bisnis yang telah disepakati dan dikunci; jangan mengubahnya diam-diam.

### Prinsip wajib
- Bounty dan BRU tetap memiliki sumber transaksi, tabel, perhitungan, dan alur masing-masing. Tampilan boleh konsisten, tetapi data dan proses tidak boleh tercampur.
- Pertahankan seluruh transaksi historis. Jangan menghapus, mengarang, atau mengubah atribusi sopir/kendaraan historis tanpa persetujuan Owner.
- Jangan membuat penerimaan, pajak, hak sopir, BOP, Kas Jalan, atau pembayaran tercatat dua kali.
- Aturan Nanang: kendaraan pribadi; tidak menerima Kas Jalan/BOP perusahaan; setiap SJ Nanang yang lunas menimbulkan pendapatan perusahaan Rp100.000/SJ; hak bersih Nanang dihitung proporsional dari kas bersih setelah pajak dikurangi Rp100.000 per SJ Nanang.
- Aturan Arip Indirwan: menggunakan kendaraan perusahaan; tidak ada potongan perusahaan Rp100.000/SJ. Sejak persetujuan Owner 20 Desember 2026, seluruh bagian kas bersih proporsional Arip setelah pajak menjadi hak perusahaan; hak sopir Arip Rp0 untuk Bounty dan BRU, semua INV lama maupun baru. BOP tetap beban perusahaan.
- Satu INV boleh berisi beberapa SJ dari beberapa sopir.
- Pelunasan Bounty mengikuti aturan yang disepakati: satu kali penerimaan aktual; pajak otomatis sebesar nilai invoice dikurangi kas aktual yang diterima; INV langsung lunas. Jangan menerapkan aturan Bounty ini ke BRU jika alur BRU yang berlaku berbeda.
- Hak sopir yang sudah menjadi kewajiban P&L diakui sesuai aturan akrual; arus kas keluar hanya dicatat ketika pembayaran hak sopir benar-benar dilakukan.

### Urutan kerja per menu
1. **Expedisi — Master Sopir & Kendaraan:** periksa kepemilikan kendaraan, penugasan sopir, tipe settlement, validasi pasangan sopir-kendaraan, dan hak akses.
2. **Expedisi — Trip / Surat Jalan:** periksa input, edit, validasi SJ, beberapa tujuan dalam satu SJ, relasi trip ke invoice, dan pencegahan duplikasi.
3. **Expedisi — Invoice:** periksa pembentukan INV dari SJ, satu INV berisi beberapa SJ/sopir, rincian tarif per area, total, status, dan larangan memasukkan SJ ganda.
4. **Expedisi — Penerimaan:** audit form, validasi, penyimpanan, pajak, status lunas, piutang, riwayat, koreksi, dan keterkaitan arus kas.
5. **Expedisi — Hak Sopir:** cocokkan pembagian per SJ/sopir, pajak proporsional, potongan Nanang Rp100.000/SJ, hak perusahaan, pembayaran aktual, serta penguncian transaksi setelah dibayar.
6. **Expedisi — Kas Jalan & BOP:** pastikan hanya sopir/kendaraan yang berhak menerima biaya perusahaan; cek sumber, bukti, relasi trip, dan pencegahan input ganda.
7. **Expedisi — Perawatan Kendaraan:** periksa kendaraan, tanggal, kategori, nilai, bukti, dan sumber biaya.
8. **Laporan Expedisi:** cocokkan Pendapatan, Penerimaan, Piutang, BOP, Perawatan, Hak Sopir, Buku Besar, dan Laba/Rugi dengan transaksi sumber.
9. **Ekspor & cetak:** uji PDF, Excel, filter tanggal, filter pelanggan/sopir/kendaraan/rute, total, dan kesesuaian dengan tampilan.
10. **Audit akhir:** jalankan uji lintas-menu dan rekonsiliasi angka; pastikan Bounty dan BRU tidak saling memengaruhi.

### Temuan tambahan — Rincian Hak Expedisi

Menu khusus **Rincian Hak** sudah tersedia. Bagian ini menjadi standar kelengkapan dan pengujian; laporan ringkasan Hak Sopir tidak menggantikan rincian per SJ.

Kebutuhan minimum Rincian Hak:
- Menampilkan rincian **satu baris untuk setiap SJ**; jangan menggabungkan beberapa SJ menjadi satu baris total sopir/INV. Sediakan subtotal per sopir dan per INV.
- Kolom setiap baris SJ: tanggal trip/SJ, nomor SJ, nomor INV, pelanggan, sopir, kendaraan, area/rute, nilai bruto SJ, pajak proporsional, bagian kas bersih, hak perusahaan, hak sopir, dan status.
- Hak Nanang dihitung per SJ: bagian kas bersih SJ dikurangi Rp100.000 untuk setiap SJ Nanang yang sudah dibayar. Hak perusahaan untuk SJ Nanang adalah Rp100.000/SJ. Hak sopir Arip Indirwan Rp0; seluruh bagian kas bersih proporsional setelah pajak menjadi hak perusahaan.
- Status setiap baris harus jelas, misalnya menunggu pembayaran pelanggan, menunggu pembayaran hak sopir, sudah dibayar, atau menjadi pendapatan perusahaan. Tampilkan tanggal pembayaran hak jika sudah dibayar.
- Sediakan filter **Semua Sopir / Nanang / Arip Indirwan / sopir lainnya**, serta filter periode, INV, nomor SJ, kendaraan, pelanggan, dan status. Filter sopir harus bekerja pada baris SJ, bukan hanya mengubah ringkasan.
- Untuk Nanang, tampilkan jumlah SJ Nanang, hak kas bersih proporsional, potongan perusahaan Rp100.000 × jumlah SJ Nanang, serta nilai akhir yang menjadi hak/dibayarkan kepada Nanang.
- Untuk Arip Indirwan, tampilkan kas bersih proporsional sebagai hak perusahaan setelah INV lunas; pembayaran hak sopir tidak berlaku.
- Jika satu INV memuat beberapa sopir, tampilkan pembagian masing-masing sopir secara terpisah dan pastikan total alokasi dapat direkonsiliasi dengan nilai invoice, pajak, dan kas aktual.
- Tampilkan status jelas: menunggu pembayaran pelanggan, sudah lunas pelanggan, hak belum dibayar, hak sudah dibayar, atau tidak berlaku untuk sopir tersebut. Tanggal dan metode pembayaran hak ditampilkan bila ada.
- Sediakan filter periode, INV, sopir, kendaraan, pelanggan, dan status; dukung cetak/PDF dan Excel dengan angka yang sama seperti layar.
- Jangan menghitung hak dari invoice yang belum dibayar. Jangan mencatat pembayaran hak sebagai arus kas keluar sebelum pembayaran benar-benar dilakukan.
- Sediakan drill-down dari ringkasan ke detail SJ dan dasar perhitungan, agar setiap nominal dapat ditelusuri. Jangan mengubah data historis atau mengarang sopir untuk SJ yang belum memiliki atribusi.

**Uji penerimaan:** jumlah hak per SJ harus sama dengan rekap per sopir dan per INV; total kas bersih teralokasi harus cocok dengan kas aktual setelah pajak; potongan Nanang harus tepat Rp100.000 per SJ Nanang yang dibayar; Arip tidak menerima hak sopir; seluruh bagian kas bersih menjadi hak perusahaan.

### Temuan awal — menu Penerimaan Expedisi
Temuan ini merupakan baseline pemeriksaan kode pada 2026-12-11. Perbaikan lanjutan yang sudah diterapkan dicatat pada bagian implementasi di bawah.

- Form penerimaan Bounty dan BRU berada pada bagian terpisah, sementara ringkasan/daftar invoice digabung. Alur perlu dibuat jelas agar pengguna tidak salah memilih sumber transaksi.
- Form Bounty belum menampilkan rincian invoice, kas diterima, pajak otomatis, total penyelesaian, dan sisa piutang sebagai simulasi yang mudah diperiksa sebelum simpan.
- Validasi nominal pada handler Bounty membandingkan input dengan total invoice, bukan secara eksplisit dengan sisa piutang saat ini. Perlu validasi ulang yang aman di sisi database agar tidak terjadi pelunasan melebihi sisa.
- Daftar pilihan invoice Bounty perlu diperiksa kembali terhadap status, pembayaran yang sudah ada, dan invoice yang masih memenuhi syarat; jangan hanya mengandalkan filter UI.
- Riwayat penerimaan saat ini menampilkan riwayat pembayaran Bounty; pembayaran BRU ditampilkan pada tabel terpisah. Pastikan pengguna dapat membedakan sumber transaksi dan memperoleh riwayat yang lengkap tanpa mencampur pencatatan.
- Edit/koreksi dan hapus transaksi harus tetap mengikuti penguncian pembayaran historis serta larangan mengubah pembayaran yang sudah terkait pembayaran hak sopir.
- Sebelum perbaikan, telusuri fungsi database/RPC, aturan pajak, status invoice, ringkasan piutang, dan cashflow. Jangan menyelesaikan masalah hanya dengan mengubah tampilan form.

### Standar selesai untuk setiap menu
- Alur pengguna dan sumber data sudah dipetakan.
- Aturan bisnis yang berlaku sudah dicocokkan dengan kode dan database.
- Form memiliki validasi input dan pesan kesalahan yang jelas.
- Simpan/edit/koreksi tidak menghasilkan transaksi ganda.
- Nilai pada daftar, ringkasan, laporan, dan arus kas saling cocok.
- Transaksi historis dan aturan menu lain tetap aman.
- Pengujian otomatis terkait lulus; hasil audit dan commit dicatat sebelum lanjut ke menu berikutnya.

**Status baseline 2026-12-11:** catatan kerja dibuat sebelum implementasi lanjutan. Lihat bagian implementasi terbaru di bawah untuk perubahan kode/database dan hasil verifikasi.


### Implementasi perbaikan lanjutan — Hak Sopir BRU dan Arus Kas
- BRU sekarang memiliki tabel payout hak sopir tersendiri; tidak memakai tabel payout Bounty.
- Payout BRU dihitung per INV dan sopir dari nilai bruto SJ, pajak proporsional, dan kas bersih proporsional.
- Nanang dikunci sebagai kendaraan pribadi: hak perusahaan Rp100.000 per SJ dan hak Nanang adalah kas bersih proporsional dikurangi potongan tersebut. BRU juga menolak Kas Jalan untuk SJ Nanang pada UI, RPC, dan trigger database.
- Arip Indirwan dikunci sebagai kendaraan perusahaan: tidak ada pembayaran hak sopir; seluruh kas bersih proporsional menjadi hak perusahaan (persetujuan Owner 20 Desember 2026 untuk semua INV).
- Pembayaran hak sopir BRU hanya dapat dicatat satu kali per INV/sopir, hanya setelah INV lunas, dengan tanggal pembayaran tidak boleh mendahului penerimaan INV.
- Penerimaan dan pembayaran hak BRU masuk ke laporan Expedisi; pembayaran hak Bounty dan BRU sama-sama ditambahkan ke Arus Kas sebagai kas keluar aktual.
- RPC Arus Kas baru: `finance_cashflow_entries_v7`. v6 sudah memuat payout Bounty, sehingga v7 hanya menambahkan payout BRU agar tidak menggandakan Bounty. RPC P&L Expedisi diperbarui agar akrual hak sopir BRU ikut mengurangi laba bersih.
- Migration: `supabase/migrations/20261216125103_expedition_bru_driver_payout_and_cashflow.sql`.
- Test: `tests/expedition-rights-report.test.cjs` menambahkan pemeriksaan alur payout BRU dan Arus Kas.
- **Status:** kode dan migrasi sudah diterapkan pada Supabase project **BMS Mitra Online**. Versi migrasi database: `20261216125103` (payout BRU + Arus Kas + P&L), `20261216125124` (pembatasan fungsi trigger-only), `20261216125352` (koreksi aman Penerimaan BRU), `20261216125703` (blokir Kas Jalan BRU untuk Nanang), dan `20261216125955` (hindari duplikasi payout Bounty pada Arus Kas v7). Tabel payout BRU memakai RLS dan hanya dapat dibaca oleh role Keuangan/Admin/Owner; fungsi payout memeriksa role dan mengunci pembayaran ganda.
- **Verifikasi:** `npm run check` dan Browser smoke test GitHub Actions berhasil; Publish BMS Mobile berhasil dengan cache PWA `2437-expedition-bru-finance-final`. RPC preview, P&L, dan Arus Kas berhasil diuji dengan konteks role Keuangan; transaksi payout BRU dan koreksi penerimaan diuji di dalam transaksi yang di-rollback, termasuk uji penolakan pembayaran ganda, penguncian koreksi setelah payout, dan kemunculan kas keluar. RPC serta trigger Kas Jalan BRU juga diuji menolak SJ Nanang tanpa menyimpan transaksi uji. Tidak ada payout uji yang disimpan ke data produksi.
- **Catatan yang masih perlu keputusan:** jenis potongan pajak pada INV belum pernah ditentukan secara eksplisit (PPh 23/jenis lain). Jangan mengubah klasifikasi pajak sebagai beban atau pajak dibayar di muka sebelum jenis pajaknya dikonfirmasi.

### Closing Expedisi — 30 April 2026 (persetujuan Owner)
- Seluruh INV Januari–April 2026 telah lunas; data tetap tersimpan tanpa penghapusan.
- Ringkasan dan Laba/Rugi Expedisi default mulai 1 Mei 2026; arsip dapat diperiksa dengan memilih rentang tanggal sebelum Mei. Bagian Expedisi pada Laba/Rugi Global, termasuk rincian perawatan, memakai periode aktif yang sama.
- Arus Kas, transaksi, saldo historis, dan usaha kandang tetap pada aturan sebelumnya; closing ini adalah pemisahan periode pelaporan, bukan penguncian transaksi.

- Laba/Rugi Global menampilkan laba bersih Expedisi setelah perawatan, sama dengan laporan Expedisi. Rincian perawatan Expedisi berada di bagian usaha Expedisi dan tidak dikurangkan kembali pada biaya global. Hasil akhir global tidak berubah.

### Penyamaan periode semua usaha — 27 April 2026 (persetujuan Owner)
- Menggantikan batas periode Expedisi di atas. Periode aktif Laba/Rugi Expedisi dan Global mulai 27 April 2026; data hingga 26 April 2026 tetap tersimpan.
- Laba/Rugi Global mencakup siklus kandang sejak 27 April, Expedisi, perawatan kandang dan Expedisi, serta BOP kantor dan umum berdasarkan tanggalnya. Perawatan Expedisi tidak diperhitungkan dua kali. Tidak mengubah transaksi, Arus Kas, atau rumus bisnis.

### Laba/Rugi Global — biaya aktual siklus selesai
- Semua siklus selesai sejak 27 April 2026 dihitung, termasuk MITRA tanpa RHPP Real. Biaya aktual tetap masuk; pendapatan MITRA hanya RHPP Real, bukan estimasi sistem. Siklus masih berjalan tetap di luar subtotal usaha kandang.
- Selama RHPP Real belum lengkap, hasil global diberi keterangan sementara, jumlah siklus belum diinput dan biaya aktualnya. Data dan rumus RPC, perawatan, Expedisi, dan Arus Kas tidak diubah.

### Laba/Rugi Global — kendaraan pribadi
- Pendapatan truk perusahaan dipisahkan dari omzet kendaraan pribadi, termasuk invoice pribadi belum lunas. Hak perusahaan Rp100.000/SJ lunas masuk pendapatan lain; tidak menghitung omzet, pajak dan hak sopir pribadi sebagai usaha truk perusahaan. Rincian invoice, hak sopir, Arus Kas, dan aturan BOP tetap.

- Penyajian global Expedisi diringkas menjadi satu tabel: pendapatan truk perusahaan, hak Rp100.000/SJ lunas, total pendapatan, pajak, BOP, hak sopir perusahaan (jika ada), detail perawatan, dan laba bersih gabungan. Total global tetap sama.

### Kas Jalan Expedisi — satu menu
- Daftar SJ Bounty dan BRU disatukan di menu Keuangan → Kas Jalan Expedisi; kendaraan pribadi tidak ditampilkan untuk input. Filter status, aksi per SJ, serta cetak/PDF/Excel tersedia.
- Bounty tetap input biaya OP aktual; BRU menggunakan uang muka dan pertanggungjawaban di rincian SJ dalam menu yang sama. Tidak ada input ulang biaya aktual, dan tidak ada perubahan RPC/database. Perawatan tetap pada menu Perawatan Expedisi.

### Bounty: beberapa MTS/RR dalam satu trip
- Satu perjalanan tetap satu trip; setiap tujuan memiliki MTS/SJ dan RR sendiri serta dapat memuat beberapa jenis pakan.
- Harga, Kas Jalan, dan hak perusahaan kendaraan pribadi Rp100.000 dihitung sekali per trip. Kendaraan perusahaan tidak dikenai potongan tetap tersebut.
- Migrasi `20261221051327_bounty_trip_destination_documents.sql` menambah kolom detail dokumen tanpa mengubah transaksi historis, kontrak RPC, atau rumus pembayaran.
