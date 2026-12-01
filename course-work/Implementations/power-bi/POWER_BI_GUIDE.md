# Power BI доклад – ръководство

Докладът чете данните от склада от данни **PatreonDW**. Преди да започнете, скриптовете от `database` и `data-warehouse` трябва да са изпълнени.

Файлове в тази папка:

- `Patreon_Report.pbip` + папките `Patreon_Report.SemanticModel` и `Patreon_Report.Report` – готовият доклад като Power BI Project (модел, връзки, мерки и 3 страници с визуализации);
- `measures.dax` – всички DAX мерки (същите като в модела);
- `patreon-theme.json` – цветова тема на доклада (вече е вградена в проекта).

---

## Вариант А (препоръчителен): отваряне на готовия проект

1. Отворете **Power BI Desktop** (версия от септември 2026 или по-нова) → **File → Open report → Browse reports**.
2. В долния десен ъгъл на прозореца за избор сменете типа файл на **Power BI project files (\*.pbip)** и изберете `Patreon_Report.pbip`.
3. Докладът се отваря без данни. Натиснете **Home → Refresh**.
4. При въпрос за достъп до SQL Server изберете **Windows → Use my current credentials → Connect**. Ако се появи предупреждение за криптиране, натиснете **OK**.
5. След зареждането трите страници – „Приходи“, „Абонаменти“ и „Ангажираност“ – се попълват с данни.
6. Запазете с **Ctrl + S**. По желание направете и `.pbix` копие: **File → Save as** → тип **Power BI file (\*.pbix)**.

Ако сървърът ви не е `localhost`: **Home → Transform data → Edit parameters** → сменете `Server` (и при нужда `Database`) → **OK** → **Apply changes**.

Ако проектът не се отвори или някоя визуализация покаже грешка, използвайте Вариант Б по-долу – той изгражда същия доклад ръчно.

---

## Вариант Б: ръчно изграждане

## 1. Свързване към склада от данни

1. Отворете **Power BI Desktop** → **Blank report**.
2. **Home → Get data → SQL Server**.
3. **Server:** `localhost` (или `.`), **Database:** `PatreonDW`, **Data Connectivity mode:** `Import` → **OK**.
4. При въпрос за вход изберете **Windows → Use my current credentials → Connect**. Ако се появи предупреждение за криптиране, натиснете **OK**.
5. В Navigator отметнете всичките 11 таблици: `DimCategory`, `DimCountry`, `DimCreator`, `DimDate`, `DimPatron`, `DimPaymentMethod`, `DimPostType`, `DimTier`, `FactEngagement`, `FactPayments`, `FactSubscriptions` → **Load**.

## 2. Връзки (модел)

Отворете изгледа **Model** (третата иконка вляво). Power BI сам създава връзките с еднакви имена (`PatronKey`, `CreatorKey` …). Проверете ги и добавете липсващите, като плъзнете колоната от таблицата факти върху ключа на измерението:

| Таблица факти | Колона | Измерение | Активна |
| :--- | :--- | :--- | :--- |
| FactPayments | DateKey | DimDate[DateKey] | да |
| FactPayments | PatronKey, CountryKey, CreatorKey, CategoryKey, TierKey, PaymentMethodKey | съответното измерение | да |
| FactSubscriptions | **StartDateKey** | DimDate[DateKey] | да |
| FactSubscriptions | **EndDateKey** | DimDate[DateKey] | **не** (пунктир) |
| FactSubscriptions | PatronKey, CountryKey, CreatorKey, CategoryKey, TierKey | съответното измерение | да |
| FactEngagement | **PublishDateKey** | DimDate[DateKey] | да |
| FactEngagement | CreatorKey, CategoryKey, PostTypeKey | съответното измерение | да |

Всички връзки са **Many to one (\*:1)** с **Single** посока на филтриране. Втората връзка между FactSubscriptions и DimDate по `EndDateKey` автоматично става неактивна – така трябва; мярката `Ended Subscriptions` я включва с `USERELATIONSHIP`.

## 3. Настройка на таблицата за дати

1. В изгледа **Table** изберете `DimDate`.
2. **Table tools → Mark as date table** → колона `FullDate` → **OK**.
3. Изберете колоната `MonthName` → **Column tools → Sort by column → Month**.
4. Изберете `DayName` → **Sort by column → DayOfWeek**.

## 4. Мерки

1. **Home → Enter data** → име на таблицата `_Measures` → **Load**.
2. Десен бутон върху `_Measures` → **New measure** → поставете една формула от `measures.dax` → **Enter**. Повторете за всяка мярка.
3. Форматиране (**Measure tools**): мерките за пари → **Currency, €**, 2 знака; мерките с `%` → **Percentage**, 1 знак.
4. Изтрийте колоната `Column1` от `_Measures` – таблицата ще остане само с мерките и ще се премести най-горе.

## 5. Тема

**View → Themes → Browse for themes** → изберете `patreon-theme.json`.

## 6. Страници и визуализации

### Страница 1 – „Приходи“

| Визуализация | Настройки |
| :--- | :--- |
| 4 × **Card** | `Gross Revenue`, `Platform Fees`, `Creator Payouts`, `ARPU` |
| **Line and clustered column chart** | X: `DimDate[YearMonth]`; колони: `Gross Revenue`; линия: `Paying Patrons` |
| **Clustered bar chart** | Y: `DimCategory[Category]`; X: `Creator Payouts` |
| **Donut chart** | Legend: `DimPaymentMethod[PaymentMethod]`; Values: `Successful Payments` |
| **Map** (или Clustered bar, ако картите са изключени) | Location: `DimCountry[Country]`; Bubble size: `Gross Revenue` |
| **Slicer** | `DimDate[Year]` (стил Tile) |

### Страница 2 – „Абонаменти“

| Визуализация | Настройки |
| :--- | :--- |
| 3 × **Card** | `Current Active Patrons`, `Avg Duration (months)`, `Churn Rate %` |
| **Clustered column chart** | X: `DimDate[YearMonth]`; Y: `New Subscriptions` и `Ended Subscriptions` |
| **Line chart** | X: `DimDate[YearMonth]`; Y: `Active Subscriptions` |
| **Stacked bar chart** | Y: `DimTier[PriceBand]`; X: `New Subscriptions`; Legend: `FactSubscriptions[Status]` |
| **Table** | `DimCreator[PageName]`, `DimCategory[Category]`, `Current Active Patrons`, `Creator Payouts` (сортирано по приход) |
| **Slicer** | `DimCategory[Category]` |

### Страница 3 – „Ангажираност“

| Визуализация | Настройки |
| :--- | :--- |
| 3 × **Card** | `Posts`, `Avg Likes per Post`, `Avg Comments per Post` |
| **Clustered bar chart** | Y: `DimPostType[PostType]`; X: `Avg Likes per Post`; Legend: `DimPostType[Visibility]` |
| **Matrix** | Rows: `DimCategory[Category]`; Columns: `DimPostType[PostType]`; Values: `Engagement Score` (Conditional formatting → Background color) |
| **Scatter chart** | Values: `DimCreator[PageName]`; X: `Posts`; Y: `Avg Likes per Post`; Size: `Creator Payouts` |
| **Area chart** | X: `DimDate[YearMonth]`; Y: `Total Likes`, `Total Comments` |

Дайте заглавие на всяка страница (**Insert → Text box**) и смислени заглавия на визуализациите (**Format → General → Title**).

## 7. Запазване

1. **File → Save as** → `course-work/implementations/power-bi/Patreon_Report.pbix`.
2. За README направете снимка на всяка страница (**Win + Shift + S**) и я запазете в `power-bi/screenshots/` като `page1-revenue.png`, `page2-subscriptions.png`, `page3-engagement.png`.

## Обновяване на данните

При нови данни в `PatreonDB`:

```sql
USE PatreonDW;
EXEC dbo.usp_LoadDW;
```

След това в Power BI: **Home → Refresh**.
