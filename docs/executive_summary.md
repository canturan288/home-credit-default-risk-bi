# Yönetici Özeti ve Kredi Politikası Önerileri

**Proje:** Home Credit Kredi Riski Analitiği (MySQL Star Schema + İstatistiksel Doğrulama + Power BI)  
**Kapsam:** 60.000 katmanlı müşteri örneklemi (`N = 60.000`, `4.844` temerrüt, **%8.07** müşteri temerrüt oranı, **35.96B** toplam kredi hacmi, **2.70B / %7.51** riske maruz kredi hacmi — *Exposure at Risk*)

---

## 1. Temel Risk Bulguları (SQL + İstatistiksel Doğrulama)

1. **Veri Kalitesi ve `DAYS_EMPLOYED` Anomalisi:**
   * `DAYS_EMPLOYED > 0` (`365243`) sistem kodu portföyün **%17.96’sını (10.778 müşteri)** oluşturuyor ve `name_income_type = Pensioner` (10.775 müşteri) ile **%99.97** örtüşüyor.
   * Bu grup en düşük ortalama gelire sahip olmasına rağmen **%5.16 temerrüt oranıyla** en güvenli 2. segmenttir (`10+ yıl`: %4.99). Veriden silinmeyip `employment_years = NULL` + ayrı kategori (`Emekli / Çalışmıyor`) olarak modellenmiştir.

2. **En Güçlü Risk Ayrıştırıcıları (WoE/IV, KS & Mann-Whitney U):**
   * **Kategorik (IV):** Tekil değişkenler arasında **`employment_band` (`IV = 0.1249`, Cramér’s V = `0.0948`)** liderdir; ardından `age_band` (`0.0840`) ve `prev_refusal_band` (`0.0705`) gelir. ML kullanmadan 5 SQL risk bayrağıyla kurulan **`risk_segment` (`IV = 0.1551`)**, tüm tekil değişkenleri geride bırakarak Low Risk (%4.83) ile High Risk (%12.30) arasında **2.55 kat** risk makası üretmiştir.
   * **Sürekli (KS & Rank-Biserial $r$):** En güçlü sürekli ayrıştırıcılar **`ext_source_3` (`KS = 0.2687`, $r = -0.3528$)**, **`ext_source_2` (`KS = 0.2245`, $r = -0.3073$)** ve kredi kartı olan 16.679 müşteride **`avg_cc_utilization` (`KS = 0.2112`, $r = +0.2588$)** olmuştur.
   * **Kritik Ters Köşe (`credit_to_income` vs. `bureau_debt_to_income`):** Mevcut başvurunun kredi/gelir oranı Mann-Whitney U testinde anlamsız çıkarken ($p = 0.413$, `KS = 0.0244`), diğer bankalardaki dış borç/gelir oranı (`bureau_debt_to_income`) anlamlı şekilde ayrışmaktadır (medyan `1.80x` vs. `1.07x`, `KS = 0.0953`).

3. **Davranışsal Erken Uyarı Sinyalleri (Kredi Kartı & Taksitler):**
   * **Kredi Kartı Limit Kullanımı:** `%0` bandında %5.46 olan temerrüt, `%85+` bandında **%18.71’e** (`WoE = -0.9636`, **3.4 kat artış**) çıkıyor. Portföyün sadece %2.51’ini oluşturan bu bant, kendisinden 3.4 kat kalabalık `%0` bandıyla aynı sayıda batık (282 vs. 281) üretiyor.
   * **Markov Roll-Rate Geçiş Matrisi (609.770 ardışık ay geçişi):** `1–30 DPD` bandında iyileşme oranı (*Cure Rate*) **%58.08** iken, **`31–60 DPD`** kırılma eşiğidir (iyileşme **%26.38**’e düşer, kötüleşme **%51.31**’e fırlar). `61–90 DPD`’nin **%78.07**’si `90+ DPD`’ye yuvarlanır ve `90+ DPD` **%97.66 kalıcılıkla** yutan durum (*absorbing state*) davranışı gösterir.
   * **Thin-File vs. Yeni Müşteri Ayrımı:** Dış kredi bürosunda kaydı olmayan *Thin-File / No-Hit* grubu **%9.88** ile aşırı borçlu (`6x+`, %9.76) grubu bile geçerek en riskli segment çıkarken; Home Credit’e ilk kez başvuran (`Geçmiş Başvuru Yok`) kitle **%6.49** ile en güvenli gruptur.

---

## 2. Somut Kredi Politikası ve Operasyon Önerileri

| Alan | Veriye Dayalı Aksiyon Önerisi | Beklenen İş Etkisi |
| :--- | :--- | :--- |
| **1. Kredi Onay Politikası (Matris 2)** | `ext_source_2` çeyrekleri × `prev_refusal_band` matrisinde **Otomatik Onay (`<6%`)**, **Manuel İnceleme (`6–12%`)** ve **Yüksek Risk / Ret (`12%+`)** kurallarını uygula (`n < 30` olan NULL skorları manuel incelemeye al). | Portföyün **%38.2’si %4.26 temerrütle otomatik onaylanır**; yalnızca **%24.8’i elenerek toplam batıkların %44.4’ü (2.150 batık)** önlenir. |
| **2. Erken Tahsilat (Roll-Rate)** | Tahsilat ve yapılandırma aramalarını 60+ gün yerine **`31–60 DPD` eşiğine** çek. | Kötüleşme oranının %4.3’ten %51.3’e sıçradığı eşik öncesinde müdahale ederek `90+ DPD` yutan durumuna düşüşü azaltır. |
| **3. Limit & Erken Uyarı** | Kredi kartı limit kullanımı **`%60` üzerine çıkan** (özellikle `%85+`) ve geçmiş ret oranı **`%25+`** olan müşterilere otomatik ek kredi/limit artışı kısıtı koy. | `%25+` ret grubu %17.3 payla batıkların %26.9’unu üretiyor; erken limit freni ile batık yoğunlaşması düşer. |
| **4. Thin-File Skorlama** | Dış büro kaydı olmayan (`No-Hit`, %14.33 pay, %9.88 temerrüt) başvurularda alternatif veri veya düşük başlangıç limiti politikası uygula. | Büro kaydı olup borçsuz olan (%5.82) ile geçmişi bilinmeyen (%9.88) arasındaki 4.06 puanlık risk farkı kontrol altına alınır. |
