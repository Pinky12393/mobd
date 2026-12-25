-- Лабораторная работа: аналитические запросы с оконными функциями
-- СУБД: PostgreSQL. Структура таблиц взята из lab1.sql.
-- Перед выполнением необходимо создать таблицы и заполнить их данными.
-- Все запросы независимы: их можно запускать по одному.
-- Выручка в этой работе = quantity * unit_price из order_items.
-- Учитываются все заказы: в lab1.sql не определены допустимые статусы
-- оплаты и заказа. Поэтому расчёт отражает стоимость заказанных товаров,
-- а не подтверждённые денежные поступления.
-- Запросы только читают данные, не изменяя содержимое таблиц.

-- =====================================================================
-- ЗАДАНИЕ 1. Рейтинг товаров по цене внутри каждой категории
-- =====================================================================

SELECT
    c.name AS category,
    p.title AS product,
    p.price,
    ROW_NUMBER() OVER (
        PARTITION BY p.category_id
        ORDER BY p.price DESC, p.id
    ) AS row_num,
    RANK() OVER (
        PARTITION BY p.category_id
        ORDER BY p.price DESC
    ) AS rank_num,
    DENSE_RANK() OVER (
        PARTITION BY p.category_id
        ORDER BY p.price DESC
    ) AS dense_rank_num
FROM products p
JOIN categories c ON p.category_id = c.id
ORDER BY c.name, p.price DESC, p.id;

-- Разбор:
-- FROM products p: выбираем товары; p — сокращённое имя таблицы.
-- JOIN categories c: получаем название категории по внешнему ключу.
-- OVER: определяет окно, в котором работает функция.
-- PARTITION BY: разделяет строки по категориям. В каждой категории
-- нумерация начинается заново.
-- ORDER BY p.price DESC внутри OVER: от дорогих товаров к дешёвым.
-- ROW_NUMBER(): уникальный номер каждой строки. При равной цене
-- дополнительная сортировка по p.id задаёт однозначный порядок.
-- RANK(): одинаковые цены получают одинаковый ранг, после совпадений
-- образуется пропуск в нумерации.
-- DENSE_RANK(): одинаковые цены получают одинаковый ранг без пропусков.
-- В RANK и DENSE_RANK не добавляем p.id в сортировку, иначе равные
-- цены перестанут считаться равными по набору полей сортировки.
-- Внешний ORDER BY определяет порядок вывода результата.
--
-- Пример для одной категории:
-- price  | row_num | rank_num | dense_rank_num
-- 10000  |    1    |    1     |      1
--  8000  |    2    |    2     |      2
--  8000  |    3    |    2     |      2
--  5000  |    4    |    4     |      3

-- =====================================================================
-- ЗАДАНИЕ 2. Три самых дорогих товара каждой категории
-- =====================================================================

WITH ranked_products AS (
    SELECT
        c.name AS category,
        p.title AS product,
        p.price,
        ROW_NUMBER() OVER (
            PARTITION BY p.category_id
            ORDER BY p.price DESC, p.id
        ) AS row_num
    FROM products p
    JOIN categories c ON p.category_id = c.id
)
SELECT
    category,
    product,
    price,
    row_num
FROM ranked_products
WHERE row_num <= 3
ORDER BY category, row_num;

-- Разбор:
-- WITH ranked_products AS (...): создаём CTE (Common Table Expression),
-- именованный промежуточный результат в рамках одного запроса.
-- Внутри CTE нумеруем товары каждой категории по убыванию цены.
-- Во внешнем запросе WHERE row_num <= 3 оставляет первые три строки.
-- Нельзя фильтровать по оконной функции непосредственно в WHERE того
-- же уровня запроса, так как WHERE выполняется раньше оконных функций.
-- ROW_NUMBER позволяет вывести не более трёх товаров в категории.
-- При равных ценах выбираем товар с меньшим id первым.
-- Если товаров меньше трёх, будут выведены все имеющиеся товары.

-- =====================================================================
-- ЗАДАНИЕ 3. Нарастающий итог выручки по дням
-- =====================================================================

WITH daily_revenue AS (
    SELECT
        o.created_at::date AS sale_date,
        SUM(oi.quantity * oi.unit_price) AS revenue
    FROM orders o
    JOIN order_items oi ON o.id = oi.order_id
    GROUP BY o.created_at::date
)
SELECT
    sale_date,
    revenue,
    SUM(revenue) OVER (
        ORDER BY sale_date
        ROWS BETWEEN UNBOUNDED PRECEDING AND CURRENT ROW
    ) AS cumulative_revenue
FROM daily_revenue
ORDER BY sale_date;

-- Разбор:
-- created_at::date: преобразуем timestamp в дату, отбрасывая время.
-- JOIN order_items: получаем товарные позиции каждого заказа.
-- quantity * unit_price: стоимость позиции с учётом количества.
-- Используем цену в момент заказа (unit_price), а не текущую price.
-- GROUP BY: объединяем позиции по датам создания заказов.
-- Обычная SUM внутри CTE рассчитывает выручку каждого дня.
-- SUM(revenue) OVER: суммирует дневную выручку без объединения строк.
-- ORDER BY sale_date: накапливаем сумму в хронологическом порядке.
-- ROWS BETWEEN: задаёт границы окна по строкам.
-- UNBOUNDED PRECEDING: от самой первой строки окна.
-- CURRENT ROW: до текущей строки включительно.
-- PARTITION BY отсутствует, поэтому все дни образуют одно окно.
-- Здесь выводятся даты, в которые были позиции заказов.
-- Дни без заказов не влияют на накопленную сумму.
--
-- Пример:
-- sale_date  | revenue | cumulative_revenue
-- 2026-12-01 |  10000  | 10000
-- 2026-12-02 |  15000  | 25000
-- 2026-12-03 |   8000  | 33000

-- =====================================================================
-- ЗАДАНИЕ 4. Доля выручки каждого продавца в выручке категории
-- =====================================================================

WITH seller_revenue AS (
    SELECT
        p.category_id,
        p.seller_id,
        SUM(oi.quantity * oi.unit_price) AS revenue
    FROM order_items oi
    JOIN products p ON oi.product_id = p.id
    GROUP BY p.category_id, p.seller_id
)
SELECT
    c.name AS category,
    s.store_name AS seller,
    sr.revenue,
    SUM(sr.revenue) OVER (
        PARTITION BY sr.category_id
    ) AS category_revenue,
    ROUND(
        100.0 * sr.revenue / NULLIF(
            SUM(sr.revenue) OVER (PARTITION BY sr.category_id), 0
        ), 2
    ) AS revenue_share_percent
FROM seller_revenue sr
JOIN categories c ON sr.category_id = c.id
JOIN sellers s ON sr.seller_id = s.id
ORDER BY c.name, sr.revenue DESC, sr.seller_id;

-- Разбор:
-- order_items соединяем с products, чтобы узнать категорию и продавца.
-- GROUP BY category_id, seller_id: одна строка на продавца в категории.
-- SUM(sr.revenue) OVER (PARTITION BY sr.category_id): общая выручка
-- всех продавцов одной категории. Результат повторяется в каждой строке
-- этой категории, но строки продавцов не объединяются.
-- JOIN categories и JOIN sellers: добавляем читаемые названия.
-- Доля = выручка продавца / общая выручка категории * 100.
-- NULLIF(x, 0): возвращает NULL, если x = 0, защищая от деления на ноль.
-- ROUND(..., 2): округляет долю до двух знаков после запятой.
-- Запрос учитывает продавцов, у которых есть позиции заказов в категории.
-- Если продавец работает в нескольких категориях, его доля вычисляется
-- отдельно для каждой категории.
--
-- Пример:
-- category | seller | revenue | category_revenue | revenue_share_percent
-- Одежда   | A      |  50000  |     100000       | 50.00
-- Одежда   | B      |  30000  |     100000       | 30.00
-- Одежда   | C      |  20000  |     100000       | 20.00

-- =====================================================================
-- ЗАДАНИЕ 5. LAG и LEAD: сравнение выручки соседних календарных дней
-- =====================================================================

WITH daily_revenue AS (
    SELECT
        o.created_at::date AS sale_date,
        SUM(oi.quantity * oi.unit_price) AS revenue
    FROM orders o
    JOIN order_items oi ON o.id = oi.order_id
    GROUP BY o.created_at::date
),
calendar AS (
    SELECT generate_series(
        MIN(sale_date)::timestamp,
        MAX(sale_date)::timestamp,
        INTERVAL '1 day'
    )::date AS sale_date
    FROM daily_revenue
),
comparison AS (
    SELECT
        c.sale_date,
        COALESCE(d.revenue, 0) AS revenue,
        LAG(COALESCE(d.revenue, 0)) OVER (
            ORDER BY c.sale_date
        ) AS previous_revenue,
        LEAD(COALESCE(d.revenue, 0)) OVER (
            ORDER BY c.sale_date
        ) AS next_revenue
    FROM calendar c
    LEFT JOIN daily_revenue d ON c.sale_date = d.sale_date
)
SELECT
    sale_date,
    revenue,
    previous_revenue,
    next_revenue,
    revenue - previous_revenue AS revenue_growth,
    ROUND(
        100.0 * (revenue - previous_revenue) /
        NULLIF(previous_revenue, 0), 2
    ) AS growth_percent,
    next_revenue - revenue AS next_day_growth
FROM comparison
ORDER BY sale_date;

-- Разбор:
-- daily_revenue: рассчитываем выручку по датам создания заказов.
-- calendar: формируем непрерывный ряд дат от первого до последнего
-- дня с позициями заказов при помощи generate_series.
-- LEFT JOIN: сохраняем в результате даже даты без заказов.
-- COALESCE(d.revenue, 0): заменяем отсутствующую выручку на ноль.
-- Это необходимо, потому что LAG и LEAD работают с соседними строками,
-- а не с календарными датами сами по себе.
-- LAG(revenue) получает выручку предыдущего дня (смещение по умолчанию 1).
-- LEAD(revenue) получает выручку следующего дня (смещение по умолчанию 1).
-- revenue - previous_revenue: абсолютный прирост относительно вчера.
-- (revenue - previous_revenue) / previous_revenue * 100: прирост в %.
-- NULLIF предотвращает деление на ноль. Если вчера выручка равна нулю,
-- процентный прирост не определён и возвращается NULL.
-- next_revenue - revenue: изменение выручки следующего дня к текущему.
-- У первой даты LAG возвращает NULL, у последней даты LEAD — NULL.
--
-- Пример:
-- date       | revenue | previous | next  | growth | growth_percent
-- 2026-12-01 | 10000   | NULL     | 15000 | NULL   | NULL
-- 2026-12-02 | 15000   | 10000    | 8000  | 5000   | 50.00
-- 2026-12-03 |  8000   | 15000    | NULL  | -7000  | -46.67

-- =====================================================================
-- ЗАДАНИЕ 6. Решение задачи 4 двумя способами
-- =====================================================================

-- СПОСОБ 1. Оконная функция SUM OVER

WITH seller_revenue AS (
    SELECT
        p.category_id,
        p.seller_id,
        SUM(oi.quantity * oi.unit_price) AS revenue
    FROM order_items oi
    JOIN products p ON oi.product_id = p.id
    GROUP BY p.category_id, p.seller_id
)
SELECT
    c.name AS category,
    s.store_name AS seller,
    sr.revenue,
    SUM(sr.revenue) OVER (
        PARTITION BY sr.category_id
    ) AS category_revenue,
    ROUND(
        100.0 * sr.revenue / NULLIF(
            SUM(sr.revenue) OVER (PARTITION BY sr.category_id), 0
        ), 2
    ) AS revenue_share_percent
FROM seller_revenue sr
JOIN categories c ON sr.category_id = c.id
JOIN sellers s ON sr.seller_id = s.id
ORDER BY c.name, sr.revenue DESC, sr.seller_id;

-- Сначала GROUP BY формирует выручку продавцов по категориям.
-- Затем SUM OVER рассчитывает общий итог категории для каждой строки,
-- сохраняя детализацию по продавцам.

-- СПОСОБ 2. Обычная группировка GROUP BY без оконных функций

WITH seller_revenue AS (
    SELECT
        p.category_id,
        p.seller_id,
        SUM(oi.quantity * oi.unit_price) AS revenue
    FROM order_items oi
    JOIN products p ON oi.product_id = p.id
    GROUP BY p.category_id, p.seller_id
),
category_totals AS (
    SELECT
        category_id,
        SUM(revenue) AS category_revenue
    FROM seller_revenue
    GROUP BY category_id
)
SELECT
    c.name AS category,
    s.store_name AS seller,
    sr.revenue,
    ct.category_revenue,
    ROUND(
        100.0 * sr.revenue / NULLIF(ct.category_revenue, 0), 2
    ) AS revenue_share_percent
FROM seller_revenue sr
JOIN category_totals ct ON sr.category_id = ct.category_id
JOIN categories c ON sr.category_id = c.id
JOIN sellers s ON sr.seller_id = s.id
ORDER BY c.name, sr.revenue DESC, sr.seller_id;

-- Разбор второго способа:
-- seller_revenue: вычисляем выручку каждого продавца в категории.
-- category_totals: повторно группируем данные, теперь только по категории.
-- В результате второго GROUP BY остаётся одна строка на категорию.
-- JOIN category_totals возвращает общий итог к каждой строке продавца.
-- Далее вычисляется та же доля, что и в первом способе.
--
-- Сравнение:
-- Оба способа возвращают одинаковый результат и одинаковые столбцы.
-- Оконная функция требует одного CTE и не требует дополнительного
-- соединения с итогами категорий. GROUP BY требует второго CTE и JOIN.
-- Оконная функция удобнее, поскольку сохраняет строки продавцов,
-- одновременно позволяя вычислить агрегат по всей категории.
-- Это делает запрос более компактным. Однако скорость выполнения
-- зависит от объёма данных и плана запроса, а не только от длины кода.

-- =====================================================================
-- ВЫВОД
-- =====================================================================
-- ROW_NUMBER, RANK, DENSE_RANK используются для ранжирования строк.
-- SUM OVER позволяет вычислять общие и накопленные значения без потери
-- детализации. LAG и LEAD позволяют обращаться к соседним строкам.
-- PARTITION BY разделяет строки на независимые окна, а ORDER BY внутри
-- OVER задаёт порядок обработки строк в окне. Обычная группировка
-- объединяет строки, в отличие от оконных функций.
