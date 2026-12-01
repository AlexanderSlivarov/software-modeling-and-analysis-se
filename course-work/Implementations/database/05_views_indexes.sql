/* =====================================================================
   Patreon – релационна база данни
   05. Индекси и изгледи (views)
   ===================================================================== */

USE PatreonDB;
GO

/* ---------------------------------------------------------------------
   Индекси върху външните ключове и най-честите филтри
   (първичните ключове и UNIQUE ограниченията вече имат индекси)
   --------------------------------------------------------------------- */
CREATE NONCLUSTERED INDEX IX_Users_CountryID           ON dbo.Users (CountryID);
CREATE NONCLUSTERED INDEX IX_Creators_CategoryID       ON dbo.Creators (CategoryID);
CREATE NONCLUSTERED INDEX IX_Tiers_CreatorID           ON dbo.Tiers (CreatorID);
CREATE NONCLUSTERED INDEX IX_Subscriptions_UserID      ON dbo.Subscriptions (UserID) INCLUDE (TierID, Status);
CREATE NONCLUSTERED INDEX IX_Subscriptions_TierID      ON dbo.Subscriptions (TierID) INCLUDE (UserID, Status);
CREATE NONCLUSTERED INDEX IX_Subscriptions_Billing     ON dbo.Subscriptions (Status, NextBillingDate);
CREATE NONCLUSTERED INDEX IX_Payments_SubscriptionID   ON dbo.Payments (SubscriptionID, PaymentDate);
CREATE NONCLUSTERED INDEX IX_Payments_PaymentMethodID  ON dbo.Payments (PaymentMethodID);
CREATE NONCLUSTERED INDEX IX_Payments_Date_Status      ON dbo.Payments (PaymentDate, Status)
                                                        INCLUDE (Amount, FeeAmount, NetAmount);
CREATE NONCLUSTERED INDEX IX_Posts_CreatorID           ON dbo.Posts (CreatorID, PublishedAt);
CREATE NONCLUSTERED INDEX IX_PostTiers_PostID          ON dbo.PostTiers (PostID);
CREATE NONCLUSTERED INDEX IX_Comments_PostID           ON dbo.Comments (PostID);
CREATE NONCLUSTERED INDEX IX_Comments_UserID           ON dbo.Comments (UserID);
CREATE NONCLUSTERED INDEX IX_Likes_PostID              ON dbo.Likes (PostID);
GO

/* ---------------------------------------------------------------------
   vw_ActiveSubscriptions – всички активни абонаменти с детайли
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_ActiveSubscriptions
AS
SELECT s.SubscriptionID,
       u.UserID          AS PatronID,
       u.Username        AS Patron,
       co.Name           AS PatronCountry,
       c.CreatorID,
       c.PageName        AS Creator,
       t.TierID,
       t.Name            AS Tier,
       t.MonthlyPrice,
       s.StartDate,
       s.NextBillingDate,
       DATEDIFF(MONTH, s.StartDate, CAST(SYSDATETIME() AS DATE)) AS MonthsSubscribed
FROM dbo.Subscriptions s
JOIN dbo.Users u     ON u.UserID = s.UserID
JOIN dbo.Countries co ON co.CountryID = u.CountryID
JOIN dbo.Tiers t     ON t.TierID = s.TierID
JOIN dbo.Creators c  ON c.CreatorID = t.CreatorID
WHERE s.Status = N'Active';
GO

/* ---------------------------------------------------------------------
   vw_MonthlyRevenue – приходи на платформата по месеци
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_MonthlyRevenue
AS
SELECT YEAR(p.PaymentDate)                                         AS [Year],
       MONTH(p.PaymentDate)                                        AS [Month],
       COUNT(*)                                                    AS SuccessfulPayments,
       COUNT(DISTINCT s.UserID)                                    AS PayingPatrons,
       SUM(p.Amount)                                               AS GrossRevenue,
       SUM(p.FeeAmount)                                            AS PlatformFees,
       SUM(p.NetAmount)                                            AS CreatorPayouts,
       CAST(SUM(p.Amount) / COUNT(DISTINCT s.UserID) AS DECIMAL(10,2)) AS ARPU
FROM dbo.Payments p
JOIN dbo.Subscriptions s ON s.SubscriptionID = p.SubscriptionID
WHERE p.Status = N'Succeeded'
GROUP BY YEAR(p.PaymentDate), MONTH(p.PaymentDate);
GO

/* ---------------------------------------------------------------------
   vw_CreatorStats – обобщени показатели за всеки създател
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_CreatorStats
AS
SELECT c.CreatorID,
       c.PageName,
       cat.Name AS Category,
       (SELECT COUNT(*) FROM dbo.Tiers t WHERE t.CreatorID = c.CreatorID) AS TierCount,
       (SELECT COUNT(DISTINCT s.UserID)
          FROM dbo.Subscriptions s JOIN dbo.Tiers t ON t.TierID = s.TierID
         WHERE t.CreatorID = c.CreatorID AND s.Status = N'Active')        AS ActivePatrons,
       (SELECT COUNT(DISTINCT s.UserID)
          FROM dbo.Subscriptions s JOIN dbo.Tiers t ON t.TierID = s.TierID
         WHERE t.CreatorID = c.CreatorID)                                 AS AllTimePatrons,
       (SELECT ISNULL(SUM(p.NetAmount), 0)
          FROM dbo.Payments p
          JOIN dbo.Subscriptions s ON s.SubscriptionID = p.SubscriptionID
          JOIN dbo.Tiers t         ON t.TierID = s.TierID
         WHERE t.CreatorID = c.CreatorID AND p.Status = N'Succeeded')     AS TotalNetRevenue,
       (SELECT COUNT(*) FROM dbo.Posts po WHERE po.CreatorID = c.CreatorID) AS PostCount
FROM dbo.Creators c
JOIN dbo.Categories cat ON cat.CategoryID = c.CategoryID;
GO

/* ---------------------------------------------------------------------
   vw_PostEngagement – харесвания и коментари за всяка публикация
   --------------------------------------------------------------------- */
CREATE OR ALTER VIEW dbo.vw_PostEngagement
AS
SELECT p.PostID,
       p.Title,
       p.PostType,
       CASE WHEN p.IsPublic = 1 THEN N'Public' ELSE N'Patrons only' END AS Visibility,
       p.PublishedAt,
       c.CreatorID,
       c.PageName AS Creator,
       (SELECT COUNT(*) FROM dbo.Likes l    WHERE l.PostID = p.PostID)  AS LikeCount,
       (SELECT COUNT(*) FROM dbo.Comments cm WHERE cm.PostID = p.PostID) AS CommentCount
FROM dbo.Posts p
JOIN dbo.Creators c ON c.CreatorID = p.CreatorID;
GO

PRINT N'Индексите и изгледите са създадени успешно.';
GO
