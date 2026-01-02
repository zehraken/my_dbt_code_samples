{{
  config(
    materialized='table',
    tags=['custom_schedule','inventory_tracker'],
    uniquekey='surrogate_key',
    alias='fct_inv_tr_demands',
    meta={'owner': 'zehra.can@sellerx.com'}
) }}

with recursive
blanket_po as (
    select
        region,
        asin,
        allocated_blanketpo_asia_quantity
    from {{ ref('supply_chain_fct_inv_tr_blanket_po') }}
    where report_date = to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd')
),

stocks_3pl as (
    select
        stk.asin,
        case when stk.region = 'WHEU' then 'EU' else stk.region end as region,
        sum(stk.total_units) as total_units
    from {{ ref('supply_chain_fct_inv_tr_3pl_stocks') }} as stk
    where stk.report_date = date('{{ get_inv_tr_reporting_date(0) }}')
    group by all
),

stocks_3pl_kwc as (
    select
        stk.asin,
        stk.region,
        sum(stk.total_units) as total_units
    from {{ ref('supply_chain_fct_inv_tr_3pl_stocks') }} as stk
    where
        stk.report_date = date('{{ get_inv_tr_reporting_date(0) }}')
        and stk.seller_name = 'KW-Commerce'
        and stk.region <> 'WHEU'
    group by all
),

kwc_wheu_stocks as (
    select * from {{ ref('int_kwc_wheu_stocks') }}
),

transfer_orders as (
    select * from {{ ref('int_transfer_orders') }}
),

fba_stocks as (
    select * from {{ ref('int_product_kpi_stocks') }}
    where seller_code <> 'KWC'
),

fba_stocks_kwc as (
    select * from {{ ref('int_product_kpi_stocks') }}
    where seller_code = 'KWC'
),

apll_stocks as (
    select seller_name,asin,apll_region as region,eta,sum(quantity_tobe_received) as quantity_tobe_received from {{ ref('int_apll_quantities') }}
    group by all
)
,
awd_transfer_orders as (
    select
        seller_name,
        asin,
        'US' as region,
        eta,
        sum(quantity_to_be_received) as quantity_tobe_received
    from
        (
            select
                seller_name,
                asin,
                case
                    when to_date(dateadd(day, 14, order_date)) < '{{ get_inv_tr_reporting_date(0) }}' then to_date(dateadd(day, 7, '{{ get_inv_tr_reporting_date(0) }}'))
                    else to_date(dateadd(day, 14, order_date))
                end as eta,
                quantity_ordered - quantity_received as quantity_to_be_received
            from {{ ref('fct_transfer_orders') }}
            where
                (celigo_inbship_id like '%STAR%' or other_order_reference like '%AWD%' or other_order_reference like '%STAR%')
                and order_status not in ('Received', 'Closed')
        )
    group by all
)
,

kitting_work_orders as (
    select
        asin,
        region,
        end_date_updated as stock_date,
        sum(work_order_quantity) as work_order_quantity
    from {{ ref('int_kitting_work_order') }}
    group by all

)
,
kwc_asia_stocks as (
    select
        region,
        asin,
        allocated_asia_kwc_quantity,
        allocated_po_asia_kwc_quantity,
        allocated_3pl_asia_kwc_quantity
    from {{ ref('supply_chain_fct_inv_tr_kwc_asia_stocks') }}
    where report_date = to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd')
),

stock_transactions as (
    select
        'INITIALSTOCK' as type,
        'ON HAND' as sub_type,
        spt.stock_date,
        --, spt.SELLER_CODE as SELLER_CODE
        spt.region,
        spt.asin,
        sum(
            coalesce(pl3.total_units, 0)
            + coalesce(spt.stock_quantity, 0)
            + coalesce(tord.transfered_quantity, 0)
            + coalesce(bpo.allocated_blanketpo_asia_quantity, 0)
        ) as stock_quantity
    from fba_stocks as spt
    left join stocks_3pl as pl3
        on spt.region = pl3.region
        and spt.asin = pl3.asin
        --and spt.stock_date = pl3.report_date
        --and spt.seller_Code = pl3.seller_Code
    left join transfer_orders as tord
        on spt.region = tord.region
        and spt.asin = tord.asin
        --and spt.seller_Code = tord.seller_Code
    left join blanket_po as bpo
        on spt.region = bpo.region
        and spt.asin = bpo.asin
    group by all

    union all

    select
        type,
        sub_type,
        stock_date,
        region,
        asin,
        sum(stock_quantity) as stock_quantity
    from (     -- grouping all subtype COMING_ORDER to avoid repeating stock date from different inputs
        select
            'TRANSACTIONS' as type,
            'COMING_ORDER' as sub_type,
            po.eta as stock_date,
            --, po.seller_code
            po.region,
            po.asin,
            sum(po.quantity_tobe_received) as stock_quantity
        from {{ ref('supply_chain_fct_inv_tr_purchase_orders') }} as po
        where
            po.seller_code not in ('KWC')
            and eta >= date('{{ get_inv_tr_reporting_date(0) }}')
            and (
                has_quantity_at_supplier_flag = 'N'
                or
                (has_quantity_at_supplier_flag = 'Y' and inbound_shipment_flag = 'Y')
            )
            and not exists
            (
                select null from {{ ref('supply_chain_fct_inv_tr_purchase_orders') }} as pox
                where
                    1 = 1
                    and pox.report_date = po.report_date
                    and pox.eta <= dateadd('day', 21, date('{{ get_inv_tr_reporting_date(0) }}'))
                    and coalesce(pox.warehouse_type, '-') = 'FBA'
                    and po.asin = pox.asin
                    and po.region = pox.region
                    --and po.seller_Code = pox.seller_Code
                    and po.eta = pox.eta
                    and po.warehouse_type = pox.warehouse_type
                    and pox.seller_code not in ('KWC')
                    and pox.purchase_order_channel = 'AMAZON'
                    and pox.fba_shipment_id like 'FBA%'
            )
            and po.report_date = date('{{ get_inv_tr_reporting_date(0) }}')
            and po.purchase_order_channel = 'AMAZON'
        group by all

        union all
        select
            'TRANSACTIONS' as type,
            'COMING_ORDER' as sub_type,
            awd.eta as stock_date,
            --, po.seller_code
            awd.region,
            awd.asin,
            sum(awd.quantity_tobe_received) as stock_quantity
        from awd_transfer_orders as awd
        where awd.seller_name not in ('KW-Commerce')
        group by all

        union all

        select
            'TRANSACTIONS' as type,
            'COMING_ORDER' as sub_type,
            stock_date,
            region,
            asin,
            sum(work_order_quantity) as stock_quantity
        from kitting_work_orders
        group by all

        union all

        select
            'TRANSACTIONS' as type,
            'COMING_ORDER' as sub_type,
            eta as stock_date,
            region,
            asin,
            sum(quantity_tobe_received) as stock_quantity
        from apll_stocks
        where seller_name not in ('KW-Commerce')
        group by all
    )
    group by all

    union all

    select distinct
        'TRANSACTIONS' as type,
        'TARGET_SALES' as sub_type,
        dp.forecasting_date as stock_date,
        --dp.seller_Code,
        dp.region,
        dp.asin,
        (-1) * sales_units_per_day as daily_units
    from {{ ref('fct_demand_plan_daily') }} as dp
    where
        forecasting_date >= to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd') --DATE(dateadd('day',-1, sysdate()))
        and coalesce(dp.seller_code, '-') not in ('KW-Commerce')
),

stock_transactions_kwc as (
    select
        'INITIALSTOCK' as type,
        'ON HAND' as sub_type,
        spt.stock_date,
        --, spt.SELLER_CODE as SELLER_CODE
        spt.region,
        spt.asin,
        sum(
            coalesce(pl3.total_units, 0)
            + coalesce(spt.stock_quantity, 0)
            + coalesce(tord.transfered_quantity, 0)
            + coalesce(asia.allocated_asia_kwc_quantity, 0)
            + coalesce(kwc_po.wheu_quantity, 0)
            + coalesce(bpo.allocated_blanketpo_asia_quantity, 0)
        ) as stock_quantity
    from fba_stocks_kwc as spt
    left join transfer_orders as tord
        on spt.region = tord.region
        and spt.asin = tord.asin
        --and spt.seller_Code = tord.seller_Code
    left join kwc_asia_stocks as asia
        on spt.region = asia.region
        and spt.asin = asia.asin
        --and spt.seller_Code = asia.seller_Code
        --and spt.stock_date = asia.report_date
    left join kwc_wheu_stocks as kwc_po
        on spt.region = kwc_po.region
        and spt.asin = kwc_po.asin
        --and spt.seller_Code = kwc_po.seller_Code
    left join blanket_po as bpo
        on spt.region = bpo.region
        and spt.asin = bpo.asin
    left join stocks_3pl_kwc as pl3
        on spt.asin = pl3.asin
        and spt.region = pl3.region
    group by all

    union all
    select
        type,
        sub_type,
        stock_date,
        region,
        asin,
        sum(stock_quantity) as stock_quantity
    from (
    select
        'TRANSACTIONS' as type,
        'COMING_ORDER' as sub_type,
        awd.eta as stock_date,
        --, po.seller_code
        awd.region,
        awd.asin,
        sum(awd.quantity_tobe_received) as stock_quantity
    from awd_transfer_orders as awd
    where awd.seller_name in ('KW-Commerce')
    group by all

    union all
    select
        'TRANSACTIONS' as type,
        'COMING_ORDER' as sub_type,
        eta as stock_date,
        region,
        asin,
        sum(quantity_tobe_received) as stock_quantity
        from apll_stocks
        where seller_name in ('KW-Commerce')
        group by all

    union all

    select
        'TRANSACTIONS' as type,
        'COMING_ORDER' as sub_type,
        po.eta as stock_date,
        --, po.seller_code
        po.region,
        po.asin,
        sum(po.quantity_tobe_received) as stock_quantity
    from {{ ref('supply_chain_fct_inv_tr_purchase_orders') }} as po
    where
        po.seller_code in ('KWC')
        and eta >= date('{{ get_inv_tr_reporting_date(0) }}') --curr date
        and (
            has_quantity_at_supplier_flag = 'N'
            or
            (has_quantity_at_supplier_flag = 'Y' and inbound_shipment_flag = 'Y')
        )
        and not exists
        (
            select null from {{ ref('supply_chain_fct_inv_tr_purchase_orders') }} as pox
            where
                pox.report_date = po.report_date
                and pox.eta <= dateadd('day', 21, date('{{ get_inv_tr_reporting_date(0) }}')) --curr date
                and coalesce(pox.warehouse_type, '-') = 'FBA'
                and po.asin = pox.asin
                and po.region = pox.region
                --and po.seller_code = pox.seller_code
                and po.eta = pox.eta
                and po.warehouse_type = pox.warehouse_type
                and pox.seller_code in ('KWC')
                and pox.purchase_order_channel = 'AMAZON'
                and pox.fba_shipment_id like 'FBA%'
        )
        and po.report_date = date('{{ get_inv_tr_reporting_date(0) }}') --curr date
        and po.purchase_order_channel = 'AMAZON'
    group by all
    )
    group by all

    union all

    select
        'TRANSACTIONS' as type,
        'TARGET_SALES' as sub_type,
        dp.forecasting_date as stock_date,
        --'KWC' seller_Code,
        region,
        asin,
        (-1) * sales_units_per_day as daily_units
    from {{ ref('fct_demand_plan_daily') }} as dp
    where
        dp.forecasting_date >= to_date('{{ get_inv_tr_reporting_date() }}', 'yyyy-mm-dd')
        and dp.seller_code = 'KW-Commerce'


),


stock_temp as (
    select
        --row_number() over (partition by seller_code, region, asin order by stock_Date, type) seq_num
        type,
        sub_type,
        stock_date,
        region,
        --,SELLER_CODE as SELLER_CODE
        asin,
        stock_quantity,
        row_number() over (
            partition by region, asin
            order by stock_date, type
        ) as seq_num
    from stock_transactions
    where asin <> '(blank)'
),

stock_temp_kwc as (
    select
        --row_number() over (partition by seller_code, region, asin order by stock_Date, type) seq_num
        type,
        sub_type,
        stock_date,
        region,
        --,SELLER_CODE as SELLER_CODE
        asin,
        stock_quantity,
        row_number() over (
            partition by region, asin
            order by stock_date, type
        ) as seq_num
    from stock_transactions_kwc
),

cte as (
    select
        t.seq_num,
        t.type,
        t.sub_type,
        t.stock_date,
        --,t.SELLER_CODE as SELLER_CODE
        t.region,
        t.asin,
        t.stock_quantity, --number
        t.stock_quantity as new_on_hand --desired
    from stock_temp as t
    where
        seq_num = 1
        and type = 'INITIALSTOCK'

    union all

    select
        sub.seq_num,
        sub.type,
        sub.sub_type,
        sub.stock_date,
        --,sub.SELLER_CODE as SELLER_CODE
        sub.region,
        sub.asin,
        sub.stock_quantity,  --number
        (case
            when main.new_on_hand + sub.stock_quantity < 0 then 0
            else main.new_on_hand + sub.stock_quantity
        end)
    --    main.seq_num + 1
    from cte as main inner join
        stock_temp as sub
        on sub.seq_num = main.seq_num + 1
        --and sub.seller_code = main.seller_code
        and main.asin = sub.asin
        and main.region = sub.region

),

cte_kwc as (
    select
        t.seq_num,
        t.type,
        t.sub_type,
        t.stock_date,
        --,t.SELLER_CODE as SELLER_CODE
        t.region,
        t.asin,
        t.stock_quantity, --number
        t.stock_quantity as new_on_hand --desired
    from stock_temp_kwc as t
    where
        seq_num = 1
        and type = 'INITIALSTOCK'

    union all

    select
        sub.seq_num,
        sub.type,
        sub.sub_type,
        sub.stock_date,
        --,sub.SELLER_CODE as SELLER_CODE
        sub.region,
        sub.asin,
        sub.stock_quantity,  --number
        (case
            when main.new_on_hand + sub.stock_quantity < 0 then 0
            else main.new_on_hand + sub.stock_quantity
        end)
    --    main.seq_num + 1
    from cte_kwc as main inner join
        stock_temp_kwc as sub
        on sub.seq_num = main.seq_num + 1
        --and sub.seller_code = main.seller_code
        and main.asin = sub.asin
        and main.region = sub.region

),

merge_all as (
    select
        t.seq_num,
        t.type,
        t.sub_type,
        t.stock_date,
        t.region,
        t.asin,
        t.stock_quantity,
        t.new_on_hand,
        'FALSE' as kwc_flag
    from cte as t
    union all
    select
        t.seq_num,
        t.type,
        t.sub_type,
        t.stock_date,
        t.region,
        t.asin,
        t.stock_quantity,
        t.new_on_hand,
        'TRUE' as kwc_flag
    from cte_kwc as t

),

final as (
    select
        {{ dbt_utils.generate_surrogate_key(['f.seq_num', 'f.type', 'f.sub_type', 'f.stock_date', 'f.region', 'f.asin']) }} as surrogate_key,
        f.seq_num,
        f.type,
        f.sub_type,
        f.stock_date,
        p.seller_code,
        f.region,
        f.asin,
        f.stock_quantity,
        f.new_on_hand,
        f.kwc_flag
    from merge_all as f
    left join {{ ref('int_product_brand') }} as p
        on f.asin = p.asin
)

select * from final
