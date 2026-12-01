/* =====================================================================
   Patreon – склад от данни (Data Warehouse)
   03. Аналитични заявки върху звездната схема
       Покриват аналитичните нужди от бизнес изискванията (раздел 5).
   ===================================================================== */

USE PatreonDW;
GO

-- 1. Приходи по месеци: брутни, комисиони на платформата, нетни за създателите, ARPU
SELECT d.[Year], d.[Month], d.YearMonth,
       SUM(f.GrossAmount)                                           AS GrossRevenue,
       SUM(f.FeeAmount)                                             AS PlatformFees,
       SUM(f.NetAmount)                                             AS CreatorPayouts,
       COUNT(DISTINCT f.PatronKey)                                  AS PayingPatrons,
       CAST(SUM(f.GrossAmount) / COUNT(DISTINCT f.PatronKey) AS DECIMAL(10,2)) AS ARPU
FROM dbo.FactPayments f
JOIN dbo.DimDate d ON d.DateKey = f.DateKey
WHERE f.IsSuccessful = 1
GROUP BY d.[Year], d.[Month], d.YearMonth
ORDER BY d.[Year], d.[Month];

-- 2. Нови и прекратени абонаменти по месеци и процент на отлив (churn rate)
;WITH Months AS
(
    SELECT DISTINCT YearMonth, MIN(FullDate) OVER (PARTITION BY YearMonth) AS MonthStart,
                    MAX(FullDate) OVER (PARTITION BY YearMonth) AS MonthEnd
    FROM dbo.DimDate
    WHERE FullDate BETWEEN '2025-01-01' AND '2026-11-30'
)
SELECT m.YearMonth,
       (SELECT COUNT(*) FROM dbo.FactSubscriptions f JOIN dbo.DimDate d ON d.DateKey = f.StartDateKey
         WHERE d.YearMonth = m.YearMonth)                                         AS NewSubscriptions,
       (SELECT COUNT(*) FROM dbo.FactSubscriptions f JOIN dbo.DimDate d ON d.DateKey = f.EndDateKey
         WHERE d.YearMonth = m.YearMonth)                                         AS EndedSubscriptions,
       (SELECT COUNT(*) FROM dbo.FactSubscriptions f
          JOIN dbo.DimDate ds ON ds.DateKey = f.StartDateKey
          LEFT JOIN dbo.DimDate de ON de.DateKey = f.EndDateKey
         WHERE ds.FullDate < m.MonthStart AND (de.FullDate IS NULL OR de.FullDate >= m.MonthStart)) AS ActiveAtMonthStart,
       CAST(100.0 * (SELECT COUNT(*) FROM dbo.FactSubscriptions f JOIN dbo.DimDate d ON d.DateKey = f.EndDateKey
                      WHERE d.YearMonth = m.YearMonth)
            / NULLIF((SELECT COUNT(*) FROM dbo.FactSubscriptions f
                        JOIN dbo.DimDate ds ON ds.DateKey = f.StartDateKey
                        LEFT JOIN dbo.DimDate de ON de.DateKey = f.EndDateKey
                       WHERE ds.FullDate < m.MonthStart AND (de.FullDate IS NULL OR de.FullDate >= m.MonthStart)), 0)
            AS DECIMAL(5,2))                                                      AS ChurnRatePercent
FROM Months m
ORDER BY m.YearMonth;

-- 3. Приходи по категория и континент
SELECT cat.Category, co.Continent,
       SUM(f.NetAmount) AS CreatorPayouts,
       SUM(f.FeeAmount) AS PlatformFees
FROM dbo.FactPayments f
JOIN dbo.DimCategory cat ON cat.CategoryKey = f.CategoryKey
JOIN dbo.DimCountry co   ON co.CountryKey = f.CountryKey
WHERE f.IsSuccessful = 1
GROUP BY cat.Category, co.Continent
ORDER BY cat.Category, CreatorPayouts DESC;

-- 4. Топ 10 създатели по нетен приход
SELECT TOP (10) cr.PageName, cat.Category,
       SUM(f.NetAmount)            AS NetRevenue,
       COUNT(DISTINCT f.PatronKey) AS Patrons
FROM dbo.FactPayments f
JOIN dbo.DimCreator cr   ON cr.CreatorKey = f.CreatorKey
JOIN dbo.DimCategory cat ON cat.CategoryKey = f.CategoryKey
WHERE f.IsSuccessful = 1
GROUP BY cr.PageName, cat.Category
ORDER BY NetRevenue DESC;

-- 5. Дял на неуспешните и възстановените плащания по метод на плащане
SELECT pm.PaymentMethod,
       COUNT(*)                                                                   AS AllPayments,
       SUM(CASE WHEN f.PaymentStatus = N'Failed'   THEN 1 ELSE 0 END)             AS Failed,
       SUM(CASE WHEN f.PaymentStatus = N'Refunded' THEN 1 ELSE 0 END)             AS Refunded,
       CAST(100.0 * SUM(CASE WHEN f.PaymentStatus = N'Failed' THEN 1 ELSE 0 END) / COUNT(*) AS DECIMAL(5,2)) AS FailedPercent
FROM dbo.FactPayments f
JOIN dbo.DimPaymentMethod pm ON pm.PaymentMethodKey = f.PaymentMethodKey
GROUP BY pm.PaymentMethod
ORDER BY AllPayments DESC;

-- 6. Средна продължителност на абонамент и разпределение по ценови диапазон
SELECT t.PriceBand,
       COUNT(*)                                   AS Subscriptions,
       SUM(CAST(f.IsActive AS INT))               AS Active,
       SUM(CAST(f.IsChurned AS INT))              AS Churned,
       CAST(AVG(1.0 * f.DurationMonths) AS DECIMAL(5,1)) AS AvgDurationMonths
FROM dbo.FactSubscriptions f
JOIN dbo.DimTier t ON t.TierKey = f.TierKey
GROUP BY t.PriceBand
ORDER BY MIN(t.MonthlyPrice);

-- 7. Ангажираност по тип публикация и видимост
SELECT pt.PostType, pt.Visibility,
       COUNT(*)                                     AS Posts,
       CAST(AVG(1.0 * f.LikesCount) AS DECIMAL(6,2))    AS AvgLikes,
       CAST(AVG(1.0 * f.CommentsCount) AS DECIMAL(6,2)) AS AvgComments
FROM dbo.FactEngagement f
JOIN dbo.DimPostType pt ON pt.PostTypeKey = f.PostTypeKey
GROUP BY pt.PostType, pt.Visibility
ORDER BY pt.PostType, pt.Visibility;

-- 8. Патрони по възрастова група и държава (активни абонаменти)
SELECT p.AgeGroup, co.Country, COUNT(DISTINCT f.PatronKey) AS ActivePatrons
FROM dbo.FactSubscriptions f
JOIN dbo.DimPatron p   ON p.PatronKey = f.PatronKey
JOIN dbo.DimCountry co ON co.CountryKey = f.CountryKey
WHERE f.IsActive = 1
GROUP BY p.AgeGroup, co.Country
ORDER BY p.AgeGroup, ActivePatrons DESC;
GO
