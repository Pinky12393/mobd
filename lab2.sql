
-- Генерация 1000 товаров

INSERT INTO products (seller_id, category_id, title, price)
SELECT
    (SELECT MIN(id) FROM sellers),
    categories.ids[
        1 + floor(random() * array_length(categories.ids, 1))::int
    ],
    'Товар №' || g,
    round((random() * 9000 + 1000)::numeric, 2)
FROM generate_series(1, 1000) AS g
CROSS JOIN (
    SELECT array_agg(id ORDER BY id) AS ids
    FROM categories
) AS categories
WHERE array_length(categories.ids, 1) > 0
  AND EXISTS (SELECT 1 FROM sellers);

-- Проверка количества товаров
SELECT COUNT(*) AS total_products
FROM products;

-- Просмотр первых 20 товаров
SELECT *
FROM products
LIMIT 20;


SELECT DISTINCT
    category_id AS "Категория",
    price AS "Цена"
FROM products;

SELECT id, title, price, category_id
FROM products
WHERE (price BETWEEN 2000 AND 5000)
  AND (category_id = 1 OR category_id = 2);

SELECT id, title, price
FROM products
WHERE price BETWEEN 1000 AND 3000;

SELECT id, title, category_id
FROM products
WHERE category_id IN (1, 2, 3);

SELECT id, title, price
FROM products
WHERE title ILIKE '%Товар%';

SELECT id, title, price
FROM products
WHERE price IS NULL;

SELECT id, title, category_id, price
FROM products
ORDER BY category_id ASC, price DESC;

SELECT id, title, price
FROM products
ORDER BY id
LIMIT 20 OFFSET 40;