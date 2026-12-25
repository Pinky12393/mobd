-- Лабораторная работа № 5
-- Транзакции, целостность данных и серверная логика
-- PostgreSQL. Выполнять после lab1.sql в той же базе данных.

-- 2. Функция атомарного оформления заказа.
-- Один вызов оформляет заказ на один товар с заданным количеством.
create or replace function place_order(p_user integer, p_product integer, p_qty integer)
returns integer
language plpgsql
as $$
declare
    v_order_id integer;
    v_price numeric(12,2);
    v_quantity integer;
begin
    if p_qty is null or p_qty <= 0 then
        raise exception 'Количество должно быть больше нуля';
    end if;

    select price into v_price
    from products
    where id = p_product and is_active = true;

    if not found then
        raise exception 'Товар % не найден или неактивен', p_product;
    end if;

    -- Блокируем строку остатка, чтобы два заказа не списали один товар.
    select quantity into v_quantity
    from stock
    where product_id = p_product
    for update;

    if not found or v_quantity is null or v_quantity < p_qty then
        raise exception 'Недостаточно товара на складе (id=%)', p_product;
    end if;

    insert into orders (user_id, status, total_amount)
    values (p_user, 'new', v_price * p_qty)
    returning id into v_order_id;

    insert into order_items (order_id, product_id, quantity, unit_price)
    values (v_order_id, p_product, p_qty, v_price);

    update stock
    set quantity = quantity - p_qty,
        updated_at = now()
    where product_id = p_product;

    return v_order_id;
end;
$$;

-- 3. Функция расчета выручки продавца за период (обе даты включительно).
-- Выручка здесь — стоимость позиций оплаченных и завершенных заказов,
-- по дате создания заказа, без вычета комиссий и иных расходов.
create or replace function get_seller_revenue(
    p_seller integer, p_from date, p_to date
)
returns numeric
language plpgsql
as $$
declare
    v_revenue numeric;
begin
    if p_from is null or p_to is null or p_from > p_to then
        raise exception 'Некорректный период';
    end if;

    select coalesce(sum(oi.quantity * oi.unit_price), 0)
    into v_revenue
    from order_items oi
    join products p on p.id = oi.product_id
    join orders o on o.id = oi.order_id
    where p.seller_id = p_seller
      and o.created_at >= p_from
      and o.created_at < p_to + 1
      and o.status in ('paid', 'completed');

    return v_revenue;
end;
$$;

-- 4. Триггер аудита изменения цены товара.
create table if not exists product_price_audit (
    id integer generated always as identity primary key,
    product_id integer not null,
    old_price numeric(12,2) not null,
    new_price numeric(12,2) not null,
    changed_at timestamp not null default now(),
    changed_by text not null default current_user
);

create or replace function audit_product_price()
returns trigger
language plpgsql
as $$
begin
    insert into product_price_audit (product_id, old_price, new_price)
    values (new.id, old.price, new.price);

    return new;
end;
$$;

drop trigger if exists trg_audit_price on products;

create trigger trg_audit_price
after update of price on products
for each row
when (old.price is distinct from new.price)
execute function audit_product_price();

-- 5. Триггер для денормализованного среднего рейтинга.
-- В первой лабораторной такого поля нет, поэтому добавляем его.
-- NULL означает, что у товара нет оценок.
alter table products add column if not exists rating numeric;

-- Заполняем рейтинг для отзывов, уже существующих в базе.
update products p
set rating = (
    select round(avg(r.score), 2)
    from reviews r
    where r.product_id = p.id
);

create or replace function refresh_product_rating()
returns trigger
language plpgsql
as $$
declare
    v_old_product integer;
    v_new_product integer;
begin
    if tg_op <> 'INSERT' then
        v_old_product := old.product_id;
    end if;
    if tg_op <> 'DELETE' then
        v_new_product := new.product_id;
    end if;

    -- Сериализуем пересчет рейтинга одного товара при параллельных изменениях.
    perform id
    from products
    where id in (v_old_product, v_new_product)
    order by id
    for update;

    update products p
    set rating = (
        select round(avg(r.score), 2)
        from reviews r
        where r.product_id = p.id
    )
    where p.id in (v_old_product, v_new_product);

    -- Для AFTER-триггера возвращаемое значение не используется.
    return null;
end;
$$;

drop trigger if exists trg_refresh_rating on reviews;

create trigger trg_refresh_rating
after insert or update or delete on reviews
for each row
execute function refresh_product_rating();

-- Подготовка отдельного демонстрационного товара.
-- Используем реальные автоматически сгенерированные id, а не числа,
-- которые могут отсутствовать в базе из предыдущих лабораторных.
-- Демонстрационные данные добавляются в базу и не затрагивают чужие товары.
create temporary table if not exists lab5_demo (
    user_id integer,
    seller_id integer,
    product_id integer,
    committed_order_id integer,
    function_order_id integer
);
truncate lab5_demo;

do $$
declare
    v_user integer;
    v_owner integer;
    v_seller integer;
    v_category integer;
    v_product integer;
    v_suffix text := txid_current()::text;
begin
    insert into users (name, email, phone, role)
    values ('Покупатель ЛР5', 'lab5_buyer_' || v_suffix || '@test.ru',
            '9' || v_suffix, 'buyer')
    returning id into v_user;

    insert into users (name, email, phone, role)
    values ('Продавец ЛР5', 'lab5_seller_' || v_suffix || '@test.ru',
            '8' || v_suffix, 'seller')
    returning id into v_owner;

    insert into sellers (user_id, store_name)
    values (v_owner, 'Магазин ЛР5 ' || v_suffix)
    returning id into v_seller;

    insert into categories (name)
    values ('Категория ЛР5 ' || v_suffix)
    returning id into v_category;

    insert into products (seller_id, category_id, title, price)
    values (v_seller, v_category, 'Товар ЛР5', 1500)
    returning id into v_product;

    insert into stock (product_id, quantity)
    values (v_product, 10);

    insert into lab5_demo (user_id, seller_id, product_id)
    values (v_user, v_seller, v_product);
end;
$$;

-- 1а. Успешная транзакция: создание заказа, позиции и списание остатка.
begin;

with new_order as (
    insert into orders (user_id, status, total_amount)
    select user_id, 'paid', 3000 from lab5_demo
    returning id
)
update lab5_demo
set committed_order_id = (select id from new_order);

insert into order_items (order_id, product_id, quantity, unit_price)
select committed_order_id, product_id, 2, 1500
from lab5_demo;

update stock s
set quantity = s.quantity - 2,
    updated_at = now()
from lab5_demo d
where s.product_id = d.product_id;

commit;

-- Ожидается: заказ есть, количество в заказе 2, остаток 8.
select o.id, o.total_amount, oi.quantity as ordered_quantity,
       s.quantity as stock_quantity
from lab5_demo d
join orders o on o.id = d.committed_order_id
join order_items oi on oi.order_id = o.id
join stock s on s.product_id = d.product_id;

-- 1б. Транзакция с намеренной ошибкой и явным ROLLBACK.
-- Сначала меняем данные, затем пробуем создать позицию с quantity = 0.
begin;

insert into orders (user_id, status, total_amount)
select user_id, 'rollback_demo', 1500 from lab5_demo;

update stock s
set quantity = s.quantity - 1
from lab5_demo d
where s.product_id = d.product_id;

-- Перехватываем CHECK-ошибку, чтобы весь скрипт мог дойти до ROLLBACK.
-- Без перехвата PostgreSQL пометил бы транзакцию как прерванную.
do $$
begin
    insert into order_items (order_id, product_id, quantity, unit_price)
    select o.id, d.product_id, 0, 1500
    from lab5_demo d
    join orders o on o.user_id = d.user_id
    where o.status = 'rollback_demo';

    raise exception 'Ожидалась ошибка CHECK, но ее не было';
exception
    when check_violation then
        raise notice 'Намеренная ошибка: %', sqlerrm;
end;
$$;

-- Внутри незавершенной транзакции остаток равен 7.
select s.quantity
from stock s join lab5_demo d on d.product_id = s.product_id;

rollback;

-- Ожидается: остаток снова 8, число отмененных заказов равно 0.
select s.quantity as stock_after_rollback,
       (select count(*) from orders o
        where o.user_id = d.user_id and o.status = 'rollback_demo')
       as rolled_back_orders
from lab5_demo d
join stock s on s.product_id = d.product_id;

-- Проверка задания 2: успешный вызов функции place_order.
update lab5_demo
set function_order_id = place_order(user_id, product_id, 3);

-- Ожидается: сумма 4500, 3 единицы в заказе, остаток 5, статус new.
select o.id, o.status, o.total_amount, oi.quantity as ordered_quantity,
       s.quantity as stock_quantity
from lab5_demo d
join orders o on o.id = d.function_order_id
join order_items oi on oi.order_id = o.id
join stock s on s.product_id = d.product_id;

-- Проверка нехватки товара: исключение и отсутствие частичных изменений.
do $$
declare
    v_user integer;
    v_product integer;
    v_orders_before bigint;
    v_quantity_before integer;
    v_failed boolean := false;
begin
    select user_id, product_id into v_user, v_product from lab5_demo;
    select count(*) into v_orders_before from orders where user_id = v_user;
    select quantity into v_quantity_before from stock where product_id = v_product;

    begin
        perform place_order(v_user, v_product, 100);
    exception
        when raise_exception then
            if sqlerrm not like 'Недостаточно товара на складе%' then
                raise;
            end if;
            v_failed := true;
            raise notice 'Ожидаемая ошибка: %', sqlerrm;
    end;

    if not v_failed
       or (select count(*) from orders where user_id = v_user) <> v_orders_before
       or (select quantity from stock where product_id = v_product)
          is distinct from v_quantity_before then
        raise exception 'Проверка атомарности не пройдена';
    end if;

    raise notice 'Проверка атомарности: заказ не создан, остаток не изменился';
end;
$$;

-- Проверка задания 3: считаем выручку только по оплаченным заказам.
-- Первый заказ уже paid, второй пока new. Ожидается 3000.
select get_seller_revenue(seller_id, current_date, current_date) as revenue
from lab5_demo;

-- Имитируем подтверждение оплаты второго заказа.
update orders o
set status = 'paid'
from lab5_demo d
where o.id = d.function_order_id;

-- Ожидается 7500: 3000 + 4500.
select get_seller_revenue(seller_id, current_date, current_date) as revenue
from lab5_demo;

-- Проверка задания 4: изменение цены с 1500 до 1800.
update products p
set price = 1800
from lab5_demo d
where p.id = d.product_id;

-- Ожидается одна запись со старой и новой ценой.
select a.product_id, a.old_price, a.new_price, a.changed_at, a.changed_by
from product_price_audit a
join lab5_demo d on d.product_id = a.product_id
order by a.id;

-- Проверка задания 5: добавление отзывов с оценками 4 и 5.
insert into reviews (user_id, product_id, score, comment)
select user_id, product_id, 4, 'Хороший товар' from lab5_demo;

-- Ожидается 4.00.
select p.id, p.rating
from products p join lab5_demo d on d.product_id = p.id;

insert into reviews (user_id, product_id, score, comment)
select user_id, product_id, 5, 'Отличный товар' from lab5_demo;

-- Ожидается 4.50.
select p.id, p.rating
from products p join lab5_demo d on d.product_id = p.id;

-- Дополнительная проверка: при исправлении оценки 4 на 3 рейтинг станет 4.00.
update reviews r
set score = 3
from lab5_demo d
where r.product_id = d.product_id and r.score = 4;
select p.id, p.rating
from products p join lab5_demo d on d.product_id = p.id;

-- При удалении отзыва с оценкой 3 рейтинг станет 5.00.
delete from reviews r
using lab5_demo d
where r.product_id = d.product_id and r.score = 3;
select p.id, p.rating
from products p join lab5_demo d on d.product_id = p.id;
