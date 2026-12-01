/* =====================================================================
   Patreon – склад от данни (Data Warehouse)
   01. Създаване на базата PatreonDW (звездна схема)
       3 таблици факти + 8 таблици измерения
   Изисква: базата PatreonDB да е създадена и напълнена на същия сървър.
   ===================================================================== */

USE master;
GO

IF DB_ID(N'PatreonDW') IS NOT NULL
BEGIN
    ALTER DATABASE PatreonDW SET SINGLE_USER WITH ROLLBACK IMMEDIATE;
    DROP DATABASE PatreonDW;
END
GO

CREATE DATABASE PatreonDW;
GO

USE PatreonDW;
GO

/* =====================================================================
   ИЗМЕРЕНИЯ (DIMENSIONS)
   Всяко измерение има сурогатен ключ (…Key) и бизнес ключ от
   оперативната база (…ID).
   ===================================================================== */

-- Време (ключ във формат YYYYMMDD)
CREATE TABLE dbo.DimDate
(
    DateKey      INT          NOT NULL,
    FullDate     DATE         NOT NULL,
    [Day]        TINYINT      NOT NULL,
    DayOfWeek    TINYINT      NOT NULL,     -- 1 = понеделник … 7 = неделя
    DayName      NVARCHAR(10) NOT NULL,
    WeekOfYear   TINYINT      NOT NULL,
    [Month]      TINYINT      NOT NULL,
    MonthName    NVARCHAR(10) NOT NULL,
    [Quarter]    TINYINT      NOT NULL,
    [Year]       SMALLINT     NOT NULL,
    YearMonth    CHAR(7)      NOT NULL,     -- 2026-03
    IsWeekend    BIT          NOT NULL,
    CONSTRAINT PK_DimDate PRIMARY KEY (DateKey),
    CONSTRAINT UQ_DimDate_FullDate UNIQUE (FullDate)
);
GO

-- Патрон (потребител, който плаща)
CREATE TABLE dbo.DimPatron
(
    PatronKey        INT IDENTITY(1,1) NOT NULL,
    UserID           INT               NOT NULL,
    Username         NVARCHAR(30)      NOT NULL,
    AgeGroup         NVARCHAR(10)      NOT NULL,
    BirthYear        SMALLINT          NOT NULL,
    RegistrationDate DATE              NOT NULL,
    RegistrationYear SMALLINT          NOT NULL,
    IsCreator        BIT               NOT NULL,
    IsBlocked        BIT               NOT NULL,
    CONSTRAINT PK_DimPatron PRIMARY KEY (PatronKey),
    CONSTRAINT UQ_DimPatron_UserID UNIQUE (UserID)
);
GO

-- Локация (държава и континент)
CREATE TABLE dbo.DimCountry
(
    CountryKey INT IDENTITY(1,1) NOT NULL,
    CountryID  INT               NOT NULL,
    Country    NVARCHAR(100)     NOT NULL,
    Continent  NVARCHAR(50)      NOT NULL,
    CONSTRAINT PK_DimCountry PRIMARY KEY (CountryKey),
    CONSTRAINT UQ_DimCountry_CountryID UNIQUE (CountryID)
);
GO

-- Създател
CREATE TABLE dbo.DimCreator
(
    CreatorKey   INT IDENTITY(1,1) NOT NULL,
    CreatorID    INT               NOT NULL,
    PageName     NVARCHAR(100)     NOT NULL,
    Slug         NVARCHAR(100)     NOT NULL,
    CreatorSince DATE              NOT NULL,
    TierCount    INT               NOT NULL,
    CONSTRAINT PK_DimCreator PRIMARY KEY (CreatorKey),
    CONSTRAINT UQ_DimCreator_CreatorID UNIQUE (CreatorID)
);
GO

-- Категория на създателя
CREATE TABLE dbo.DimCategory
(
    CategoryKey INT IDENTITY(1,1) NOT NULL,
    CategoryID  INT               NOT NULL,
    Category    NVARCHAR(50)      NOT NULL,
    CONSTRAINT PK_DimCategory PRIMARY KEY (CategoryKey),
    CONSTRAINT UQ_DimCategory_CategoryID UNIQUE (CategoryID)
);
GO

-- Абонаментно ниво
CREATE TABLE dbo.DimTier
(
    TierKey        INT IDENTITY(1,1) NOT NULL,
    TierID         INT               NOT NULL,
    TierName       NVARCHAR(50)      NOT NULL,
    CreatorPage    NVARCHAR(100)     NOT NULL,
    MonthlyPrice   DECIMAL(10,2)     NOT NULL,
    PriceBand      NVARCHAR(20)      NOT NULL,     -- ценови диапазон
    TierLevel      TINYINT           NOT NULL,     -- 1 = най-евтиното ниво на създателя
    HasPatronLimit BIT               NOT NULL,
    CONSTRAINT PK_DimTier PRIMARY KEY (TierKey),
    CONSTRAINT UQ_DimTier_TierID UNIQUE (TierID)
);
GO

-- Метод на плащане
CREATE TABLE dbo.DimPaymentMethod
(
    PaymentMethodKey INT IDENTITY(1,1) NOT NULL,
    PaymentMethodID  INT               NOT NULL,
    PaymentMethod    NVARCHAR(50)      NOT NULL,
    CONSTRAINT PK_DimPaymentMethod PRIMARY KEY (PaymentMethodKey),
    CONSTRAINT UQ_DimPaymentMethod_ID UNIQUE (PaymentMethodID)
);
GO

-- Тип и видимост на публикацията
CREATE TABLE dbo.DimPostType
(
    PostTypeKey INT IDENTITY(1,1) NOT NULL,
    PostType    NVARCHAR(20)      NOT NULL,     -- Text, Image, Video, Audio, Poll
    Visibility  NVARCHAR(20)      NOT NULL,     -- Public / Patrons only
    CONSTRAINT PK_DimPostType PRIMARY KEY (PostTypeKey),
    CONSTRAINT UQ_DimPostType UNIQUE (PostType, Visibility)
);
GO

/* =====================================================================
   ТАБЛИЦИ ФАКТИ (FACTS)
   ===================================================================== */

-- Плащания: един ред = едно плащане (приходи и комисиони)
CREATE TABLE dbo.FactPayments
(
    PaymentID        INT           NOT NULL,     -- бизнес ключ на плащането
    DateKey          INT           NOT NULL,
    PatronKey        INT           NOT NULL,
    CountryKey       INT           NOT NULL,
    CreatorKey       INT           NOT NULL,
    CategoryKey      INT           NOT NULL,
    TierKey          INT           NOT NULL,
    PaymentMethodKey INT           NOT NULL,
    SubscriptionID   INT           NOT NULL,     -- дегенерирано измерение
    PaymentStatus    NVARCHAR(20)  NOT NULL,
    IsSuccessful     BIT           NOT NULL,
    GrossAmount      DECIMAL(10,2) NOT NULL,
    FeeAmount        DECIMAL(10,2) NOT NULL,
    NetAmount        DECIMAL(10,2) NOT NULL,
    CONSTRAINT PK_FactPayments PRIMARY KEY (PaymentID),
    CONSTRAINT FK_FactPayments_Date          FOREIGN KEY (DateKey)          REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactPayments_Patron        FOREIGN KEY (PatronKey)        REFERENCES dbo.DimPatron (PatronKey),
    CONSTRAINT FK_FactPayments_Country       FOREIGN KEY (CountryKey)       REFERENCES dbo.DimCountry (CountryKey),
    CONSTRAINT FK_FactPayments_Creator       FOREIGN KEY (CreatorKey)       REFERENCES dbo.DimCreator (CreatorKey),
    CONSTRAINT FK_FactPayments_Category      FOREIGN KEY (CategoryKey)      REFERENCES dbo.DimCategory (CategoryKey),
    CONSTRAINT FK_FactPayments_Tier          FOREIGN KEY (TierKey)          REFERENCES dbo.DimTier (TierKey),
    CONSTRAINT FK_FactPayments_PaymentMethod FOREIGN KEY (PaymentMethodKey) REFERENCES dbo.DimPaymentMethod (PaymentMethodKey)
);
GO

-- Абонаменти: един ред = един абонамент (нови, прекратени, активни, продължителност)
CREATE TABLE dbo.FactSubscriptions
(
    SubscriptionID INT           NOT NULL,       -- бизнес ключ на абонамента
    StartDateKey   INT           NOT NULL,
    EndDateKey     INT           NULL,           -- NULL = активен абонамент
    PatronKey      INT           NOT NULL,
    CountryKey     INT           NOT NULL,
    CreatorKey     INT           NOT NULL,
    CategoryKey    INT           NOT NULL,
    TierKey        INT           NOT NULL,
    [Status]       NVARCHAR(20)  NOT NULL,       -- Active / Unpaid / Cancelled
    IsActive       BIT           NOT NULL,
    IsChurned      BIT           NOT NULL,       -- прекратен или неплатен
    DurationMonths INT           NOT NULL,
    MonthlyPrice   DECIMAL(10,2) NOT NULL,
    PaymentsCount  INT           NOT NULL,
    TotalPaid      DECIMAL(12,2) NOT NULL,
    CONSTRAINT PK_FactSubscriptions PRIMARY KEY (SubscriptionID),
    CONSTRAINT FK_FactSubscriptions_StartDate FOREIGN KEY (StartDateKey) REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactSubscriptions_EndDate   FOREIGN KEY (EndDateKey)   REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactSubscriptions_Patron    FOREIGN KEY (PatronKey)    REFERENCES dbo.DimPatron (PatronKey),
    CONSTRAINT FK_FactSubscriptions_Country   FOREIGN KEY (CountryKey)   REFERENCES dbo.DimCountry (CountryKey),
    CONSTRAINT FK_FactSubscriptions_Creator   FOREIGN KEY (CreatorKey)   REFERENCES dbo.DimCreator (CreatorKey),
    CONSTRAINT FK_FactSubscriptions_Category  FOREIGN KEY (CategoryKey)  REFERENCES dbo.DimCategory (CategoryKey),
    CONSTRAINT FK_FactSubscriptions_Tier      FOREIGN KEY (TierKey)      REFERENCES dbo.DimTier (TierKey)
);
GO

-- Ангажираност: един ред = една публикация (харесвания и коментари)
CREATE TABLE dbo.FactEngagement
(
    PostID             INT NOT NULL,             -- бизнес ключ на публикацията
    PublishDateKey     INT NOT NULL,
    CreatorKey         INT NOT NULL,
    CategoryKey        INT NOT NULL,
    PostTypeKey        INT NOT NULL,
    LikesCount         INT NOT NULL,
    CommentsCount      INT NOT NULL,
    CreatorReplies     INT NOT NULL,             -- коментари от самия създател
    UniqueCommenters   INT NOT NULL,
    AccessibleTiers    INT NOT NULL,             -- 0 = публична публикация
    EngagementScore    INT NOT NULL,             -- харесвания + 2 × коментари
    CONSTRAINT PK_FactEngagement PRIMARY KEY (PostID),
    CONSTRAINT FK_FactEngagement_Date     FOREIGN KEY (PublishDateKey) REFERENCES dbo.DimDate (DateKey),
    CONSTRAINT FK_FactEngagement_Creator  FOREIGN KEY (CreatorKey)     REFERENCES dbo.DimCreator (CreatorKey),
    CONSTRAINT FK_FactEngagement_Category FOREIGN KEY (CategoryKey)    REFERENCES dbo.DimCategory (CategoryKey),
    CONSTRAINT FK_FactEngagement_PostType FOREIGN KEY (PostTypeKey)    REFERENCES dbo.DimPostType (PostTypeKey)
);
GO

/* ---------------------------------------------------------------------
   Индекси върху ключовете към измеренията
   --------------------------------------------------------------------- */
CREATE INDEX IX_FactPayments_Date        ON dbo.FactPayments (DateKey) INCLUDE (GrossAmount, FeeAmount, NetAmount, IsSuccessful);
CREATE INDEX IX_FactPayments_Creator     ON dbo.FactPayments (CreatorKey);
CREATE INDEX IX_FactSubscriptions_Start  ON dbo.FactSubscriptions (StartDateKey);
CREATE INDEX IX_FactSubscriptions_End    ON dbo.FactSubscriptions (EndDateKey);
CREATE INDEX IX_FactEngagement_Date      ON dbo.FactEngagement (PublishDateKey);
GO

/* ---------------------------------------------------------------------
   Попълване на измерението за време (2024-01-01 … 2027-12-31)
   --------------------------------------------------------------------- */
SET DATEFIRST 1;   -- понеделник е първи ден от седмицата

;WITH Dates AS
(
    SELECT CAST('2024-01-01' AS DATE) AS d
    UNION ALL
    SELECT DATEADD(DAY, 1, d) FROM Dates WHERE d < '2027-12-31'
)
INSERT INTO dbo.DimDate (DateKey, FullDate, [Day], DayOfWeek, DayName, WeekOfYear, [Month], MonthName,
                         [Quarter], [Year], YearMonth, IsWeekend)
SELECT CONVERT(INT, CONVERT(CHAR(8), d, 112)),
       d,
       DAY(d),
       DATEPART(WEEKDAY, d),
       CHOOSE(DATEPART(WEEKDAY, d), N'Monday', N'Tuesday', N'Wednesday', N'Thursday', N'Friday', N'Saturday', N'Sunday'),
       DATEPART(ISO_WEEK, d),
       MONTH(d),
       CHOOSE(MONTH(d), N'January', N'February', N'March', N'April', N'May', N'June', N'July',
              N'August', N'September', N'October', N'November', N'December'),
       DATEPART(QUARTER, d),
       YEAR(d),
       CONVERT(CHAR(7), d, 120),
       CASE WHEN DATEPART(WEEKDAY, d) IN (6, 7) THEN 1 ELSE 0 END
FROM Dates
OPTION (MAXRECURSION 0);
GO

PRINT N'Складът от данни PatreonDW е създаден.';
GO
