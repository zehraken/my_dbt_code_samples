{% macro get_monthly_internal_kpi_data(table_name) %}

    select
        timestampdiff(month, kpi_month_start, current_date) as kpi_month_index,
        'M' || to_char(kpi_month_index) as kpi_month,
        k.kpi_type,
        k.kpi_name,
        date(k.kpi_month_start) as kpi_month_start,
        k.channel,
        k.region,
        k.asin,
        k.sellerx_sku,
        k.kpi_value
    from {{ table_name }} as k

{% endmacro %}
