{% macro get_inv_tr_reporting_date(offset_days=-1) %}
    {#{%- call statement('report_dates', fetch_result=True) -%}
        SELECT
            CURRENT_DATE() AS system_date,
            DATEADD('day', {{ offset_days }}, CURRENT_DATE()) AS reporting_date
    {%- endcall -%}

    {%- set results = load_result('report_dates') -%}
    {%- set reporting_date = results['data'][0][1] -%}

    {{ return(reporting_date) }}
    #}

    {% set current_date = modules.datetime.date.today() %}
    {% set reporting_date = current_date + modules.datetime.timedelta(days=offset_days) %}
    {{ return(reporting_date.strftime('%Y-%m-%d')) }}

    {#
    this part can be used for manual runs
    {% if offset_days == -1 %}
        {{ return('2025-10-25') }}
    {% elif offset_days == 0 %}
        {{ return('2025-10-26') }}
    {% else %}
        {% set base_date = modules.datetime.datetime.strptime('2025-10-26', '%Y-%m-%d').date() %}
        {% set new_date = base_date + modules.datetime.timedelta(days=offset_days) %}
        {{ return(new_date.strftime('%Y-%m-%d')) }}
    {% endif %}
    #}

{% endmacro %}
