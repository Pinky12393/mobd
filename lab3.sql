
-- 1. INNER JOIN: товар — категория — продавец
SELECT
    p.id AS product_id,
    p.title AS product_name,
    c.name AS category_name,
    s.store_name AS seller_name,
    p.price
FROM products p
INNER JOIN categories c ON p.category_id = c.id
INNER JOIN sellers s ON p.seller_id = s.id;


-- 2. LEFT JOIN: товары без отзывов
SELECT
    p.id,
    p.title,
    p.price,
	r.id
FROM products p
LEFT JOIN reviews r ON p.id = r.product_id
WHERE r.id IS NULL;


-- 3. GROUP BY и агрегатные функции: количество товаров и средняя цена
-- по каждой категории (включая категории без товаров)
SELECT
    c.id,
    c.name AS category_name,
    COUNT(p.id) AS products_count,
    ROUND(AVG(p.price), 2) AS average_price
FROM categories c
LEFT JOIN products p ON c.id = p.category_id
GROUP BY c.id, c.name
ORDER BY products_count DESC;


-- 4. HAVING: продавцы с выручкой выше 100000
-- Выручка считается по позициям заказов; статусы заказов не фильтруются.
SELECT
    s.id,
    s.store_name,
    SUM(oi.quantity * oi.unit_price) AS revenue
FROM sellers s
INNER JOIN products p ON s.id = p.seller_id
INNER JOIN order_items oi ON p.id = oi.product_id
GROUP BY s.id, s.store_name
HAVING SUM(oi.quantity * oi.unit_price) > 100000
ORDER BY revenue DESC;


-- 5.1. Скалярный подзапрос: товары дороже средней цены
SELECT
    p.id AS product_id,
    p.title AS product_name,
    p.price,
    s.store_name AS seller_name
FROM products p
INNER JOIN sellers s
    ON p.seller_id = s.id
WHERE p.price > (
    SELECT AVG(price)
    FROM products
)
ORDER BY p.price DESC;


-- 5.2. Подзапрос с IN: товары из категорий «Одежда» и «Обувь»
SELECT
    p.id AS product_id,
    p.title AS product_name,
    c.name AS category_name,
    s.store_name AS seller_name,
    p.price
FROM products p
INNER JOIN categories c
    ON p.category_id = c.id
INNER JOIN sellers s
    ON p.seller_id = s.id
WHERE c.name IN ('Одежда', 'Обувь');

-- 5.3. Подзапрос с EXISTS: пользователи, оформившие хотя бы один заказ
SELECT
    u.id AS user_id,
    u.name AS user_name,
    o.id AS order_id,
    o.total_amount,
    o.status
FROM users u
INNER JOIN orders o
    ON u.id = o.user_id
WHERE EXISTS (
    SELECT 1
    FROM order_items oi
    WHERE oi.order_id = o.id
);

-- 6.1. CTE: отчёт по продавцам, количеству товаров и выручке
WITH seller_revenue AS (
    SELECT
        p.seller_id,
        SUM(oi.quantity * oi.unit_price) AS revenue
    FROM products p
    INNER JOIN order_items oi ON p.id = oi.product_id
    GROUP BY p.seller_id
),
seller_products AS (
    SELECT
        seller_id,
        COUNT(*) AS products_count
    FROM products
    GROUP BY seller_id
)
SELECT
    s.id,
    s.store_name,
    COALESCE(sp.products_count, 0) AS products_count,
    COALESCE(sr.revenue, 0) AS revenue
FROM sellers s
LEFT JOIN seller_revenue sr ON s.id = sr.seller_id
LEFT JOIN seller_products sp ON s.id = sp.seller_id
ORDER BY revenue DESC;


-- 6.2. Рекурсивный CTE: обход дерева категорий
WITH RECURSIVE category_tree AS (
    SELECT
        id,
        name,
        parent_id,
        1 AS level,
        name::TEXT AS path
    FROM categories
    WHERE parent_id IS NULL

    UNION ALL

    SELECT
        c.id,
        c.name,
        c.parent_id,
        ct.level + 1,
        ct.path || ' -> ' || c.name
    FROM categories c
    INNER JOIN category_tree ct ON c.parent_id = ct.id
)
SELECT
    id,
    name,
    parent_id,
    level,
    path
FROM category_tree
ORDER BY path;


-- 7.1. Представление: статистика по категориям
CREATE OR REPLACE VIEW v_category_statistics AS
SELECT
    c.id AS category_id,
    c.name AS category_name,
    COUNT(p.id) AS products_count,
    ROUND(AVG(p.price), 2) AS average_price,
    MIN(p.price) AS min_price,
    MAX(p.price) AS max_price
FROM categories c
LEFT JOIN products p ON c.id = p.category_id
GROUP BY c.id, c.name;

-- Обращение к первому представлению
SELECT *
FROM v_category_statistics
ORDER BY products_count DESC;


-- 7.2. Представление: выручка и ассортимент продавцов
CREATE OR REPLACE VIEW v_seller_revenue AS
SELECT
    s.id AS seller_id,
    s.store_name,
    COUNT(DISTINCT p.id) AS products_count,
    COALESCE(SUM(oi.quantity * oi.unit_price), 0) AS total_revenue
FROM sellers s
LEFT JOIN products p ON s.id = p.seller_id
LEFT JOIN order_items oi ON p.id = oi.product_id
GROUP BY s.id, s.store_name;

-- Обращение ко второму представлению
SELECT *
FROM v_seller_revenue
ORDER BY total_revenue DESC;

