# Audit Rekonsiliasi Keuangan Expedisi

## Aturan transaksi yang dikunci

- Satu INV dapat memuat beberapa SJ.
- Pelanggan membayar satu kali untuk total INV.
- Pajak potong dihitung 2% dari total bruto INV, dibulatkan ke rupiah penuh.
- Uang masuk perusahaan adalah total INV dikurangi pajak 2%.
- Alokasi pajak dan kas bersih per SJ hanya untuk menghitung hak internal; bukan transaksi penerimaan terpisah.
- Satu INV hanya boleh memiliki satu penerimaan penuh. Pembayaran bertahap ditolak.
- Koreksi penerimaan ditolak setelah hak sopir pada INV tersebut dibayarkan.

## Hak sopir

- Nanang: kendaraan pribadi, tidak menerima Kas Jalan/BOP perusahaan; hak = bagian kas bersih SJ dikurangi Rp100.000 untuk setiap SJ yang sudah dibayar.
- Sopir kendaraan perusahaan (termasuk Arip Indirwan): hak = bagian kas bersih SJ tanpa potongan Rp100.000.
- Hak dihitung per SJ, lalu dapat direkap per sopir atau per INV.

## Pemetaan ke laporan

- Penerimaan Expedisi: satu baris uang masuk bersih per INV; pajak disimpan sebagai potongan pajak, bukan uang kas masuk.
- Rincian Hak Sopir: rincian per SJ, dapat difilter per sopir dan periode/INV.
- Laba/Rugi Expedisi: pendapatan bruto dikurangi pajak, biaya operasional, perawatan, dan hak sopir terutang.
- Arus Kas: penerimaan bersih aktual dan pengeluaran aktual. Hak sopir masuk kas keluar saat dibayar.
- Kas Jalan BRU: kas keluar saat uang muka diberikan; pengembalian/tambahan dicatat saat penyelesaian. Realisasi biaya BRU tidak dicatat ulang sebagai kas keluar.

## Perbaikan yang diterapkan

- Validasi database Bounty dan BRU mewajibkan pajak tepat 2% dan nominal diterima tepat 98% (setelah pembulatan rupiah).
- Bounty sekarang memiliki penjagaan database satu penerimaan per INV, sama seperti aturan BRU.
- Form Penerimaan menampilkan pajak 2% dan nominal bersih yang diharapkan, lalu menolak nominal yang tidak sesuai.
- Fungsi trigger-only tidak dapat dipanggil sebagai RPC oleh authenticated/anon.
- Arus Kas aktif memakai `finance_cashflow_entries_v7`, yang sudah memasukkan payout Bounty dan BRU. Tidak dibuat jalur kas baru agar tidak terjadi pencatatan ganda.

## Hasil pemeriksaan data

- Data pembayaran Bounty non-historis yang sudah lunas: 2 INV; keduanya sesuai pajak 2% dan satu penerimaan per INV.
- Data pembayaran BRU non-historis yang sudah lunas: 1 INV; sesuai pajak 2% dan satu penerimaan.
- Pemeriksaan duplikasi: tidak ditemukan nama/kode sopir aktif ganda, SJ ganda, SJ tertaut ke lebih dari satu INV, payout ganda per sopir/INV, atau BOP otomatis ganda per trip.
- Contoh hitung: INV Rp2.397.000 → pajak Rp47.940 → kas masuk Rp2.349.060.

## Catatan validasi

Tes otomatis CI sedang dijalankan setelah pembaruan test yang sebelumnya masih mengharapkan rumus pajak lama. Status deploy harus diperiksa pada workflow terbaru sebelum dinyatakan selesai.
