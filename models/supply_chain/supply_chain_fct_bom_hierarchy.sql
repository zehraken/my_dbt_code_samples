{{ config(
    tags=['daily', 'fact_tables'],
    materialized='table',
    unique_key='surrogate_key',
    alias='fct_bom_hierarchy',
    meta={'owner': 'zehra.can@sellerx.com'}
) }}

with recursive bom_hierarchy as (

    select
        s.assembly_item,
        s.component_item,
        1 as level,
        cast(s.assembly_item || '->' || s.component_item as varchar) as path,
        s.component_quantity
    from {{ ref('supply_chain_fct_bom_overview') }} as s
    where s.assembly_item not in (
        select component_item
        from {{ ref('supply_chain_fct_bom_overview') }}
    )

    union all

    select
        h.assembly_item,
        s.component_item,
        h.level + 1,
        cast(h.path || '->' || s.component_item as varchar) as path,
        coalesce(s.component_quantity, 0) * coalesce(h.component_quantity, 0) as component_quantity
    from bom_hierarchy h
    join {{ ref('supply_chain_fct_bom_overview') }} s
        on h.component_item = s.assembly_item

),

all_assemblies as (
    select distinct assembly_item
    from {{ ref('supply_chain_fct_bom_overview') }}
),

all_levels_data as (

    select
        b.assembly_item AS top_level_assembly,
        b.component_item AS detail_component,
        b.level,
        b.path,
        b.component_quantity,
        case
            when a.assembly_item is null then 'Y'
            else 'N'
        end as is_leaf
    from bom_hierarchy as b
    left join all_assemblies as a
        on b.component_item = a.assembly_item

),

/*find_leaf_level as (

    select top_level_assembly, max(level) as leaf_level
    from all_levels_data
    --where top_level_assembly = 'CPVG01-02534AZ'
    group by all

),*/

final as (

    {% set surrogate_key = dbt_utils.generate_surrogate_key(['a.top_level_assembly', 'a.detail_component']) ~ " as surrogate_key" %}

    select
        {{ surrogate_key }},
        a.top_level_assembly,
        a.detail_component,
        a.level,
        a.path,
        --case when a.level = leaf_level then 'Y' else 'N' end is_leaf,
        is_leaf,
        component_quantity
    from all_levels_data as a
    --left join find_leaf_level as l
    --    on a.top_level_assembly = l.top_level_assembly

)

select * from final
