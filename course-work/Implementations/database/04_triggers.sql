/* =====================================================================
   Patreon – релационна база данни
   04. Тригери
   ===================================================================== */

USE PatreonDB;
GO

/* ---------------------------------------------------------------------
   trg_Payments_UpdateSubscriptionStatus
   При ново плащане обновява статуса на абонамента според последното
   плащане по него:
     - неуспешно плащане -> абонаментът става Unpaid, достъпът спира;
     - успешно плащане по Unpaid абонамент -> абонаментът отново е Active.
   Прекратените абонаменти не се променят.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Payments_UpdateSubscriptionStatus
ON dbo.Payments
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    ;WITH LastPayment AS
    (
        SELECT i.SubscriptionID, i.Status, i.PaymentDate,
               ROW_NUMBER() OVER (PARTITION BY i.SubscriptionID
                                  ORDER BY i.PaymentDate DESC, i.PaymentID DESC) AS rn
        FROM inserted i
    )
    UPDATE s
    SET Status  = N'Unpaid',
        EndDate = CASE WHEN CAST(lp.PaymentDate AS DATE) < s.StartDate
                       THEN s.StartDate ELSE CAST(lp.PaymentDate AS DATE) END
    FROM dbo.Subscriptions s
    JOIN LastPayment lp ON lp.SubscriptionID = s.SubscriptionID AND lp.rn = 1
    WHERE lp.Status = N'Failed'
      AND s.Status  = N'Active';

    ;WITH LastPayment AS
    (
        SELECT i.SubscriptionID, i.Status, i.PaymentDate,
               ROW_NUMBER() OVER (PARTITION BY i.SubscriptionID
                                  ORDER BY i.PaymentDate DESC, i.PaymentID DESC) AS rn
        FROM inserted i
    )
    UPDATE s
    SET Status          = N'Active',
        EndDate         = NULL,
        NextBillingDate = ISNULL(s.NextBillingDate, DATEADD(MONTH, 1, CAST(lp.PaymentDate AS DATE)))
    FROM dbo.Subscriptions s
    JOIN LastPayment lp ON lp.SubscriptionID = s.SubscriptionID AND lp.rn = 1
    WHERE lp.Status = N'Succeeded'
      AND s.Status  = N'Unpaid';
END;
GO

/* ---------------------------------------------------------------------
   trg_Payments_PreventDelete
   Плащанията не се изтриват физически – запазва се финансовата история.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Payments_PreventDelete
ON dbo.Payments
INSTEAD OF DELETE
AS
BEGIN
    SET NOCOUNT ON;
    IF EXISTS (SELECT 1 FROM deleted)
        THROW 50100, N'Плащанията не могат да се изтриват. Променете статуса им (напр. Refunded).', 1;
END;
GO

/* ---------------------------------------------------------------------
   trg_Subscriptions_Validate
   Проверява бизнес правилата за абонаменти:
     1) потребител не може да се абонира за собствената си страница;
     2) блокиран потребител не може да създава абонаменти;
     3) най-много един активен абонамент към даден създател;
     4) не може да се надвиши лимитът на патрони на нивото.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Subscriptions_Validate
ON dbo.Subscriptions
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    -- 1) абонамент за собствената страница
    IF EXISTS (SELECT 1
               FROM inserted i
               JOIN dbo.Tiers t    ON t.TierID = i.TierID
               JOIN dbo.Creators c ON c.CreatorID = t.CreatorID
               WHERE c.UserID = i.UserID)
        THROW 50110, N'Потребител не може да се абонира за собствената си страница.', 1;

    -- 2) блокиран потребител (само при нов абонамент)
    IF NOT EXISTS (SELECT 1 FROM deleted)
       AND EXISTS (SELECT 1
                   FROM inserted i
                   JOIN dbo.Users u ON u.UserID = i.UserID
                   WHERE u.IsBlocked = 1)
        THROW 50111, N'Блокиран потребител не може да създава абонаменти.', 1;

    -- 3) един активен абонамент към създател
    IF EXISTS (SELECT 1
               FROM dbo.Subscriptions s
               JOIN dbo.Tiers t ON t.TierID = s.TierID
               WHERE s.Status = N'Active'
                 AND EXISTS (SELECT 1
                             FROM inserted i
                             JOIN dbo.Tiers ti ON ti.TierID = i.TierID
                             WHERE i.UserID = s.UserID AND ti.CreatorID = t.CreatorID)
               GROUP BY s.UserID, t.CreatorID
               HAVING COUNT(*) > 1)
        THROW 50112, N'Потребителят вече има активен абонамент към този създател.', 1;

    -- 4) лимит на патроните за нивото
    IF EXISTS (SELECT 1
               FROM dbo.Tiers t
               WHERE t.MaxPatrons IS NOT NULL
                 AND t.TierID IN (SELECT TierID FROM inserted WHERE Status = N'Active')
                 AND (SELECT COUNT(*) FROM dbo.Subscriptions s
                      WHERE s.TierID = t.TierID AND s.Status = N'Active') > t.MaxPatrons)
        THROW 50113, N'Лимитът на патрони за това ниво е достигнат.', 1;
END;
GO

/* ---------------------------------------------------------------------
   trg_Tiers_MaxPerCreator
   Всеки създател може да има най-много 10 абонаментни нива.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Tiers_MaxPerCreator
ON dbo.Tiers
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1
               FROM dbo.Tiers t
               WHERE t.CreatorID IN (SELECT CreatorID FROM inserted)
               GROUP BY t.CreatorID
               HAVING COUNT(*) > 10)
        THROW 50120, N'Създателят не може да има повече от 10 абонаментни нива.', 1;
END;
GO

/* ---------------------------------------------------------------------
   trg_Posts_CheckCreator
   Блокиран потребител не може да публикува.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Posts_CheckCreator
ON dbo.Posts
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1
               FROM inserted i
               JOIN dbo.Creators c ON c.CreatorID = i.CreatorID
               JOIN dbo.Users u    ON u.UserID = c.UserID
               WHERE u.IsBlocked = 1)
        THROW 50130, N'Блокиран потребител не може да публикува.', 1;
END;
GO

/* ---------------------------------------------------------------------
   trg_PostTiers_SameCreator
   Публикация може да се направи достъпна само за нива на своя създател.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_PostTiers_SameCreator
ON dbo.PostTiers
AFTER INSERT, UPDATE
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1
               FROM inserted i
               JOIN dbo.Posts p ON p.PostID = i.PostID
               JOIN dbo.Tiers t ON t.TierID = i.TierID
               WHERE p.CreatorID <> t.CreatorID)
        THROW 50140, N'Нивото трябва да принадлежи на създателя на публикацията.', 1;
END;
GO

/* ---------------------------------------------------------------------
   trg_Comments_CheckAccess
   Коментар може да напише само неблокиран потребител с достъп до
   публикацията към момента на коментара, и то след публикуването ѝ.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Comments_CheckAccess
ON dbo.Comments
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1
               FROM inserted i
               JOIN dbo.Users u ON u.UserID = i.UserID
               WHERE u.IsBlocked = 1)
        THROW 50150, N'Блокиран потребител не може да коментира.', 1;

    IF EXISTS (SELECT 1
               FROM inserted i
               JOIN dbo.Posts p ON p.PostID = i.PostID
               WHERE i.CreatedAt < p.PublishedAt)
        THROW 50151, N'Коментарът не може да е преди публикуването на публикацията.', 1;

    IF EXISTS (SELECT 1
               FROM inserted i
               WHERE dbo.fn_HasPostAccess(i.UserID, i.PostID, i.CreatedAt) = 0)
        THROW 50152, N'Потребителят няма достъп до тази публикация и не може да я коментира.', 1;
END;
GO

/* ---------------------------------------------------------------------
   trg_Likes_CheckAccess
   Същите правила като при коментарите, но за харесвания.
   --------------------------------------------------------------------- */
CREATE OR ALTER TRIGGER dbo.trg_Likes_CheckAccess
ON dbo.Likes
AFTER INSERT
AS
BEGIN
    SET NOCOUNT ON;

    IF EXISTS (SELECT 1
               FROM inserted i
               JOIN dbo.Users u ON u.UserID = i.UserID
               WHERE u.IsBlocked = 1)
        THROW 50160, N'Блокиран потребител не може да харесва публикации.', 1;

    IF EXISTS (SELECT 1
               FROM inserted i
               JOIN dbo.Posts p ON p.PostID = i.PostID
               WHERE i.LikedAt < p.PublishedAt)
        THROW 50161, N'Харесването не може да е преди публикуването на публикацията.', 1;

    IF EXISTS (SELECT 1
               FROM inserted i
               WHERE dbo.fn_HasPostAccess(i.UserID, i.PostID, i.LikedAt) = 0)
        THROW 50162, N'Потребителят няма достъп до тази публикация и не може да я хареса.', 1;
END;
GO

PRINT N'Тригерите са създадени успешно.';
GO
