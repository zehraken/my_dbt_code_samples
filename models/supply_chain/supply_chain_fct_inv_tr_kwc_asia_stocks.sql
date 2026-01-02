{{ config(
    tags=['custom_schedule','inventory_tracker'],
    materialized='incremental',
    unique_key='surrogate_key',
    incremental_strategy='delete+insert',
    on_schema_change='append_new_columns',
    alias='fct_inv_tr_kwc_asia_stocks',
    full_refresh = false,
    meta={'owner': 'zehra.can@sellerx.com'}
) }}

with
kwc_asia_purchase_orders as (
    select * from {{ ref('int_kwc_asia_po_3pl') }}
),

kwc_wheu_stocks as (
  select * from {{ ref('int_kwc_wheu_stocks') }}
),

transfer_orders as (
  select * from {{ ref('int_transfer_orders') }}
),

fba_stocks_kwc as (
  select
     region
    , asin
    , sum(stock_quantity) as stock_quantity
  from
  (
    select
          spt.region as region
        , spt.asin as asin
        , sum(
            nvl(spt.STOCKS_SENT_TO_AMAZON,0)+
            nvl(spt.TOTAL_AMAZON_STOCK,0) +
            nvl(spt.DIRECT_INGESTION,0)
            )
            as stock_quantity
      from {{ ref('supply_chain_fct_inv_tr_product_kpis') }} spt
       where spt.report_date = to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd')  --date(dateadd('day', -1,sysdate()))
        and spt.seller_code = 'KWC'
      group by all
  )
  group by all
),

stock_transactions_kwc as
(
     select
         spt.region as region
        , spt.asin as asin
        , sum(
            nvl(spt.stock_quantity,0)
            +nvl(tord.transfered_quantity,0)
            +nvl(kwc_po.WHEU_QUANTITY,0)
            ) as stock_quantity
      from fba_stocks_kwc spt
      left join transfer_orders tord
        on spt.region = tord.region
        and spt.asin = tord.asin
      left join kwc_wheu_stocks kwc_po
        on spt.region = kwc_po.region
        and spt.asin = kwc_po.asin
      group by all
),

cte as(
    select
    dp.asin, dp.region, dp.forecasting_date,
    avg(sales_units_per_day) over (partition by dp.asin, dp.seller_Code,dp.region order by dp.forecasting_date) as AVG_sales_velocity,
    sum(sales_units_per_day) over (partition by dp.asin, dp.seller_Code,dp.region order by dp.forecasting_date) as running_sum,
    row_number() over (partition by dp.asin, dp.seller_Code,dp.region order by dp.forecasting_date) as rn,
    stk.stock_quantity as Available_Stock
    from {{ ref('fct_demand_plan_daily') }} dp
    left join stock_transactions_kwc stk
        on stk.region = dp.region
        and stk.asin = dp.asin
    where dp.seller_Code = 'KW-Commerce'
    and dp.forecasting_date >= to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd')
),

kwc_product_info AS (
    select
    to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd') report_date,
    sr.asin,
    sr.region,
    max(AVG_sales_velocity) as max_sales_velocity,
    MAX(running_sum) as max_running_sum,
    MAX(rn) as Stock_reach_days,
    ANY_VALUE(Available_Stock ) as  ANY_VALUE_Available_Stock ,
    ANY_VALUE(po.asia_kwc_QUANTITY)  as asia_kwc_QUANTITY,
    ROW_NUMBER() OVER (PARTITION BY sr.asin ORDER BY Stock_reach_days DESC) RN
    from cte sr
    left join kwc_asia_purchase_orders po
            on sr.asin = po.asin
    where running_sum <= Available_Stock
    and sr.Available_Stock <> 0
    group by all
    union all
    select
    to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd') report_date,
    sr.asin,
    sr.region,
    max(AVG_sales_velocity) as max_sales_velocity,
    MAX(running_sum) as max_running_sum,
    MAX(rn) as Stock_reach_days,
    ANY_VALUE(Available_Stock ) as  ANY_VALUE_Available_Stock ,
    ANY_VALUE(po.asia_kwc_QUANTITY)  as asia_kwc_QUANTITY,
    ROW_NUMBER() OVER (PARTITION BY sr.asin ORDER BY Stock_reach_days DESC) RN
    from cte sr
    left join kwc_asia_purchase_orders po
            on sr.asin = po.asin
    where sr.Available_Stock = 0
    and sr.forecasting_date = to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd')
    group by all

),

iteration_max_sr_days as (
    select
        a.asin,
        a.Stock_reach_days max_SR_days,
        a.rn iteration_num
    from kwc_product_info a
),

needed_qty as (
    select * from
    (
        select
            x.report_date,
            x.asin, iteration_num, max_Sr_Days,
            sum(Sales_velocity) sum_Sv,
            sum(needed_quantity) sum_needed_quantity,
            max(b.asia_kwc_QUANTITY) asia_kwc_QUANTITY_X,
            asia_kwc_QUANTITY_X - sum_needed_quantity as diff_quantity,
            div0(diff_quantity,sum_Sv) additional_sr_Days,
            row_number() over (partition by x.asin order by diff_quantity) rn
        from
        (
            select
                a.report_date,
                a.region,
                a.asin,
                a.max_sales_velocity as SALES_VELOCITY,
                a.ANY_VALUE_Available_Stock as AMZ_STOCKS_AND_INBOUND_AMZ_STOCKS,
                a.Stock_reach_days sr_days,
                b.max_SR_days,
                max_Sr_days - sr_days as diff_sr_days,
                a.max_sales_velocity * diff_sr_days needed_quantity,
                b.iteration_num
            from kwc_product_info a
                inner join iteration_max_sr_days b on a.asin = b.asin
        ) x
        inner join kwc_asia_purchase_orders b
            on x.asin = b.asin
        where sr_days <= max_sr_days
        group by all
        having max(b.asia_kwc_QUANTITY) - sum(needed_quantity) > 0
    )
    where rn = 1
),

allocation as (
    select
        a.report_date,
        b.iteration_num,
        a.region,
        a.asin,
        a.max_sales_velocity as SALES_VELOCITY,
        a.Stock_reach_days sr_days,
        b.additional_sr_Days,
        b.max_SR_days + b.additional_sr_Days iterated_max_sr_days,
        b.asia_kwc_QUANTITY_X as asia_kwc_QUANTITY,
        case when (iterated_max_sr_days - sr_days) > 0 then (iterated_max_sr_days - sr_days) * a.max_sales_velocity else 0 end needed_quantity
    from kwc_product_info a
    inner join needed_qty b
    on a.asin = b.asin
),

final as
(
    select
        a.report_date,
        'KWC' seller_code,
        a.iteration_num,
        a.region,
        a.asin,
        a.SALES_VELOCITY,
        a.sr_days,
        a.iterated_max_sr_days,
        a.needed_quantity,
        a.asia_kwc_QUANTITY,
        a.additional_sr_Days,
        a.needed_quantity * stk.factor_po as allocated_po_asia_kwc_quantity,
        a.needed_quantity * stk.factor_3pl  as allocated_3pl_asia_kwc_quantity ,
        stk.qty_3pl,
        stk.qty_po,
        allocated_po_asia_kwc_quantity * stk.factor_po_ordered qty_po_ordered,
        allocated_po_asia_kwc_quantity * stk.factor_po_intransit qty_po_intransit
    from allocation a
    left join kwc_asia_purchase_orders stk on a.asin = stk.asin
)

-------------------------------------------------------------------------------------
select
    {{ dbt_utils.generate_surrogate_key(['seller_code', 'region', 'asin', 'report_date']) }} as surrogate_key,
    report_date,
    seller_code,
    region,
    asin,
    sales_velocity,
    sr_days as h_woc_amz_inb_stocks_in_days,
    sr_days / 7 as h_woc_amz_inb_stocks,
    needed_quantity as allocated_asia_kwc_quantity,
    asia_kwc_quantity as asia_kwc_quantity,
    additional_sr_Days needed_sr_days,
    iterated_max_sr_days max_Sr_Days,
    allocated_po_asia_kwc_quantity,
    allocated_3pl_asia_kwc_quantity,
    qty_3pl,
    qty_po,
    qty_po_ordered,
    qty_po_intransit
from final
