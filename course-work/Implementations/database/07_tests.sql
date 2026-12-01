/* =====================================================================
   Patreon – релационна база данни
   07. Тестови заявки
   Демонстрира функциите, изгледите, процедурите и тригерите.
   Скриптът не променя данните: всички промени се връщат с ROLLBACK.
   Резултатите се виждат в раздела Results, а съобщенията – в Messages.
   ===================================================================== */

USE PatreonDB;
GO
SET NOCOUNT ON;
GO

/* =====================================================================
   1. ФУНКЦИИ
   ===================================================================== */
PRINT N'=== 1. Функции ===';

-- нетен приход на създател #1 по месеци за 2026 г.
SELECT N'fn_CreatorMonthlyRevenue' AS Test, m.M AS [Month],
       dbo.fn_CreatorMonthlyRevenue(1, 2026, m.M) AS NetRevenue
FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10),(11),(12)) m(M);

-- активни патрони на всеки създател
SELECT TOP (10) N'fn_CreatorActivePatrons' AS Test, CreatorID, PageName,
       dbo.fn_CreatorActivePatrons(CreatorID) AS ActivePatrons
FROM dbo.Creators
ORDER BY ActivePatrons DESC;

-- възраст на потребителите
SELECT TOP (5) N'fn_UserAge' AS Test, Username, BirthDate,
       dbo.fn_UserAge(BirthDate, CAST(SYSDATETIME() AS DATE)) AS Age
FROM dbo.Users;

-- достъп до платена публикация: създателят ѝ има достъп, произволен непатрон – не
SELECT TOP (1) N'fn_HasPostAccess' AS Test, p.PostID, p.Title,
       dbo.fn_HasPostAccess(c.UserID, p.PostID, SYSDATETIME()) AS CreatorHasAccess,
       dbo.fn_HasPostAccess(outsider.UserID, p.PostID, SYSDATETIME()) AS OutsiderHasAccess
FROM dbo.Posts p
JOIN dbo.Creators c ON c.CreatorID = p.CreatorID
CROSS APPLY (SELECT TOP (1) u.UserID
             FROM dbo.Users u
             WHERE u.UserID <> c.UserID
               AND NOT EXISTS (SELECT 1 FROM dbo.Subscriptions s
                               JOIN dbo.Tiers t ON t.TierID = s.TierID
                               WHERE s.UserID = u.UserID AND t.CreatorID = p.CreatorID)) outsider
WHERE p.IsPublic = 0
ORDER BY p.PublishedAt DESC;

-- таблична функция: топ 5 създатели по приход за 2026 г.
SELECT N'fn_TopCreatorsByRevenue' AS Test, * FROM dbo.fn_TopCreatorsByRevenue(2026, 5);
GO

/* =====================================================================
   2. ИЗГЛЕДИ
   ===================================================================== */
PRINT N'=== 2. Изгледи ===';

SELECT TOP (12) * FROM dbo.vw_MonthlyRevenue ORDER BY [Year] DESC, [Month] DESC;
SELECT TOP (10) * FROM dbo.vw_CreatorStats ORDER BY TotalNetRevenue DESC;
SELECT TOP (10) * FROM dbo.vw_PostEngagement ORDER BY LikeCount DESC;
SELECT TOP (10) * FROM dbo.vw_ActiveSubscriptions ORDER BY MonthlyPrice DESC;
GO

/* =====================================================================
   3. ОТЧЕТНА ПРОЦЕДУРА
   ===================================================================== */
PRINT N'=== 3. usp_GetCreatorReport ===';
EXEC dbo.usp_GetCreatorReport @CreatorID = 1, @Year = 2026;
GO

/* =====================================================================
   4. ПРОЦЕДУРИ, КОИТО ПРОМЕНЯТ ДАННИ (в транзакция с ROLLBACK)
   ===================================================================== */
PRINT N'=== 4. Процедури за абонаменти ===';

BEGIN TRY
BEGIN TRANSACTION;

DECLARE @UserID INT, @TierID INT, @OtherTierID INT, @SubID INT, @CreatorID INT, @NewCreatorID INT;

-- 4.1 usp_BecomeCreator: потребител без страница става създател
SELECT TOP (1) @UserID = u.UserID
FROM dbo.Users u
WHERE u.IsBlocked = 0 AND NOT EXISTS (SELECT 1 FROM dbo.Creators c WHERE c.UserID = u.UserID)
ORDER BY u.UserID DESC;

EXEC dbo.usp_BecomeCreator
     @UserID = @UserID, @CategoryID = 3, @PageName = N'Test Creator Page', @Slug = N'test-creator-page',
     @About = N'Created by 07_tests.sql', @FirstTierName = N'Supporter', @FirstTierPrice = 4.99,
     @CreatorID = @NewCreatorID OUTPUT;

SELECT N'usp_BecomeCreator' AS Test, c.CreatorID, c.PageName, t.Name AS FirstTier, t.MonthlyPrice
FROM dbo.Creators c JOIN dbo.Tiers t ON t.CreatorID = c.CreatorID
WHERE c.CreatorID = @NewCreatorID;

-- 4.2 usp_Subscribe: избираме създател с поне 2 нива и потребител без абонамент към него
SELECT TOP (1) @CreatorID = t.CreatorID
FROM dbo.Tiers t
GROUP BY t.CreatorID
HAVING COUNT(*) >= 2
ORDER BY t.CreatorID;

SELECT TOP (1) @TierID = TierID FROM dbo.Tiers
WHERE CreatorID = @CreatorID AND MaxPatrons IS NULL ORDER BY MonthlyPrice;
SELECT TOP (1) @OtherTierID = TierID FROM dbo.Tiers
WHERE CreatorID = @CreatorID AND TierID <> @TierID AND MaxPatrons IS NULL ORDER BY MonthlyPrice DESC;

SELECT TOP (1) @UserID = u.UserID
FROM dbo.Users u
WHERE u.IsBlocked = 0
  AND u.UserID <> (SELECT UserID FROM dbo.Creators WHERE CreatorID = @CreatorID)
  AND NOT EXISTS (SELECT 1 FROM dbo.Subscriptions s JOIN dbo.Tiers t ON t.TierID = s.TierID
                  WHERE s.UserID = u.UserID AND t.CreatorID = @CreatorID)
ORDER BY u.UserID;

EXEC dbo.usp_Subscribe @UserID = @UserID, @TierID = @TierID, @PaymentMethodID = 1,
                      @SubscriptionID = @SubID OUTPUT;

SELECT N'usp_Subscribe' AS Test, s.*, p.PaymentID, p.Amount, p.FeeAmount, p.NetAmount, p.Status AS PaymentStatus
FROM dbo.Subscriptions s JOIN dbo.Payments p ON p.SubscriptionID = s.SubscriptionID
WHERE s.SubscriptionID = @SubID;

-- 4.3 usp_ChangeTier: смяна на по-скъпо ниво
IF @OtherTierID IS NOT NULL
BEGIN
    EXEC dbo.usp_ChangeTier @SubscriptionID = @SubID, @NewTierID = @OtherTierID;
    SELECT N'usp_ChangeTier' AS Test, s.SubscriptionID, s.TierID, t.Name AS Tier, t.MonthlyPrice
    FROM dbo.Subscriptions s JOIN dbo.Tiers t ON t.TierID = s.TierID
    WHERE s.SubscriptionID = @SubID;
END

-- 4.4 usp_ProcessMonthlyBilling: таксуване за следващия месец; плащането на нашия
--     потребител се симулира като неуспешно -> тригерът прави абонамента Unpaid
DECLARE @NextMonth DATE = DATEADD(MONTH, 1, CAST(SYSDATETIME() AS DATE));
DECLARE @PaymentsBefore INT = (SELECT COUNT(*) FROM dbo.Payments);

EXEC dbo.usp_ProcessMonthlyBilling @AsOfDate = @NextMonth, @FailForUserID = @UserID;

SELECT N'usp_ProcessMonthlyBilling' AS Test,
       (SELECT COUNT(*) FROM dbo.Payments) - @PaymentsBefore AS NewPayments;
SELECT N'trg_Payments_UpdateSubscriptionStatus' AS Test, s.SubscriptionID, s.Status, s.EndDate,
       p.Amount, p.Status AS LastPaymentStatus
FROM dbo.Subscriptions s
CROSS APPLY (SELECT TOP (1) * FROM dbo.Payments p WHERE p.SubscriptionID = s.SubscriptionID
             ORDER BY p.PaymentDate DESC, p.PaymentID DESC) p
WHERE s.SubscriptionID = @SubID;

-- 4.5 usp_CancelSubscription: прекратяване на друг активен абонамент
SELECT TOP (1) @SubID = SubscriptionID FROM dbo.Subscriptions WHERE Status = N'Active' ORDER BY SubscriptionID;
EXEC dbo.usp_CancelSubscription @SubscriptionID = @SubID;
SELECT N'usp_CancelSubscription' AS Test, SubscriptionID, Status, EndDate AS AccessUntil, NextBillingDate
FROM dbo.Subscriptions WHERE SubscriptionID = @SubID;

ROLLBACK TRANSACTION;
PRINT N'Промените от раздел 4 са върнати (ROLLBACK).';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK TRANSACTION;
    PRINT N'Грешка в раздел 4 (промените са върнати): ' + ERROR_MESSAGE();
END CATCH;
GO

/* =====================================================================
   5. ТРИГЕРИ И ОГРАНИЧЕНИЯ – опити за невалидни действия
      Всеки тест очаква грешка; тя се хваща и се отпечатва в Messages.
   ===================================================================== */
PRINT N'=== 5. Невалидни действия (очакват се грешки) ===';
GO

-- 5.1 абонамент за собствената страница (процедура)
BEGIN TRY
    DECLARE @Sub INT, @OwnTier INT, @Owner INT;
    SELECT TOP (1) @OwnTier = t.TierID, @Owner = c.UserID
    FROM dbo.Tiers t JOIN dbo.Creators c ON c.CreatorID = t.CreatorID;
    EXEC dbo.usp_Subscribe @UserID = @Owner, @TierID = @OwnTier, @PaymentMethodID = 1, @SubscriptionID = @Sub OUTPUT;
    PRINT N'5.1 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT N'5.1 OK (usp_Subscribe) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.2 абонамент за собствената страница (директен INSERT -> тригер)
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO dbo.Subscriptions (UserID, TierID, StartDate, Status, NextBillingDate)
    SELECT TOP (1) c.UserID, t.TierID, CAST(SYSDATETIME() AS DATE), N'Active', DATEADD(MONTH, 1, CAST(SYSDATETIME() AS DATE))
    FROM dbo.Tiers t JOIN dbo.Creators c ON c.CreatorID = t.CreatorID;
    COMMIT;
    PRINT N'5.2 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT N'5.2 OK (trg_Subscriptions_Validate) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.3 блокиран потребител се опитва да се абонира
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO dbo.Subscriptions (UserID, TierID, StartDate, Status, NextBillingDate)
    SELECT TOP (1) u.UserID, (SELECT MIN(TierID) FROM dbo.Tiers), CAST(SYSDATETIME() AS DATE), N'Active',
           DATEADD(MONTH, 1, CAST(SYSDATETIME() AS DATE))
    FROM dbo.Users u WHERE u.IsBlocked = 1;
    COMMIT;
    PRINT N'5.3 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT N'5.3 OK (trg_Subscriptions_Validate) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.4 втори активен абонамент към същия създател
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO dbo.Subscriptions (UserID, TierID, StartDate, Status, NextBillingDate)
    SELECT TOP (1) s.UserID, t2.TierID, CAST(SYSDATETIME() AS DATE), N'Active', DATEADD(MONTH, 1, CAST(SYSDATETIME() AS DATE))
    FROM dbo.Subscriptions s
    JOIN dbo.Tiers t  ON t.TierID = s.TierID
    JOIN dbo.Tiers t2 ON t2.CreatorID = t.CreatorID AND t2.TierID <> t.TierID AND t2.MaxPatrons IS NULL
    WHERE s.Status = N'Active';
    COMMIT;
    PRINT N'5.4 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT N'5.4 OK (trg_Subscriptions_Validate) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.5 надвишаване на лимита на патрони за ниво
BEGIN TRY
    BEGIN TRANSACTION;
    DECLARE @T INT, @C INT, @Active INT;
    SELECT TOP (1) @T = t.TierID, @C = t.CreatorID, @Active = COUNT(*)
    FROM dbo.Tiers t JOIN dbo.Subscriptions s ON s.TierID = t.TierID AND s.Status = N'Active'
    GROUP BY t.TierID, t.CreatorID
    ORDER BY COUNT(*) DESC;

    UPDATE dbo.Tiers SET MaxPatrons = @Active WHERE TierID = @T;     -- нивото вече е пълно

    INSERT INTO dbo.Subscriptions (UserID, TierID, StartDate, Status, NextBillingDate)
    SELECT TOP (1) u.UserID, @T, CAST(SYSDATETIME() AS DATE), N'Active', DATEADD(MONTH, 1, CAST(SYSDATETIME() AS DATE))
    FROM dbo.Users u
    WHERE u.IsBlocked = 0
      AND u.UserID <> (SELECT UserID FROM dbo.Creators WHERE CreatorID = @C)
      AND NOT EXISTS (SELECT 1 FROM dbo.Subscriptions s JOIN dbo.Tiers t ON t.TierID = s.TierID
                      WHERE s.UserID = u.UserID AND t.CreatorID = @C);
    COMMIT;
    PRINT N'5.5 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT N'5.5 OK (trg_Subscriptions_Validate) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.6 коментар под платена публикация без достъп
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO dbo.Comments (PostID, UserID, Text)
    SELECT TOP (1) p.PostID, u.UserID, N'Опит за коментар без абонамент'
    FROM dbo.Posts p
    JOIN dbo.Creators c ON c.CreatorID = p.CreatorID
    CROSS APPLY (SELECT TOP (1) u.UserID FROM dbo.Users u
                 WHERE u.IsBlocked = 0 AND u.UserID <> c.UserID
                   AND NOT EXISTS (SELECT 1 FROM dbo.Subscriptions s JOIN dbo.Tiers t ON t.TierID = s.TierID
                                   WHERE s.UserID = u.UserID AND t.CreatorID = p.CreatorID)) u
    WHERE p.IsPublic = 0;
    COMMIT;
    PRINT N'5.6 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT N'5.6 OK (trg_Comments_CheckAccess) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.7 изтриване на плащане
BEGIN TRY
    BEGIN TRANSACTION;
    DELETE FROM dbo.Payments WHERE PaymentID = 1;
    COMMIT;
    PRINT N'5.7 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT N'5.7 OK (trg_Payments_PreventDelete) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.8 повече от 10 нива за един създател
BEGIN TRY
    BEGIN TRANSACTION;
    INSERT INTO dbo.Tiers (CreatorID, Name, MonthlyPrice)
    SELECT 1, N'Extra tier ' + CAST(n AS NVARCHAR(5)), 10 + n
    FROM (VALUES (1),(2),(3),(4),(5),(6),(7),(8),(9),(10)) v(n);
    COMMIT;
    PRINT N'5.8 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    IF @@TRANCOUNT > 0 ROLLBACK;
    PRINT N'5.8 OK (trg_Tiers_MaxPerCreator) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.9 CHECK ограничение: цена на ниво извън 1–500 EUR
BEGIN TRY
    INSERT INTO dbo.Tiers (CreatorID, Name, MonthlyPrice) VALUES (1, N'Too expensive', 999.00);
    PRINT N'5.9 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    PRINT N'5.9 OK (CK_Tiers_Price) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.10 повторно харесване на една и съща публикация
BEGIN TRY
    INSERT INTO dbo.Likes (UserID, PostID, LikedAt)
    SELECT TOP (1) UserID, PostID, SYSDATETIME() FROM dbo.Likes;
    PRINT N'5.10 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    PRINT N'5.10 OK (PK_Likes) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.11 UNIQUE ограничение: дублиран имейл
BEGIN TRY
    INSERT INTO dbo.Users (Username, Email, PasswordHash, BirthDate, CountryID)
    SELECT TOP (1) N'duplicate_user', Email, N'x', '2000-01-01', 1 FROM dbo.Users;
    PRINT N'5.11 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    PRINT N'5.11 OK (UQ_Users_Email) -> ' + ERROR_MESSAGE();
END CATCH;
GO

-- 5.12 CHECK ограничение: потребител под 13 години
BEGIN TRY
    INSERT INTO dbo.Users (Username, Email, PasswordHash, BirthDate, CountryID)
    VALUES (N'too_young', N'too_young@mail.com', N'x', DATEADD(YEAR, -10, CAST(SYSDATETIME() AS DATE)), 1);
    PRINT N'5.12 НЕУСПЕХ: очаквана грешка не възникна';
END TRY
BEGIN CATCH
    PRINT N'5.12 OK (CK_Users_MinAge) -> ' + ERROR_MESSAGE();
END CATCH;
GO

PRINT N'=== Тестовете приключиха ===';
GO
