{{
    config(
        tags=['custom_schedule','forecastx', 'forecastx_kpis'],
        materialized='table',
        unique_key='surrogate_key',
        alias='fct_monthly_kpis_internal',
        meta={'owner': 'zehra.can@sellerx.com'}
    )
}}

{% set discontinued_seller_name = ['Bliss n Baby', 'Feminique', 'Rainier Supply Co', 'Sunset Filters'] %}

with forex as (
    select * from {{ ref('stg_utils_currency_rates_mean') }}
),

product as (
    select
        asin,
        min(sellerx_sku) as sellerx_sku
    from {{ ref('dim_product') }}
    where is_alias = 'FALSE'
    and source = 'netsuite'
    group by all
),

countries as (
    select
        country_code,
        sellerx_region
    from {{ ref('dim_countries') }}
    group by all
),

kpi_actual_units_sold_fba as (

    select
        'QUANTITY' as kpi_type,
        'ACTUAL_UNITS_SOLD_' || upper(fulfillment_channel) as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        k.fulfillment_channel as channel,
        k.sellerx_region as region,
        coalesce(k.asin, '-') as asin,
        coalesce(p.sellerx_sku, '-') as sellerx_sku,
        sum(k.UNITS_SOLD_TOTAL) as kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.marketplace not in ('MCF', 'NON-AMAZON')
    and k.seller_name not in (
        {% for value in discontinued_seller_name %}
            '{{ value }}'{% if not loop.last %}, {% endif %}
        {% endfor %}
    )
    and fulfillment_channel is not null
    and k.date <= current_date()
    group by all

),

kpi_actual_units_sold_fbm as (
    select
        'QUANTITY' as kpi_type,
        'ACTUAL_UNITS_SOLD_FBM' as kpi_name,
        date(date_trunc('month', k.order_date)) as kpi_month_start,
        k.etail_channel as channel,
        case
            when ship_from_country in ('UK','GB') then 'UK'
            when ship_from_country in ('US', 'MX') then 'US'
            when ship_from_country = 'JP' then 'JP'
            when ship_from_country is null then
                case
                when country in ('UK','GB') then 'UK'
                when country in ('US','MX') then 'US'
                when country = 'CA' then 'CA'
                when country = 'JP' then 'JP'
                else 'EU'
                end
            else 'EU'
        end as region,
        coalesce(p.asin, '-') as asin,
        coalesce(px.sellerx_sku, '-') as sellerx_sku,
        sum(k.quantity) as kpi_value
    from  {{ ref('fct_sales_orders') }} as k
    left join {{ ref('dim_product') }} as p
        on k.item_id = p.item_id
        and p.is_alias = 'FALSE'
        and p.source = 'netsuite'
    left join product as px
        on p.asin = px.asin
    left join countries as c
        on coalesce(k.country, k.ship_to_country) = c.country_code
    where k.etail_channel <> 'Amazon' --only other channels
        and k.item_type <> 'ShipItem'
        and k.Order_status != 'Closed'
        and lower(k.is_b2b) != 't'
        and k.etail_channel not in ('Intercompany Shipment', 'B2B', 'Intercompany', '**N/A**')
        and coalesce(k.fulfillment_region,'-') not in ('MCF', 'NON-AMAZON')
        and k.order_date <= current_date()
    group by all
),

kpi_actual_units_sold_b2b as (
    select
        'QUANTITY' as kpi_type,
        'ACTUAL_UNITS_SOLD_B2B' as kpi_name,
        date(date_trunc('month', k.order_date)) as kpi_month_start,
        k.etail_channel as channel,
        case
            when ship_from_country in ('UK','GB') then 'UK'
            when ship_from_country in ('US', 'MX') then 'US'
            when ship_from_country = 'JP' then 'JP'
            when ship_from_country is null then
                case
                when country in ('UK','GB') then 'UK'
                when country in ('US','MX') then 'US'
                when country = 'CA' then 'CA'
                when country = 'JP' then 'JP'
                else 'EU'
                end
            else 'EU'
        end as region,
        coalesce(p.asin, '-') as asin,
        coalesce(px.sellerx_sku, '-') as sellerx_sku,
        sum(k.quantity) as kpi_value
    from  {{ ref('fct_sales_orders') }} as k
    left join {{ ref('dim_product') }} as p
        on k.item_id = p.item_id
        and p.is_alias = 'FALSE'
        and p.source = 'netsuite'
    left join product as px
        on p.asin = px.asin
    left join countries as c
        on coalesce(k.country, k.ship_to_country) = c.country_code
    where k.etail_channel <> 'Amazon' --only other channels
        and k.item_type <> 'ShipItem'
        and k.Order_status != 'Closed'
        and lower(k.is_b2b) != 't'
        and k.etail_channel in ('B2B')
        and coalesce(k.fulfillment_region,'-') not in ('MCF', 'NON-AMAZON')
        and k.order_date <= current_date()
    group by all
),


kpi_units_sold_total as (
    select
        coalesce(fba.kpi_month_start, fbm.kpi_month_start) as kpi_month_start,
        coalesce(fba.region, fbm.region) as region,
        coalesce(fba.asin, fbm.asin) as asin,
        coalesce(fba.sellerx_sku, fbm.sellerx_sku) as sellerx_sku,
        sum(coalesce(fba_kpi_value, 0) + coalesce(fbm_kpi_value,0)) as total_units_sold
    from (
            select
                kpi_month_start,
                region,
                asin,
                sellerx_sku,
                sum(coalesce(kpi_value, 0)) fba_kpi_value
            from kpi_actual_units_sold_fba
            group by all
        ) as fba
    full join
        (
            select
                kpi_month_start,
                region,
                asin,
                sellerx_sku,
                sum(coalesce(kpi_value, 0)) fbm_kpi_value
            from kpi_actual_units_sold_fbm
            where channel <> 'Walmart'
            group by all
        ) as fbm
    on fba.kpi_month_start = fbm.kpi_month_start
        and fba.region = fbm.region
        and fba.asin = fbm.asin
        and fba.sellerx_sku = fbm.sellerx_sku
    group by all
),

kpi_fba_percentage as (
    select
        'PERCENTAGE' as kpi_type,
        'FBA_PERCENTAGE' as kpi_name,
        total.kpi_month_start,
        'Amazon' as channel,
        total.region,
        total.asin,
        total.sellerx_sku,
        div0(sum(coalesce(fba.kpi_value, 0)), sum(total.total_units_sold)) as kpi_value
    from kpi_units_sold_total as total
    left join kpi_actual_units_sold_fba as fba
        on total.kpi_month_start = fba.kpi_month_start
        and total.region = fba.region
        and total.asin = fba.asin
        and total.sellerx_sku = fba.sellerx_sku
        and fba.kpi_name = 'ACTUAL_UNITS_SOLD_AMAZON'
    group by all
),

kpi_fbm_percentage as (
    select
        'PERCENTAGE' as kpi_type,
        'FBM_PERCENTAGE' as kpi_name,
        total.kpi_month_start,
        'Amazon' as channel,
        total.region,
        total.asin,
        total.sellerx_sku,
        div0(sum(coalesce(fba.kpi_value, 0)), sum(total.total_units_sold)) as kpi_value
    from kpi_units_sold_total as total
    left join kpi_actual_units_sold_fba as fba
        on total.kpi_month_start = fba.kpi_month_start
        and total.region = fba.region
        and total.asin = fba.asin
        and total.sellerx_sku = fba.sellerx_sku
        and fba.kpi_name = 'ACTUAL_UNITS_SOLD_MERCHANT'
    group by all
),

kpi_actual_units_sold_fbm_sum as (

    select
        fbm.kpi_month_start,
        fbm.region,
        fbm.asin,
        fbm.sellerx_sku,
        sum(coalesce(fbm.kpi_value, 0)) as kpi_value
    from kpi_actual_units_sold_fbm as fbm
    where channel <> 'Walmart'
    group by all

),

kpi_off_amazon_percentage as (

    select
        'PERCENTAGE' as kpi_type,
        'OFF_AMAZON_SALES_PERCENTAGE' as kpi_name,
        total.kpi_month_start,
        'Amazon' as channel,
        total.region,
        total.asin,
        total.sellerx_sku,
        div0(sum(coalesce(fbm.kpi_value, 0)), sum(total.total_units_sold)) as kpi_value
    from kpi_units_sold_total as total
    left join kpi_actual_units_sold_fbm_sum as fbm
        on total.kpi_month_start = fbm.kpi_month_start
        and total.region = fbm.region
        and total.asin = fbm.asin
        and total.sellerx_sku = fbm.sellerx_sku
    group by all

),

kpi_net_sales_eur as (
    select
        'AMOUNT' as kpi_type,
        'NET_SALES_EUR' as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        'Amazon' as channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        sum(k.net_sales_eur) kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.marketplace not in ('MCF', 'NON-AMAZON')
        and k.net_sales_eur <> 0
        and k.seller_name not in (
            {% for value in discontinued_seller_name %}
                '{{ value }}'{% if not loop.last %}, {% endif %}
            {% endfor %}
        )
    group by all
),

kpi_net_sales_eur_fbm as (
    select
        'AMOUNT' as kpi_type,
        'NET_SALES_EUR' as kpi_name,
        date(date_trunc('month', k.order_date)) as kpi_month_start,
        k.etail_channel as channel,
        case
            when ship_from_country in ('UK','GB') then 'UK'
            when ship_from_country in ('US', 'MX') then 'US'
            when ship_from_country = 'JP' then 'JP'
            when ship_from_country is null then
                case
                when country in ('UK','GB') then 'UK'
                when country in ('US','MX') then 'US'
                when country = 'CA' then 'CA'
                when country = 'JP' then 'JP'
                else 'EU'
                end
            else 'EU'
        end as region,
        coalesce(p.asin, '-') as asin,
        coalesce(p.sellerx_sku, '-') as sellerx_sku,
        sum(k.net_amount_eur) as kpi_value
    from  {{ ref('fct_sales_orders') }} as k
    left join {{ ref('dim_product') }} as p
        on k.item_id = p.item_id
        and p.is_alias = 'FALSE'
        and p.source = 'netsuite'
    left join {{ ref('dim_countries') }} as c
        on coalesce(k.country, k.ship_to_country) = c.country_code
    where k.etail_channel <> 'Amazon' --only other channels
        and k.item_type <> 'ShipItem'
        and k.Order_status != 'Closed'
        and lower(k.is_b2b) != 't'
        and k.etail_channel not in ('Intercompany Shipment', 'B2B', 'Intercompany', '**N/A**')
        and coalesce(k.fulfillment_region,'-') not in ('MCF', 'NON-AMAZON')
        and k.order_date <= current_date()
    group by all
),

kpi_revenue_eur as (
    select
        'AMOUNT' as kpi_type,
        'REVENUE_EUR' as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        'Amazon' as channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        sum(k.product_sales_eur) kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.marketplace not in ('MCF', 'NON-AMAZON')
        and k.product_sales <> 0
        and k.seller_name not in (
            {% for value in discontinued_seller_name %}
                '{{ value }}'{% if not loop.last %}, {% endif %}
            {% endfor %}
        )
    group by all
),

kpi_revenue_eur_fbm as (
    select
        'AMOUNT' as kpi_type,
        'REVENUE_EUR' as kpi_name,
        date(date_trunc('month', k.order_date)) as kpi_month_start,
        k.etail_channel as channel,
        case
            when ship_from_country in ('UK','GB') then 'UK'
            when ship_from_country in ('US', 'MX') then 'US'
            when ship_from_country = 'JP' then 'JP'
            when ship_from_country is null then
                case
                when country in ('UK','GB') then 'UK'
                when country in ('US','MX') then 'US'
                when country = 'CA' then 'CA'
                when country = 'JP' then 'JP'
                else 'EU'
                end
            else 'EU'
        end as region,
        coalesce(p.asin, '-') as asin,
        coalesce(p.sellerx_sku, '-') as sellerx_sku,
        sum(k.gross_amount_eur) as kpi_value
    from  {{ ref('fct_sales_orders') }} as k
    left join {{ ref('dim_product') }} as p
        on k.item_id = p.item_id
        and p.is_alias = 'FALSE'
        and p.source = 'netsuite'
    left join {{ ref('dim_countries') }} as c
        on coalesce(k.country, k.ship_to_country) = c.country_code
    where k.etail_channel <> 'Amazon' --only other channels
        and k.item_type <> 'ShipItem'
        and k.Order_status != 'Closed'
        and lower(k.is_b2b) != 't'
        and k.etail_channel not in ('Intercompany Shipment', 'B2B', 'Intercompany', '**N/A**')
        and coalesce(k.fulfillment_region,'-') not in ('MCF', 'NON-AMAZON')
        and k.order_date <= current_date()
    group by all
),

kpi_cm4_eur_percentage as (
    select
        'PERCENTAGE' as kpi_type,
        'CM4_EUR_PERCENTAGE' as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        'Amazon' as channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        div0(sum(k.cm4_eur), sum(k.net_sales_eur)) as kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.marketplace not in ('MCF', 'NON-AMAZON')
    and k.seller_name not in (
        {% for value in discontinued_seller_name %}
            '{{ value }}'{% if not loop.last %}, {% endif %}
        {% endfor %}
    )
    group by all
    having div0(sum(k.cm4_eur), sum(k.net_sales_eur)) <> 0
),

kpi_cm4_eur as (
    select
        'AMOUNT' as kpi_type,
        'CM4_EUR' as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        'Amazon' as channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        sum(k.cm4_eur) as kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.marketplace not in ('MCF', 'NON-AMAZON')
        and k.cm4_eur <> 0
        and k.seller_name not in (
            {% for value in discontinued_seller_name %}
                '{{ value }}'{% if not loop.last %}, {% endif %}
            {% endfor %}
        )
    group by all
),


kpi_cm3_eur_percentage as (
    select
        'PERCENTAGE' as kpi_type,
        'CM3_EUR_PERCENTAGE' as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        'Amazon' as channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        div0(sum(k.cm3_eur), sum(k.net_sales_eur)) as kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.marketplace not in ('MCF', 'NON-AMAZON')
    and k.seller_name not in (
        {% for value in discontinued_seller_name %}
            '{{ value }}'{% if not loop.last %}, {% endif %}
        {% endfor %}
    )
    group by all
    having div0(sum(k.cm3_eur), sum(k.net_sales_eur)) <> 0
),

kpi_cm3_eur as (
    select
        'AMOUNT' as kpi_type,
        'CM3_EUR' as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        'Amazon' as channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        sum(k.cm3_eur) as kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.marketplace not in ('MCF', 'NON-AMAZON')
        and k.cm3_eur <> 0
        and k.seller_name not in (
            {% for value in discontinued_seller_name %}
                '{{ value }}'{% if not loop.last %}, {% endif %}
            {% endfor %}
        )
    group by all
),

kpi_average_sales_price_eur as (
    select
        'PRICE' as kpi_type,
        'AVERAGE_SALES_PRICE_EUR' as kpi_name,
        date(date_trunc('month', p.date)) as kpi_month_start,
        p.channel,
        p.region,
        p.asin,
        p.sellerx_sku,
        avg(p.live_price_excl_deals_eur) as kpi_value
    from (
        select *
        from
        (
            select 1 as priority,
                k.date,
                replace(k.channel, 'AMZN', 'Amazon') as channel,
                replace(k.marketplace, 'DE', 'EU') region,
                k.asin,
                p.sellerx_sku,
                k.original_currency as currency_code,
                case k.original_currency {{ get_currency_factor() }},
                k.live_price_excl_deals /  currency_factor as live_price_excl_deals_eur,
            from {{ ref('fct_amazon_pricing') }} as k
            left join product as p
                on k.asin = p.asin
            left join forex
                on to_char(k.date, 'yyyymm') = forex.year || right('00' || forex.month, 2)
            where k.marketplace in ('US', 'DE', 'CA', 'JP', 'AU', 'UK')
            and live_price_excl_deals is not null
            qualify row_number() over(partition by k.asin, k.marketplace, k.channel, date(k.datetimestamp) order by k.datetimestamp desc) = 1
            union all
            select case
                    when k.marketplace = 'FR' then 2
                    when k.marketplace = 'IT' then 3
                    when k.marketplace = 'ES' then 4 end as priority,
                k.date,
                replace(k.channel, 'AMZN', 'Amazon') as channel,
                'EU' region,
                k.asin,
                p.sellerx_sku,
                k.original_currency as currency_code,
                case k.original_currency {{ get_currency_factor() }},
                k.live_price_excl_deals /  currency_factor as live_price_excl_deals_eur,
            from {{ ref('fct_amazon_pricing') }} as k
            left join product as p
                on k.asin = p.asin
            left join forex
                on to_char(k.date, 'yyyymm') = forex.year || right('00' || forex.month, 2)
            where k.marketplace in ('FR', 'IT', 'ES')
            and live_price_excl_deals is not null
            qualify row_number() over(partition by k.asin, k.marketplace, k.channel, date(k.datetimestamp) order by k.datetimestamp desc) = 1
        ) pavg
        qualify row_number() over(partition by pavg.asin, pavg.region, pavg.channel, date(date_trunc('month', pavg.date)) order by pavg.priority desc) = 1
    ) p
    group by all

),

kpi_average_sales_price_eur_fbm as (
    select
        'PRICE' as kpi_type,
        'AVERAGE_SALES_PRICE_EUR' as kpi_name,
        date(date_trunc('month', k.order_date)) as kpi_month_start,
        k.etail_channel as channel,
        case
            when ship_from_country in ('UK','GB') then 'UK'
            when ship_from_country in ('US', 'MX') then 'US'
            when ship_from_country = 'JP' then 'JP'
            when ship_from_country is null then
                case
                when country in ('UK','GB') then 'UK'
                when country in ('US','MX') then 'US'
                when country = 'CA' then 'CA'
                when country = 'JP' then 'JP'
                else 'EU'
                end
            else 'EU'
        end as region,
        coalesce(p.asin, '-') as asin,
        coalesce(p.sellerx_sku, '-') as sellerx_sku,
        div0(sum(k.gross_amount_eur), sum(k.quantity)) as kpi_value
    from  {{ ref('fct_sales_orders') }} as k
    left join {{ ref('dim_product') }} as p
        on k.item_id = p.item_id
        and p.is_alias = 'FALSE'
        and p.source = 'netsuite'
    left join {{ ref('dim_countries') }} as c
        on coalesce(k.country, k.ship_to_country) = c.country_code
    where k.etail_channel <> 'Amazon' --only other channels
        and k.item_type <> 'ShipItem'
        and k.Order_status != 'Closed'
        and lower(k.is_b2b) != 't'
        and k.etail_channel not in ('Intercompany Shipment', 'B2B', 'Intercompany', '**N/A**')
        and coalesce(k.fulfillment_region,'-') not in ('MCF', 'NON-AMAZON')
        and k.order_date <= current_date()
    group by all
),

kpi_average_bsr as (
    select
        'PRICE' as kpi_type,
        'AVERAGE_BSR' as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        'Amazon' channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        avg(k.most_granular_category_rank) as kpi_value
    from {{ ref('fct_amazon_bsr') }} as k
    left join product as p
        on k.asin = p.asin
    where k.country_code not in ('ES', 'IT', 'TR', 'SE', 'PL', 'NL', 'BE', 'FR')
    group by all
    having avg(k.most_granular_category_rank) is not null
),

kpi_out_of_stock_days as (
    select
        'DAY' as kpi_type,
        'OUT_OF_STOCK_DAYS' as kpi_name,
        date(date_trunc('month', a.report_date)) as kpi_month_start,
        'Amazon' channel,
        a.region,
        a.asin,
        p.sellerx_sku,
        sum(case when a.fba_available_stock_qty <= coalesce(b.sales_velocity, 3) then 1 else 0 end) as kpi_value --oos days
    from
    (
       select
            report_date,
            region , asin,
            sum(fba_available_stock_qty) fba_available_stock_qty
        from {{ ref('supply_chain_fct_inv_tr_fba_performance') }}
        group by all
    ) a
    left outer join {{ ref('supply_chain_fct_inv_tr_sv') }} as b
        on a.report_date = b.report_Date
        and a.region = b.region
        and a.asin = b.asin
    left join product as p
        on a.asin = p.asin
    group by all
),

buy_box_source as (

    select
        report_date,
        asin,
        sellerx_region
    from {{ ref('fct_amazon_buybox_asin') }}
    where (buybox_status like 'won_by%' or buybox_status = 'double_buybox')
    and marketplace not in ('ES', 'IT', 'TR', 'SE', 'PL', 'NL', 'BE', 'FR')
    group by all

),

kpi_days_without_buy_box as (

    select
        'DAY' as kpi_type,
        'DAYS_WITHOUT_BUY_BOX' as kpi_name,
        date(date_trunc('month', k.report_date)) as kpi_month_start,
        'Amazon' channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        --max(day(last_day(report_date))) - count(distinct report_date) as kpi_value
        case
            when date(date_trunc('month', k.report_date)) = date(date_trunc('month', current_Date))
            then max(day((current_date))) - count(distinct report_date)
            else max(day(last_day(report_date))) - count(distinct report_date) end as kpi_value
    from buy_box_source as k
    left join product as p
        on k.asin = p.asin
    group by all

),

kpi_ad_spends_eur as (
    select
        'AMOUNT' as kpi_type,
        'AD_SPENDS_EUR' as kpi_name,
        date(date_trunc('month', k.date)) AS kpi_month_start,
        'Amazon' as channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        sum(k.marketing_cost_eur) kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.sellerx_region not in ('MCF', 'NON-AMAZON')
        and k.marketing_cost_eur <> 0
        and k.seller_name not in (
            {% for value in discontinued_seller_name %}
                '{{ value }}'{% if not loop.last %}, {% endif %}
            {% endfor %}
        )
    group by all
),

kpi_net_tacos_eur_percentage as (
    select
        'PERCENTAGE' as kpi_type,
        'NET_TACOS_PERCENTAGE' as kpi_name,
        date(date_trunc('month', k.date)) as kpi_month_start,
        'Amazon' as channel,
        k.sellerx_region as region,
        k.asin,
        p.sellerx_sku,
        div0(sum(k.marketing_cost_eur), sum(k.net_sales_eur)) as kpi_value
    from {{ ref('fct_amazon_kpi_performance') }} as k
    left join product as p
        on k.asin = p.asin
    where k.marketplace not in ('MCF', 'NON-AMAZON')
    and k.seller_name not in (
        {% for value in discontinued_seller_name %}
            '{{ value }}'{% if not loop.last %}, {% endif %}
        {% endfor %}
    )
    group by all
    having div0(sum(k.marketing_cost_eur), sum(k.net_sales_eur)) <> 0
),


kpi_review_rating as (

    select
        kpi_type,
        kpi_name,
        kpi_month_start,
        channel,
        region,
        asin,
        sellerx_sku,
        kpi_value
    from
    (
        select
        'RATING' as kpi_type,
        'REVIEW_RATING' as kpi_name,
        date(date_trunc('month', k.extracted_at)) as kpi_month_start,
        'Amazon' as channel,
        case
            when country in ('US','CA','JP','UK','AU') then country
            when country in ('DE','FR','IT','ES') then 'EU'
        end as region,
        k.asin,
        p.sellerx_sku,
        k.rating as kpi_value,
        case
            when country in ('US','CA','DE','JP','UK','AU') then 1
            when country = 'FR' then 2
            when country = 'IT' then 3
            when country = 'ES' then 4
        end order_num
        from {{ ref('fct_brightdata_amazon_pdp') }} as k
        left join product as p
            on k.asin = p.asin
        where country in ('DE','FR','IT','ES','US','CA','JP','UK','AU')
        --the order by country is to get DE as prio in selection
        qualify rank() over(partition by k.asin,
            case
                when country in ('US','CA','JP','UK','AU') then country
                when country in ('DE','FR','IT','ES') then 'EU'
            end,
            to_char(k.extracted_at, 'yyyymm')
            order by
            case
                when k.country = 'DE' then 1
                when k.country = 'FR' then 2
                when k.country = 'IT' then 3
                when k.country = 'ES' then 4
                else 100 end
                ,
            k.extracted_at desc
        ) = 1
    )
    qualify rank() over(partition by asin, region order by order_num) = 1

),

kpi_review_count as (
    select
        kpi_type,
        kpi_name,
        kpi_month_start,
        channel,
        region,
        asin,
        sellerx_sku,
        kpi_value
    from
    (
        select
        'COUNT' as kpi_type,
        'REVIEW_COUNT' as kpi_name,
        date(date_trunc('month', k.extracted_at)) as kpi_month_start,
        'Amazon' as channel,
        case
            when country in ('US','CA','JP','UK','AU') then country
            when country in ('DE','FR','IT','ES') then 'EU'
        end as region,
        k.asin,
        p.sellerx_sku,
        k.reviews_count as kpi_value,
        case
            when country in ('US','CA','DE','JP','UK','AU') then 1
            when country = 'FR' then 2
            when country = 'IT' then 3
            when country = 'ES' then 4
        end order_num
        from {{ ref('fct_brightdata_amazon_pdp') }} as k
        left join product as p
            on k.asin = p.asin
        where country in ('DE','FR','IT','ES','US','CA','JP','UK','AU')
        qualify rank() over(partition by k.asin,
            case
                when country in ('US','CA','JP','UK','AU') then country
                when country in ('DE','FR','IT','ES') then 'EU'
            end,
            to_char(k.extracted_at, 'yyyymm')
            order by
                case
                when k.country = 'DE' then 1
                when k.country = 'FR' then 2
                when k.country = 'IT' then 3
                when k.country = 'ES' then 4
                else 100 end,
            k.extracted_at desc
        ) = 1
    )
    qualify rank() over(partition by asin, region order by order_num) = 1
),

merge_all_kpis as (
    {{ get_monthly_internal_kpi_data('kpi_actual_units_sold_fba') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_actual_units_sold_fbm') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_fba_percentage') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_fbm_percentage') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_off_amazon_percentage') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_net_sales_eur') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_net_sales_eur_fbm') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_revenue_eur') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_revenue_eur_fbm') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_cm4_eur') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_cm4_eur_percentage') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_cm3_eur') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_cm3_eur_percentage') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_average_sales_price_eur') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_average_sales_price_eur_fbm') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_average_bsr') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_out_of_stock_days') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_days_without_buy_box') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_ad_spends_eur') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_net_tacos_eur_percentage') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_review_rating') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_review_count') }}
    union all
    {{ get_monthly_internal_kpi_data('kpi_actual_units_sold_b2b') }}

),

final as (
    select
        {{ dbt_utils.generate_surrogate_key(['kpi_name', 'kpi_month_start', 'channel', 'region',
            'sellerx_sku', 'asin']) }} as surrogate_key,
        m.kpi_month_index,
        m.kpi_month,
        m.kpi_type,
        m.kpi_name,
        m.kpi_month_start,
        m.channel,
        m.region,
        m.asin,
        m.sellerx_sku,
        m.kpi_value
    from merge_all_kpis as m
)

select
*
from final
