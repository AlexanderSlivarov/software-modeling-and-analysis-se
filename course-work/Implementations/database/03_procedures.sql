/* =====================================================================
   Patreon – релационна база данни
   03. Съхранени процедури
   ===================================================================== */

USE PatreonDB;
GO

/*  Процедурите използват префикс usp_ (user stored procedure).
    Префиксът sp_ е запазен за системните процедури на SQL Server –
    напр. системната sp_subscribe (репликация) засенчва потребителска
    процедура със същото име. Премахваме евентуални стари версии.   */
DROP PROCEDURE IF EXISTS dbo.sp_BecomeCreator, dbo.sp_Subscribe, dbo.sp_ChangeTier,
                         dbo.sp_CancelSubscription, dbo.sp_ProcessMonthlyBilling, dbo.sp_GetCreatorReport;
GO

/* ---------------------------------------------------------------------
   usp_BecomeCreator
   Създава профил на създател заедно с първото му абонаментно ниво
   (всеки създател трябва да има поне едно ниво).
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_BecomeCreator
    @UserID            INT,
    @CategoryID        INT,
    @PageName          NVARCHAR(100),
    @Slug              NVARCHAR(100),
    @About             NVARCHAR(MAX) = NULL,
    @FirstTierName     NVARCHAR(50),
    @FirstTierPrice    DECIMAL(10,2),
    @FirstTierBenefits NVARCHAR(500) = NULL,
    @CreatorID         INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
        THROW 50001, N'Потребителят не съществува.', 1;

    IF EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID AND IsBlocked = 1)
        THROW 50002, N'Блокиран потребител не може да създаде страница.', 1;

    IF EXISTS (SELECT 1 FROM dbo.Creators WHERE UserID = @UserID)
        THROW 50003, N'Потребителят вече има профил на създател.', 1;

    BEGIN TRANSACTION;

        INSERT INTO dbo.Creators (UserID, CategoryID, PageName, Slug, About)
        VALUES (@UserID, @CategoryID, @PageName, @Slug, @About);

        SET @CreatorID = SCOPE_IDENTITY();

        INSERT INTO dbo.Tiers (CreatorID, Name, MonthlyPrice, Benefits)
        VALUES (@CreatorID, @FirstTierName, @FirstTierPrice, @FirstTierBenefits);

    COMMIT TRANSACTION;
END;
GO

/* ---------------------------------------------------------------------
   usp_Subscribe
   Абонира потребител за ниво и създава първото (успешно) плащане.
   Сумата на плащането е текущата цена на нивото.
   Допълнителните правила (лимит на нивото, един активен абонамент към
   създател) се проверяват и от тригера trg_Subscriptions_Validate.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_Subscribe
    @UserID          INT,
    @TierID          INT,
    @PaymentMethodID INT,
    @SubscriptionID  INT OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @Price DECIMAL(10,2), @CreatorUserID INT, @CreatorID INT;
    DECLARE @Today DATE = CAST(SYSDATETIME() AS DATE);

    SELECT @Price = t.MonthlyPrice, @CreatorID = c.CreatorID, @CreatorUserID = c.UserID
    FROM dbo.Tiers t
    JOIN dbo.Creators c ON c.CreatorID = t.CreatorID
    WHERE t.TierID = @TierID;

    IF @Price IS NULL
        THROW 50010, N'Абонаментното ниво не съществува.', 1;

    IF NOT EXISTS (SELECT 1 FROM dbo.Users WHERE UserID = @UserID)
        THROW 50011, N'Потребителят не съществува.', 1;

    IF @CreatorUserID = @UserID
        THROW 50012, N'Потребител не може да се абонира за собствената си страница.', 1;

    IF EXISTS (SELECT 1
               FROM dbo.Subscriptions s
               JOIN dbo.Tiers t ON t.TierID = s.TierID
               WHERE s.UserID = @UserID AND t.CreatorID = @CreatorID AND s.Status = N'Active')
        THROW 50013, N'Потребителят вече има активен абонамент към този създател. Използвайте usp_ChangeTier.', 1;

    BEGIN TRANSACTION;

        INSERT INTO dbo.Subscriptions (UserID, TierID, StartDate, Status, NextBillingDate)
        VALUES (@UserID, @TierID, @Today, N'Active', DATEADD(MONTH, 1, @Today));

        SET @SubscriptionID = SCOPE_IDENTITY();

        INSERT INTO dbo.Payments (SubscriptionID, PaymentMethodID, Amount, Status)
        VALUES (@SubscriptionID, @PaymentMethodID, @Price, N'Succeeded');

    COMMIT TRANSACTION;
END;
GO

/* ---------------------------------------------------------------------
   usp_ChangeTier
   Сменя нивото на активен абонамент с друго ниво на същия създател.
   Новата цена се прилага от следващото таксуване.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_ChangeTier
    @SubscriptionID INT,
    @NewTierID      INT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @OldCreatorID INT, @NewCreatorID INT, @OldTierID INT, @Status NVARCHAR(20);

    SELECT @OldTierID = s.TierID, @Status = s.Status, @OldCreatorID = t.CreatorID
    FROM dbo.Subscriptions s
    JOIN dbo.Tiers t ON t.TierID = s.TierID
    WHERE s.SubscriptionID = @SubscriptionID;

    SELECT @NewCreatorID = CreatorID FROM dbo.Tiers WHERE TierID = @NewTierID;

    IF @OldTierID IS NULL
        THROW 50020, N'Абонаментът не съществува.', 1;
    IF @Status <> N'Active'
        THROW 50021, N'Може да се смени нивото само на активен абонамент.', 1;
    IF @NewCreatorID IS NULL OR @NewCreatorID <> @OldCreatorID
        THROW 50022, N'Новото ниво трябва да е на същия създател.', 1;
    IF @NewTierID = @OldTierID
        THROW 50023, N'Абонаментът вече е на това ниво.', 1;

    UPDATE dbo.Subscriptions
    SET TierID = @NewTierID
    WHERE SubscriptionID = @SubscriptionID;
END;
GO

/* ---------------------------------------------------------------------
   usp_CancelSubscription
   Прекратява абонамент. Патронът запазва достъпа до края на
   вече платения период (EndDate = NextBillingDate).
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_CancelSubscription
    @SubscriptionID INT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @Status NVARCHAR(20);
    SELECT @Status = Status FROM dbo.Subscriptions WHERE SubscriptionID = @SubscriptionID;

    IF @Status IS NULL
        THROW 50030, N'Абонаментът не съществува.', 1;
    IF @Status = N'Cancelled'
        THROW 50031, N'Абонаментът вече е прекратен.', 1;

    UPDATE dbo.Subscriptions
    SET Status          = N'Cancelled',
        EndDate         = CASE WHEN Status = N'Active' THEN NextBillingDate ELSE EndDate END,
        NextBillingDate = NULL
    WHERE SubscriptionID = @SubscriptionID;
END;
GO

/* ---------------------------------------------------------------------
   usp_ProcessMonthlyBilling
   Генерира месечните плащания за всички активни абонаменти, чиято дата
   на таксуване е настъпила (до @AsOfDate включително). Ако са пропуснати
   няколко месеца, се генерират всички. По избор плащанията на даден
   потребител могат да се симулират като неуспешни (@FailForUserID) –
   тогава тригерът на Payments прехвърля абонамента в статус Unpaid.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_ProcessMonthlyBilling
    @AsOfDate      DATE = NULL,
    @FailForUserID INT  = NULL
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    SET @AsOfDate = ISNULL(@AsOfDate, CAST(SYSDATETIME() AS DATE));

    DECLARE @Due TABLE (SubscriptionID INT PRIMARY KEY, BillingDate DATE);
    DECLARE @Total INT = 0, @Batch INT = 1;

    BEGIN TRANSACTION;

    WHILE @Batch > 0
    BEGIN
        DELETE FROM @Due;

        INSERT INTO @Due (SubscriptionID, BillingDate)
        SELECT SubscriptionID, NextBillingDate
        FROM dbo.Subscriptions
        WHERE Status = N'Active' AND NextBillingDate <= @AsOfDate;

        SET @Batch = @@ROWCOUNT;
        IF @Batch = 0 BREAK;

        INSERT INTO dbo.Payments (SubscriptionID, PaymentMethodID, Amount, PaymentDate, Status)
        SELECT d.SubscriptionID,
               ISNULL(lastPm.PaymentMethodID, 1),
               t.MonthlyPrice,
               CAST(d.BillingDate AS DATETIME2(0)),
               CASE WHEN s.UserID = @FailForUserID THEN N'Failed' ELSE N'Succeeded' END
        FROM @Due d
        JOIN dbo.Subscriptions s ON s.SubscriptionID = d.SubscriptionID
        JOIN dbo.Tiers t         ON t.TierID = s.TierID
        OUTER APPLY (SELECT TOP (1) p.PaymentMethodID
                     FROM dbo.Payments p
                     WHERE p.SubscriptionID = d.SubscriptionID
                     ORDER BY p.PaymentDate DESC, p.PaymentID DESC) lastPm;

        SET @Total += @@ROWCOUNT;

        -- преместваме датата на таксуване само за абонаментите, които са останали активни
        UPDATE s
        SET NextBillingDate = DATEADD(MONTH, 1, d.BillingDate)
        FROM dbo.Subscriptions s
        JOIN @Due d ON d.SubscriptionID = s.SubscriptionID
        WHERE s.Status = N'Active';
    END

    COMMIT TRANSACTION;

    SELECT @Total AS PaymentsCreated;
END;
GO

/* ---------------------------------------------------------------------
   usp_GetCreatorReport
   Отчет за създател за дадена година: обобщение и приходи по месеци.
   --------------------------------------------------------------------- */
CREATE OR ALTER PROCEDURE dbo.usp_GetCreatorReport
    @CreatorID INT,
    @Year      INT
AS
BEGIN
    SET NOCOUNT ON;

    IF NOT EXISTS (SELECT 1 FROM dbo.Creators WHERE CreatorID = @CreatorID)
        THROW 50040, N'Създателят не съществува.', 1;

    -- 1) обобщение
    SELECT c.PageName,
           cat.Name                                   AS Category,
           dbo.fn_CreatorActivePatrons(c.CreatorID)   AS ActivePatrons,
           (SELECT COUNT(*) FROM dbo.Tiers WHERE CreatorID = c.CreatorID) AS Tiers,
           (SELECT COUNT(*) FROM dbo.Posts WHERE CreatorID = c.CreatorID
                                             AND YEAR(PublishedAt) = @Year) AS PostsThisYear
    FROM dbo.Creators c
    JOIN dbo.Categories cat ON cat.CategoryID = c.CategoryID
    WHERE c.CreatorID = @CreatorID;

    -- 2) приходи по месеци
    ;WITH Months AS
    (
        SELECT 1 AS M UNION ALL SELECT M + 1 FROM Months WHERE M < 12
    )
    SELECT m.M                                                   AS [Month],
           dbo.fn_CreatorMonthlyRevenue(@CreatorID, @Year, m.M)  AS NetRevenue
    FROM Months m
    ORDER BY m.M;
END;
GO

PRINT N'Процедурите са създадени успешно.';
GO
