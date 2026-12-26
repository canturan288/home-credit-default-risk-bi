USE hc_staging;

SELECT
    'installments_payments' AS kaynak_tablo,
    'DAYS_INSTALMENT' AS kolon_adi,
    MIN(DAYS_INSTALMENT) AS min_ham_deger,
    MAX(DAYS_INSTALMENT) AS max_ham_deger,
    DATE_ADD('2025-12-31', INTERVAL CAST(MIN(DAYS_INSTALMENT) AS SIGNED) DAY) AS min_takvim_tarihi,
    DATE_ADD('2025-12-31', INTERVAL CAST(MAX(DAYS_INSTALMENT) AS SIGNED) DAY) AS max_takvim_tarihi
FROM installments_payments;

	SELECT
		'installments_payments' AS kaynak_tablo,
		'DAYS_INSTALMENT' AS kolon_adi,
		MIN(DAYS_INSTALMENT) AS min_ham_deger,
		MAX(DAYS_INSTALMENT) AS max_ham_deger,
		DATE_ADD('2025-12-31', INTERVAL CAST(MIN(DAYS_INSTALMENT) AS SIGNED) DAY) AS min_takvim_tarihi,
		DATE_ADD('2025-12-31', INTERVAL CAST(MAX(DAYS_INSTALMENT) AS SIGNED) DAY) AS max_takvim_tarihi
	FROM installments_payments

	UNION ALL

	SELECT
		'installments_payments',
		'DAYS_ENTRY_PAYMENT',
		MIN(DAYS_ENTRY_PAYMENT),
		MAX(DAYS_ENTRY_PAYMENT),
		DATE_ADD('2025-12-31', INTERVAL CAST(MIN(DAYS_ENTRY_PAYMENT) AS SIGNED) DAY),
		DATE_ADD('2025-12-31', INTERVAL CAST(MAX(DAYS_ENTRY_PAYMENT) AS SIGNED) DAY)
	FROM installments_payments

	UNION ALL

	SELECT
		'credit_card_balance',
		'MONTHS_BALANCE',
		MIN(MONTHS_BALANCE),
		MAX(MONTHS_BALANCE),
		DATE_ADD('2025-12-31', INTERVAL CAST(MIN(MONTHS_BALANCE) AS SIGNED) MONTH),
		DATE_ADD('2025-12-31', INTERVAL CAST(MAX(MONTHS_BALANCE) AS SIGNED) MONTH)
	FROM credit_card_balance

	UNION ALL

	SELECT
		'bureau',
		'DAYS_CREDIT',
		MIN(DAYS_CREDIT),
		MAX(DAYS_CREDIT),
		DATE_ADD('2025-12-31', INTERVAL CAST(MIN(DAYS_CREDIT) AS SIGNED) DAY),
		DATE_ADD('2025-12-31', INTERVAL CAST(MAX(DAYS_CREDIT) AS SIGNED) DAY)
	FROM bureau

	UNION ALL

	SELECT
		'previous_application',
		'DAYS_DECISION',
		MIN(DAYS_DECISION),
		MAX(DAYS_DECISION),
		DATE_ADD('2025-12-31', INTERVAL CAST(MIN(DAYS_DECISION) AS SIGNED) DAY),
		DATE_ADD('2025-12-31', INTERVAL CAST(MAX(DAYS_DECISION) AS SIGNED) DAY)
	FROM previous_application;
    /*
BULGULAR (Referans tarih: 2025-12-31):
- 4 kolonda (DAYS_INSTALMENT, MONTHS_BALANCE, DAYS_CREDIT, DAYS_DECISION) en eski tarih
  2017-12-31 (-2922 gun / -96 ay).
- installments_payments.DAYS_ENTRY_PAYMENT kolonu erken odemeler sebebiyle
  -3096 gune (2017-07-10) kadar geriye gidiyor.
- Hicbir kolonda pozitif/gelecek tarih anomalisi yok (max degerler -1 ve -2).

KARAR (hc_gold.dim_date icin):
- 2017-07-10 kayitlarinin bosta kalmamasi ve Power BI'da yillik kiyaslamalarin
  tam yil uzerinden calismasi icin dim_date araligi 2017-01-01 ile 2025-12-31
  olarak belirlenecek.
*/
