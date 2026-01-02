{{ config(
  materialized='table',
  tags=['dimension_tables', 'dim_product', 'daily', 'master_data'],
  meta={'owner': 'zehra.can@sellerx.com'}
) }}

{%- set selected_fields = [
        'item_id',
        'sku',
        'main_sku',
        'subsidiary_id',
        'brand_id',
        'netsuite_brand',
        'manufacturer_country_code',
        'manufacturer_country',
        'marketplace_id',
        'marketplace',
        'sellerx_sku',
        'non_amazon_sku',
        'upc_code',
        'asin',
        'fnsku',
        'item_type',
        'inactive',
        'discontinued_item',
        'product_description',
        'lot_control',
        'expiry_dated',
        'add_doc_required',
        'natural_length_cm',
        'natural_width_cm',
        'natural_height_cm',
        'net_weight_kg',
        'packed_length_cm',
        'packed_width_cm',
        'packed_height_cm',
        'volume_m3_ps',
        'gross_weight_kg',
        'unit_per_ctn',
        'length_ctn_cm',
        'width_ctn_cm',
        'height_ctn_cm',
        'master_ctn_gw_kg',
        'volume_m3_ctn',
        'moq',
        'supplier_lead_time',
        'default_supplier',
        'supplier_nr',
        'successfully_transmitted',
        'fail_transmitted',
        'corten_product_id',
        'send_to_lfs',
        'volume_landed_cost',
        'initial_fba_quantity_ca',
        'initial_fba_quantity_eu',
        'initial_fba_quantity_jp',
        'initial_fba_quantity_uk',
        'initial_fba_quantity_us',
        'no_fba_replenishment_ca',
        'no_fba_replenishment_eu',
        'no_fba_replenishment_jp',
        'no_fba_replenishment_uk',
        'no_fba_replenishment_us',
        'different_sku_fba_eu',
        'different_sku_fba_au',
        'different_sku_fba_ca',
        'different_sku_fba_jp',
        'different_sku_fba_mx',
        'different_sku_fba_us',
        'dangerous_goods',
        'freight_type',
        'is_partlist',
        'is_do_not_order',
        'is_sea_freight',
        'purchase_price',
        'currency',
        'responsible_purchaser',
        'sales_packaging',
        'subitem_of',
        'season',
        'no_replenishment_wheu',
        'last_purchase_price',
        'purchase_description',
        'lfs_shipping_category',
        'alias_internal_id',
        'is_alias',
        'sku_seal',
        'po_group',
        'po_group_id',
        'component_flag',
        'is_alias_inactive',
        'priority',
        'source',
        'lastmodifieddate',
        'created_date',
        'primary_ebay_sku',
        'primary_fba_sku_amz_eu_de',
        'primary_fba_sku_amz_uk',
        'primary_fba_sku_amz_us_na',
        'primary_shopify_sku',
        'primary_walmart_sku',
        'packaging_barcode_type',
        'actual_item_barcode',
        'actual_carton_barcode',
        'purchased_item_flag',
        'fnsku_us_na',
        'fnsku_ca',
        'fnsku_eu',
        'fnsku_uk',
        'fnsku_jp',
        'gtin_single_unit',
        'gtin_inner_pack',
        'gtin_master_carton',
        'gtin_pallet',
        'cartons_per_pallet',
        'label_owner',
        'prep_owner'
    ] -%}

{%- set selected_akeneo_fields = [
        'listing_date',
        'listing_date_master',
        'category_manager',
        'business_vertical',

        'bu',
        'pod',
        'squad',
        'division',
        'main_category',
        'sub_category',
        'sub_category_level_2',
        'sub_category_level_3',
        'sub_category_level_4',
        'sub_category_level_5',
        'leaf_vertical',
        'bu_leader',
        'pod_leader',
        'squad_manager',
        'ppc_manager',
        'netsuite_brand_name',
        'reporting_brand_name',
        'customer_brand_name',
        'brand_short_code',
        'category_path',
        'kw_waregroup',
        'kw_catalogue',
        'batteries',
        'business_unit',
        'fcst_group',
        'fcst_age_group',
        'age_group',
        'category',
        'akeneo_brand',
        'akeneo_brand_short_code',
        'akeneo_customer_brand',
        'akeneo_reporting_brand',
        'akeneo_netsuite_brand',
        'akeneo_entity',
        'akeneo_brand_director',
        'akeneo_brand_manager',
        ] -%}

with
dim_attr_subsidiary as (
    /*
        For now randomly one of the subsidiary is selected otherwise the products are duplicated
        if needed in the future and asked for business teams, we can set a business rule for selecting the
        subsidiary.
    */
    select
        its.item,
        max(its.subsidiary) as subsidiary
    from {{ ref('stg_dv_netsuite_itemsubsidiarymap') }} as its
    where its.subsidiary not in (67, 57, 38, 27)
    group by its.item
),

dim_attr_itemvendor as (
    select *
    from {{ ref('stg_dv_netsuite_itemvendor') }}
    where vendorcurrencyid is not null
    qualify row_number() over (
        partition by item
        order by preferredvendor desc
    ) = 1
),

dim_attr_moq as (
    select
        coalesce(moq.custrecord_moq_item, iv.item) as item,
        coalesce(moq.custrecord_moq_moq, 0) as moq,
        coalesce(moq.custrecord_moq_supplier, iv.vendor) as supplier,
        coalesce(moq.custrecord_moq_supplierlt, 0) as supplier_lead_time_days,
        coalesce(moq.custrecord_moq_defaultsupplier, iv.preferredvendor) as defaultsupplier,
        moq.id,
        v.entityid as supplier_nr,
        pog.name as po_group,
        v.custentity_sx_po_group as po_group_id
    from {{ ref('stg_dv_netsuite_itemvendor') }} as iv
    left join {{ ref('stg_dv_netsuite_customrecord_item_moq') }} as moq
        on iv.item = moq.custrecord_moq_item
        and iv.vendor = moq.custrecord_moq_supplier
    left join {{ ref('stg_dv_netsuite_vendor') }} as v
        on iv.vendor = v.id
    left join {{ ref('stg_dv_netsuite_customlist_sx_po_group') }} as pog
        on v.custentity_sx_po_group = pog.id
    qualify row_number() over (
        partition by coalesce(moq.custrecord_moq_item, iv.item)
        order by coalesce(moq.custrecord_moq_defaultsupplier, iv.preferredvendor) desc
    ) = 1
),

dim_attr_freight_type as (
    select
        id as freight_type_id,
        name as freight_type
    from {{ ref('stg_dv_netsuite_customlist_freighttype') }}
),

dim_attr_item_season as (
    select
        a.mapone as internal_item_id,
        listagg(b.name, ', ') as season
    from {{ ref('stg_dv_netsuite_map_item_custitem_sx_season') }} as a
    inner join {{ ref('stg_dv_netsuite_customlistcustlist_sx_season') }} as b
        on a.maptwo = b.id
    group by a.mapone
),

dim_attr_akeneo_brand as (
    select distinct
        a.sellerx_sku,
        bn.brand_short_code as brand_short_code,
        bn.customer_brand_name as customer_brand_name,
        bn.reporting_brand_name as reporting_brand_name,
        bn.netsuite_brand_name as netsuite_brand_name,

        a.customer_brand as akeneo_brand,
        bn.brand_short_code as akeneo_brand_short_code,
        bn.customer_brand_name as akeneo_customer_brand,
        bn.reporting_brand_name as akeneo_reporting_brand,
        bn.netsuite_brand_name as akeneo_netsuite_brand,
        case
            when bn.entity = 'elevate_brands' then 'Elevate Brands'
            when bn.entity = 'kwc' then 'KWC'
            when bn.entity = 'sx_legacy' then 'SX Legacy'
        end as akeneo_entity,
        bn.brand_director as akeneo_brand_director,
        bn.brand_manager as akeneo_brand_manager

    from {{ ref('stg_bridgex_akeneo_products_extended_version') }} as a
    left join {{ ref('dim_global_brand') }} as bn
        on a.customer_brand = bn.brand_code
    where
        a.customer_brand is not null
        and a.scope is null
),

dim_akeneo_listing_date as (

    select
        sellerx_sku,
        max(listing_date) as listing_date,
        max(listing_date) as listing_date_master
    from {{ ref('dim_akeneo_products_extended') }}
    group by all

),

dim_attr_akeneo as (

    select
        a.sellerx_sku,
        max(a.category_manager) as category_manager,
        round(max(a.waregroup), 0) as kw_waregroup,
        round(max(a.catalogue), 0) as kw_catalogue,
        c.listing_date,
        c.listing_date_master,
        max(a.batteries) as batteries,
        max(b.main_category) as main_category,
        max(b.category_level_1) as sub_category,
        max(b.category_level_2) as sub_category_level_2,
        max(b.category_level_3) as sub_category_level_3,
        max(b.category_level_4) as sub_category_level_4,
        max(b.category_level_5) as sub_category_level_5,
        max(b.business_vertical) as business_vertical,
        max(b.division) as division,
        max(b.path) as category_path,
        max(b.en_US) as leaf_vertical,
        max(b.bu) as bu,
        max(b.pod) as pod,
        max(b.squad) as squad,
        max(b.bu_leader) as bu_leader,
        max(b.pod_leader) as pod_leader,
        max(b.squad_manager) as squad_manager,
        max(b.ppc_manager) as ppc_manager,
        case
            when kw_waregroup in ('2', '99') then 'MA'
            when kw_waregroup in ('5') then 'SG'
            when kw_waregroup in ('1', '3', '4', '6', '95') then 'HG'
        end as business_unit,
        iff(kw_waregroup = '02',
                    iff(kw_catalogue in (20, 21, 22, 23), 'MA_SM',
                        iff(kw_catalogue in (24), 'MA_TB',
                            iff(kw_catalogue in (25, 26), 'MA_GA',
                            'OTHERS')))
            ,'OTHERS') as fcst_group_x,
        iff(date(c.listing_date_master) < date_from_parts(date_part(YEAR, dateadd(month, -36, current_date)), 3, 1), 'OLD',
                    iff(date(c.listing_date_master) < date_from_parts( date_part(YEAR, dateadd(month, -12, current_date)), 3, 1), 'MIDDLE' ,
                        iff(date(c.listing_date_master) < date_from_parts( date_part(YEAR, dateadd(month, -4, current_date)),
                        date_part(month, dateadd(month, -4, current_date)), 1), 'YOUNG', 'NEW'))) as age_group_x
    from {{ ref('dim_akeneo_products_extended') }} as a
    left join {{ ref('dim_akeneo_categories') }} as b
        on a.categories = b.code
    left join dim_akeneo_listing_date as c
        on a.sellerx_sku = c.sellerx_sku
    where a.locale is null and a.scope is null

    group by all

),

dim_component as (

    select assembly_item as sku from {{ ref('supply_chain_fct_bom_overview') }}
    union
    select component_item as sku from {{ ref('supply_chain_fct_bom_overview') }}

),

dim_component_bu_hierarchy as (

    select
        bom.detail_component as sku,
        coalesce(comp_sku.bu, top_sku.bu) as bu,
        coalesce(comp_sku.pod, top_sku.pod) as pod,
        coalesce(comp_sku.squad, top_sku.squad) as squad
    from {{ ref('supply_chain_fct_bom_hierarchy') }} as bom
    left join  {{ this }} top_sku
        on bom.top_level_assembly = top_sku.sku
    left join  {{ this }} comp_sku
        on bom.detail_component = comp_sku.sku

),

dim_kitting_sellerx_sku as (

    select
        kit_sku, part_sellerx_sku
    from {{ ref('dim_product_kits') }}
    where part_sellerx_sku is not null
    qualify row_number() over (partition by kit_sku order by part_sellerx_sku) = 1

),

dim_main as (
    select
        --unique key of source : natural key
        i.id as internal_item_id,

        --other dimensions
        i.cseg_av_brand as brand_id,  --brand dimension
        i.country_of_manufacture as manufacturer_country_code, --country dimension
        i.cust_item_slx_marketplace as marketplace_id, --marketplace , fba, fbm,

        --item attributes
        i.item_id as sku,
        i.item_id as main_sku,
        i.cust_item_sx_sellerx_sku as sellerx_sku,
        i.cust_item_slx_non_amazon_sku as non_amazon_sku,
        i.upc_code,
        i.cust_item_asin as asin,
        i.cust_item_fnsku as fnsku,
        i.item_type,
        i.is_inactive as inactive,
        i.cust_item_av_discontinued_item as discontinued_item,
        i.display_name as product_description,
        i.cust_item_lot_controlled_prod as lot_control,
        i.cust_item_expiry_dated_product as expiry_dated,
        i.cust_item_additional_documentation_requ as add_doc_required,
        i.cust_item_se_length_cm_nast as natural_length_cm,
        i.cust_item_se_width_cm_nast as natural_width_cm,
        i.cust_item_se_height_cm_nast as natural_height_cm,
        i.cust_item_se_weight_kg_nast as net_weight_kg,
        i.cust_item_se_length_cm_packed as packed_length_cm,
        i.cust_item_se_width_cm_packed as packed_width_cm,
        i.cust_item_se_height_cm_packed as packed_height_cm,
        coalesce(
            round((i.cust_item_se_length_cm_packed
            * i.cust_item_se_width_cm_packed
            * i.cust_item_se_height_cm_packed) / 1000000, 12),
            bianco.volume_m3_ps
        ) as volume_m3_ps,
        coalesce(i.cust_item_se_weight_kg_packed,bianco.gross_weight_kg) as gross_weight_kg,
        i.cust_item_se_unit_qty_master_car as unit_per_ctn, --vip value for kwc
        i.cust_item_se_length_cm_master_car as length_ctn_cm,
        i.cust_item_se_width_cm_master_car as width_ctn_cm,
        i.cust_item_se_height_cm_master_car as height_ctn_cm,
        coalesce(
            round((i.cust_item_se_length_cm_master_car
            * i.cust_item_se_width_cm_master_car
            * i.cust_item_se_height_cm_master_car) / 1000000, 12),
            bianco.volume_m3_ctn_method
        ) as volume_m3_ctn,
        i.cust_item_se_master_ctn_gw_kg as master_ctn_gw_kg,

        /*
        Begin --- These fields especially added for KWC migration!!!!
        */
        i.cust_item_sx_successfully_transmitted as successfully_transmitted,
        i.cust_item_sx_fail_transmitted as fail_transmitted,
        i.cust_item_av_product_id as Corten_Product_Id,
        i.cust_item_activein_lsf as send_to_lfs,
        i.cust_item_av_volume_landed_cost as volume_landed_cost,
        i.cust_item_sx_init_fba_qty_ca as initial_fba_quantity_ca,
        i.cust_item_sx_init_fba_qty_eu as initial_fba_quantity_eu,
        i.cust_item_sx_init_fba_qty_jp as initial_fba_quantity_jp,
        i.cust_item_sx_init_fba_qty_uk as initial_fba_quantity_uk,
        i.cust_item_sx_init_fba_qty_us as initial_fba_quantity_us,
        i.cust_item_sx_no_fba_rep_ca as no_fba_replenishment_ca,
        i.cust_item_sx_no_fba_rep_eu as no_fba_replenishment_eu,
        i.cust_item_sx_no_fba_rep_jp as no_fba_replenishment_jp,
        i.cust_item_sx_no_fba_rep_uk as no_fba_replenishment_uk,
        i.cust_item_sx_no_fba_rep_us as no_fba_replenishment_us,
        i.cust_item_dangerous_goods  as dangerous_goods,
        i.cust_item_sxc_diff_sku_fba_eu as different_sku_fba_eu,
        i.cust_item_sxc_diff_sku_fba_au as different_sku_fba_au,
        i.cust_item_sxc_diff_sku_fba_ca as different_sku_fba_ca,
        i.cust_item_sxc_diff_sku_fba_jp as different_sku_fba_jp,
        i.cust_item_sxc_diff_sku_fba_mx as different_sku_fba_mx,
        i.cust_item_sxc_diff_sku_fba_us as different_sku_fba_us,
        /*
        End --- These fields especially added for KWC migration!!!!
        */
        i.cust_item_sx_item_freight_type as freight_type_id,
        i.cust_item_cust_item_sx_category,
        i.custitem_sx_sales_packaging,
        i.custitem_sx_responsible_purchaser,
        i.custitem_sx_season,
        i.parent,
        i.custitem_sx_no_rep_wheu as no_replenishment_wheu,
        i.last_purchase_price,
        i.custitem_av_lfs_shipcategory,
        i.purchase_description,
        i.custitem_sx_sku_seal,
        i.lastmodifieddate,
        i.created_date,

        i.custitem_sx_primary_ebay_sku as primary_ebay_sku,
        i.custitem_sx_primary_fba_sku_amz_eu_de as primary_fba_sku_amz_eu_de ,
        i.custitem_sx_primary_fba_sku_amz_uk as primary_fba_sku_amz_uk,
        i.custitem_sx_primary_fba_sku_amz_us_na as primary_fba_sku_amz_us_na,
        i.custitem_sx_primary_shopify_sku as primary_shopify_sku,
        i.custitem_sx_primary_walmart_sku as primary_walmart_sku,
        i.custitem_sx_packaging_barcode_type as packaging_barcode_type,
        i.custitem_sx_actual_item_barcode as actual_item_barcode,
        i.custitem_sx_actual_carton_barcode as actual_carton_barcode,
        i.custitem_sx_purchased_item_flag as purchased_item_flag,
        i.custitem_sx_fnsku_us_na as fnsku_us_na,
        i.custitem_sx_fnsku_ca as fnsku_ca,
        i.custitem_sx_fnsku_eu as fnsku_eu,
        i.custitem_sx_fnsku_uk as fnsku_uk,
        i.custitem_sx_fnsku_jp as fnsku_jp,
        i.custitem_sx_gtin_single_unit as gtin_single_unit,
        i.custitem_sx_gtin_inner_pack as gtin_inner_pack,
        i.custitem_sx_gtin_master_carton as gtin_master_carton,
        i.custitem_sx_gtin_pallet as gtin_pallet,
        i.custitem_sx_cartons_per_pallet as cartons_per_pallet,
        i.custitem_celigo_amzio_label_owner as label_owner,
        i.custitem_celigo_amzio_prep_owner as prep_owner
    from {{ ref('stg_dv_netsuite_item') }} as i
    left join {{ ref('stg_sharepointx_finance_bsh_skus_dimensions') }} as bianco
        on i.item_id = bianco.sku
),

--netsuite main product data set
dim_main_enrichment_attributes as (
    select
        i.internal_item_id as item_id,
        i.sku,
        i.main_sku,
        --other dimensions from the main item table
        s.subsidiary as subsidiary_id,
        i.brand_id,  --brand dimension
        brand.name as netsuite_brand,
        i.manufacturer_country_code, --country dimension
        c.country_name as manufacturer_country,
        i.marketplace_id, --marketplace , FBA, FBM,
        m.name as marketplace,
        --item attributes from the main item table
        coalesce(i.sellerx_sku, kit.part_sellerx_sku) as sellerx_sku,
        i.non_amazon_sku,
        i.upc_code,
        i.asin,
        i.fnsku,
        i.item_type,
        i.inactive,
        i.discontinued_item,
        i.product_description,
        i.lot_control,
        i.expiry_dated,
        i.add_doc_required,
        i.natural_length_cm,
        i.natural_width_cm,
        i.natural_height_cm,
        i.net_weight_kg,
        i.packed_length_cm,
        i.packed_width_cm,
        i.packed_height_cm,
        i.volume_m3_ps,
        i.gross_weight_kg,
        i.unit_per_ctn, --VIP value for KWC
        i.length_ctn_cm,
        i.width_ctn_cm,
        i.height_ctn_cm,
        i.master_ctn_gw_kg,
        i.volume_m3_ctn,
        -----------------------------------
        --joined tables infos as attributes
        -----------------------------------
        mq.moq,
        mq.supplier_lead_time_days as supplier_lead_time,
        case when mq.defaultsupplier = 'T' then v.entityid || ' ' || v.companyname end as default_supplier,
        mq.supplier_nr,
        i.successfully_transmitted,
        i.fail_transmitted,
        i.corten_product_id,
        i.send_to_lfs,
        i.volume_landed_cost,
        i.initial_fba_quantity_ca,
        i.initial_fba_quantity_eu,
        i.initial_fba_quantity_jp,
        i.initial_fba_quantity_uk,
        i.initial_fba_quantity_us,
        i.no_fba_replenishment_ca,
        i.no_fba_replenishment_eu,
        i.no_fba_replenishment_jp,
        i.no_fba_replenishment_uk,
        i.no_fba_replenishment_us,
        i.different_sku_fba_eu,
        i.different_sku_fba_au,
        i.different_sku_fba_ca,
        i.different_sku_fba_jp,
        i.different_sku_fba_mx,
        i.different_sku_fba_us,
        i.dangerous_goods,
        ft.freight_type,

        case when i.item_type = 'Assembly' then 'TRUE' else 'FALSE' end as is_partlist,
        case when i.discontinued_item = 'T' then 'TRUE' else 'FALSE' end as is_do_not_order,
        case when ft.freight_type = 'Sea' then 'TRUE' else 'FALSE' end as is_sea_freight,
        vm.purchaseprice as purchase_price,
        cur.name as currency,
        rp.name as responsible_purchaser,
        sp.name as sales_packaging,
        i.parent as subitem_of,
        cis.season as season,
        i.no_replenishment_wheu,
        i.last_purchase_price,
        i.purchase_description,
        sc.name as lfs_shipping_category,
        null as alias_internal_id,
        false as is_alias,
        i.custitem_sx_sku_seal as sku_seal,

        mq.po_group,
        mq.po_group_id,
        case when dc.sku is not null then 'TRUE' else 'FALSE' end as component_flag,
        true as is_alias_inactive, --will be replaced below if the alias coming from alias table
        i.lastmodifieddate,
        i.created_date,

        i.primary_ebay_sku,
        i.primary_fba_sku_amz_eu_de ,
        i.primary_fba_sku_amz_uk,
        i.primary_fba_sku_amz_us_na,
        i.primary_shopify_sku,
        i.primary_walmart_sku,
        i.packaging_barcode_type,
        i.actual_item_barcode,
        i.actual_carton_barcode,
        i.purchased_item_flag,
        i.fnsku_us_na,
        i.fnsku_ca,
        i.fnsku_eu,
        i.fnsku_uk,
        i.fnsku_jp,
        i.gtin_single_unit,
        i.gtin_inner_pack,
        i.gtin_master_carton,
        i.gtin_pallet,
        i.cartons_per_pallet,
        i.label_owner,
        i.prep_owner,
        'netsuite' as source,
        '1' as priority
    from dim_main as i
    left outer join dim_attr_moq as mq
        on i.internal_item_id = mq.item
    left outer join dim_attr_freight_type as ft
        on i.freight_type_id = ft.freight_type_id
    left outer join dim_attr_subsidiary as s
        on i.internal_item_id = s.item
    left outer join dim_attr_itemvendor as vm
        on i.internal_item_id = vm.item
    left outer join {{ ref('stg_dv_netsuite_currency') }} as cur
        on vm.vendorcurrencyid = cur.id
    left outer join {{ ref('stg_dv_netsuite_country') }} as c
        on i.manufacturer_country_code = c.country_code
    left outer join {{ ref('stg_dv_netsuite_vendor') }} as v
        on mq.supplier = v.id
    left outer join {{ ref('stg_dv_netsuite_customlist_slx_marketplace_list') }} as m
        on i.marketplace_id = m.id
    left outer join {{ ref('stg_dv_netsuite_customlist_sx_responsible_purchaser') }} as rp
        on i.custitem_sx_responsible_purchaser = rp.id
    left outer join {{ ref('stg_dv_netsuite_customlist_sx_sales_packaging') }} as sp
        on i.custitem_sx_sales_packaging = sp.id
    left outer join dim_attr_item_season as cis
        on i.internal_item_id = cis.internal_item_id
    left outer join {{ ref('stg_dv_netsuite_customlist1422') }} as sc
        on i.custitem_av_lfs_shipcategory = sc.id
    left outer join {{ ref('stg_dv_netsuite_customrecord_cseg_av_brand') }} as brand
        on i.brand_id = brand.id
    left join dim_component as dc
        on i.sku = dc.sku
    left join dim_kitting_sellerx_sku as kit
        on i.sku = kit.kit_sku

),

-----------------------------------------------------------------
-------beg of getting extra product data-------------------------
-----------------------------------------------------------------
--netsuite aliases
alias_products as (
    select distinct
        pr.*
        replace (
            alias_pr.alias_sku_name as sku,
            alias_pr.sku as main_sku,
            null as item_id,
            coalesce(alias_pr.alias_asin, alias_pr.asin, pr.asin) as asin,
            alias_pr.alias_internal_id as alias_internal_id,
            true as is_alias,
            false as is_alias_inactive,
            2 as priority,
            alias_pr.last_modified as lastmodifieddate
        )
    from dim_main_enrichment_attributes pr
    inner join {{ ref('dim_netsuite_item_alias') }} alias_pr
        on pr.item_id = alias_pr.sku_internal_id
    where alias_pr.alias_sku_name is not null
),

--kwc products list
kwc_products as (

    select
        {{ selected_fields | join(', ') }},
        {{ selected_akeneo_fields | join(', ') }},
    from {{ ref('int_dim_product_kwc') }}

),

--manual upload file
manual_uploaded_products as (

    select
        {{ selected_fields | join(', ') }},
        {{ selected_akeneo_fields | join(', ') }},
    from {{ ref('int_dim_product_manual_upload') }} mp

),

--get missing products from the order source
order_source as (

    select
        {{ selected_fields | join(', ') }},
        {{ selected_akeneo_fields | join(', ') }},
    from {{ ref('int_dim_product_orders') }}

),
-----------------------------------------------------------------
-------end of getting extra product data-------------------------
-----------------------------------------------------------------

merged as (

    select
        {{ selected_fields | join(', ') }},
        {% for field in selected_akeneo_fields %}
            null as {{ field }},
        {% endfor %}
    from dim_main_enrichment_attributes
    where not (subsidiary_id = 29 and brand_id = 28)

    union all

    select
        {{ selected_fields | join(', ') }},
        {% for field in selected_akeneo_fields %}
            null as {{ field }},
        {% endfor %}
    from alias_products
    where not (subsidiary_id = 29 and brand_id = 28)

    union all

    select
        {{ selected_fields | join(', ') }},
        {{ selected_akeneo_fields | join(', ') }}
    from kwc_products

    union all

    select
        {{ selected_fields | join(', ') }},
        {{ selected_akeneo_fields | join(', ') }}
    from manual_uploaded_products

    union all

    select
        {{ selected_fields | join(', ') }},
        {{ selected_akeneo_fields | join(', ') }}
    from order_source

),

--getting missing business units for old KWC products ,
--those are not created on akeneo thats why they are not coming from
merged_business_unit as (
    select m.*
            replace(
                coalesce(m.business_unit, kwc.business_unit) as business_unit
            )
    from merged as m
    left join {{ ref('stg_utils_raw_merge_kwc_business_units_old') }} as kwc
        on m.main_sku = kwc.sku
),

merged_akeneo_attr_enrichment as (

    select
        --if any of them calculated in sub models
        --for kwc old records some are not loaded to netsuite, and thos may have
        --different attribute values fot these following fields
        --and manula upload has it own akeneo calculation
        --order does not have any
        --if a product is not falling into any of these cases,
        --it will be basically joined to the akeneo through the sellerx_sku
        m.*
        replace(
            coalesce(a.listing_date, m.listing_date) as listing_date,
            coalesce(a.listing_date_master, m.listing_date_master) as listing_date_master,
            coalesce(a.category_manager, m.category_manager) as category_manager,
            coalesce(a.business_vertical, m.business_vertical) as business_vertical,
            coalesce(a.bu, m.bu, dch.bu) as bu,
            coalesce(a.pod, m.pod, dch.pod) as pod,
            coalesce(a.squad, m.squad, dch.squad) as squad,
            coalesce(a.division, m.division) as division,
            /*to be removed later*/
            coalesce(a.main_category, m.main_category) as category, --this will be cleaned later : https://app.asana.com/1/11557756382280/project/1208482517132350/task/1210192649926310
            /*to be removed later*/
            coalesce(a.main_category, m.main_category) as main_category,
            coalesce(a.sub_category, m.sub_category) as sub_category,
            coalesce(a.sub_category_level_2, m.sub_category_level_2) as sub_category_level_2,
            coalesce(a.sub_category_level_3, m.sub_category_level_3) as sub_category_level_3,
            coalesce(a.sub_category_level_4, m.sub_category_level_4) as sub_category_level_4,
            coalesce(a.sub_category_level_5, m.sub_category_level_5) as sub_category_level_5,
            coalesce(a.leaf_vertical, m.leaf_vertical) as leaf_vertical,
            coalesce(a.bu_leader, m.bu_leader) as bu_leader,
            coalesce(a.pod_leader, m.pod_leader) as pod_leader,
            coalesce(a.squad_manager, m.squad_manager) as squad_manager,
            coalesce(a.ppc_manager, m.ppc_manager) as ppc_manager,

            coalesce(a.category_path, m.category_path) as category_path,
            coalesce(a.kw_waregroup, m.kw_waregroup) as kw_waregroup,
            coalesce(a.kw_catalogue, m.kw_catalogue) as kw_catalogue,
            coalesce(a.batteries, m.batteries) as batteries,
            coalesce(a.business_unit, m.business_unit) as business_unit,
            coalesce(m.fcst_group, iff(m.freight_type = 'Sea', 'SEAFREIGHT', a.fcst_group_x), 'OTHERS') as fcst_group,
            coalesce(m.age_group, a.age_group_x, 'NEW') as age_group, --if there is no record or date it is mapped to new, above see akeneo, so the remaining nulls are assigned to new as in the old version.
            coalesce(concat(coalesce(m.fcst_group, iff(m.freight_type = 'Sea', 'SEAFREIGHT', a.fcst_group_x)), '_', coalesce(m.age_group, a.age_group_x)), 'OTHERS_NEW') as fcst_age_group,
            coalesce(ab.brand_short_code, m.brand_short_code) as brand_short_code,
            coalesce(ab.customer_brand_name, m.customer_brand_name) as customer_brand_name,
            coalesce(ab.reporting_brand_name, m.reporting_brand_name) as reporting_brand_name,
            coalesce(ab.netsuite_brand_name, m.netsuite_brand_name) as netsuite_brand_name,

            coalesce(ab.akeneo_brand, ab.akeneo_brand) as akeneo_brand,
            /*to be removed later*/
            coalesce(ab.akeneo_brand_short_code, m.akeneo_brand_short_code) as akeneo_brand_short_code,
            coalesce(ab.akeneo_customer_brand, m.akeneo_customer_brand) as akeneo_customer_brand,
            coalesce(ab.akeneo_reporting_brand, m.akeneo_reporting_brand) as akeneo_reporting_brand,
            coalesce(ab.akeneo_netsuite_brand, m.akeneo_netsuite_brand) as akeneo_netsuite_brand,
            /*to be removed later*/
            coalesce(ab.akeneo_entity, m.akeneo_entity) as akeneo_entity,
            coalesce(ab.akeneo_brand_director, m.akeneo_brand_director) as akeneo_brand_director,
            coalesce(ab.akeneo_brand_manager, m.akeneo_brand_manager) as akeneo_brand_manager
        )
    from merged_business_unit as m
    left outer join dim_attr_akeneo as a
        on m.sellerx_sku = a.sellerx_sku
    left outer join dim_attr_akeneo_brand as ab
        on m.sellerx_sku = ab.sellerx_sku
    left join dim_component_bu_hierarchy as dch
        on m.sku = dch.sku
),

currency_rate as (

    select base_currency, exchange_rate
    from {{ ref('stg_dv_netsuite_currency_rate') }}
    where true
    and transcation_currency = 1 --EUR
    qualify row_number() over (partition by base_currency order by effective_date desc) = 1

),

eur_fields as (
    select
        p.*,
        div0(p.purchase_price, cr.exchange_rate) as purchase_price_eur,
        div0(p.last_purchase_price, cr2.exchange_rate) as last_purchase_price_eur
    from merged_akeneo_attr_enrichment p

    left join {{ ref('stg_dv_netsuite_currency') }} c
        on c.symbol = p.currency
    left join currency_rate cr
        on cr.base_currency = c.id

    left join {{ ref('stg_dv_netsuite_subsidiary') }} s
        on s.id = 1 --root subsidiary
    left join currency_rate cr2
        on cr2.base_currency = s.currency

),

add_eur_fields as (

    select a.* exclude (subitem_of),

        a.subitem_of::number(38, 0) as subitem_of,
        b.sku as subitem_of_sku,
        b.sellerx_sku as subitem_of_sellerx_sku

    from eur_fields as a
    left join eur_fields as b
        on a.subitem_of = b.item_id

),

old_new_reporting_brands_mapping as (

    select
        *
    from {{ ref('int_dim_product_brand_mapping') }}

),

final_brand_mapping as (

    select
        f.* replace (
            coalesce(f.akeneo_brand, map.akeneo_brand) as akeneo_brand,
            coalesce(f.akeneo_brand_short_code, map.akeneo_brand_short_code) as akeneo_brand_short_code,
            coalesce(f.akeneo_customer_brand, map.akeneo_customer_brand) as akeneo_customer_brand,
            coalesce(f.akeneo_reporting_brand, map.akeneo_reporting_brand) as akeneo_reporting_brand,
            coalesce(f.akeneo_netsuite_brand, map.akeneo_netsuite_brand) as akeneo_netsuite_brand,
            coalesce(f.akeneo_entity, map.akeneo_entity) as akeneo_entity,
            coalesce(f.akeneo_brand_director, map.akeneo_brand_director) as akeneo_brand_director,
            coalesce(f.akeneo_brand_manager, map.akeneo_brand_manager) as akeneo_brand_manager
        )
    from add_eur_fields as f
    left join old_new_reporting_brands_mapping as map
        on f.sku = map.sku

),

-- fix inconsistencies of different categories / brands for the same ASIN
attributes_by_asin as (
    select 
        asin,
        {% for field in [
            'business_vertical', 'bu', 'pod', 'squad', 'division', 'main_category', 
            'sub_category', 'sub_category_level_2', 'sub_category_level_3', 'sub_category_level_4', 'sub_category_level_5',
            'category_path', 'bu_leader', 'pod_leader', 'squad_manager','ppc_manager',
            'akeneo_brand', 'akeneo_brand_short_code', 'akeneo_customer_brand', 'akeneo_reporting_brand', 
            'akeneo_netsuite_brand', 'akeneo_entity', 'akeneo_brand_director', 'akeneo_brand_manager',
            'netsuite_brand', 'reporting_brand_name', 'customer_brand_name', 'brand_short_code', 'category'
        ] %}
        first_value({{ field }}) over (
            partition by asin 
            order by case when {{ field }} is not null then 1 else 0 end desc, priority, inactive, discontinued_item, customer_brand_name
        ) as {{ field }}{% if not loop.last %},{% endif %}
        {% endfor %}
    from final_brand_mapping
    where asin is not null
    qualify row_number() over (partition by asin order by priority asc) = 1
),

sku_asin_mapping as (

    select 
        sku,
        asin
    from {{ ref('stg_bridgex_amazon_order_tracking') }}
    qualify row_number() over (partition by sku order by purchased_at desc) = 1

),

-- ASINs are added from Amazon Orders instead of relying on Netsuite
add_missing_asin as (
    select
        f.* replace (coalesce(a.asin, f.asin) as asin)
    from final_brand_mapping as f
    left join sku_asin_mapping as a
        on f.sku = a.sku
),

final as (

    select 

        f.* replace (
            coalesce(
                a.business_vertical, 
                f.business_vertical,
                case
                    when f.business_unit = 'MA' then 'Mobile'
                    when f.business_unit = 'SG' then 'Soft Goods'
                    when f.business_unit = 'HG' then 'Hard Goods'
                    else null
                end
            ) as business_vertical,
            coalesce(a.bu, f.bu) as bu,
            coalesce(a.pod, f.pod) as pod,
            coalesce(a.squad, f.squad) as squad,
            coalesce(a.division, f.division) as division,
            coalesce(a.main_category, f.main_category) as main_category,
            coalesce(a.sub_category, f.sub_category) as sub_category,
            coalesce(a.sub_category_level_2, f.sub_category_level_2) as sub_category_level_2,
            coalesce(a.sub_category_level_3, f.sub_category_level_3) as sub_category_level_3,
            coalesce(a.sub_category_level_4, f.sub_category_level_4) as sub_category_level_4,
            coalesce(a.sub_category_level_5, f.sub_category_level_5) as sub_category_level_5,
            coalesce(a.category_path, f.category_path) as category_path,
            coalesce(a.bu_leader, f.bu_leader) as bu_leader,
            coalesce(a.pod_leader, f.pod_leader) as pod_leader,
            coalesce(a.squad_manager, f.squad_manager) as squad_manager,
            coalesce(a.ppc_manager, f.ppc_manager) as ppc_manager,
            coalesce(a.akeneo_brand, f.akeneo_brand) as akeneo_brand,
            coalesce(a.akeneo_brand_short_code, f.akeneo_brand_short_code) as akeneo_brand_short_code,
            coalesce(a.customer_brand_name, f.customer_brand_name, a.akeneo_customer_brand, f.akeneo_customer_brand) as akeneo_customer_brand, -- if customer_brand_name is not null, use it, otherwise use akeneo_customer_brand as customer brand is more accurate
            coalesce(a.reporting_brand_name, f.reporting_brand_name, a.akeneo_reporting_brand, f.akeneo_reporting_brand) as akeneo_reporting_brand,
            coalesce(a.netsuite_brand, f.netsuite_brand, a.akeneo_netsuite_brand, f.akeneo_netsuite_brand) as akeneo_netsuite_brand,
            coalesce(a.akeneo_entity, f.akeneo_entity) as akeneo_entity,
            coalesce(a.akeneo_brand_director, f.akeneo_brand_director) as akeneo_brand_director,
            coalesce(a.akeneo_brand_manager, f.akeneo_brand_manager) as akeneo_brand_manager,
            coalesce(a.netsuite_brand, f.netsuite_brand) as netsuite_brand,
            coalesce(a.reporting_brand_name, f.reporting_brand_name) as reporting_brand_name,
            coalesce(a.customer_brand_name, f.customer_brand_name) as customer_brand_name,
            coalesce(a.brand_short_code, f.brand_short_code) as brand_short_code,
            coalesce(a.category, f.category) as category
        )

    from add_missing_asin as f
    left join attributes_by_asin as a
        on f.asin = a.asin

)

select 
    {{ dbt_utils.generate_surrogate_key(['f.sku']) }} as surrogate_key,
    * exclude (priority)
from final as f