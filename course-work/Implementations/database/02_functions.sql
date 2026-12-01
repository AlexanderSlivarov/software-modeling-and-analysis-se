/* =====================================================================
   Patreon – релационна база данни
   02. Функции
   ===================================================================== */

USE PatreonDB;
GO

/* ---------------------------------------------------------------------
   fn_HasPostAccess
   Връща 1, ако потребителят има достъп до публикацията към дадения момент:
     - публикацията е публична, или
     - потребителят е създателят на публикацията, или
     - потребителят има абонамент за някое от нивата, на които е достъпна
       публикацията, и абонаментът е валиден към този момент
       (StartDate <= момента < EndDate; EndDate = NULL при активен абонамент).
   Използва се от тригерите за коментари и харесвания.
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION dbo.fn_HasPostAccess
(
    @UserID INT,
    @PostID INT,
    @AsOf   DATETIME2(0)
)
RETURNS BIT
AS
BEGIN
    DECLARE @AsOfDate DATE = CAST(@AsOf AS DATE);

    IF EXISTS (SELECT 1 FROM dbo.Posts WHERE PostID = @PostID AND IsPublic = 1)
        RETURN 1;

    IF EXISTS (SELECT 1
               FROM dbo.Posts p
               JOIN dbo.Creators c ON c.CreatorID = p.CreatorID
               WHERE p.PostID = @PostID AND c.UserID = @UserID)
        RETURN 1;

    IF EXISTS (SELECT 1
               FROM dbo.PostTiers pt
               JOIN dbo.Subscriptions s ON s.TierID = pt.TierID
               WHERE pt.PostID = @PostID
                 AND s.UserID = @UserID
                 AND s.StartDate <= @AsOfDate
                 AND (s.EndDate IS NULL OR @AsOfDate < s.EndDate))
        RETURN 1;

    RETURN 0;
END;
GO

/* ---------------------------------------------------------------------
   fn_CreatorMonthlyRevenue
   Нетен приход на създател (след комисионата) за даден месец.
   Отчитат се само успешните плащания.
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION dbo.fn_CreatorMonthlyRevenue
(
    @CreatorID INT,
    @Year      INT,
    @Month     INT
)
RETURNS DECIMAL(12,2)
AS
BEGIN
    DECLARE @Result DECIMAL(12,2);

    SELECT @Result = SUM(p.NetAmount)
    FROM dbo.Payments p
    JOIN dbo.Subscriptions s ON s.SubscriptionID = p.SubscriptionID
    JOIN dbo.Tiers t         ON t.TierID = s.TierID
    WHERE t.CreatorID = @CreatorID
      AND p.Status = N'Succeeded'
      AND YEAR(p.PaymentDate) = @Year
      AND MONTH(p.PaymentDate) = @Month;

    RETURN ISNULL(@Result, 0);
END;
GO

/* ---------------------------------------------------------------------
   fn_CreatorActivePatrons
   Брой уникални патрони с активен абонамент към даден създател.
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION dbo.fn_CreatorActivePatrons
(
    @CreatorID INT
)
RETURNS INT
AS
BEGIN
    DECLARE @Result INT;

    SELECT @Result = COUNT(DISTINCT s.UserID)
    FROM dbo.Subscriptions s
    JOIN dbo.Tiers t ON t.TierID = s.TierID
    WHERE t.CreatorID = @CreatorID
      AND s.Status = N'Active';

    RETURN @Result;
END;
GO

/* ---------------------------------------------------------------------
   fn_UserAge
   Възраст в навършени години към дадена дата.
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION dbo.fn_UserAge
(
    @BirthDate DATE,
    @AsOf      DATE
)
RETURNS INT
AS
BEGIN
    RETURN DATEDIFF(YEAR, @BirthDate, @AsOf)
         - CASE WHEN DATEADD(YEAR, DATEDIFF(YEAR, @BirthDate, @AsOf), @BirthDate) > @AsOf
                THEN 1 ELSE 0 END;
END;
GO

/* ---------------------------------------------------------------------
   fn_TopCreatorsByRevenue (таблична функция)
   Топ N създатели по нетен приход за дадена година.
   --------------------------------------------------------------------- */
CREATE OR ALTER FUNCTION dbo.fn_TopCreatorsByRevenue
(
    @Year INT,
    @Top  INT
)
RETURNS TABLE
AS
RETURN
(
    SELECT TOP (@Top)
           c.CreatorID,
           c.PageName,
           cat.Name                 AS Category,
           COUNT(p.PaymentID)       AS SuccessfulPayments,
           SUM(p.Amount)            AS GrossRevenue,
           SUM(p.FeeAmount)         AS PlatformFees,
           SUM(p.NetAmount)         AS NetRevenue
    FROM dbo.Payments p
    JOIN dbo.Subscriptions s ON s.SubscriptionID = p.SubscriptionID
    JOIN dbo.Tiers t         ON t.TierID = s.TierID
    JOIN dbo.Creators c      ON c.CreatorID = t.CreatorID
    JOIN dbo.Categories cat  ON cat.CategoryID = c.CategoryID
    WHERE p.Status = N'Succeeded'
      AND YEAR(p.PaymentDate) = @Year
    GROUP BY c.CreatorID, c.PageName, cat.Name
    ORDER BY SUM(p.NetAmount) DESC
);
GO

PRINT N'Функциите са създадени успешно.';
GO
