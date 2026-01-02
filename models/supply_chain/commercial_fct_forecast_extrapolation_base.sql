--!!!!!!!!!!!!!!
-- this is very important!!! dont do any full refresh on this table
--!!!!!!!!!!!!!!
{%- call statement('report_dates', fetch_result=True) -%}
SELECT
    current_date as system_date,
    --to_date('2024-10-01', 'yyyy-mm-dd') as system_date,
    dateadd('day', -1, system_date) reporting_date
{%- endcall -%}

{%- if execute -%}
    {%-set reporting_date = load_result('report_dates')['data'][0][1]-%}
{%- endif -%}


{{ config(
    tags=['daily','forecast'],
    materialized='incremental',
    unique_key='surrogate_key',
    incremental_strategy='delete+insert',
    on_schema_change='append_new_columns',
    full_refresh = false,
    alias = 'fct_forecast_extrapolation_base',
    meta={'owner': 'zehra.can@sellerx.com'}
) }}

with final as (
    select
        t.SELLER_CODE,
        t.REGION,
        t.CHANNEL,
        t.ASIN,
        t.YEAR_MONTH,
        t.UNITS_SOLD,
        t.OOS_DAYS,
        t.DAYS_COUNT,
        t.sold_days,
        t.EXTRAPOLATED_UNITS_SOLD,
        t.STOCK_OUT_MONTH,
        t.STOCK_OUT_7d,
        case when t.STOCK_OUT_MONTH = 1 then nvl(x.Extrapolated_unit_month,t.EXTRAPOLATED_UNITS_SOLD) else t.EXTRAPOLATED_UNITS_SOLD end Extrapolated_unit_month,
        case when t.STOCK_OUT_7d = 1 then nvl(x.Extrapolated_unit_7d,t.EXTRAPOLATED_UNITS_SOLD) else t.EXTRAPOLATED_UNITS_SOLD end Extrapolated_unit_7d
    from {{ ref('commercial_fct_forecast_extrapolation_sales') }} t

    {% if is_incremental() -%}

    left join (
        select
            t.SELLER_CODE,
            t.REGION,
            t.CHANNEL,
            t.ASIN,
            avg(Extrapolated_unit_month) Extrapolated_unit_month,
            avg(Extrapolated_unit_7d) Extrapolated_unit_7d
        --this data model refers to the existing table itself, to be able to calculate the existing 3-months previous values
        -- so here this is important !! to use as a source the table (not the ref to the data model
        -- itself which yileds recursive model usage!! and not work)
        from {{ this }} t
        where t.year_month <= to_char(dateadd('month', -1, to_date('{{ (reporting_date) }}', 'yyyy-mm-dd')), 'yyyymm')
        and t.year_month >= to_char(dateadd('month', -3, to_date('{{ (reporting_date) }}', 'yyyy-mm-dd')), 'yyyymm')
        group by all
    ) x
        on t.SELLER_CODE = x.seller_code
        and t.REGION = x.region
        and t.CHANNEL = x.channel
        and t.ASIN = x.asin

    {% else -%}

    left join (
        select
            null as SELLER_CODE,
            null as REGION,
            null as CHANNEL,
            null as ASIN,
            null as Extrapolated_unit_month,
            null as Extrapolated_unit_7d
    ) x
        on t.SELLER_CODE = x.seller_code
        and t.REGION = x.region
        and t.CHANNEL = x.channel
        and t.ASIN = x.asin

	{%- endif %}

    where 1=1
    and t.year_month = to_char(to_date('{{ (reporting_date) }}', 'yyyy-mm-dd'), 'yyyymm')--202401
)

select
    {{ dbt_utils.generate_surrogate_key(['channel', 'region', 'asin', 'year_month']) }} as surrogate_key,
    t.seller_code,
    t.region,
    t.channel::varchar(20) channel,
    t.asin,
    t.year_month,
    t.units_sold,
    t.oos_days,
    t.days_count,
    t.sold_days,
    t.extrapolated_units_sold,
    t.stock_out_month,
    t.stock_out_7d,
    t.extrapolated_unit_month,
    t.extrapolated_unit_7d,
    sysdate() as etl_run_time
from final t
