/* =====================================================================
   Patreon – склад от данни (Data Warehouse)
   02. ETL процедура: зареждане на PatreonDW от PatreonDB
       Пълно презареждане (full reload): измеренията и фактите се
       изчистват и се зареждат наново. Процедурата може да се пуска
       многократно – например след нови данни в PatreonDB.
   ===================================================================== */

USE PatreonDW;
GO

CREATE OR ALTER PROCEDURE dbo.usp_LoadDW
    @LoadDate DATE = NULL      -- дата, към която се изчисляват възраст и продължителност
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @LoadDate = ISNULL(@LoadDate, CAST(SYSDATETIME() AS DATE));

    BEGIN TRY
        BEGIN TRANSACTION;

        /* ---------------- 1. Изчистване ---------------- */
        TRUNCATE TABLE dbo.FactPayments;
        TRUNCATE TABLE dbo.FactSubscriptions;
        TRUNCATE TABLE dbo.FactEngagement;

        -- при повторно зареждане ключовете на измеренията отново започват от 1
        IF EXISTS (SELECT 1 FROM dbo.DimPatron)
        BEGIN
            DELETE FROM dbo.DimPatron;
            DBCC CHECKIDENT ('dbo.DimPatron', RESEED, 0) WITH NO_INFOMSGS;
        END
        IF EXISTS (SELECT 1 FROM dbo.DimCountry)
        BEGIN
            DELETE FROM dbo.DimCountry;
            DBCC CHECKIDENT ('dbo.DimCountry', RESEED, 0) WITH NO_INFOMSGS;
        END
        IF EXISTS (SELECT 1 FROM dbo.DimCreator)
        BEGIN
            DELETE FROM dbo.DimCreator;
            DBCC CHECKIDENT ('dbo.DimCreator', RESEED, 0) WITH NO_INFOMSGS;
        END
        IF EXISTS (SELECT 1 FROM dbo.DimCategory)
        BEGIN
            DELETE FROM dbo.DimCategory;
            DBCC CHECKIDENT ('dbo.DimCategory', RESEED, 0) WITH NO_INFOMSGS;
        END
        IF EXISTS (SELECT 1 FROM dbo.DimTier)
        BEGIN
            DELETE FROM dbo.DimTier;
            DBCC CHECKIDENT ('dbo.DimTier', RESEED, 0) WITH NO_INFOMSGS;
        END
        IF EXISTS (SELECT 1 FROM dbo.DimPaymentMethod)
        BEGIN
            DELETE FROM dbo.DimPaymentMethod;
            DBCC CHECKIDENT ('dbo.DimPaymentMethod', RESEED, 0) WITH NO_INFOMSGS;
        END
        IF EXISTS (SELECT 1 FROM dbo.DimPostType)
        BEGIN
            DELETE FROM dbo.DimPostType;
            DBCC CHECKIDENT ('dbo.DimPostType', RESEED, 0) WITH NO_INFOMSGS;
        END

        /* ---------------- 2. Измерения ---------------- */
        INSERT INTO dbo.DimCountry (CountryID, Country, Continent)
        SELECT CountryID, Name, Continent
        FROM PatreonDB.dbo.Countries;

        INSERT INTO dbo.DimCategory (CategoryID, Category)
        SELECT CategoryID, Name
        FROM PatreonDB.dbo.Categories;

        INSERT INTO dbo.DimPaymentMethod (PaymentMethodID, PaymentMethod)
        SELECT PaymentMethodID, Name
        FROM PatreonDB.dbo.PaymentMethods;

        INSERT INTO dbo.DimPatron (UserID, Username, AgeGroup, BirthYear, RegistrationDate, RegistrationYear,
                                   IsCreator, IsBlocked)
        SELECT u.UserID,
               u.Username,
               CASE WHEN a.Age < 18 THEN N'13-17'
                    WHEN a.Age < 25 THEN N'18-24'
                    WHEN a.Age < 35 THEN N'25-34'
                    WHEN a.Age < 45 THEN N'35-44'
                    WHEN a.Age < 55 THEN N'45-54'
                    ELSE N'55+' END,
               YEAR(u.BirthDate),
               CAST(u.RegisteredAt AS DATE),
               YEAR(u.RegisteredAt),
               CASE WHEN EXISTS (SELECT 1 FROM PatreonDB.dbo.Creators c WHERE c.UserID = u.UserID) THEN 1 ELSE 0 END,
               u.IsBlocked
        FROM PatreonDB.dbo.Users u
        CROSS APPLY (SELECT DATEDIFF(YEAR, u.BirthDate, @LoadDate)
                            - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, u.BirthDate, @LoadDate), u.BirthDate) > @LoadDate
                                   THEN 1 ELSE 0 END AS Age) a;

        INSERT INTO dbo.DimCreator (CreatorID, PageName, Slug, CreatorSince, TierCount)
        SELECT c.CreatorID, c.PageName, c.Slug, CAST(c.CreatedAt AS DATE),
               (SELECT COUNT(*) FROM PatreonDB.dbo.Tiers t WHERE t.CreatorID = c.CreatorID)
        FROM PatreonDB.dbo.Creators c;

        INSERT INTO dbo.DimTier (TierID, TierName, CreatorPage, MonthlyPrice, PriceBand, TierLevel, HasPatronLimit)
        SELECT t.TierID,
               t.Name,
               c.PageName,
               t.MonthlyPrice,
               CASE WHEN t.MonthlyPrice < 5  THEN N'Under 5 EUR'
                    WHEN t.MonthlyPrice < 10 THEN N'5-9.99 EUR'
                    WHEN t.MonthlyPrice < 25 THEN N'10-24.99 EUR'
                    ELSE N'25+ EUR' END,
               ROW_NUMBER() OVER (PARTITION BY t.CreatorID ORDER BY t.MonthlyPrice, t.TierID),
               CASE WHEN t.MaxPatrons IS NULL THEN 0 ELSE 1 END
        FROM PatreonDB.dbo.Tiers t
        JOIN PatreonDB.dbo.Creators c ON c.CreatorID = t.CreatorID;

        INSERT INTO dbo.DimPostType (PostType, Visibility)
        SELECT pt.PostType, v.Visibility
        FROM (VALUES (N'Text'), (N'Image'), (N'Video'), (N'Audio'), (N'Poll')) pt(PostType)
        CROSS JOIN (VALUES (N'Public'), (N'Patrons only')) v(Visibility);

        /* ---------------- 3. Факти ---------------- */

        -- 3.1 Плащания
        INSERT INTO dbo.FactPayments (PaymentID, DateKey, PatronKey, CountryKey, CreatorKey, CategoryKey, TierKey,
                                      PaymentMethodKey, SubscriptionID, PaymentStatus, IsSuccessful,
                                      GrossAmount, FeeAmount, NetAmount)
        SELECT p.PaymentID,
               CONVERT(INT, CONVERT(CHAR(8), p.PaymentDate, 112)),
               dp.PatronKey,
               dco.CountryKey,
               dcr.CreatorKey,
               dca.CategoryKey,
               dt.TierKey,
               dpm.PaymentMethodKey,
               p.SubscriptionID,
               p.Status,
               CASE WHEN p.Status = N'Succeeded' THEN 1 ELSE 0 END,
               p.Amount,
               p.FeeAmount,
               p.NetAmount
        FROM PatreonDB.dbo.Payments p
        JOIN PatreonDB.dbo.Subscriptions s ON s.SubscriptionID = p.SubscriptionID
        JOIN PatreonDB.dbo.Users u         ON u.UserID = s.UserID
        JOIN PatreonDB.dbo.Tiers t         ON t.TierID = s.TierID
        JOIN PatreonDB.dbo.Creators c      ON c.CreatorID = t.CreatorID
        JOIN dbo.DimPatron dp              ON dp.UserID = u.UserID
        JOIN dbo.DimCountry dco            ON dco.CountryID = u.CountryID
        JOIN dbo.DimCreator dcr            ON dcr.CreatorID = c.CreatorID
        JOIN dbo.DimCategory dca           ON dca.CategoryID = c.CategoryID
        JOIN dbo.DimTier dt                ON dt.TierID = t.TierID
        JOIN dbo.DimPaymentMethod dpm      ON dpm.PaymentMethodID = p.PaymentMethodID;

        -- 3.2 Абонаменти
        INSERT INTO dbo.FactSubscriptions (SubscriptionID, StartDateKey, EndDateKey, PatronKey, CountryKey, CreatorKey,
                                           CategoryKey, TierKey, [Status], IsActive, IsChurned, DurationMonths,
                                           MonthlyPrice, PaymentsCount, TotalPaid)
        SELECT s.SubscriptionID,
               CONVERT(INT, CONVERT(CHAR(8), s.StartDate, 112)),
               CASE WHEN s.EndDate IS NULL THEN NULL ELSE CONVERT(INT, CONVERT(CHAR(8), s.EndDate, 112)) END,
               dp.PatronKey,
               dco.CountryKey,
               dcr.CreatorKey,
               dca.CategoryKey,
               dt.TierKey,
               s.Status,
               CASE WHEN s.Status = N'Active' THEN 1 ELSE 0 END,
               CASE WHEN s.Status IN (N'Cancelled', N'Unpaid') THEN 1 ELSE 0 END,
               CASE WHEN DATEDIFF(MONTH, s.StartDate, ISNULL(s.EndDate, @LoadDate)) < 0 THEN 0
                    ELSE DATEDIFF(MONTH, s.StartDate, ISNULL(s.EndDate, @LoadDate)) END,
               t.MonthlyPrice,
               ISNULL(pay.PaymentsCount, 0),
               ISNULL(pay.TotalPaid, 0)
        FROM PatreonDB.dbo.Subscriptions s
        JOIN PatreonDB.dbo.Users u    ON u.UserID = s.UserID
        JOIN PatreonDB.dbo.Tiers t    ON t.TierID = s.TierID
        JOIN PatreonDB.dbo.Creators c ON c.CreatorID = t.CreatorID
        JOIN dbo.DimPatron dp         ON dp.UserID = u.UserID
        JOIN dbo.DimCountry dco       ON dco.CountryID = u.CountryID
        JOIN dbo.DimCreator dcr       ON dcr.CreatorID = c.CreatorID
        JOIN dbo.DimCategory dca      ON dca.CategoryID = c.CategoryID
        JOIN dbo.DimTier dt           ON dt.TierID = t.TierID
        OUTER APPLY (SELECT COUNT(*) AS PaymentsCount, SUM(p.Amount) AS TotalPaid
                     FROM PatreonDB.dbo.Payments p
                     WHERE p.SubscriptionID = s.SubscriptionID AND p.Status = N'Succeeded') pay;

        -- 3.3 Ангажираност
        INSERT INTO dbo.FactEngagement (PostID, PublishDateKey, CreatorKey, CategoryKey, PostTypeKey, LikesCount,
                                        CommentsCount, CreatorReplies, UniqueCommenters, AccessibleTiers, EngagementScore)
        SELECT p.PostID,
               CONVERT(INT, CONVERT(CHAR(8), p.PublishedAt, 112)),
               dcr.CreatorKey,
               dca.CategoryKey,
               dpt.PostTypeKey,
               ISNULL(l.LikesCount, 0),
               ISNULL(cm.CommentsCount, 0),
               ISNULL(cm.CreatorReplies, 0),
               ISNULL(cm.UniqueCommenters, 0),
               (SELECT COUNT(*) FROM PatreonDB.dbo.PostTiers pt WHERE pt.PostID = p.PostID),
               ISNULL(l.LikesCount, 0) + 2 * ISNULL(cm.CommentsCount, 0)
        FROM PatreonDB.dbo.Posts p
        JOIN PatreonDB.dbo.Creators c ON c.CreatorID = p.CreatorID
        JOIN dbo.DimCreator dcr       ON dcr.CreatorID = c.CreatorID
        JOIN dbo.DimCategory dca      ON dca.CategoryID = c.CategoryID
        JOIN dbo.DimPostType dpt      ON dpt.PostType = p.PostType
                                     AND dpt.Visibility = CASE WHEN p.IsPublic = 1 THEN N'Public' ELSE N'Patrons only' END
        OUTER APPLY (SELECT COUNT(*) AS LikesCount
                     FROM PatreonDB.dbo.Likes lk WHERE lk.PostID = p.PostID) l
        OUTER APPLY (SELECT COUNT(*) AS CommentsCount,
                            SUM(CASE WHEN co.UserID = pc.UserID THEN 1 ELSE 0 END) AS CreatorReplies,
                            COUNT(DISTINCT co.UserID) AS UniqueCommenters
                     FROM PatreonDB.dbo.Comments co
                     JOIN PatreonDB.dbo.Creators pc ON pc.CreatorID = p.CreatorID   -- създателят на публикацията
                     WHERE co.PostID = p.PostID) cm;

        COMMIT TRANSACTION;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
        THROW;
    END CATCH;

    -- обобщение на зареденото
    SELECT N'DimDate' AS TableName, COUNT(*) AS [Rows] FROM dbo.DimDate
    UNION ALL SELECT N'DimPatron', COUNT(*) FROM dbo.DimPatron
    UNION ALL SELECT N'DimCountry', COUNT(*) FROM dbo.DimCountry
    UNION ALL SELECT N'DimCreator', COUNT(*) FROM dbo.DimCreator
    UNION ALL SELECT N'DimCategory', COUNT(*) FROM dbo.DimCategory
    UNION ALL SELECT N'DimTier', COUNT(*) FROM dbo.DimTier
    UNION ALL SELECT N'DimPaymentMethod', COUNT(*) FROM dbo.DimPaymentMethod
    UNION ALL SELECT N'DimPostType', COUNT(*) FROM dbo.DimPostType
    UNION ALL SELECT N'FactPayments', COUNT(*) FROM dbo.FactPayments
    UNION ALL SELECT N'FactSubscriptions', COUNT(*) FROM dbo.FactSubscriptions
    UNION ALL SELECT N'FactEngagement', COUNT(*) FROM dbo.FactEngagement;
END;
GO

-- първоначално зареждане
EXEC dbo.usp_LoadDW;
GO

PRINT N'Складът от данни е зареден.';
GO
