IF DB_ID(N'kodes_retail') IS NULL
    CREATE DATABASE kodes_retail;
GO

USE kodes_retail;
GO

DROP TABLE IF EXISTS dbo.Invoice_Detail; 
DROP TABLE IF EXISTS dbo.InvoiceItem;     
DROP TABLE IF EXISTS dbo.Invoice;
DROP TABLE IF EXISTS dbo.Product;
DROP TABLE IF EXISTS dbo.Customer;
DROP TABLE IF EXISTS dbo.Country;
GO


CREATE TABLE dbo.Country (
    CountryID INT IDENTITY(1,1) NOT NULL,
    CountryName VARCHAR(100) NOT NULL,

    CONSTRAINT PK_Country PRIMARY KEY (CountryID),
    CONSTRAINT UQ_Country_CountryName UNIQUE (CountryName)
);
GO

CREATE TABLE dbo.Customer (
    CustomerID INT NOT NULL,
    PhoneNumber VARCHAR(30) NULL,

    CONSTRAINT PK_Customer PRIMARY KEY (CustomerID)
);
GO

CREATE TABLE dbo.Product (
    StockCode VARCHAR(50) NOT NULL,
    Description VARCHAR(255) NULL,
    UnitPrice DECIMAL(10,2) NULL,
    StockQuantity INT NOT NULL
        CONSTRAINT DF_Product_StockQuantity DEFAULT (0),

    CONSTRAINT PK_Product PRIMARY KEY (StockCode)
);
GO

CREATE TABLE dbo.Invoice (
    InvoiceID VARCHAR(20) NOT NULL,
    CustomerID INT NULL,
    CountryID INT NOT NULL,
    InvoiceDate DATETIME2(0) NOT NULL,
    Status VARCHAR(20) NOT NULL,

    CONSTRAINT PK_Invoice PRIMARY KEY (InvoiceID),

    CONSTRAINT FK_Invoice_Customer
        FOREIGN KEY (CustomerID)
        REFERENCES dbo.Customer(CustomerID)
        ON DELETE NO ACTION
        ON UPDATE CASCADE,

    CONSTRAINT FK_Invoice_Country
        FOREIGN KEY (CountryID)
        REFERENCES dbo.Country(CountryID)
        ON DELETE NO ACTION
        ON UPDATE CASCADE,

    CONSTRAINT CK_Invoice_Status
        CHECK (Status IN ('Completed', 'Cancelled'))
);
GO

CREATE TABLE dbo.InvoiceItem (
    InvoiceItemID BIGINT IDENTITY(1,1) NOT NULL,
    InvoiceID VARCHAR(20) NOT NULL,
    StockCode VARCHAR(50) NOT NULL,
    Quantity INT NOT NULL,
    UnitPrice DECIMAL(10,2) NOT NULL,

    CONSTRAINT PK_InvoiceItem PRIMARY KEY (InvoiceItemID),

    CONSTRAINT FK_InvoiceItem_Invoice
        FOREIGN KEY (InvoiceID)
        REFERENCES dbo.Invoice(InvoiceID)
        ON DELETE CASCADE
        ON UPDATE CASCADE,

    CONSTRAINT FK_InvoiceItem_Product
        FOREIGN KEY (StockCode)
        REFERENCES dbo.Product(StockCode)
        ON DELETE NO ACTION
        ON UPDATE CASCADE
);
GO

CREATE INDEX IX_Invoice_CustomerID ON dbo.Invoice(CustomerID);
CREATE INDEX IX_Invoice_CountryID ON dbo.Invoice(CountryID);
CREATE INDEX IX_Invoice_InvoiceDate ON dbo.Invoice(InvoiceDate);
CREATE INDEX IX_InvoiceItem_StockCode ON dbo.InvoiceItem(StockCode);
CREATE INDEX IX_InvoiceItem_InvoiceID ON dbo.InvoiceItem(InvoiceID);
GO


INSERT INTO dbo.Country (CountryName)
SELECT DISTINCT
    COALESCE(NULLIF(LTRIM(RTRIM(Country)), ''), 'Unknown')
FROM dbo.Staging;
GO

INSERT INTO dbo.Customer (CustomerID, PhoneNumber)
SELECT DISTINCT
    TRY_CONVERT(INT, NULLIF(LTRIM(RTRIM(CustomerID)), '')),
    NULL
FROM dbo.Staging
WHERE TRY_CONVERT(INT, NULLIF(LTRIM(RTRIM(CustomerID)), '')) IS NOT NULL;
GO

WITH ProductSource AS (
    SELECT
        LTRIM(RTRIM(s.StockCode)) AS StockCode,
        NULLIF(LTRIM(RTRIM(s.Description)), '') AS Description,
        ABS(TRY_CONVERT(
            DECIMAL(10,2),
            NULLIF(LTRIM(RTRIM(s.Price)), '')
        )) AS UnitPrice
    FROM dbo.Staging AS s
    WHERE NULLIF(LTRIM(RTRIM(s.StockCode)), '') IS NOT NULL
      AND LTRIM(RTRIM(s.StockCode)) NOT IN ('M', 'gift', 'BANK', 'adjust', 'DOT', 'POST', '?')
)
INSERT INTO dbo.Product (StockCode, Description, UnitPrice, StockQuantity)
SELECT
    StockCode,
    MAX(Description),
    MAX(UnitPrice),
    0
FROM ProductSource
GROUP BY StockCode;
GO

WITH InvoiceSource AS (
    SELECT
        LTRIM(RTRIM(s.Invoice)) AS InvoiceID,
        TRY_CONVERT(
            DATETIME2(0),
            NULLIF(LTRIM(RTRIM(s.InvoiceDate)), ''),
            101
        ) AS InvoiceDate,
        TRY_CONVERT(
            INT,
            NULLIF(LTRIM(RTRIM(s.CustomerID)), '')
        ) AS CustomerID,
        COALESCE(NULLIF(LTRIM(RTRIM(s.Country)), ''), 'Unknown') AS CountryName
    FROM dbo.Staging AS s
    WHERE NULLIF(LTRIM(RTRIM(s.Invoice)), '') IS NOT NULL
      AND EXISTS (
          SELECT 1
          FROM dbo.Staging AS s2
          WHERE LTRIM(RTRIM(s2.Invoice)) = LTRIM(RTRIM(s.Invoice))
            AND LTRIM(RTRIM(s2.StockCode)) NOT IN ('M', 'gift', 'bank')
            AND TRY_CONVERT(INT, NULLIF(LTRIM(RTRIM(s2.Quantity)), '')) IS NOT NULL
            AND (
                TRY_CONVERT(INT, NULLIF(LTRIM(RTRIM(s2.Quantity)), '')) >= 0
                OR LTRIM(RTRIM(s2.Invoice)) LIKE 'C%'
            )
            AND TRY_CONVERT(DECIMAL(10,2), NULLIF(LTRIM(RTRIM(s2.Price)), '')) IS NOT NULL
      )
),
InvoiceGrouped AS (
    SELECT
        InvoiceID,
        MIN(InvoiceDate) AS InvoiceDate,
        MAX(CustomerID) AS CustomerID,
        MAX(CountryName) AS CountryName
    FROM InvoiceSource
    GROUP BY InvoiceID
)
INSERT INTO dbo.Invoice
    (InvoiceID, CustomerID, CountryID, InvoiceDate, Status)
SELECT
    ig.InvoiceID,
    c.CustomerID,
    co.CountryID,
    ig.InvoiceDate,
    CASE
        WHEN ig.InvoiceID LIKE 'C%' THEN 'Cancelled'
        ELSE 'Completed'
    END
FROM InvoiceGrouped AS ig
INNER JOIN dbo.Country AS co
    ON co.CountryName = ig.CountryName
LEFT JOIN dbo.Customer AS c
    ON c.CustomerID = ig.CustomerID
WHERE ig.InvoiceDate IS NOT NULL;
GO

WITH ItemSource AS (
    SELECT
        LTRIM(RTRIM(s.Invoice)) AS InvoiceID,
        LTRIM(RTRIM(s.StockCode)) AS StockCode,
        TRY_CONVERT(INT, NULLIF(LTRIM(RTRIM(s.Quantity)), '')) AS Quantity,
        ABS(TRY_CONVERT(DECIMAL(10,2), NULLIF(LTRIM(RTRIM(s.Price)), ''))) AS UnitPrice
    FROM dbo.Staging AS s
    WHERE NULLIF(LTRIM(RTRIM(s.Invoice)), '') IS NOT NULL
      AND NULLIF(LTRIM(RTRIM(s.StockCode)), '') IS NOT NULL
      AND LTRIM(RTRIM(s.StockCode)) NOT IN ('M', 'gift', 'bank')
      AND (
          TRY_CONVERT(INT, NULLIF(LTRIM(RTRIM(s.Quantity)), '')) >= 0
          OR LTRIM(RTRIM(s.Invoice)) LIKE 'C%'
      )
),
ItemGrouped AS (
    SELECT
        InvoiceID,
        StockCode,
        SUM(Quantity) AS TotalQuantity,
        CASE
            WHEN SUM(Quantity) <> 0 THEN
                CAST(
                    SUM(CAST(Quantity AS DECIMAL(18,4)) * UnitPrice)
                    / SUM(CAST(Quantity AS DECIMAL(18,4)))
                    AS DECIMAL(10,2)
                )
            ELSE
                CAST(AVG(UnitPrice) AS DECIMAL(10,2))
        END AS CombinedUnitPrice
    FROM ItemSource
    WHERE Quantity IS NOT NULL
      AND UnitPrice IS NOT NULL
    GROUP BY InvoiceID, StockCode
)
INSERT INTO dbo.InvoiceItem
    (InvoiceID, StockCode, Quantity, UnitPrice)
SELECT
    g.InvoiceID,
    g.StockCode,
    g.TotalQuantity,
    g.CombinedUnitPrice
FROM ItemGrouped AS g
INNER JOIN dbo.Invoice AS i
    ON i.InvoiceID = g.InvoiceID
INNER JOIN dbo.Product AS p
    ON p.StockCode = g.StockCode;
GO


SELECT 'Country' AS TableName, COUNT_BIG(*) AS TotalRows FROM dbo.Country
UNION ALL
SELECT 'Customer', COUNT_BIG(*) FROM dbo.Customer
UNION ALL
SELECT 'Product', COUNT_BIG(*) FROM dbo.Product
UNION ALL
SELECT 'Invoice', COUNT_BIG(*) FROM dbo.Invoice
UNION ALL
SELECT 'InvoiceItem', COUNT_BIG(*) FROM dbo.InvoiceItem;
GO

SELECT COUNT_BIG(*) AS CustomersWithPhoneNumber
FROM dbo.Customer
WHERE PhoneNumber IS NOT NULL;
GO

SELECT Status, COUNT_BIG(*) AS InvoiceCount
FROM dbo.Invoice
GROUP BY Status;
GO

SELECT COUNT_BIG(*) AS InvoiceItemsWithoutInvoice
FROM dbo.InvoiceItem AS ii
LEFT JOIN dbo.Invoice AS i
    ON i.InvoiceID = ii.InvoiceID
WHERE i.InvoiceID IS NULL;
GO

SELECT COUNT_BIG(*) AS InvoiceItemsWithoutProduct
FROM dbo.InvoiceItem AS ii
LEFT JOIN dbo.Product AS p
    ON p.StockCode = ii.StockCode
WHERE p.StockCode IS NULL;
GO

SELECT InvoiceID, StockCode, COUNT_BIG(*) AS DuplicateCount
FROM dbo.InvoiceItem
GROUP BY InvoiceID, StockCode
HAVING COUNT_BIG(*) > 1;
GO

SELECT *
FROM dbo.Country
ORDER BY CountryID;
GO

SELECT *
FROM dbo.Customer
ORDER BY CustomerID;
GO

SELECT *
FROM dbo.Product
ORDER BY StockCode;
GO

SELECT *
FROM dbo.Invoice
ORDER BY InvoiceDate DESC, InvoiceID;
GO

SELECT *
FROM dbo.InvoiceItem
ORDER BY InvoiceItemID;
GO

SELECT
    ii.InvoiceItemID,
    ii.InvoiceID,
    ii.StockCode,
    p.Description,
    ii.Quantity,
    ii.UnitPrice,
    CAST(ii.Quantity * ii.UnitPrice AS DECIMAL(18,2)) AS LineTotal
FROM dbo.InvoiceItem AS ii
INNER JOIN dbo.Product AS p
    ON p.StockCode = ii.StockCode
ORDER BY ii.InvoiceID, ii.StockCode;
GO

SELECT
    i.InvoiceID,
    i.InvoiceDate,
    i.Status,
    i.CustomerID,
    c.PhoneNumber,
    co.CountryName
FROM dbo.Invoice AS i
LEFT JOIN dbo.Customer AS c
    ON c.CustomerID = i.CustomerID
INNER JOIN dbo.Country AS co
    ON co.CountryID = i.CountryID
ORDER BY i.InvoiceDate DESC, i.InvoiceID;
GO
