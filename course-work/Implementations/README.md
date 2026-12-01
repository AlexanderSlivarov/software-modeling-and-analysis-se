# Patreon – база данни, склад от данни и аналитичен доклад

|||
|-|-|
|**Име**|Александър Сливаров|
|**Факултетен номер**|2401321058|
|**Проект**|Patreon – платформа за членства и подкрепа на създатели на съдържание|

## Описание

Проектът моделира онлайн платформа, подобна на Patreon. Създатели на съдържание (музиканти, художници, подкастъри, писатели, преподаватели) предлагат абонаментни нива с различна месечна цена, а абонатите плащат всеки месец срещу достъп до ексклузивно съдържание. Платформата удържа комисиона от 8 % от всяко плащане.

Проектът включва:

* **Концептуален модел** (Chen) и **логически модел** (Crow's Foot) – 12 таблици, 63 атрибута, 3 връзки много към много;
* **Релационна база данни** `PatreonDB` в MS SQL Server – ограничения, 5 функции, 6 съхранени процедури, 8 тригера, 4 изгледа, 14 индекса и тестови данни за януари 2025 – ноември 2026;
* **Склад от данни** `PatreonDW` – звездна схема с 3 таблици факти и 8 измерения, ETL процедура и UML диаграма;
* **Power BI доклад** – 3 страници с 18 визуализации върху данните от склада.

## Структура

```
implementations/
├── README.md
├── diagrams/
│   ├── conceptual-model-chen.drawio / .png      – концептуален модел (Chen)
│   ├── logical-model-crowsfoot.drawio / .png    – логически модел (Crow's Foot)
│   └── dw-model-uml.drawio / .png               – физически модел на склада от данни (UML)
├── database/
│   ├── 01\_create\_database.sql                   – база и таблици с PK, FK, UNIQUE, CHECK
│   ├── 02\_functions.sql                         – функции
│   ├── 03\_procedures.sql                        – съхранени процедури
│   ├── 04\_triggers.sql                          – тригери
│   ├── 05\_views\_indexes.sql                     – изгледи и индекси
│   ├── 06\_seed\_data.sql                         – тестови данни
│   └── 07\_tests.sql                             – демонстрация на всички обекти
├── data-warehouse/
│   ├── 01\_create\_dw.sql                         – склад от данни (звездна схема)
│   ├── 02\_etl.sql                               – ETL процедура usp\_LoadDW
│   └── 03\_dw\_analysis.sql                       – аналитични заявки
└── power-bi/
    ├── Patreon\_Report.pbip                      – Power BI проект (модел + доклад)
    ├── Patreon\_Report.SemanticModel/
    ├── Patreon\_Report.Report/
    ├── measures.dax                             – DAX мерки
    ├── patreon-theme.json                       – цветова тема
    └── POWER\_BI\_GUIDE.md                        – подробно ръководство
```

## Технологии

* Microsoft SQL Server 2022 / 2025 и SQL Server Management Studio (T-SQL)
* draw.io (diagrams.net) за диаграмите
* Microsoft Power BI Desktop (Power BI Project – PBIP, TMDL, PBIR)
* Git и GitHub

## Инсталация и стартиране

### Изисквания

* SQL Server 2019 или по-нова версия (Developer или Express) на локалния компютър;
* SQL Server Management Studio;
* Power BI Desktop (септември 2026 или по-нова версия) – за доклада;
* draw.io (app.diagrams.net) – само за редакция на диаграмите.

### 1\. Релационна база данни

В SSMS се свържете към `localhost` (Windows Authentication) и изпълнете поред файловете от папка `database`:

1. `01\_create\_database.sql`
2. `02\_functions.sql`
3. `03\_procedures.sql`
4. `04\_triggers.sql`
5. `05\_views\_indexes.sql`
6. `06\_seed\_data.sql`
7. `07\_tests.sql` – по желание; не променя данните

Скриптът `01` изтрива и създава базата наново, така че цялата последователност може да се пуска многократно.

### 2\. Склад от данни

Изпълнете поред файловете от папка `data-warehouse`:

1. `01\_create\_dw.sql` – създава `PatreonDW`
2. `02\_etl.sql` – създава процедурата `usp\_LoadDW` и зарежда данните
3. `03\_dw\_analysis.sql` – аналитични справки

При нови данни в `PatreonDB` складът се обновява с `EXEC PatreonDW.dbo.usp\_LoadDW;`.

### 3\. Power BI доклад

1. Отворете `power-bi/Patreon\_Report.pbip` в Power BI Desktop.
2. Натиснете **Home → Refresh**; при въпрос за достъп изберете **Windows → Use my current credentials**.
3. Ако сървърът не е `localhost`: **Transform data → Edit parameters** → променете `Server`.

Подробности има в `power-bi/POWER\_BI\_GUIDE.md`.

## Модели

### Концептуален модел (Chen)

!\[Концептуален модел](diagrams/conceptual-model-chen.png)

### Логически модел (Crow's Foot)

!\[Логически модел](diagrams/logical-model-crowsfoot.png)

### Склад от данни (UML)

!\[Склад от данни](diagrams/dw-model-uml.png)

## База данни

**Таблици:** Countries, Categories, PaymentMethods, Users, Creators, Tiers, Subscriptions, Payments, Posts, PostTiers, Comments, Likes.

**Връзки много към много:**

* Users ↔ Tiers – чрез `Subscriptions` (абонаменти);
* Posts ↔ Tiers – чрез `PostTiers` (кои нива имат достъп до публикация);
* Users ↔ Posts – чрез `Likes` (харесвания).

**Функции**

|Функция|Описание|
|-|-|
|`fn\_HasPostAccess`|дали потребител има достъп до публикация към даден момент|
|`fn\_CreatorMonthlyRevenue`|нетен приход на създател за месец|
|`fn\_CreatorActivePatrons`|брой активни абонати на създател|
|`fn\_UserAge`|възраст в навършени години|
|`fn\_TopCreatorsByRevenue`|таблична функция – топ N създатели по приход за година|

**Съхранени процедури**

|Процедура|Описание|
|-|-|
|`usp\_BecomeCreator`|създава профил на създател с първото му абонаментно ниво|
|`usp\_Subscribe`|абонира потребител за ниво и създава първото плащане|
|`usp\_ChangeTier`|сменя нивото на активен абонамент|
|`usp\_CancelSubscription`|прекратява абонамент; достъпът остава до края на платения период|
|`usp\_ProcessMonthlyBilling`|генерира месечните плащания (с възможност за симулиране на неуспешно плащане)|
|`usp\_GetCreatorReport`|отчет за създател по месеци|

**Тригери**

|Тригер|Бизнес правило|
|-|-|
|`trg\_Payments\_UpdateSubscriptionStatus`|неуспешно плащане прави абонамента „Unpaid“; успешно плащане го активира отново|
|`trg\_Payments\_PreventDelete`|плащанията не се изтриват (финансова история)|
|`trg\_Subscriptions\_Validate`|без абонамент за собствена страница, без блокирани потребители, един активен абонамент към създател, лимит на нивото|
|`trg\_Tiers\_MaxPerCreator`|най-много 10 нива на създател|
|`trg\_Posts\_CheckCreator`|блокиран потребител не може да публикува|
|`trg\_PostTiers\_SameCreator`|публикация се свързва само с нива на своя създател|
|`trg\_Comments\_CheckAccess`|коментира само потребител с достъп до публикацията|
|`trg\_Likes\_CheckAccess`|харесва само потребител с достъп до публикацията|

**Изгледи:** `vw\_ActiveSubscriptions`, `vw\_MonthlyRevenue`, `vw\_CreatorStats`, `vw\_PostEngagement`.

**Тестови данни:** 200 потребители, 30 създатели, 96 нива, 403 абонамента, 2 724 плащания, 1 757 публикации, \~1 000 коментара и \~3 000 харесвания. Данните са генерирани така, че да спазват всички ограничения и тригери.

## Склад от данни

|Таблица факти|Зърно (един ред =)|Основни мерки|
|-|-|-|
|`FactPayments`|едно плащане|брутна сума, комисиона, нетна сума, успешно ли е|
|`FactSubscriptions`|един абонамент|статус, продължителност в месеци, брой плащания, общо платено|
|`FactEngagement`|една публикация|харесвания, коментари, отговори на създателя, engagement score|

**Измерения:** `DimDate`, `DimPatron`, `DimCountry`, `DimCreator`, `DimCategory`, `DimTier`, `DimPaymentMethod`, `DimPostType`.

## Power BI доклад

|Страница|Съдържание|
|-|-|
|Приходи|брутни приходи, комисиони, нетни приходи, ARPU; приходи по месеци, категория, метод на плащане и държава|
|Абонаменти|активни абонати, нови и прекратени абонаменти, отлив (churn rate), средна продължителност, разпределение по ценови диапазон|
|Ангажираност|публикации, харесвания и коментари; публични спрямо платени публикации; категория × тип публикация|

!\[Приходи](power-bi/screenshots/page1-revenue.png)

!\[Абонаменти](power-bi/screenshots/page2-subscriptions.png)

!\[Ангажираност](power-bi/screenshots/page3-engagement.png)

## Допълнения извън задължителните изисквания

* повече от един обект от всеки вид: 5 функции, 6 процедури, 8 тригера;
* изгледи и индекси;
* реално създаден и напълнен склад от данни с ETL процедура, а не само диаграма;
* аналитични SQL заявки върху склада от данни;
* скрипт с тестове, който демонстрира всяко бизнес правило;
* Power BI доклад като Power BI Project (PBIP) – подходящ за Git, с 3 страници, 18 визуализации, 21 DAX мерки и собствена тема.

