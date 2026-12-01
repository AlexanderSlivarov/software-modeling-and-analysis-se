/* =====================================================================
   Patreon – релационна база данни
   01. Създаване на базата и таблиците
   СУБД: Microsoft SQL Server 2019+
   ===================================================================== */

USE master;
GO

IF DB_ID(N'PatreonDB') IS NOT NULL
BEGIN
    ALTER DATABASE PatreonDB SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE PatreonDB;
END
GO

CREATE DATABASE PatreonDB;
GO

USE PatreonDB;
GO

/* ---------------------------------------------------------------------
   Номенклатури
   --------------------------------------------------------------------- */

CREATE TABLE dbo.Countries
(
    CountryID   INT IDENTITY(1,1) NOT NULL,
    Name        NVARCHAR(100)     NOT NULL,
    Continent   NVARCHAR(50)      NOT NULL,
    CONSTRAINT PK_Countries PRIMARY KEY (CountryID),
    CONSTRAINT UQ_Countries_Name UNIQUE (Name),
    CONSTRAINT CK_Countries_Continent CHECK (Continent IN
        (N'Europe', N'North America', N'South America', N'Asia', N'Africa', N'Oceania'))
);
GO

CREATE TABLE dbo.Categories
(
    CategoryID  INT IDENTITY(1,1) NOT NULL,
    Name        NVARCHAR(50)      NOT NULL,
    Description NVARCHAR(255)     NULL,
    CONSTRAINT PK_Categories PRIMARY KEY (CategoryID),
    CONSTRAINT UQ_Categories_Name UNIQUE (Name)
);
GO

CREATE TABLE dbo.PaymentMethods
(
    PaymentMethodID INT IDENTITY(1,1) NOT NULL,
    Name            NVARCHAR(50)      NOT NULL,
    CONSTRAINT PK_PaymentMethods PRIMARY KEY (PaymentMethodID),
    CONSTRAINT UQ_PaymentMethods_Name UNIQUE (Name)
);
GO

/* ---------------------------------------------------------------------
   Потребители и създатели
   --------------------------------------------------------------------- */

CREATE TABLE dbo.Users
(
    UserID       INT IDENTITY(1,1) NOT NULL,
    Username     NVARCHAR(30)      NOT NULL,
    Email        NVARCHAR(255)     NOT NULL,
    PasswordHash NVARCHAR(255)     NOT NULL,
    BirthDate    DATE              NOT NULL,
    CountryID    INT               NOT NULL,
    RegisteredAt DATETIME2(0)      NOT NULL CONSTRAINT DF_Users_RegisteredAt DEFAULT (SYSDATETIME()),
    IsBlocked    BIT               NOT NULL CONSTRAINT DF_Users_IsBlocked DEFAULT (0),
    CONSTRAINT PK_Users PRIMARY KEY (UserID),
    CONSTRAINT UQ_Users_Username UNIQUE (Username),
    CONSTRAINT UQ_Users_Email UNIQUE (Email),
    CONSTRAINT FK_Users_Countries FOREIGN KEY (CountryID) REFERENCES dbo.Countries (CountryID),
    CONSTRAINT CK_Users_Email CHECK (Email LIKE N'%_@_%._%'),
    CONSTRAINT CK_Users_Username CHECK (LEN(Username) >= 3),
    -- потребителят трябва да е навършил 13 години към датата на регистрация
    CONSTRAINT CK_Users_MinAge CHECK (BirthDate <= DATEADD(YEAR, -13, CAST(RegisteredAt AS DATE)))
);
GO

CREATE TABLE dbo.Creators
(
    CreatorID  INT IDENTITY(1,1) NOT NULL,
    UserID     INT               NOT NULL,
    CategoryID INT               NOT NULL,
    PageName   NVARCHAR(100)     NOT NULL,
    Slug       NVARCHAR(100)     NOT NULL,
    About      NVARCHAR(MAX)     NULL,
    CreatedAt  DATETIME2(0)      NOT NULL CONSTRAINT DF_Creators_CreatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Creators PRIMARY KEY (CreatorID),
    CONSTRAINT UQ_Creators_UserID UNIQUE (UserID),           -- най-много един профил на създател
    CONSTRAINT UQ_Creators_Slug UNIQUE (Slug),
    CONSTRAINT FK_Creators_Users FOREIGN KEY (UserID) REFERENCES dbo.Users (UserID),
    CONSTRAINT FK_Creators_Categories FOREIGN KEY (CategoryID) REFERENCES dbo.Categories (CategoryID),
    CONSTRAINT CK_Creators_Slug CHECK (Slug NOT LIKE N'%[^a-z0-9-]%' AND LEN(Slug) >= 3)
);
GO

/* ---------------------------------------------------------------------
   Абонаментни нива, абонаменти и плащания
   --------------------------------------------------------------------- */

CREATE TABLE dbo.Tiers
(
    TierID       INT IDENTITY(1,1) NOT NULL,
    CreatorID    INT               NOT NULL,
    Name         NVARCHAR(50)      NOT NULL,
    MonthlyPrice DECIMAL(10,2)     NOT NULL,
    Benefits     NVARCHAR(500)     NULL,
    MaxPatrons   INT               NULL,          -- NULL = без лимит
    CreatedAt    DATETIME2(0)      NOT NULL CONSTRAINT DF_Tiers_CreatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Tiers PRIMARY KEY (TierID),
    CONSTRAINT UQ_Tiers_Creator_Name UNIQUE (CreatorID, Name),
    CONSTRAINT FK_Tiers_Creators FOREIGN KEY (CreatorID) REFERENCES dbo.Creators (CreatorID),
    CONSTRAINT CK_Tiers_Price CHECK (MonthlyPrice BETWEEN 1.00 AND 500.00),
    CONSTRAINT CK_Tiers_MaxPatrons CHECK (MaxPatrons IS NULL OR MaxPatrons > 0)
);
GO

/*  Абонаментът реализира връзката много към много между Users и Tiers.
    EndDate е датата, до която патронът има достъп:
      Active    -> EndDate = NULL
      Cancelled -> EndDate = край на платения период
      Unpaid    -> EndDate = дата на неуспешното плащане               */
CREATE TABLE dbo.Subscriptions
(
    SubscriptionID  INT IDENTITY(1,1) NOT NULL,
    UserID          INT               NOT NULL,
    TierID          INT               NOT NULL,
    StartDate       DATE              NOT NULL CONSTRAINT DF_Subscriptions_StartDate DEFAULT (CAST(SYSDATETIME() AS DATE)),
    EndDate         DATE              NULL,
    Status          NVARCHAR(20)      NOT NULL CONSTRAINT DF_Subscriptions_Status DEFAULT (N'Active'),
    NextBillingDate DATE              NULL,
    CONSTRAINT PK_Subscriptions PRIMARY KEY (SubscriptionID),
    CONSTRAINT FK_Subscriptions_Users FOREIGN KEY (UserID) REFERENCES dbo.Users (UserID),
    CONSTRAINT FK_Subscriptions_Tiers FOREIGN KEY (TierID) REFERENCES dbo.Tiers (TierID),
    CONSTRAINT CK_Subscriptions_Status CHECK (Status IN (N'Active', N'Unpaid', N'Cancelled')),
    CONSTRAINT CK_Subscriptions_Dates CHECK (EndDate IS NULL OR EndDate >= StartDate),
    CONSTRAINT CK_Subscriptions_ActiveHasNoEnd CHECK
        ((Status = N'Active' AND EndDate IS NULL AND NextBillingDate IS NOT NULL)
      OR (Status <> N'Active' AND EndDate IS NOT NULL))
);
GO

CREATE TABLE dbo.Payments
(
    PaymentID       INT IDENTITY(1,1) NOT NULL,
    SubscriptionID  INT               NOT NULL,
    PaymentMethodID INT               NOT NULL,
    Amount          DECIMAL(10,2)     NOT NULL,
    FeePercent      DECIMAL(5,2)      NOT NULL CONSTRAINT DF_Payments_FeePercent DEFAULT (8.00),
    -- изчислими атрибути (derived attributes от концептуалния модел)
    FeeAmount       AS CAST(ROUND(Amount * FeePercent / 100.0, 2) AS DECIMAL(10,2)) PERSISTED,
    NetAmount       AS CAST(Amount - ROUND(Amount * FeePercent / 100.0, 2) AS DECIMAL(10,2)) PERSISTED,
    PaymentDate     DATETIME2(0)      NOT NULL CONSTRAINT DF_Payments_PaymentDate DEFAULT (SYSDATETIME()),
    Status          NVARCHAR(20)      NOT NULL CONSTRAINT DF_Payments_Status DEFAULT (N'Succeeded'),
    CONSTRAINT PK_Payments PRIMARY KEY (PaymentID),
    CONSTRAINT FK_Payments_Subscriptions FOREIGN KEY (SubscriptionID) REFERENCES dbo.Subscriptions (SubscriptionID),
    CONSTRAINT FK_Payments_PaymentMethods FOREIGN KEY (PaymentMethodID) REFERENCES dbo.PaymentMethods (PaymentMethodID),
    CONSTRAINT CK_Payments_Amount CHECK (Amount > 0),
    CONSTRAINT CK_Payments_FeePercent CHECK (FeePercent BETWEEN 0 AND 20),
    CONSTRAINT CK_Payments_Status CHECK (Status IN (N'Succeeded', N'Failed', N'Refunded'))
);
GO

/* ---------------------------------------------------------------------
   Съдържание и ангажираност
   --------------------------------------------------------------------- */

CREATE TABLE dbo.Posts
(
    PostID      INT IDENTITY(1,1) NOT NULL,
    CreatorID   INT               NOT NULL,
    Title       NVARCHAR(200)     NOT NULL,
    Content     NVARCHAR(MAX)     NULL,
    PostType    NVARCHAR(20)      NOT NULL,
    IsPublic    BIT               NOT NULL CONSTRAINT DF_Posts_IsPublic DEFAULT (0),
    PublishedAt DATETIME2(0)      NOT NULL CONSTRAINT DF_Posts_PublishedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Posts PRIMARY KEY (PostID),
    CONSTRAINT FK_Posts_Creators FOREIGN KEY (CreatorID) REFERENCES dbo.Creators (CreatorID),
    CONSTRAINT CK_Posts_PostType CHECK (PostType IN (N'Text', N'Image', N'Video', N'Audio', N'Poll')),
    CONSTRAINT CK_Posts_Title CHECK (LEN(Title) >= 1)
);
GO

-- връзка много към много: публикации <-> абонаментни нива
CREATE TABLE dbo.PostTiers
(
    TierID INT NOT NULL,
    PostID INT NOT NULL,
    CONSTRAINT PK_PostTiers PRIMARY KEY (TierID, PostID),
    CONSTRAINT FK_PostTiers_Tiers FOREIGN KEY (TierID) REFERENCES dbo.Tiers (TierID),
    CONSTRAINT FK_PostTiers_Posts FOREIGN KEY (PostID) REFERENCES dbo.Posts (PostID) ON DELETE CASCADE
);
GO

CREATE TABLE dbo.Comments
(
    CommentID INT IDENTITY(1,1) NOT NULL,
    PostID    INT               NOT NULL,
    UserID    INT               NOT NULL,
    Text      NVARCHAR(2000)    NOT NULL,
    CreatedAt DATETIME2(0)      NOT NULL CONSTRAINT DF_Comments_CreatedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Comments PRIMARY KEY (CommentID),
    CONSTRAINT FK_Comments_Posts FOREIGN KEY (PostID) REFERENCES dbo.Posts (PostID) ON DELETE CASCADE,
    CONSTRAINT FK_Comments_Users FOREIGN KEY (UserID) REFERENCES dbo.Users (UserID),
    CONSTRAINT CK_Comments_Text CHECK (LEN(LTRIM(RTRIM(Text))) BETWEEN 1 AND 2000)
);
GO

-- връзка много към много: потребители <-> публикации (харесвания)
CREATE TABLE dbo.Likes
(
    UserID  INT          NOT NULL,
    PostID  INT          NOT NULL,
    LikedAt DATETIME2(0) NOT NULL CONSTRAINT DF_Likes_LikedAt DEFAULT (SYSDATETIME()),
    CONSTRAINT PK_Likes PRIMARY KEY (UserID, PostID),       -- едно харесване на потребител за публикация
    CONSTRAINT FK_Likes_Users FOREIGN KEY (UserID) REFERENCES dbo.Users (UserID),
    CONSTRAINT FK_Likes_Posts FOREIGN KEY (PostID) REFERENCES dbo.Posts (PostID) ON DELETE CASCADE
);
GO

PRINT N'Таблиците са създадени успешно.';
GO
