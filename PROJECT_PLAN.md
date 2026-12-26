# Home Credit Default Risk — SQL & Power BI Risk Analitiği Projesi

## 1. Proje Amacı ve Çalışma Kuralı
- **Odak:** Modelleme (ML) olmadan, uçtan uca **İlişkisel Veri Modelleme (Star Schema)**, **İleri Analitik SQL (MySQL)**, **İstatistiksel Doğrulama** ve **Power BI Yönetici/Risk Raporlaması**.
- **Çalışma Prensibi:** Altyapı, klasörleme ve Python örnekleme scriptleri otomasyonla desteklenir; **tüm analitik SQL sorguları iş sorusu bazlı olarak geliştirici tarafından yazılır**, ardından gözden geçirilip optimize edilir.
- **Referans Tarih:** Veri setindeki göreli negatif gün sayıları (`-365`, `-120` vb.) sabit referans tarih **`2025-12-31`** baz alınarak takvim tarihine çevrilir ve şeffafça dokümante edilir.

---

## 2. Veri Kapsamı ve Örnekleme Stratejisi
- **Kaynak:** Home Credit Default Risk (Kaggle)
- **Örnekleme:** `application_train` üzerinden `TARGET` (0/1) dağılımını koruyacak şekilde **katmanlı (stratified) 60.000 `SK_ID_CURR`** seçilir. Diğer 4 tablodan yalnızca bu 60.000 müşteriye ait kayıtlar alınarak **%100 referans bütünlüğü** korunur (~4M toplam satır).

### `hc_staging` (5 Çekirdek Tablo — Ağır Analitik SQL Katmanı)
| Tablo | Örneklem (~) | Kullanım Amacı |
| :--- | :---: | :--- |
| `application_train` | 60K | Ana müşteri profili, kredi/gelir oranları ve `TARGET` (temerrüt). |
| `installments_payments` | ~2.6M | Taksit bazlı vade vs. ödeme tarihi/tutarı; DPD kovaları, eksik ödeme, ardışık gecikme serileri (*Gaps & Islands*). |
| `credit_card_balance` | ~740K | Aylık bakiye, limit, DPD; limit kullanım trendi ve **Roll-Rate** geçiş matrisi. |
| `bureau` | ~330K | Dış kredi bürosu borçluluk, aktif kredi adedi, dış gecikme tutarları. |
| `previous_application` | ~325K | Geçmiş Home Credit başvuruları (Onay/Ret/İptal), ret oranı. |

*(Not: `bureau_balance` ve `POS_CASH_balance` kapsam dışı bırakılmıştır.)*

---

## 3. Gold Layer Star Schema (`hc_gold` → Power BI)
Power BI tarafında pasif ilişki ve filtre karmaşası yaşamamak için **3 Ana Fact** + **4 Ortak Dimension** tablosu kullanılır. `bureau` ve `previous_application` özet metrikleri doğrudan `fact_applications` içine zenginleştirilerek eklenir.

### Boyut Tabloları (Dimensions)
- **`dim_customer`** (`PK: sk_id_curr`): Cinsiyet, yaş bandı, gelir bandı, eğitim, aile durumu, çalışma yılı bandı, konut tipi, bölge risk skoru.
- **`dim_date`** (`PK: date_key` — `YYYYMMDD`): `2025-12-31` referanslı takvim (`full_date`, `year`, `quarter`, `month`, `year_month`, `month_name`).
- **`dim_credit_type`** (`PK: credit_type_id`): Standartlaştırılmış kredi türleri.
- **`dim_dpd_bucket`** (`PK: dpd_bucket_id`): `0: 0 DPD`, `1: 1-30 DPD`, `2: 31-60 DPD`, `3: 61-90 DPD`, `4: 90+ DPD` (+ `sort_order`).

### Olgu Tabloları (3 Ana Fact)
1. **`fact_applications`** (`PK: sk_id_curr`, `FK: sk_id_curr`, `credit_type_id`)
   - Mevcut başvuru tutarları, `target`, gelir/kredi oranları + **zenginleştirilmiş müşteri risk özeti** (`bureau` aktif borç/gecikme özetleri, `previous_application` ret oranı, `max_dpd`, `max_late_streak`, `avg_cc_utilization`, `risk_segment`).
2. **`fact_installments_monthly`** (`PK: sk_id_curr, due_month_key, dpd_bucket_id`, `FK: sk_id_curr`, `due_month_key → dim_date`, `dpd_bucket_id`)
   - Müşteri × vade ayı × DPD kovası bazında özetlenmiş taksit adedi, vadesi gelen/ödenen tutar ve gecikme metrikleri.
3. **`fact_cc_rollrate`** (`PK: sk_id_prev, month_date_key`, `FK: sk_id_curr`, `month_date_key → dim_date`, `curr_dpd_bucket_id → dim_dpd_bucket`)
   - Kart × ay bazında `utilization_rate`, `curr_dpd_bucket_id` ve `prev_dpd_bucket_id` (Roll-Rate geçiş matrisi için).

---

## 4. 4 Haftalık (28–30 Gün) Yol Haritası

### Hafta 1 (Gün 1–5): Altyapı, Örnekleme, MySQL Aktarımı ve Erken Bağlantı Testi
- [x] Klasör yapısı ve `PROJECT_PLAN.md` kurulumu.
- [x] Ortam kontrolü (Python paketleri, MySQL `local_infile`, Kaggle kural onayı & veri indirme).
- [x] Katmanlı 60K örnekleme scripti ve 5 tabloda referans bütünlüğü doğrulaması (3.51M satır, 0 orphan).
- [x] `hc_staging` DDL + hızlı aktarım (`LOAD DATA LOCAL INFILE`) + indeksler.
- [x] Power BI veri akışı kararı (Sıfır sürücü kurulumu ile `hc_gold` → `data/gold/` Star Schema export mimarisi).

### Hafta 2 & 3 Başlangıcı (Gün 6–17 — 12 Gün): İleri Analitik SQL Modülleri + `hc_gold`
*(Her modülde iş soruları verildi, SQL sorguları geliştirici tarafından yazılıp doğrulandı.)*
- [x] **Modül 1:** Veri kalitesi, anomali keşfi (`DAYS_EMPLOYED = 365243` vb.) ve `dim_date` / `dim_customer` hazırlığı (`01`–`03`).
- [x] **Modül 2 (`installments_payments`):** DPD kovaları, eksik ödeme analizi, *Gaps & Islands* (Window Functions) ile en uzun ardışık gecikme serisi (`04`–`05`).
- [x] **Modül 3 (`credit_card_balance`):** Limit kullanım oranı ve `LAG()` ile 609.770 geçişli Markov Roll-Rate matrisi (`06`–`07`).
- [x] **Modül 4 (`bureau` + `previous_application` → `hc_gold`):** Dış büro Thin-File & geçmiş ret analizi (`08`–`09`), 3 Fact + 4 Dim `hc_gold` kurulumu (0 orphan) ve `EXPLAIN` performans notları.

### Hafta 3 Sonu & Hafta 4 Başı (Gün 18–25): İstatistiksel Doğrulama + Power BI Dashboard
- [x] **İstatistiksel Analiz (`scipy`):** WoE & IV tablosu (`01_woe_iv_chi2.py`), Mann-Whitney U + Rank-Biserial $r$ & KS testleri (`02_continuous_tests_ks.py`), 2D Risk Segmentasyon Matrisleri (`03_risk_matrix_2d.py`).
- [x] **Power BI Veri Modeli & DAX:** `data/gold/` bağlantısı (4 Dim + 3 Fact, 8 tek yönlü ilişki), `_Measures` DAX ölçüleri.
- [x] **Çekirdek Dashboard (3 Sayfa — `powerbi/home_credit_risk_dashboard.pbix`):**
  1. *Executive Risk Overview*
  2. *Repayment & Roll-Rate*
  3. *Bureau & Risk Policy Matrix*
- [ ] *(Opsiyonel Bonus — Vakit Kalırsa):* 4. Sayfa *Customer 360 Drill-Through*.

### Hafta 4 Sonu (Gün 26–30): Cilalama, Dokümantasyon ve Portföy Yayını
- [x] Gerçek `EXPLAIN` performans notları (`docs/sql_performance_notes.md`).
- [x] Yönetici özeti & kredi politikası önerileri (`docs/executive_summary.md`).
- [x] GitHub `README.md` (Mermaid mimari diyagram, Star Schema & 3 dashboard ekran görüntüsü, istatistik bulguları).

---

## 5. Klasör Yapısı
```text
home-credit-risk-bi/
├── PROJECT_PLAN.md
├── .gitignore
├── data/
│   ├── raw/            # Kaggle ham CSV dosyaları (Git'e eklenmez)
│   └── sampled/        # 60K katmanlı örneklem CSV'leri (Git'e eklenmez)
├── sql/
│   ├── staging/        # hc_staging DDL, yükleme ve indeks scriptleri
│   ├── analytics/      # 4 modüllük analitik SQL sorguları
│   └── gold/           # hc_gold Star Schema DDL ve doldurma sorguları
├── scripts/            # Örnekleme, doğrulama ve istatistik (WoE/IV, testler) scriptleri
├── powerbi/            # .pbix dosyası ve tema/görsel kaynakları
└── docs/               # Şema diyagramları, EXPLAIN notları, yönetici özeti
```
