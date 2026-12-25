-- Лабораторная работа № 6
-- Современные возможности PostgreSQL и оптимизация запросов
-- Выполнять в базе маркетплейса после lab1.sql.
-- Скрипт не удаляет данные предыдущих лабораторных.

-- ==============================================================
-- ЗАДАНИЕ 1. Характеристики товаров в JSONB
-- ==============================================================

alter table products add column if not exists attributes jsonb;

-- Создаем отдельные данные для эксперимента.
-- 60 000 товаров: одежда, смартфоны и книги.
-- Данные детерминированы; повторный запуск не дублирует этот набор.

insert into users (name, email, phone, role)
values ('Продавец ЛР6', 'lab6_seller@example.test',
        'lab6_demo_phone', 'seller')
on conflict (email) do nothing;

insert into sellers (user_id, store_name)
select id, 'Магазин ЛР6'
from users
where email = 'lab6_seller@example.test'
on conflict (store_name) do nothing;

insert into categories (name)
values ('ЛР6 Одежда'), ('ЛР6 Смартфоны'), ('ЛР6 Книги')
on conflict (name) do nothing;

with ids as (
    select
        max(id) filter (where name = 'ЛР6 Одежда') as clothes_id,
        max(id) filter (where name = 'ЛР6 Смартфоны') as phones_id,
        max(id) filter (where name = 'ЛР6 Книги') as books_id
    from categories
)
insert into products
    (seller_id, category_id, title, description, price, attributes)
select
    s.id,
    case
        when g % 100 = 0 then ids.phones_id
        when g % 100 = 1 then ids.books_id
        else ids.clothes_id
    end,
    'Товар ЛР6 ' || g,
    'lab6-demo-data-v1',
    case
        when g % 100 = 0 then 2000 + (g % 600) * 10
        when g % 100 = 1 then 1000 + g % 1500
        else 7000 + g % 3000
    end,
    case
        when g % 100 = 0 then jsonb_build_object(
            'color', case when g % 1000 = 0
                          then 'black' else 'silver' end,
            'screen_inches', 6.5,
            'memory_gb', 128
        )
        when g % 100 = 1 then jsonb_build_object(
            'pages', 100 + g % 400,
            'cover', 'hardcover'
        )
        else jsonb_build_object(
            'color', case when g % 2 = 0
                          then 'blue' else 'beige' end,
            'size', case when g % 3 = 0 then 'M' else 'L' end,
            'material', 'cotton'
        )
    end
from generate_series(1, 60000) as g
cross join ids
cross join sellers s
where s.store_name = 'Магазин ЛР6'
  and not exists (
      select 1 from products
      where description = 'lab6-demo-data-v1'
  );

-- Проверяем наполненность трех тестовых категорий.
select c.name, count(*) as products_count
from products p
join categories c on c.id = p.category_id
where p.description = 'lab6-demo-data-v1'
group by c.name
order by c.name;

-- Пример одного JSONB-документа из каждой категории.
select distinct on (c.name)
       c.name, p.title, p.attributes
from products p
join categories c on c.id = p.category_id
where p.description = 'lab6-demo-data-v1'
order by c.name, p.id;

-- ==============================================================
-- ЗАДАНИЕ 2. Запросы к JSONB
-- ==============================================================

-- -> возвращает значение в формате JSONB.
-- ->> возвращает то же значение в формате text.
select title,
       attributes -> 'screen_inches' as screen_json,
       attributes ->> 'screen_inches' as screen_text,
       pg_typeof(attributes -> 'screen_inches') as json_type,
       pg_typeof(attributes ->> 'screen_inches') as text_type
from products
where attributes ? 'screen_inches'
order by id
limit 5;

-- @> проверяет, содержится ли фрагмент в JSONB-документе.
select id, title, attributes ->> 'color' as color, price
from products
where attributes @> '{"color": "black"}'::jsonb
order by id
limit 5;

-- ==============================================================
-- ЗАДАНИЕ 3. Планы выполнения без новых индексов
-- ==============================================================

-- Удаляем только индексы, создаваемые нашей лабораторной:
-- это позволяет повторить сравнение при повторном запуске.
drop index if exists idx_lab6_products_category_price;
drop index if exists idx_lab6_products_price;
drop index if exists idx_lab6_products_attributes;

-- Обновляем статистику планировщика после массового наполнения.
analyze products;

-- Запрос 1 из ЛР2: фильтрация по цене и двум категориям.
-- ID категорий получаем по именам, а не задаем вручную.
explain (analyze, buffers)
select id, title, price, category_id
from products
where price between 2000 and 5000
  and category_id in (
      (select id from categories where name = 'ЛР6 Смартфоны'),
      (select id from categories where name = 'ЛР6 Книги')
  );

-- Запрос 2 из ЛР2: фильтрация по диапазону цен.
explain (analyze, buffers)
select id, title, price
from products
where price between 1000 and 3000;

-- План для JSONB-поиска до создания GIN-индекса.
explain (analyze, buffers)
select id, title, price
from products
where attributes @> '{"color": "black"}'::jsonb;

-- ==============================================================
-- ЗАДАНИЕ 4. B-tree-индексы и повторные планы
-- ==============================================================

-- Составной индекс: сначала категория, затем диапазон цены.
create index idx_lab6_products_category_price
    on products using btree (category_id, price);

-- Индекс по цене для запросов без условия по категории.
create index idx_lab6_products_price
    on products using btree (price);

analyze products;

-- Тот же запрос 1 после добавления индексов.
explain (analyze, buffers)
select id, title, price, category_id
from products
where price between 2000 and 5000
  and category_id in (
      (select id from categories where name = 'ЛР6 Смартфоны'),
      (select id from categories where name = 'ЛР6 Книги')
  );

-- Тот же запрос 2 после добавления индексов.
explain (analyze, buffers)
select id, title, price
from products
where price between 1000 and 3000;

-- ==============================================================
-- ЗАДАНИЕ 5. GIN-индекс по JSONB
-- ==============================================================

create index idx_lab6_products_attributes
    on products using gin (attributes);

analyze products;

-- Повторяем JSONB-запрос из задания 3 без изменения условий.
explain (analyze, buffers)
select id, title, price
from products
where attributes @> '{"color": "black"}'::jsonb;

-- ==============================================================
-- ЗАДАНИЕ 6. Сравнение массовой вставки с индексами и без
-- ==============================================================

-- Две пустые временные таблицы одинаковой структуры.
-- В обе вставляем одни и те же 20 000 строк.
-- Исходная таблица products при этом не меняется.
drop table if exists pg_temp.lab6_insert_source;
drop table if exists pg_temp.lab6_no_indexes;
drop table if exists pg_temp.lab6_with_indexes;

create temporary table lab6_insert_source as
select id, category_id, title, price, attributes
from products
where description = 'lab6-demo-data-v1'
order by id
limit 20000;

create temporary table lab6_no_indexes
    (like lab6_insert_source including all);

create temporary table lab6_with_indexes
    (like lab6_insert_source including all);

-- Во второй таблице создаем те же виды индексов, что и у products.
create index lab6_bench_category_price
    on lab6_with_indexes using btree (category_id, price);

create index lab6_bench_price
    on lab6_with_indexes using btree (price);

create index lab6_bench_attributes
    on lab6_with_indexes using gin (attributes);

-- EXPLAIN ANALYZE действительно выполняет INSERT.
-- Время берем из строки Execution Time каждого плана.

explain (analyze, buffers)
insert into lab6_no_indexes
select * from lab6_insert_source;

explain (analyze, buffers)
insert into lab6_with_indexes
select * from lab6_insert_source;

-- Контроль равного числа вставленных строк.
select 'Без индексов' as variant, count(*) as rows_count
from lab6_no_indexes
union all
select 'С индексами', count(*)
from lab6_with_indexes;

-- Дополнительная проверка: размер индексов постоянной таблицы.
select indexrelname as index_name,
       pg_size_pretty(pg_relation_size(indexrelid)) as index_size
from pg_stat_user_indexes
where relid = 'products'::regclass
  and indexrelname like 'idx_lab6_products_%'
order by indexrelname;

-- ЗАДАНИЕ 7. Обоснование индексов приведено в отчете.
-- B-tree подходит для фильтрации по равенству и диапазонам.
-- GIN ускоряет поиск по фрагментам JSONB.
-- При вставке индексы также обновляются, поэтому запись дороже.
