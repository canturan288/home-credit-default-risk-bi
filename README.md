# Home Credit — Kredi Riski Analitiği & İş Zekası (MySQL · SciPy · Power BI)

Makine öğrenmesi modellemesi kullanmadan; **ilişkisel veri ambarı mimarisi (Staging → Gold Star Schema)**, **ileri analitik SQL (CTE, Window Functions, Gaps & Islands, Markov Roll-Rate)**, **istatistiksel doğrulama (WoE/IV, Ki-Kare, Mann-Whitney U, KS Testi)** ve **3 sayfalık yönetici Power BI Risk Dashboard’u** ile uçtan uca geliştirilmiş kredi riski analitiği projesidir.

---

## 1. Proje Mimarisi ve Veri Kapsamı

* **Kaynak Veri:** Home Credit Default Risk (Kaggle) — 5 çekirdek ilişkisel tablo (`application_train`, `installments_payments`, `credit_card_balance`, `bureau`, `previous_application`).
* **Örnekleme & Referans Bütünlüğü:** `application_train` üzerinden `TARGET` (0/1) dağılımı korunarak **katmanlı (stratified) 60.000 müşteri (`SK_ID_CURR`)** seçilmiş (`%8.0729` ham vs. `%8.0733` örneklem), diğer 4 tablo yalnızca bu müşterilere filtrelenerek **3.507.938 satırda 0 orphan kayıt** doğrulanmıştır.
* **Referans Tarih:** Göreli negatif gün/ay sütunları sabit **`2025-12-31`** referans tarihine dönüştürülerek 9 tam takvim yıllık (`2017-01-01` – `2025-12-31`) `dim_date` tablosu oluşturulmuştur.

```mermaid
flowchart LR
    A["Kaggle Raw CSV<br/>(5 Tablo · 21.1M Satır)"] --> B["Python Stratified Sampling<br/>(60K Müşteri · 3.51M Satır · 0 Orphan)"]
    B --> C["MySQL: hc_staging<br/>(LOAD DATA LOCAL INFILE + Composite Indexes)"]
    C --> D["Analitik SQL Modül 1-4<br/>(9 Sorgu: DPD, Gaps & Islands, LAG Roll-Rate)"]
    D --> E["MySQL: hc_gold Star Schema<br/>(4 Dimension + 3 Core Fact · 0 Orphan)"]
    E --> F["SciPy İstatistiksel Doğrulama<br/>(WoE/IV, Ki-Kare, MWU, KS, 2D Matris)"]
    E --> G["Power BI Desktop<br/>(8 Star Schema İlişkisi · DAX · 3 Sayfa Dashboard)"]
```

---

## 2. Öne Çıkan Sayısal Bulgular

| Boyut | Temel Bulgu | İstatistik / İş Kanıtı |
| :--- | :--- | :--- |
| **Portföy Özeti** | 60.000 müşteri, 4.844 temerrüt, **35.96B** kredi hacmi | Müşteri Temerrüt: **%8.07** · Exposure at Risk: **%7.51 (2.70B)** |
| **Anomali Tespiti** | `DAYS_EMPLOYED > 0` (`365243`) sistem kodu | Portföyün **%17.96’sı (10.778 kişi)**, %99.97 Emekli; temerrüt **%5.16** |
| **En Güçlü Tekil IV** | `employment_band` (Çalışma Kıdemi) | **`IV = 0.1249`**, Cramér’s V = `0.0948` (`<1 yıl: %11.48` → `10+ yıl: %4.99`) |
| **Kompozit SQL Segmenti** | ML’siz 5 SQL risk bayrağı (`risk_segment`) | **`IV = 0.1551`** (`Low: %4.83` → `Medium: %7.26` → `High: %12.30`, **2.55x**) |
| **En Güçlü Sürekli KS** | `ext_source_3`, `ext_source_2`, `avg_cc_utilization` | `KS = 0.2687`, `0.2245`, **`0.2112`** (kartlılarda medyan kullanım %50.0 vs %23.5) |
| **Kredi Kartı Roll-Rate** | 609.770 ardışık ay geçişi (Markov Matrisi) | `31–60 DPD` kırılma eşiği (**%51.3 kötüleşme**); `90+ DPD` yutan durum (**%97.7**) |
| **Thin-File Riski** | Dış büro kaydı yok (`No-Hit`, 8.600 kişi) | **%9.88 temerrüt** ile `6x+ Aşırı Borçlu` (%9.76) grubunu geride bıraktı |
| **Kredi Politikası (Matris 2)** | `ext_source_2` Çeyrekleri × Geçmiş Ret Oranı | **%38.2 Otomatik Onay** (%4.26 temerrüt); **%24.8 Ret** ile **batıkların %44.4’ü** önleniyor |
| **SQL Optimizasyonu** | 5 indekssiz CTE → PK indeksli `TEMPORARY TABLE` | `fact_applications` ETL süresi **>205 sn → 6.9 sn (~30x hızlanma)** |

---

## 3. Power BI Dashboard Ekran Görüntüleri

### Sayfa 1 — Executive Risk Overview
*Portföy KPI’ları, çalışma kıdemi & yaş kırılımlarında oran-hacim analizi, kompozit risk segmenti ve gelir türü özeti.*
![Executive Risk Overview](docs/images/01_executive_risk_overview.png)

### Sayfa 2 — Repayment Behavior & Credit Card Roll-Rate
*Kredi kartı Markov Roll-Rate ısı haritası (iyileşme/kötüleşme renk kodlu), limit kullanım merdiveni, Gaps & Islands ardışık gecikme serileri ve 2018–2025 aylık gecikme trendi.*
![Repayment and Roll-Rate](docs/images/02_repayment_and_rollrate.png)

### Sayfa 3 — External Bureau, Refusal History & Credit Policy Matrix
*`ext_source_2 × prev_refusal_band` kredi politikası karar matrisi (Otomatik Onay / Manuel İnceleme / Ret), dış büro Thin-File riski, geçmiş ret eşiği ve Information Value (IV) sıralaması.*
![Bureau and Policy Matrix](docs/images/03_bureau_and_policy_matrix.png)

### Star Schema Veri Modeli (Power BI Model View — 4 Dimension + 3 Core Fact)
*Tüm ilişkiler tek yönlü (`Dim → Fact`), pasif ilişki ve filtre karmaşası olmadan kurulmuştur.*
![Star Schema Model View](docs/images/04_star_schema_model_view.png)

---

## 4. Klasör Yapısı

```text
home-credit-risk-bi/
├── README.md
├── PROJECT_PLAN.md
├── requirements.txt
├── .env.example
├── sql/
│   ├── staging/
│   │   ├── 01_create_staging_tables.sql        # hc_staging DDL (5 tablo)
│   │   └── 02_create_indexes.sql               # PK & composite indeksler
│   ├── analytics/
│   │   ├── 01_veri_kalitesi_anomali.sql        # NULL profili & DAYS_EMPLOYED anomalisi
│   │   ├── 02_segmentasyon_on_analiz.sql       # Yaş & çalışma kıdemi bantları
│   │   ├── 03_tarih_kapsam_kesfi.sql           # 2025-12-31 referans tarih kapsamı
│   │   ├── 04_taksit_dpd_analizi.sql           # 2.26M satır DPD kovaları
│   │   ├── 05_ardisik_gecikme_serisi.sql       # Window Functions (Gaps & Islands)
│   │   ├── 06_kredi_karti_kullanim.sql         # Limit kullanım oranı (Utilization)
│   │   ├── 07_kredi_karti_rollrate.sql         # LAG() Markov Roll-Rate geçiş matrisi
│   │   ├── 08_dis_buro_borcluluk.sql           # Dış büro DTI & Thin-File analizi
│   │   └── 09_gecmis_basvuru_ret_analizi.sql   # Geçmiş başvuru ret oranı kırılması
│   └── gold/
│       ├── 01_create_gold_schema.sql           # hc_gold Star Schema DDL (4 Dim + 3 Fact)
│       └── 02_populate_gold_tables.sql         # İndeksli Temp Table ETL + Roll-Rate Fact
├── scripts/
│   ├── sample_data.py                          # Katmanlı 60K örnekleme & 0 orphan kontrolü
│   ├── load_staging.py                         # LOAD DATA LOCAL INFILE MySQL aktarıcı
│   ├── build_and_export_gold.py                # hc_gold kurulumu, FK doğrulama & CSV export
│   ├── 01_woe_iv_chi2.py                       # WoE, IV, Ki-Kare & Cramér's V
│   ├── 02_continuous_tests_ks.py               # Mann-Whitney U (+ r_rb) & 2-Sample KS
│   └── 03_risk_matrix_2d.py                    # 2D Risk Matrisleri & Karar Bölgeleri
├── powerbi/
│   └── home_credit_risk_dashboard.pbix         # 3 sayfalık etkileşimli Risk BI raporu
└── docs/
    ├── executive_summary.md                    # Yönetici özeti ve kredi politikası önerileri
    ├── sql_performance_notes.md                # Gerçek MySQL EXPLAIN planları & 30x vaka notu
    ├── images/                                 # 4 dashboard & Star Schema ekran görüntüsü
    └── statistical_validation/                 # S1–S3 istatistiksel doğrulama CSV çıktıları
```

---

## 5. Projeyi Lokalde Yeniden Üretme (Reproducibility)

1. **Ortam Kurulumu:**
   ```powershell
   python -m venv .venv
   .\.venv\Scripts\Activate.ps1
   pip install -r requirements.txt
   ```
2. **Veri ve Konfigürasyon:**
   * Kaggle [Home Credit Default Risk](https://www.kaggle.com/competitions/home-credit-default-risk/data) sayfasından 5 çekirdek CSV’yi `data/raw/` altına indirin.
   * `.env.example` dosyasını `.env` olarak kopyalayıp yerel MySQL bilgilerinizi girin (MySQL’de `SET PERSIST local_infile = 1;` açık olmalıdır).
3. **Boru Hattını Çalıştırma:**
   ```powershell
   python scripts/sample_data.py              # 60K katmanlı örneklem -> data/sampled/
   python scripts/load_staging.py             # 3.51M satır -> MySQL hc_staging
   python scripts/build_and_export_gold.py    # MySQL hc_gold Star Schema -> data/gold/
   python scripts/01_woe_iv_chi2.py           # İstatistik S1: WoE/IV & Ki-Kare
   python scripts/02_continuous_tests_ks.py   # İstatistik S2: Mann-Whitney U & KS
   python scripts/03_risk_matrix_2d.py        # İstatistik S3: 2D Risk Matrisleri
   ```
4. **Power BI:** `powerbi/home_credit_risk_dashboard.pbix` dosyasını Power BI Desktop ile açın (dosya yolu gerekiyorsa *Data source settings* üzerinden kendi `data/gold/` klasörünüze yönlendirin).

---

## 6. Detaylı Dokümanlar
* [Yönetici Özeti ve Kredi Politikası Önerileri](docs/executive_summary.md)
* [MySQL Performans ve `EXPLAIN` Optimizasyon Notları](docs/sql_performance_notes.md)
* [Proje Planı ve Tamamlanma Takibi](PROJECT_PLAN.md)
