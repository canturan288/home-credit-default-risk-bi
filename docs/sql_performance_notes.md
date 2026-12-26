# MySQL Performans ve `EXPLAIN` Optimizasyon Notları

Bu doküman, `hc_staging` (~3.51M satır) ve `hc_gold` (Star Schema) katmanlarında uygulanan indeksleme stratejisini, gerçek MySQL 8.0 `EXPLAIN` çıktılarını ve proje sırasında karşılaşılan gerçek bir performans darboğazının (~30x hızlanma) çözümünü özetler.

---

## 1. Yükleme ve İndeksleme Stratejisi (`hc_staging`)
* **Bulk Load Önce, İndeks Sonra:** 5 tablodaki toplam **3.507.938 satır**, `LOAD DATA LOCAL INFILE` ile boş alanlar `NULLIF(@c, '')` aracılığıyla gerçek SQL `NULL` değerlerine çevrilerek **100.3 saniyede** yüklendi; ardından tüm `PRIMARY KEY` ve composite indeksler (`sql/staging/02_create_indexes.sql`) **49.3 saniyede** toplu olarak oluşturuldu.
* **Composite İndeks Tasarımı:**
  * `installments_payments`: `idx_inst_curr (SK_ID_CURR)`, `idx_inst_prev_num (SK_ID_PREV, NUM_INSTALMENT_NUMBER)`, `idx_inst_curr_days (SK_ID_CURR, DAYS_INSTALMENT)`
  * `credit_card_balance`: `idx_cc_curr (SK_ID_CURR)`, `idx_cc_prev_month (SK_ID_PREV, MONTHS_BALANCE)`, `idx_cc_curr_month (SK_ID_CURR, MONTHS_BALANCE)`
  * `bureau` & `previous_application`: PK + `(SK_ID_CURR, durum_kolonu)` composite indeksleri.

---

## 2. Gerçek MySQL 8.0 `EXPLAIN` Planları

### A) Tek Müşteri Taksit Sorgusu (`installments_payments` — 2.26M satır)
```sql
EXPLAIN
SELECT SK_ID_PREV, NUM_INSTALMENT_NUMBER, DAYS_INSTALMENT, DAYS_ENTRY_PAYMENT
FROM hc_staging.installments_payments
WHERE SK_ID_CURR = 100041;
```
| table | type | possible_keys | key | key_len | ref | rows | filtered | Extra |
| :--- | :---: | :--- | :--- | :---: | :---: | ---: | ---: | :--- |
| `installments_payments` | **`ref`** | `idx_inst_curr, idx_inst_curr_days` | **`idx_inst_curr`** | 4 | `const` | **20** | 100.0 | `NULL` |

* **Yorum:** 2.260.544 satırlık tabloda full-table scan yerine `idx_inst_curr` üzerinden yalnızca **20 satır** okundu (**%99.999 tarama azaltımı**).

### B) Star Schema Birleştirme (`hc_gold.fact_applications` JOIN `hc_gold.dim_customer`)
```sql
EXPLAIN
SELECT c.employment_band, f.risk_segment, COUNT(*), ROUND(AVG(f.target) * 100, 2)
FROM hc_gold.fact_applications f
JOIN hc_gold.dim_customer c ON f.sk_id_curr = c.sk_id_curr
GROUP BY c.employment_band, f.risk_segment;
```
| table | type | possible_keys | key | key_len | ref | rows | filtered | Extra |
| :--- | :---: | :--- | :--- | :---: | :--- | ---: | ---: | :--- |
| `f` (`fact_applications`) | `ALL` | `PRIMARY` | `NULL` | `NULL` | `NULL` | 59,071 | 100.0 | `Using temporary` |
| `c` (`dim_customer`) | **`eq_ref`** | `PRIMARY` | **`PRIMARY`** | 4 | `hc_gold.f.sk_id_curr` | **1** | 100.0 | `NULL` |

* **Yorum:** Tüm 60K müşteri portföyü üzerinde gruplama yapılırken `dim_customer` tarafı **`eq_ref` (PRIMARY KEY — satır başına 1 eşleşme)** ile en düşük maliyetli birleştirme planıyla çalışıyor (`31.9 ms`).

### C) Tam Tablo Window Function (`credit_card_balance` — 626K satır `LAG()`)
```sql
EXPLAIN
SELECT SK_ID_PREV, MONTHS_BALANCE, SK_DPD,
       LAG(SK_DPD) OVER (PARTITION BY SK_ID_PREV ORDER BY MONTHS_BALANCE) AS prev_dpd
FROM hc_staging.credit_card_balance;
```
| table | type | key | rows | filtered | Extra |
| :--- | :---: | :---: | ---: | ---: | :--- |
| `credit_card_balance` | `ALL` | `NULL` | 621,099 | 100.0 | `Using filesort` |

* **DBA Yorumu:** `WHERE` filtresi olmadan tablonun %100’ü okunup indekste bulunmayan `SK_DPD` kolonu da çekildiğinde, MySQL maliyet tabanlı optimizer’ı 626K rastgele indeks okuma yerine sıralı tam tarama + `filesort` planını bilinçli olarak seçer. İleride yalnızca bu sorguyu hızlandırmak gerekirse `(SK_ID_PREV, MONTHS_BALANCE, SK_DPD)` **covering index** eklenerek `Using index` planına geçilebilir.

---

## 3. Gerçek Vaka Çalışması: `fact_applications` ETL’inde ~30x Hızlanma

`hc_gold.fact_applications` tablosu oluşturulurken 5 farklı alt tablo özeti (`installments_payments` DPD + Gaps & Islands, `credit_card_balance`, `bureau`, `previous_application`) `application_train` ile birleştirildi.

| Yaklaşım (`sql/gold/02_populate_gold_tables.sql`) | Çalışma Süresi | Durum |
| :--- | :---: | :--- |
| **Öncesi:** 5 indekssiz CTE’nin tek `INSERT INTO ... SELECT` içinde `LEFT JOIN` edilmesi | **>205 sn** *(kilitlendi)* | İndekssiz türetilmiş tablo / nested-loop darboğazı |
| **Sonrası:** 5 müşteri özetinin `CREATE TEMPORARY TABLE tmp_... (PRIMARY KEY (SK_ID_CURR))` ile materialize edilip birleştirilmesi | **6.9 sn** | **~30x hızlanma**, temiz `eq_ref` PK birleşimi |

* **Alınan Ders:** MySQL 8.0’da çoklu milyonluk tablolardan türetilen birden fazla CTE’yi tek sorguda zincirlemek yerine, ara özetleri `PRIMARY KEY`’li geçici tablolara almak hem yürütme süresini dramatik biçimde düşürür hem de ETL hata ayıklamasını kolaylaştırır.
