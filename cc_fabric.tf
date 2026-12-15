locals {
  l2_virtual_networks = flatten([
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
      for vn in try(fabric_site.l2_virtual_networks, []) : merge(
        vn,
        {
          "fabric_site_name" : try(fabric_site.name, null)
        }
      )
    ]
  ])

  anycast_gateways = flatten([
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
      for vn in try(fabric_site.anycast_gateways, []) : merge(
        vn,
        {
          "fabric_site_name" : try(fabric_site.name, null)
        }
      )
    ]
  ])

  anycast_gateways_anchoring = {
    for anycast_gateway in local.anycast_gateways :
    "${anycast_gateway.fabric_site_name}#_#${anycast_gateway.ip_pool_name}" => anycast_gateway
    if try(local.anchored_vn_lookup[anycast_gateway.l3_virtual_network], null) != null
    && anycast_gateway.fabric_site_name != local.anchored_vn_lookup[anycast_gateway.l3_virtual_network]
  }

  anycast_gateways_base = {
    for anycast_gateway in local.anycast_gateways :
    anycast_gateway.ip_pool_name => anycast_gateway
    if !(try(local.anchored_vn_lookup[anycast_gateway.l3_virtual_network], null) != null
    && anycast_gateway.fabric_site_name != local.anchored_vn_lookup[anycast_gateway.l3_virtual_network])
  }

  anycast_gateways_by_fabric_site = {
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) :
    fabric_site.name => [
      for anycast_gateway in try(fabric_site.anycast_gateways, []) : merge(
        anycast_gateway,
        {
          "fabric_site_name" : try(fabric_site.name, null)
        }
      )
    ]
  }

  anycast_gateways_base_by_fabric_site = {
    for fabric_site, anycast_gateways in local.anycast_gateways_by_fabric_site :
    fabric_site => [
      for anycast_gateway in anycast_gateways : anycast_gateway
      if !(try(local.anchored_vn_lookup[anycast_gateway.l3_virtual_network], null) != null
      && fabric_site != local.anchored_vn_lookup[anycast_gateway.l3_virtual_network])
    ]
  }

  anycast_gateways_anchoring_by_fabric_site = {
    for fabric_site, anycast_gateways in local.anycast_gateways_by_fabric_site :
    fabric_site => [
      for anycast_gateway in anycast_gateways : anycast_gateway
      if try(local.anchored_vn_lookup[anycast_gateway.l3_virtual_network], null) != null
      && fabric_site != local.anchored_vn_lookup[anycast_gateway.l3_virtual_network]
    ]
  }

  # Zone anycast_gateways is a list of ip_pool_name strings referencing the parent
  # site's anycast_gateways. Full config is looked up from the parent site
  anycast_gateways_by_fabric_zone = {
    for entry in flatten([
      for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
        for fabric_zone in try(fabric_site.fabric_zones, []) : {
          zone_name        = fabric_zone.name
          parent_site_name = fabric_site.name
          gateways = [
            for pool_name in try(fabric_zone.anycast_gateways, []) : merge(
              one([
                for gw in try(fabric_site.anycast_gateways, []) :
                gw if gw.ip_pool_name == pool_name
              ]),
              {
                "fabric_site_name" : fabric_zone.name
                "parent_fabric_site_name" : fabric_site.name
              }
            )
          ]
        }
      ]
    ]) : entry.zone_name => entry
  }

  l2_virtual_networks_by_fabric_zone = flatten([
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
      for fabric_zone in try(fabric_site.fabric_zones, []) : [
        for vn_name in try(fabric_zone.l2_virtual_networks, []) : merge(
          one([
            for vn in try(fabric_site.l2_virtual_networks, []) :
            vn if vn.name == vn_name
          ]),
          {
            "zone_name" : fabric_zone.name
            "parent_site_name" : fabric_site.name
          }
        )
      ]
    ]
  ])

  all_vn_names = [
    for vn in try(local.catalyst_center.fabric.l3_virtual_networks, []) :
    try(vn.name, vn)
  ]

  l3_virtual_networks_fabric_zone = {
    for vn in flatten([
      for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
        for fabric_zone in try(fabric_site.fabric_zones, []) : [
          for vn in try(fabric_zone.l3_virtual_networks, []) : {
            name             = vn
            fabric_site_name = fabric_zone.name
          }
        ]
      ]
    ]) : vn.name => vn.fabric_site_name...
  }

  l3_virtual_networks_fabric_site = {
    for vn in flatten([
      for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
        for vn in try(fabric_site.l3_virtual_networks, []) : {
          name             = try(vn.name, vn)
          fabric_site_name = fabric_site.name
        }
      ]
    ]) : vn.name => vn.fabric_site_name...
  }

  l3_virtual_networks_all = flatten([
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
      for vn in try(fabric_site.l3_virtual_networks, []) : {
        name             = try(vn.name, vn)
        fabric_site_name = fabric_site.name
      }
    ]
  ])

  # L3 VNs for fabric zones (used in multistate mode)
  l3_virtual_networks_all_zones = flatten([
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
      for fabric_zone in try(fabric_site.fabric_zones, []) : [
        for vn in try(fabric_zone.l3_virtual_networks, []) : {
          name                    = vn
          fabric_zone_name        = fabric_zone.name
          parent_fabric_site_name = fabric_site.name
        }
      ]
    ]
  ])

  l3_virtual_networks = {
    for key in keys(local.l3_virtual_networks_fabric_site_complete) : key => concat(
      try(local.l3_virtual_networks_fabric_site[key], []),
      try(local.l3_virtual_networks_fabric_zone[key], [])
    )
  }

  global_l3_virtual_networks = {
    for vn in try(local.catalyst_center.fabric.l3_virtual_networks, []) : vn.name => []
  }

  anchored_vn_lookup = {
    for vn in try(local.catalyst_center.fabric.l3_virtual_networks, []) :
    vn.name => vn.anchor_site
    if try(vn.anchor_site, null) != null
  }

  global_non_anchored_l3_virtual_networks = {
    for name, vn in local.global_l3_virtual_networks : name => vn
    if try(local.anchored_vn_lookup[name], null) == null
  }

  anchored_global_l3_virtual_networks_anchor_site = {
    for name, anchor_site in local.anchored_vn_lookup :
    name => anchor_site
    if contains(local.sites, anchor_site)
  }

  site_stage_global_l3_virtual_networks_to_lookup = {
    for name, vn in local.global_l3_virtual_networks : name => vn
    if(
      try(local.anchored_vn_lookup[name], null) == null ||
      !contains(local.sites, try(local.anchored_vn_lookup[name], ""))
    )
  }

  l3_virtual_networks_fabric_site_complete = {
    for vn in local.all_vn_names :
    vn => concat(
      lookup(local.l3_virtual_networks_fabric_site, vn, []),
      lookup(local.l3_virtual_networks_fabric_zone, vn, [])
    )
  }

  # The extended node aliases (cc_extended_nodes.tf) win over hostnames: an
  # extended node is identified by its serial number, so a device that happens to
  # carry the same hostname must not take its place.
  device_name_to_id = try(merge(
    { for device in data.catalystcenter_network_devices.all_devices.devices : device.hostname => device.id },
    local.extended_node_aliases
  ), {})

  device_name_to_ip = try(merge(
    {
      for device in try(local.catalyst_center.inventory.devices, []) : device.name => device.device_ip
      if try(device.device_ip, null) != null
    },
    {
      for device in try(local.catalyst_center.inventory.devices, []) : device.fqdn_name => device.device_ip
      if try(device.fqdn_name, null) != null && try(device.device_ip, null) != null
    }
  ), {})

  # Site state that provisions every control-plane device of an SDA transit owns that transit: the global
  # state only sees its own inventory, so in multi-state layouts it can never confirm a CP provisioned elsewhere.
  site_owned_sda_transits = !var.manage_global_settings && length(var.managed_sites) != 0 ? [
    for transit in try(local.catalyst_center.fabric.transits, []) : transit.name
    if try(transit.type, local.defaults.catalyst_center.fabric.transits.type, "") == "SDA_LISP_PUB_SUB_TRANSIT" && length(try(transit.control_plane_devices, [])) > 0 && alltrue([
      for device in try(transit.control_plane_devices, []) :
      anytrue([for prov in local.all_provisioned_devices : prov.name == device && prov.state == "PROVISION" && contains(local.sites, try(prov.site, "NONE"))])
    ])
  ] : []
}

data "catalystcenter_transit_network" "transit" {
  # `create_per_site` is only honored for IP_BASED_TRANSIT (see resource below); only those
  # flagged transits are excluded from the lookup, everything else is still read by name.
  # SDA transits owned by this site state (see local.site_owned_sda_transits) are created, not looked up.
  for_each = var.manage_global_settings == false && length(var.managed_sites) != 0 ? toset([for transit in try(local.catalyst_center.fabric.transits, []) : transit.name if !(try(transit.create_per_site, false) && try(transit.type, local.defaults.catalyst_center.fabric.transits.type, "") == "IP_BASED_TRANSIT") && !contains(local.site_owned_sda_transits, transit.name)]) : toset([])

  name = each.key
}

resource "catalystcenter_transit_network" "transit" {
  for_each = { for transit in try(local.catalyst_center.fabric.transits, []) : transit.name => transit if(var.manage_global_settings &&
    alltrue([
      for device in try(transit.control_plane_devices, []) :
      contains(local.provisioned_sda_transit_cp_devices, device)
    ])) || (!var.manage_global_settings && length(var.managed_sites) == 0) ||
    (!var.manage_global_settings && length(var.managed_sites) != 0 && try(transit.create_per_site, false) && try(transit.type, local.defaults.catalyst_center.fabric.transits.type, "") == "IP_BASED_TRANSIT") ||
    contains(local.site_owned_sda_transits, transit.name)
  }

  name                              = each.key
  type                              = try(each.value.type, local.defaults.catalyst_center.fabric.transits.type, null)
  routing_protocol_name             = try(each.value.type, "") == "IP_BASED_TRANSIT" ? try(each.value.routing_protocol_name, local.defaults.catalyst_center.fabric.transits.routing_protocol_name, null) : null
  autonomous_system_number          = try(each.value.type, "") == "IP_BASED_TRANSIT" ? try(each.value.autonomous_system_number, local.defaults.catalyst_center.fabric.transits.autonomous_system_number, null) : null
  is_multicast_over_transit_enabled = try(each.value.type, "") == "SDA_LISP_PUB_SUB_TRANSIT" ? try(each.value.multicast_over_sda_transit, local.defaults.catalyst_center.fabric.transits.multicast_over_sda_transit, null) : null
  control_plane_network_device_ids  = try(each.value.type, "") != "IP_BASED_TRANSIT" ? [for device in try(each.value.control_plane_devices, []) : try(local.device_name_to_id[device], local.device_name_to_id[local.name_to_fqdn_mapping[device]], local.device_ip_to_id[local.device_name_to_ip[device]], null)] : null

  depends_on = [catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device]
}

resource "catalystcenter_fabric_site" "fabric_site" {
  for_each = { for site in try(local.catalyst_center.fabric.fabric_sites, []) : site.name => site if contains(local.sites, site.name) }

  authentication_profile_name = try(each.value.authentication_template.name, each.value.authentication_template_name, local.defaults.catalyst_center.fabric.fabric_sites.authentication_template.name, null)
  site_id                     = var.use_bulk_api ? coalesce(try(local.site_id_list_bulk[each.key], null), try(local.data_source_created_sites_list[each.key], null)) : coalesce(try(local.site_id_list[each.key], null), try(local.data_source_site_list[each.key], null), try(local.data_source_created_sites_list[each.key], null))
  pub_sub_enabled             = try(each.value.pub_sub_enabled, local.defaults.catalyst_center.fabric.fabric_sites.pub_sub_enabled, null)

  depends_on = [catalystcenter_floor.floor, catalystcenter_building.building, catalystcenter_area.area_0, catalystcenter_area.area_1, catalystcenter_area.area_2, catalystcenter_area.area_3, catalystcenter_area.area_4, catalystcenter_area.area_5, catalystcenter_area.area_6, catalystcenter_area.area_7, catalystcenter_area.area_8, catalystcenter_area.area_9, catalystcenter_area.area_10, catalystcenter_telemetry_settings.telemetry_settings, catalystcenter_aaa_settings.aaa_servers, data.catalystcenter_sites.created_sites, terraform_data.before_fabric_template_deployments]
}

resource "catalystcenter_apply_pending_fabric_events" "fabric_pending_events" {
  for_each = { for site in try(local.catalyst_center.fabric.fabric_sites, []) : site.name => site if contains(local.sites, site.name) && try(site.reconfigure, false) == true }

  fabric_id = try(catalystcenter_fabric_site.fabric_site[each.key].id, null)

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation]
}

locals {
  fabric_zones = flatten([
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
      for fabric_zone in try(fabric_site.fabric_zones, []) : merge(
        fabric_zone,
        {
          "parent_fabric_site_name" : fabric_site.name
        }
      )
    ]
  ])
}

resource "catalystcenter_fabric_zone" "fabric_zone" {
  for_each = {
    for zone in try(local.fabric_zones, []) : zone.name => zone
    if contains(local.sites, zone.parent_fabric_site_name) && (
      var.use_bulk_api ? (
        contains(keys(local.site_id_list_bulk), zone.name)
        ) : (
        contains(keys(local.site_id_list), zone.name) ||
        contains(keys(local.data_source_site_list), zone.name)
      )
    )
  }

  authentication_profile_name = try(each.value.authentication_template.name, each.value.authentication_template_name, local.defaults.catalyst_center.fabric.fabric_sites.authentication_template.name, null)
  site_id                     = var.use_bulk_api ? coalesce(try(local.site_id_list_bulk[each.key], null), try(local.data_source_created_sites_list[each.key], null)) : coalesce(try(local.site_id_list[each.key], null), try(local.data_source_site_list[each.key], null), try(local.data_source_created_sites_list[each.key], null))

  depends_on = [catalystcenter_fabric_site.fabric_site]
}

data "catalystcenter_fabric_sites" "fabric_sites" {
}

locals {
  fabric_zone_id_list = { for k, v in catalystcenter_fabric_zone.fabric_zone : k => v.id }

  fabric_site_id_list = { for k, v in catalystcenter_fabric_site.fabric_site : k => v.id }

  data_source_fabric_site_id_list = try({ for site in data.catalystcenter_fabric_sites.fabric_sites.sites : site.site_id => site.id }, {})

  combined_fabric_id_list = merge(
    local.fabric_site_id_list,
    local.fabric_zone_id_list,
    { for site_name, site_id in local.data_source_site_list :
      site_name => local.data_source_fabric_site_id_list[site_id]
      if contains(keys(local.data_source_fabric_site_id_list), site_id)
    }
  )
}

resource "catalystcenter_fabric_l3_virtual_network" "global_l3_vn" {
  for_each = var.manage_global_settings ? try(local.global_non_anchored_l3_virtual_networks, {}) : {}

  virtual_network_name = each.key
  merge_fabric_sites   = try(local.defaults.catalyst_center.fabric.l3_virtual_networks.merge_fabric_sites, false)

  lifecycle {
    ignore_changes = [
      fabric_ids
    ]
  }

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, terraform_data.anchor_change_validation]
}

data "catalystcenter_fabric_l3_virtual_network" "l3_vn" {
  for_each = var.manage_global_settings == false && length(var.managed_sites) != 0 ? try(local.site_stage_global_l3_virtual_networks_to_lookup, {}) : {}

  virtual_network_name = each.key
}

resource "catalystcenter_virtual_network_to_fabric_site" "l3_vn_to_fabric_site" {
  for_each = { for l3_vn in try(local.l3_virtual_networks_all, []) : "${l3_vn.name}#_#${l3_vn.fabric_site_name}" => l3_vn if contains(local.sites, l3_vn.fabric_site_name) && length(var.managed_sites) != 0 }

  virtual_network_name = each.value.name
  virtual_network_id   = try(catalystcenter_fabric_l3_virtual_network.l3_vn[each.value.name].id, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn[each.value.name].id, catalystcenter_fabric_l3_virtual_network.global_l3_vn[each.value.name].id, data.catalystcenter_fabric_l3_virtual_network.l3_vn[each.value.name].id)
  fabric_site_id       = try(local.fabric_site_id_list[each.value.fabric_site_name], null)

  depends_on = [catalystcenter_fabric_site.fabric_site]
}

resource "catalystcenter_virtual_network_to_fabric_site" "l3_vn_to_fabric_zone" {
  for_each = {
    for l3_vn in try(local.l3_virtual_networks_all_zones, []) : "${l3_vn.name}#_#${l3_vn.fabric_zone_name}" => l3_vn
    if contains(local.sites, l3_vn.parent_fabric_site_name) && length(var.managed_sites) != 0
  }

  virtual_network_name = each.value.name
  virtual_network_id   = try(catalystcenter_fabric_l3_virtual_network.l3_vn[each.value.name].id, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn[each.value.name].id, catalystcenter_fabric_l3_virtual_network.global_l3_vn[each.value.name].id, data.catalystcenter_fabric_l3_virtual_network.l3_vn[each.value.name].id)
  fabric_site_id       = try(local.fabric_zone_id_list[each.value.fabric_zone_name], null)

  depends_on = [catalystcenter_fabric_zone.fabric_zone, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site]
}

resource "catalystcenter_fabric_l3_virtual_network" "l3_vn" {
  for_each = !var.manage_global_settings && length(var.managed_sites) == 0 ? (length(local.l3_virtual_networks) > 0 ? local.l3_virtual_networks : {}) : {}

  virtual_network_name = each.key
  merge_fabric_sites   = try(local.defaults.catalyst_center.fabric.l3_virtual_networks.merge_fabric_sites, false)
  fabric_ids = length([
    for site in each.value : local.combined_fabric_id_list[site]
    if contains(keys(local.combined_fabric_id_list), site)
    ]) > 0 ? [
    for site in each.value : local.combined_fabric_id_list[site]
    if contains(keys(local.combined_fabric_id_list), site)
  ] : null
  anchored_site_id = try(local.combined_fabric_id_list[local.anchored_vn_lookup[each.key]], null)

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_zone.fabric_zone, catalystcenter_fabric_device.border_device, catalystcenter_fabric_device.control_plane_device, catalystcenter_fabric_device.wireless_controller, catalystcenter_fabric_device.edge_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_devices.fabric_devices_zone]
}

resource "catalystcenter_fabric_l3_virtual_network" "anchored_site_l3_vn" {
  for_each = !var.manage_global_settings && length(var.managed_sites) != 0 ? try(local.anchored_global_l3_virtual_networks_anchor_site, {}) : {}

  virtual_network_name = each.key
  merge_fabric_sites   = try(local.defaults.catalyst_center.fabric.l3_virtual_networks.merge_fabric_sites, false)
  fabric_ids           = try(local.combined_fabric_id_list[each.value], null) != null ? [local.combined_fabric_id_list[each.value]] : null
  anchored_site_id     = try(local.combined_fabric_id_list[each.value], null)

  lifecycle {
    ignore_changes = [
      fabric_ids
    ]

    precondition {
      condition     = try(local.combined_fabric_id_list[each.value], null) != null
      error_message = "Anchored L3 VN ${each.key} declares anchor_site '${each.value}', but that site is not resolvable as a fabric site in this stage (not found in combined_fabric_id_list). The anchor site must be a fabric site created or already present in the stage that owns it."
    }
  }

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_zone.fabric_zone, catalystcenter_fabric_device.border_device, catalystcenter_fabric_device.control_plane_device, catalystcenter_fabric_device.wireless_controller, catalystcenter_fabric_device.edge_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_devices.fabric_devices_zone, terraform_data.anchor_change_validation]
}

resource "catalystcenter_fabric_l2_virtual_network" "l2_vn" {
  for_each = { for vn in try(local.l2_virtual_networks, []) : "${vn.name}#_#${vn.fabric_site_name}" => vn if(var.manage_global_settings && contains(local.sites, vn.fabric_site_name)) || (!var.manage_global_settings && contains(local.sites, vn.fabric_site_name)) }

  fabric_id                          = catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id
  vlan_name                          = try(each.value.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.vlan_name, null)
  vlan_id                            = try(each.value.vlan_id, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.vlan_id, null)
  traffic_type                       = try(each.value.traffic_type, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.traffic_type, null)
  fabric_enabled_wireless            = try(each.value.fabric_enabled_wireless, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.fabric_enabled_wireless, null)
  wireless_flooding_enabled          = try(each.value.wireless_flooding_enabled, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.wireless_flooding_enabled, null)
  associated_l3_virtual_network_name = try(each.value.associated_l3_virtual_network_name, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.associated_l3_virtual_network_name, null)

  depends_on = [catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site]
}

data "catalystcenter_fabric_l2_virtual_network" "l2_vn_zone_parent" {
  for_each = {
    for vn in try(local.l2_virtual_networks_by_fabric_zone, []) :
    "${vn.name}#_#${vn.zone_name}" => vn
    if contains(local.sites, vn.parent_site_name) && try(vn.vlan_id, null) == null
  }

  fabric_id = catalystcenter_fabric_site.fabric_site[each.value.parent_site_name].id
  vlan_name = try(each.value.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.vlan_name, null)

  depends_on = [catalystcenter_fabric_l2_virtual_network.l2_vn]
}

resource "catalystcenter_fabric_l2_virtual_network" "l2_vn_zone" {
  for_each = {
    for vn in try(local.l2_virtual_networks_by_fabric_zone, []) :
    "${vn.name}#_#${vn.zone_name}" => vn
    if contains(local.sites, vn.parent_site_name)
  }

  fabric_id                          = catalystcenter_fabric_zone.fabric_zone[each.value.zone_name].id
  vlan_name                          = try(each.value.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.vlan_name, null)
  vlan_id                            = try(each.value.vlan_id, data.catalystcenter_fabric_l2_virtual_network.l2_vn_zone_parent["${each.value.name}#_#${each.value.zone_name}"].vlan_id, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.vlan_id, null)
  traffic_type                       = try(each.value.traffic_type, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.traffic_type, null)
  fabric_enabled_wireless            = try(each.value.fabric_enabled_wireless, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.fabric_enabled_wireless, null)
  wireless_flooding_enabled          = try(each.value.wireless_flooding_enabled, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.wireless_flooding_enabled, null)
  associated_l3_virtual_network_name = try(each.value.associated_l3_virtual_network_name, local.defaults.catalyst_center.fabric.fabric_sites.l2_virtual_networks.associated_l3_virtual_network_name, null)

  depends_on = [
    catalystcenter_fabric_zone.fabric_zone,
    catalystcenter_fabric_l2_virtual_network.l2_vn,
    catalystcenter_fabric_l3_virtual_network.l3_vn,
    catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_zone,
  ]
}

resource "catalystcenter_anycast_gateway" "anycast_gateway" {
  for_each = { for key, anycast_gateway in local.anycast_gateways_base : key => anycast_gateway if contains(local.sites, anycast_gateway.fabric_site_name) && var.use_bulk_api == false }

  fabric_id                                 = catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id
  virtual_network_name                      = try(each.value.l3_virtual_network, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.l3_virtual_network, null)
  ip_pool_name                              = try(each.value.ip_pool_name, null)
  additional_ip_pools                       = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try([for idx, pool in each.value.additional_ip_pools : { name = try(pool.name, pool), order = try(pool.order, idx + 2) }], null)
  vlan_name                                 = try(each.value.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_name, null)
  vlan_id                                   = try(each.value.vlan_id, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_id, null)
  traffic_type                              = try(each.value.traffic_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.traffic_type, null)
  critical_pool                             = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.critical_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.critical_pool, null)
  intra_subnet_routing_enabled              = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.intra_subnet_routing_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.intra_subnet_routing_enabled, null)
  ip_directed_broadcast                     = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.ip_directed_broadcast, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.ip_directed_broadcast, null)
  l2_flooding_enabled                       = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.layer2_flooding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.layer2_flooding, null)
  wireless_flooding_enabled                 = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.wireless_flooding_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_flooding_enabled, null)
  multiple_ip_to_mac_addresses              = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.multiple_ip_to_mac_addresses, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.multiple_ip_to_mac_addresses, null)
  wireless_pool                             = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.wireless_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_pool, null)
  auto_generate_vlan_name                   = try(each.value.auto_generate_vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.auto_generate_vlan_name, null)
  pool_type                                 = try(each.value.pool_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.pool_type, null)
  security_group_name                       = try(each.value.security_group_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.security_group_name, null)
  supplicant_based_extended_node_onboarding = try(each.value.supplicant_based_extended_node_onboarding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.supplicant_based_extended_node_onboarding, null)
  tcp_mss_adjustment                        = try(each.value.tcp_mss_adjustment, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.tcp_mss_adjustment, null)
  group_based_policy_enforcement_enabled    = try(each.value.group_based_policy_enforcement_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.group_based_policy_enforcement_enabled, null)

  lifecycle {
    # The provider cannot refresh this write-only create-time value.
    ignore_changes = [auto_generate_vlan_name]
  }

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site]
}

resource "catalystcenter_anycast_gateway" "anycast_gateway_anchoring" {
  for_each = { for key, anycast_gateway in local.anycast_gateways_anchoring : key => anycast_gateway if contains(local.sites, anycast_gateway.fabric_site_name) && var.use_bulk_api == false }

  fabric_id                                 = catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id
  virtual_network_name                      = try(each.value.l3_virtual_network, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.l3_virtual_network, null)
  ip_pool_name                              = try(each.value.ip_pool_name, null)
  additional_ip_pools                       = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try([for idx, pool in each.value.additional_ip_pools : { name = try(pool.name, pool), order = try(pool.order, idx + 2) }], null)
  vlan_name                                 = try(each.value.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_name, null)
  vlan_id                                   = try(each.value.vlan_id, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_id, null)
  traffic_type                              = try(each.value.traffic_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.traffic_type, null)
  critical_pool                             = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.critical_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.critical_pool, null)
  intra_subnet_routing_enabled              = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.intra_subnet_routing_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.intra_subnet_routing_enabled, null)
  ip_directed_broadcast                     = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.ip_directed_broadcast, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.ip_directed_broadcast, null)
  l2_flooding_enabled                       = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.layer2_flooding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.layer2_flooding, null)
  wireless_flooding_enabled                 = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.wireless_flooding_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_flooding_enabled, null)
  multiple_ip_to_mac_addresses              = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.multiple_ip_to_mac_addresses, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.multiple_ip_to_mac_addresses, null)
  wireless_pool                             = lookup(each.value, "pool_type", "") == "FABRIC_AP" || lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.wireless_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_pool, null)
  auto_generate_vlan_name                   = try(each.value.auto_generate_vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.auto_generate_vlan_name, null)
  pool_type                                 = try(each.value.pool_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.pool_type, null)
  security_group_name                       = try(each.value.security_group_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.security_group_name, null)
  supplicant_based_extended_node_onboarding = try(each.value.supplicant_based_extended_node_onboarding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.supplicant_based_extended_node_onboarding, null)
  tcp_mss_adjustment                        = try(each.value.tcp_mss_adjustment, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.tcp_mss_adjustment, null)
  group_based_policy_enforcement_enabled    = lookup(each.value, "pool_type", "") == "EXTENDED_NODE" ? try(each.value.group_based_policy_enforcement_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.group_based_policy_enforcement_enabled, null) : null

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site, catalystcenter_anycast_gateway.anycast_gateway, catalystcenter_anycast_gateways.anycast_gateways]
}

# Catalyst Center propagates mutable gateway settings from a fabric site to its
# zones and rejects PUTs for zone gateways (NCHS20230). Read existing zone values
# during planning so changing the parent does not also schedule a zone update.
# New memberships still use the parent's desired settings for their POST.
data "catalystcenter_anycast_gateways" "zone_gateways" {
  for_each = {
    for zone_name, entry in local.anycast_gateways_by_fabric_zone : zone_name => entry
    if length(entry.gateways) > 0 && contains(local.sites, entry.parent_site_name)
  }

  id        = catalystcenter_fabric_zone.fabric_zone[each.key].id
  fabric_id = catalystcenter_fabric_zone.fabric_zone[each.key].id
}

locals {
  observed_zone_gateway_settings = {
    for zone_name, zone in data.catalystcenter_anycast_gateways.zone_gateways : zone_name => {
      for gw in coalesce(zone.anycast_gateways, []) : gw.ip_pool_name => {
        additional_ip_pools                       = gw.additional_ip_pools
        vlan_name                                 = gw.vlan_name
        vlan_id                                   = gw.vlan_id
        traffic_type                              = gw.traffic_type
        ip_directed_broadcast                     = gw.ip_directed_broadcast
        layer2_flooding                           = gw.l2_flooding_enabled
        wireless_flooding_enabled                 = gw.wireless_flooding_enabled
        multiple_ip_to_mac_addresses              = gw.multiple_ip_to_mac_addresses
        wireless_pool                             = gw.wireless_pool
        pool_type                                 = gw.pool_type
        security_group_name                       = gw.security_group_name
        supplicant_based_extended_node_onboarding = gw.supplicant_based_extended_node_onboarding
        tcp_mss_adjustment                        = gw.tcp_mss_adjustment
        group_based_policy_enforcement_enabled    = gw.group_based_policy_enforcement_enabled
      }
    }
  }

  # Keep membership and replacement attributes driven by the model. In
  # particular, do not ignore the bulk set: that would conceal pool removals.
  managed_zone_gateways = {
    for zone_name, entry in local.anycast_gateways_by_fabric_zone : zone_name => merge(entry, {
      gateways = [
        for gw in entry.gateways : merge(gw, {
          for attribute, value in try(local.observed_zone_gateway_settings[zone_name][gw.ip_pool_name], {}) : attribute => value
          if try(gw[attribute], local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways[attribute], null) != null
          }, {
          ip_pool_name = gw.ip_pool_name
        })
      ]
    })
  }
}

resource "catalystcenter_anycast_gateway" "anycast_gateway_zone" {
  # Keys come from the model; observed zone values (unknown for a new zone) only fill the values.
  for_each = {
    for entry in flatten([
      for zone_name, entry in local.anycast_gateways_by_fabric_zone : [
        for index, gw in entry.gateways : {
          key              = "${zone_name}#_#${gw.ip_pool_name}"
          zone_name        = zone_name
          parent_site_name = entry.parent_site_name
          gw               = local.managed_zone_gateways[zone_name].gateways[index]
        }
      ]
    ]) : entry.key => entry
    if contains(local.sites, entry.parent_site_name) && var.use_bulk_api == false
  }

  fabric_id                                 = catalystcenter_fabric_zone.fabric_zone[each.value.zone_name].id
  virtual_network_name                      = try(each.value.gw.l3_virtual_network, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.l3_virtual_network, null)
  ip_pool_name                              = try(each.value.gw.ip_pool_name, null)
  additional_ip_pools                       = lookup(each.value.gw, "pool_type", "") == "FABRIC_AP" || lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? null : try([for idx, pool in each.value.gw.additional_ip_pools : { name = try(pool.name, pool), order = try(pool.order, idx + 2) }], null)
  vlan_name                                 = try(each.value.gw.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_name, null)
  vlan_id                                   = try(each.value.gw.vlan_id, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_id, null)
  traffic_type                              = try(each.value.gw.traffic_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.traffic_type, null)
  critical_pool                             = lookup(each.value.gw, "pool_type", "") == "FABRIC_AP" || lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.gw.critical_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.critical_pool, null)
  intra_subnet_routing_enabled              = lookup(each.value.gw, "pool_type", "") == "FABRIC_AP" || lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.gw.intra_subnet_routing_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.intra_subnet_routing_enabled, null)
  ip_directed_broadcast                     = lookup(each.value.gw, "pool_type", "") == "FABRIC_AP" || lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.gw.ip_directed_broadcast, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.ip_directed_broadcast, null)
  l2_flooding_enabled                       = lookup(each.value.gw, "pool_type", "") == "FABRIC_AP" || lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.gw.layer2_flooding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.layer2_flooding, null)
  wireless_flooding_enabled                 = lookup(each.value.gw, "pool_type", "") == "FABRIC_AP" || lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.gw.wireless_flooding_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_flooding_enabled, null)
  multiple_ip_to_mac_addresses              = lookup(each.value.gw, "pool_type", "") == "FABRIC_AP" || lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.gw.multiple_ip_to_mac_addresses, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.multiple_ip_to_mac_addresses, null)
  wireless_pool                             = lookup(each.value.gw, "pool_type", "") == "FABRIC_AP" || lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? null : try(each.value.gw.wireless_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_pool, null)
  auto_generate_vlan_name                   = try(each.value.gw.auto_generate_vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.auto_generate_vlan_name, null)
  pool_type                                 = try(each.value.gw.pool_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.pool_type, null)
  security_group_name                       = try(each.value.gw.security_group_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.security_group_name, null)
  supplicant_based_extended_node_onboarding = try(each.value.gw.supplicant_based_extended_node_onboarding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.supplicant_based_extended_node_onboarding, null)
  tcp_mss_adjustment                        = try(each.value.gw.tcp_mss_adjustment, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.tcp_mss_adjustment, null)
  group_based_policy_enforcement_enabled    = lookup(each.value.gw, "pool_type", "") == "EXTENDED_NODE" ? try(each.value.gw.group_based_policy_enforcement_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.group_based_policy_enforcement_enabled, null) : null

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_fabric_zone.fabric_zone, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site, catalystcenter_anycast_gateway.anycast_gateway, catalystcenter_anycast_gateway.anycast_gateway_anchoring]
}

resource "catalystcenter_anycast_gateways" "anycast_gateways" {
  for_each = { for fabric_site, anycast_gateways in try(local.anycast_gateways_base_by_fabric_site, {}) : fabric_site => anycast_gateways if length(anycast_gateways) > 0 && contains(local.sites, fabric_site) && var.use_bulk_api }

  fabric_id = catalystcenter_fabric_site.fabric_site[each.key].id

  anycast_gateways = [
    for anycast_gateway in each.value : {
      fabric_id                                 = catalystcenter_fabric_site.fabric_site[each.key].id
      virtual_network_name                      = try(anycast_gateway.l3_virtual_network, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.l3_virtual_network, null)
      ip_pool_name                              = try(anycast_gateway.ip_pool_name, null)
      additional_ip_pools                       = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try([for idx, pool in anycast_gateway.additional_ip_pools : { name = try(pool.name, pool), order = try(pool.order, idx + 2) }], null)
      vlan_name                                 = try(anycast_gateway.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_name, null)
      vlan_id                                   = try(anycast_gateway.vlan_id, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_id, null)
      traffic_type                              = try(anycast_gateway.traffic_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.traffic_type, null)
      critical_pool                             = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.critical_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.critical_pool, null)
      intra_subnet_routing_enabled              = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.intra_subnet_routing_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.intra_subnet_routing_enabled, null)
      ip_directed_broadcast                     = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.ip_directed_broadcast, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.ip_directed_broadcast, null)
      l2_flooding_enabled                       = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.layer2_flooding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.layer2_flooding, null)
      wireless_flooding_enabled                 = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.wireless_flooding_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_flooding_enabled, null)
      multiple_ip_to_mac_addresses              = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.multiple_ip_to_mac_addresses, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.multiple_ip_to_mac_addresses, null)
      wireless_pool                             = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.wireless_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_pool, null)
      auto_generate_vlan_name                   = try(anycast_gateway.auto_generate_vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.auto_generate_vlan_name, null)
      pool_type                                 = try(anycast_gateway.pool_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.pool_type, null)
      security_group_name                       = try(anycast_gateway.security_group_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.security_group_name, null)
      supplicant_based_extended_node_onboarding = try(anycast_gateway.supplicant_based_extended_node_onboarding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.supplicant_based_extended_node_onboarding, null)
      tcp_mss_adjustment                        = try(anycast_gateway.tcp_mss_adjustment, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.tcp_mss_adjustment, null)
      group_based_policy_enforcement_enabled    = lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? try(anycast_gateway.group_based_policy_enforcement_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.group_based_policy_enforcement_enabled, null) : null
    }
  ]

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site]
}

resource "catalystcenter_anycast_gateways" "anycast_gateways_anchoring" {
  for_each = { for fabric_site, anycast_gateways in try(local.anycast_gateways_anchoring_by_fabric_site, {}) : fabric_site => anycast_gateways if length(anycast_gateways) > 0 && contains(local.sites, fabric_site) && var.use_bulk_api }

  fabric_id = catalystcenter_fabric_site.fabric_site[each.key].id

  anycast_gateways = [
    for anycast_gateway in each.value : {
      fabric_id                                 = catalystcenter_fabric_site.fabric_site[each.key].id
      virtual_network_name                      = try(anycast_gateway.l3_virtual_network, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.l3_virtual_network, null)
      ip_pool_name                              = try(anycast_gateway.ip_pool_name, null)
      additional_ip_pools                       = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try([for idx, pool in anycast_gateway.additional_ip_pools : { name = try(pool.name, pool), order = try(pool.order, idx + 2) }], null)
      vlan_name                                 = try(anycast_gateway.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_name, null)
      vlan_id                                   = try(anycast_gateway.vlan_id, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_id, null)
      traffic_type                              = try(anycast_gateway.traffic_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.traffic_type, null)
      critical_pool                             = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.critical_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.critical_pool, null)
      intra_subnet_routing_enabled              = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.intra_subnet_routing_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.intra_subnet_routing_enabled, null)
      ip_directed_broadcast                     = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.ip_directed_broadcast, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.ip_directed_broadcast, null)
      l2_flooding_enabled                       = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.layer2_flooding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.layer2_flooding, null)
      wireless_flooding_enabled                 = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.wireless_flooding_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_flooding_enabled, null)
      multiple_ip_to_mac_addresses              = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.multiple_ip_to_mac_addresses, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.multiple_ip_to_mac_addresses, null)
      wireless_pool                             = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.wireless_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_pool, null)
      auto_generate_vlan_name                   = try(anycast_gateway.auto_generate_vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.auto_generate_vlan_name, null)
      pool_type                                 = try(anycast_gateway.pool_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.pool_type, null)
      security_group_name                       = try(anycast_gateway.security_group_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.security_group_name, null)
      supplicant_based_extended_node_onboarding = try(anycast_gateway.supplicant_based_extended_node_onboarding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.supplicant_based_extended_node_onboarding, null)
      tcp_mss_adjustment                        = try(anycast_gateway.tcp_mss_adjustment, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.tcp_mss_adjustment, null)
      group_based_policy_enforcement_enabled    = lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? try(anycast_gateway.group_based_policy_enforcement_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.group_based_policy_enforcement_enabled, null) : null
    }
  ]

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site, catalystcenter_anycast_gateway.anycast_gateway, catalystcenter_anycast_gateways.anycast_gateways]
}

resource "catalystcenter_anycast_gateways" "anycast_gateways_zone" {
  for_each = {
    for zone_name, entry in local.anycast_gateways_by_fabric_zone :
    zone_name => local.managed_zone_gateways[zone_name]
    if length(entry.gateways) > 0 &&
    contains(local.sites, entry.parent_site_name) &&
    var.use_bulk_api
  }

  fabric_id = try(
    catalystcenter_fabric_zone.fabric_zone[each.key].id,
    catalystcenter_fabric_site.fabric_site[each.key].id
  )

  anycast_gateways = [
    for anycast_gateway in each.value.gateways : {
      fabric_id                                 = try(catalystcenter_fabric_zone.fabric_zone[each.key].id, catalystcenter_fabric_site.fabric_site[each.key].id)
      virtual_network_name                      = try(anycast_gateway.l3_virtual_network, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.l3_virtual_network, null)
      ip_pool_name                              = try(anycast_gateway.ip_pool_name, null)
      additional_ip_pools                       = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try([for idx, pool in anycast_gateway.additional_ip_pools : { name = try(pool.name, pool), order = try(pool.order, idx + 2) }], null)
      vlan_name                                 = try(anycast_gateway.vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_name, null)
      vlan_id                                   = try(anycast_gateway.vlan_id, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.vlan_id, null)
      traffic_type                              = try(anycast_gateway.traffic_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.traffic_type, null)
      critical_pool                             = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.critical_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.critical_pool, null)
      intra_subnet_routing_enabled              = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.intra_subnet_routing_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.intra_subnet_routing_enabled, null)
      ip_directed_broadcast                     = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.ip_directed_broadcast, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.ip_directed_broadcast, null)
      l2_flooding_enabled                       = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.layer2_flooding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.layer2_flooding, null)
      wireless_flooding_enabled                 = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.wireless_flooding_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_flooding_enabled, null)
      multiple_ip_to_mac_addresses              = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.multiple_ip_to_mac_addresses, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.multiple_ip_to_mac_addresses, null)
      wireless_pool                             = lookup(anycast_gateway, "pool_type", "") == "FABRIC_AP" || lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? null : try(anycast_gateway.wireless_pool, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.wireless_pool, null)
      auto_generate_vlan_name                   = try(anycast_gateway.auto_generate_vlan_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.auto_generate_vlan_name, null)
      pool_type                                 = try(anycast_gateway.pool_type, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.pool_type, null)
      security_group_name                       = try(anycast_gateway.security_group_name, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.security_group_name, null)
      supplicant_based_extended_node_onboarding = try(anycast_gateway.supplicant_based_extended_node_onboarding, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.supplicant_based_extended_node_onboarding, null)
      tcp_mss_adjustment                        = try(anycast_gateway.tcp_mss_adjustment, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.tcp_mss_adjustment, null)
      group_based_policy_enforcement_enabled    = lookup(anycast_gateway, "pool_type", "") == "EXTENDED_NODE" ? try(anycast_gateway.group_based_policy_enforcement_enabled, local.defaults.catalyst_center.fabric.fabric_sites.anycast_gateways.group_based_policy_enforcement_enabled, null) : null
    }
  ]

  depends_on = [catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_fabric_zone.fabric_zone, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site, catalystcenter_anycast_gateways.anycast_gateways, catalystcenter_anycast_gateways.anycast_gateways_anchoring]
}

locals {
  inventory_by_name = merge(
    { for d in try(local.catalyst_center.inventory.devices, []) : d.name => d },
    { for d in try(local.catalyst_center.inventory.devices, []) : d.fqdn_name => d if try(d.fqdn_name, null) != null }
  )

  fabric_devices_flat = flatten([
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
      for fd in try(fabric_site.fabric_devices, []) : merge(fd, {
        fabric_site_name = fabric_site.name
        state            = try(local.inventory_by_name[fd.name].state, fd.state, null)
        device_ip        = try(local.inventory_by_name[fd.name].device_ip, fd.device_ip, null)
        fqdn_name        = try(coalesce(try(fd.fqdn_name, null), try(local.inventory_by_name[fd.name].fqdn_name, null)), null)
        # CatC only accepts pure edge nodes inside a fabric zone, and rejects
        # them on the parent fabric site once provisioned under the zone.
        fabric_zone_name = anytrue([for role in try(fd.fabric_roles, []) : contains(["BORDER_NODE", "CONTROL_PLANE_NODE", "WIRELESS_CONTROLLER_NODE"], role)]) ? null : try(split("|", reverse(sort([
          for zone in try(fabric_site.fabric_zones, []) : format("%03d|%s", length(split("/", zone.name)), zone.name)
          if try(local.inventory_by_name[fd.name].site, "") == zone.name || startswith(try(local.inventory_by_name[fd.name].site, ""), "${zone.name}/")
        ]))[0])[1], null)
      })
    ]
  ])

  border_devices = {
    for fd in local.fabric_devices_flat : fd.name => fd
    if try(fd.border_types, null) != null || try(fd.l3_handoffs, null) != null ||
    try(fd.l2_handoffs, null) != null || try(fd.sda_transit, null) != null
  }

  fabric_devices = {
    for fd in local.fabric_devices_flat : fd.name => fd
    if strcontains(try(fd.state, ""), "PROVISION")
    && try(fd.fabric_roles, null) != null
    && !anytrue([for role in try(fd.fabric_roles, []) : contains(local.extended_node_roles, role)])
    && contains(local.sites, fd.fabric_site_name)
  }

  fabric_devices_by_site = {
    for site in distinct([for fd in values(local.fabric_devices) : fd.fabric_site_name if fd.fabric_zone_name == null]) :
    site => [for fd in values(local.fabric_devices) : fd if fd.fabric_site_name == site && fd.fabric_zone_name == null]
  }

  fabric_devices_by_zone = {
    for zone in distinct(compact([for fd in values(local.fabric_devices) : fd.fabric_zone_name])) :
    zone => [for fd in values(local.fabric_devices) : fd if fd.fabric_zone_name == zone]
  }
}

resource "catalystcenter_fabric_devices" "fabric_devices" {
  for_each = { for fabric_site, devices in try(local.fabric_devices_by_site, {}) : fabric_site => devices if length(devices) > 0 && var.use_bulk_api }

  fabric_id = try(local.fabric_site_id_list[each.key], null)
  fabric_devices = [
    for device in each.value : {
      network_device_id = coalesce(
        try(lookup(local.device_name_to_id, device.name, null), null),
        try(lookup(local.device_name_to_id, device.fqdn_name, null), null),
        try(lookup(local.device_ip_to_id, device.device_ip, null), null)
      )
      fabric_id = try(catalystcenter_fabric_site.fabric_site[device.fabric_site_name].id, null)
      device_roles = try([
        for fabric_role in try(device.fabric_roles, []) : fabric_role if fabric_role != "EMBEDDED_WIRELESS_CONTROLLER_NODE"
      ], local.defaults.catalyst_center.inventory.devices.fabric_roles, null)
      border_types                    = try(device.border_types, null)
      local_autonomous_system_number  = try(device.local_autonomous_system_number, null)
      default_exit                    = try(device.default_exit, null)
      import_external_routes          = try(device.import_external_routes, null)
      border_priority                 = try(device.border_priority, 10) == 10 ? null : try(device.border_priority, null)
      prepend_autonomous_system_count = try(device.prepend_autonomous_system_count, 0) == 0 ? null : try(device.prepend_autonomous_system_count, null)
    }
    if(
      lookup(local.device_name_to_id, device.name, null) != null ||
      lookup(local.device_name_to_id, try(coalesce(try(device.fqdn_name, null), ""), ""), null) != null ||
      lookup(local.device_ip_to_id, device.device_ip, null) != null
    )
  ]

  depends_on = [catalystcenter_device_role.role, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device, catalystcenter_wireless_device_provision.wireless_controller]
}

resource "catalystcenter_fabric_devices" "fabric_devices_zone" {
  for_each = { for fabric_zone, devices in local.fabric_devices_by_zone : fabric_zone => devices if length(devices) > 0 && var.use_bulk_api }

  fabric_id = try(local.fabric_zone_id_list[each.key], null)
  fabric_devices = [
    for device in each.value : {
      network_device_id = coalesce(
        try(lookup(local.device_name_to_id, device.name, null), null),
        try(lookup(local.device_name_to_id, device.fqdn_name, null), null),
        try(lookup(local.device_ip_to_id, device.device_ip, null), null)
      )
      fabric_id = try(local.fabric_zone_id_list[each.key], null)
      device_roles = try([
        for fabric_role in try(device.fabric_roles, []) : fabric_role if fabric_role != "EMBEDDED_WIRELESS_CONTROLLER_NODE"
      ], local.defaults.catalyst_center.inventory.devices.fabric_roles, null)
    }
    if(
      lookup(local.device_name_to_id, device.name, null) != null ||
      lookup(local.device_name_to_id, try(coalesce(try(device.fqdn_name, null), ""), ""), null) != null ||
      lookup(local.device_ip_to_id, device.device_ip, null) != null
    )
  ]

  depends_on = [catalystcenter_device_role.role, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device, catalystcenter_wireless_device_provision.wireless_controller, catalystcenter_fabric_devices.fabric_devices]
}

resource "catalystcenter_fabric_device" "border_device" {
  for_each = { for device in local.fabric_devices_flat : device.name => device if(strcontains(try(device.state, ""), "PROVISION")) && contains(try(device.fabric_roles, []), "BORDER_NODE") && contains(local.sites, device.fabric_site_name) && var.use_bulk_api == false }

  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  fabric_id = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  device_roles = try([
    for fabric_role in try(each.value.fabric_roles, []) : fabric_role if fabric_role != "EMBEDDED_WIRELESS_CONTROLLER_NODE"
  ], local.defaults.catalyst_center.inventory.devices.fabric_roles, null)
  border_types                    = try(each.value.border_types, null)
  local_autonomous_system_number  = try(each.value.local_autonomous_system_number, null)
  default_exit                    = try(each.value.default_exit, null)
  import_external_routes          = try(each.value.import_external_routes, null)
  border_priority                 = try(each.value.border_priority, 10) == 10 ? null : try(each.value.border_priority, null)
  prepend_autonomous_system_count = try(each.value.prepend_autonomous_system_count, 0) == 0 ? null : try(each.value.prepend_autonomous_system_count, null)

  lifecycle {
    ignore_changes = [device_roles]
  }

  depends_on = [catalystcenter_device_role.role, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device]
}

resource "catalystcenter_fabric_device" "control_plane_device" {
  for_each = { for device in local.fabric_devices_flat : device.name => device if(strcontains(try(device.state, ""), "PROVISION")) && contains(try(device.fabric_roles, []), "CONTROL_PLANE_NODE") && !contains(try(device.fabric_roles, []), "BORDER_NODE") && !contains(try(device.fabric_roles, []), "EDGE_NODE") && !contains(try(device.fabric_roles, []), "WIRELESS_CONTROLLER_NODE") && contains(local.sites, device.fabric_site_name) && var.use_bulk_api == false }

  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  fabric_id = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  device_roles = [
    for fabric_role in each.value.fabric_roles : fabric_role if fabric_role != "EMBEDDED_WIRELESS_CONTROLLER_NODE"
  ]

  depends_on = [catalystcenter_device_role.role, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device]
}

resource "catalystcenter_fabric_device" "wireless_controller" {
  for_each = { for device in local.fabric_devices_flat : device.name => device if(strcontains(try(device.state, ""), "PROVISION")) && contains(try(device.fabric_roles, []), "WIRELESS_CONTROLLER_NODE") && contains(local.sites, device.fabric_site_name) && var.use_bulk_api == false }

  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  fabric_id    = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  device_roles = try(each.value.fabric_roles, local.defaults.catalyst_center.inventory.devices.fabric_roles, null)

  depends_on = [catalystcenter_device_role.role, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device, catalystcenter_wireless_device_provision.wireless_controller, catalystcenter_fabric_device.border_device, catalystcenter_fabric_device.control_plane_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_devices.fabric_devices_zone]
}

resource "catalystcenter_fabric_device" "edge_device" {
  for_each = { for device in local.fabric_devices_flat : device.name => device if(strcontains(try(device.state, ""), "PROVISION")) && !contains(try(device.fabric_roles, []), "BORDER_NODE") && try(device.fabric_roles, null) != null && contains(try(device.fabric_roles, []), "EDGE_NODE") && contains(local.sites, device.fabric_site_name) && var.use_bulk_api == false }

  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  fabric_id = try(catalystcenter_fabric_zone.fabric_zone[each.value.fabric_zone_name].id, catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  device_roles = try([
    for fabric_role in try(each.value.fabric_roles, []) : fabric_role
    if fabric_role != "EMBEDDED_WIRELESS_CONTROLLER_NODE"
  ], local.defaults.catalyst_center.inventory.devices.fabric_roles, null)

  lifecycle {
    ignore_changes = [device_roles]
  }

  depends_on = [catalystcenter_device_role.role, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device, catalystcenter_fabric_device.border_device, catalystcenter_fabric_device.control_plane_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_zone.fabric_zone]
}

resource "catalystcenter_fabric_ewlc" "ewlc_device" {
  for_each = { for device in local.fabric_devices_flat : device.name => device if(strcontains(try(device.state, ""), "PROVISION")) && contains(try(device.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE") && contains(local.sites, device.fabric_site_name) }

  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  fabric_id = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  # WLC-specific knobs live on inventory.devices[] (not the nested fabric device),
  # so join them back by name from inventory_by_name.
  enable_wireless           = try(local.inventory_by_name[each.key].enable_wireless, local.defaults.catalyst_center.inventory.devices.enable_wireless, true)
  enable_rolling_ap_upgrade = try(local.inventory_by_name[each.key].enable_rolling_ap_upgrade, local.defaults.catalyst_center.inventory.devices.enable_rolling_ap_upgrade, false)
  ap_reboot_percentage      = try(local.inventory_by_name[each.key].ap_reboot_percentage, local.defaults.catalyst_center.inventory.devices.ap_reboot_percentage, 25)

  depends_on = [catalystcenter_device_role.role, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device, catalystcenter_fabric_device.border_device, catalystcenter_fabric_device.control_plane_device, catalystcenter_fabric_device.edge_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_assign_managed_ap_locations.managed_ap_locations]
}

resource "catalystcenter_fabric_vlan_to_ssid" "vlan_to_ssid" {
  # Fabric sites differ in shape (zones, multicast, ...), so project each to its SSID list and keep the
  # condition in the filter: a `cond ? {for ...} : {}` over whole sites fails with inconsistent result types.
  for_each = {
    for site in try(local.catalyst_center.fabric.fabric_sites, []) : site.name => {
      wireless_ssids = [for ssid in site.wireless_ssids : {
        name                = ssid.name
        vlan_name           = ssid.vlan_name
        security_group_name = try(ssid.security_group_name, null)
      }]
    }
    if local.wireless_controllers && contains(local.sites, site.name) && length(try(site.wireless_ssids, [])) != 0 && (var.use_bulk_api || length(keys(catalystcenter_fabric_device.wireless_controller)) > 0 || length(keys(catalystcenter_fabric_ewlc.ewlc_device)) > 0)
  }

  fabric_id = catalystcenter_fabric_site.fabric_site[each.key].id
  mappings = flatten([
    for vlan in distinct([for ssid in try(each.value.wireless_ssids, []) : ssid.vlan_name]) : {
      vlan_name = vlan
      ssid_details = [for ssid in each.value.wireless_ssids : {
        name               = ssid.name
        security_group_tag = try(ssid.security_group_name, null)
      } if ssid.vlan_name == vlan]
    }
  ])

  depends_on = [catalystcenter_wireless_ssid.ssid, catalystcenter_fabric_l2_virtual_network.l2_vn, catalystcenter_anycast_gateways.anycast_gateways, catalystcenter_anycast_gateway.anycast_gateway, catalystcenter_anycast_gateway.anycast_gateway_anchoring, catalystcenter_anycast_gateways.anycast_gateways_anchoring, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_device.wireless_controller, catalystcenter_fabric_ewlc.ewlc_device, catalystcenter_wireless_device_provision.wireless_controller, catalystcenter_wireless_profile.wireless_profile]
}

resource "catalystcenter_fabric_l3_handoff_sda_transit" "sda_transit" {
  for_each = { for device in local.fabric_devices_flat : device.name => device if(strcontains(try(device.state, ""), "PROVISION")) && contains(try(device.fabric_roles, []), "BORDER_NODE") && try(local.border_devices[device.name].sda_transit, null) != null && contains(local.sites, device.fabric_site_name) }

  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  fabric_id                         = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  transit_network_id                = try(catalystcenter_transit_network.transit[local.border_devices[each.key].sda_transit].id, data.catalystcenter_transit_network.transit[local.border_devices[each.key].sda_transit].id, null)
  affinity_id_prime                 = try(local.border_devices[each.key].affinity_id_prime, null)
  affinity_id_decider               = try(local.border_devices[each.key].affinity_id_decider, null)
  connected_to_internet             = try(local.border_devices[each.key].connected_to_internet, null)
  is_multicast_over_transit_enabled = try(local.border_devices[each.key].multicast_over_transit, null)

  depends_on = [catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device, catalystcenter_fabric_device.border_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_transit_network.transit]
}

locals {
  l3_handoffs_ip_transit_by_device = {
    for border_device in values(local.border_devices) :
    border_device.name => flatten([
      for transit in try(border_device.l3_handoffs, []) : [
        for interface in try(transit.interfaces, []) : [
          for vn in try(interface.virtual_networks, []) : {
            key                   = format("%s/%s/%s/%s", vn.name, interface.name, transit.ip_transit_name, border_device.name)
            transit_name          = try(transit.ip_transit_name, null)
            device_name           = try(border_device.name, null)
            device_ip             = try(local.device_name_to_ip[border_device.name], null)
            interface_name        = try(interface.name, null)
            virtual_network_name  = try(vn.name, null)
            vlan_id               = try(vn.vlan, null)
            local_ip_address      = try(vn.local_ip_address, null)
            local_ipv6_address    = try(vn.local_ipv6_address, null)
            peer_ipv6_address     = try(vn.peer_ipv6_address, null)
            peer_ip_address       = try(vn.peer_ip_address, null)
            tcp_mss_adjustment    = try(vn.tcp_mss_adjustment, null)
            external_handoff_pool = try(border_device.external_handoff_pool, null)
          }
        ]
      ]
    ])
  }
}

resource "catalystcenter_fabric_l3_handoff_ip_transits" "l3_handoff_ip_transits" {
  for_each = { for device in local.fabric_devices_flat : device.name => device if(strcontains(try(device.state, ""), "PROVISION")) && contains(try(device.fabric_roles, []), "BORDER_NODE") && length(try(local.l3_handoffs_ip_transit_by_device[device.name], [])) != 0 && contains(local.sites, device.fabric_site_name) }

  fabric_id = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  l3_handoffs = [for handoff in try(local.l3_handoffs_ip_transit_by_device[each.key], []) :
    {
      fabric_id = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
      network_device_id = coalesce(
        try(lookup(local.device_name_to_id, each.value.name, null), null),
        try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
        try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
      )
      transit_network_id                 = try(catalystcenter_transit_network.transit[handoff.transit_name].id, data.catalystcenter_transit_network.transit[handoff.transit_name].id, null)
      interface_name                     = try(handoff.interface_name, null)
      virtual_network_name               = try(handoff.virtual_network_name, null)
      vlan_id                            = try(handoff.vlan_id, null)
      tcp_mss_adjustment                 = try(handoff.tcp_mss_adjustment, null)
      external_connectivity_ip_pool_name = try(handoff.external_handoff_pool, null) != null ? try(handoff.external_handoff_pool, null) : null
      local_ip_address                   = try(handoff.external_handoff_pool, null) == null ? try(handoff.local_ip_address, null) : null
      remote_ip_address                  = try(handoff.external_handoff_pool, null) == null ? try(handoff.peer_ip_address, null) : null
      local_ipv6_address                 = try(handoff.external_handoff_pool, null) == null ? try(handoff.local_ipv6_address, null) : null
      remote_ipv6_address                = try(handoff.external_handoff_pool, null) == null ? try(handoff.peer_ipv6_address, null) : null
    }
  ]

  depends_on = [catalystcenter_fabric_device.border_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_device_role.role, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site, catalystcenter_fabric_site.fabric_site, catalystcenter_ip_pool_reservation.pool_reservation]
}

locals {
  l2_handoffs = flatten([
    for border_device in values(local.border_devices) : [
      for vn in try(border_device.l2_handoffs.l2_with_anycast_gateway, []) : [
        for interface in try(vn.interfaces) : {
          key              = format("vlan%s/%s/%s", vn.external_vlan, border_device.name, interface)
          device_name      = try(border_device.name, null)
          device_ip        = try(local.device_name_to_ip[border_device.name], null)
          interface_name   = try(interface, null)
          external_vlan_id = try(vn.external_vlan, null)
          ip_pool_name     = try(vn.ip_pool_name, null)
          name             = try(vn.l3_virtual_network, null)
          # Stamped from the enclosing fabric device so the resource no longer
          # needs to re-read inventory (local.all_devices) for state/fabric site.
          fabric_site_name = try(border_device.fabric_site_name, null)
          state            = try(border_device.state, null)
        }
      ]
    ]
  ])

  l2_handoff_vlan_id_map = {
    for item in local.anycast_gateways :
    "${item.ip_pool_name}#_#${item.l3_virtual_network}#_#${item.fabric_site_name}" => (
      var.use_bulk_api ?
      try(
        one([
          for g in data.catalystcenter_anycast_gateways.created_gateways[item.fabric_site_name].anycast_gateways :
          g.vlan_id
          if g.ip_pool_name == item.ip_pool_name && g.virtual_network_name == item.l3_virtual_network
        ]),
        one([
          for g in local.anycast_gateways_by_fabric_site[item.fabric_site_name] :
          g.vlan_id
          if g.ip_pool_name == item.ip_pool_name
        ]),
        null
      ) :
      try(
        catalystcenter_anycast_gateway.anycast_gateway_anchoring["${item.fabric_site_name}#_#${item.ip_pool_name}"].vlan_id,
        catalystcenter_anycast_gateway.anycast_gateway[item.ip_pool_name].vlan_id,
        one([
          for g in local.anycast_gateways_by_fabric_site[item.fabric_site_name] :
          g.vlan_id
          if g.ip_pool_name == item.ip_pool_name
        ]),
        null
      )
    )
  }
}

data "catalystcenter_anycast_gateways" "created_gateways" {
  for_each = var.use_bulk_api ? {
    for fabric_site, gateways in local.anycast_gateways_by_fabric_site :
    fabric_site => catalystcenter_fabric_site.fabric_site[fabric_site].id
    if length(gateways) > 0 && contains(local.sites, fabric_site)
  } : {}

  id        = each.value
  fabric_id = each.value

  depends_on = [catalystcenter_anycast_gateways.anycast_gateways, catalystcenter_anycast_gateway.anycast_gateway_anchoring, catalystcenter_anycast_gateways.anycast_gateways_anchoring]
}


resource "catalystcenter_fabric_l2_handoff" "l2_handoff" {
  for_each = { for handoff in local.l2_handoffs : handoff.key => handoff if(strcontains(try(handoff.state, ""), "PROVISION")) && contains(local.sites, try(handoff.fabric_site_name, "NONE")) }

  network_device_id = lookup(local.device_ip_to_id, each.value.device_ip, null)
  fabric_id         = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  interface_name    = try(each.value.interface_name, null)
  internal_vlan_id  = try(local.l2_handoff_vlan_id_map["${each.value.ip_pool_name}#_#${each.value.name}#_#${each.value.fabric_site_name}"], null)
  external_vlan_id  = try(each.value.external_vlan_id, null)

  lifecycle {
    ignore_changes = [internal_vlan_id]
  }

  depends_on = [catalystcenter_fabric_device.border_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site, catalystcenter_fabric_site.fabric_site, catalystcenter_anycast_gateway.anycast_gateway, catalystcenter_anycast_gateways.anycast_gateways, data.catalystcenter_anycast_gateways.created_gateways]

}

locals {
  l2_handoffs_no_anycast = flatten([
    for border_device in values(local.border_devices) : [
      for vlan in try(border_device.l2_handoffs.l2_without_anycast_gateway.vlans, []) : [
        for interface in try(border_device.l2_handoffs.l2_without_anycast_gateway.interfaces, []) : {
          key              = format("vlan%s/%s/%s", vlan.external_vlan, border_device.name, interface)
          device_name      = try(border_device.name, null)
          device_ip        = try(local.device_name_to_ip[border_device.name], null)
          interface_name   = try(interface, null)
          external_vlan_id = try(vlan.external_vlan, null)
          vlan_name        = try(vlan.name, null)
          # Stamped from the enclosing fabric device (see l2_handoffs above).
          fabric_site_name = try(border_device.fabric_site_name, null)
          state            = try(border_device.state, null)
        }
      ]
    ]
  ])
}

locals {
  l2_handoff_vlan_id_map_no_anycast = {
    for item in local.l2_virtual_networks : "${item.vlan_name}#_#${item.fabric_site_name}" => try(item.vlan_id, null) if try(item.vlan_name, null) != null
  }
}

resource "catalystcenter_fabric_l2_handoff" "l2_handoff_no_anycast" {
  for_each = { for handoff in local.l2_handoffs_no_anycast : handoff.key => handoff if(strcontains(try(handoff.state, ""), "PROVISION")) && contains(local.sites, try(handoff.fabric_site_name, "NONE")) }

  network_device_id = lookup(local.device_ip_to_id, each.value.device_ip, null)
  fabric_id         = try(catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  interface_name    = try(each.value.interface_name, null)
  internal_vlan_id  = try(local.l2_handoff_vlan_id_map_no_anycast["${each.value.vlan_name}#_#${each.value.fabric_site_name}"], null)
  external_vlan_id  = try(each.value.external_vlan_id, null)

  depends_on = [catalystcenter_fabric_device.border_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_l2_virtual_network.l2_vn]

  lifecycle {
    ignore_changes = [internal_vlan_id]
  }
}

# Resolve port assignment interfaces range to interfaces list
locals {
  device_port_assignments = {
    for device in local.fabric_devices_flat : device.name => flatten([
      for assignment in try(device.port_assignments.interfaces, []) : (
        try(assignment.interfaces_range, null) != null ? [
          for z in range(
            tonumber(regex("([0-9]+)$", split("-", assignment.interfaces_range)[0])[0]),
            tonumber(regex("([0-9]+)$", split("-", assignment.interfaces_range)[1])[0]) + 1
            ) : {
            interface_name             = format("%s/%s", regex("^(.*)/[0-9]+$", split("-", assignment.interfaces_range)[0])[0], z)
            connected_device_type      = try(assignment.connected_device_type, null)
            data_vlan_name             = try(assignment.data_vlan_name, null)
            security_group_name        = try(assignment.security_group_name, null)
            voice_vlan_name            = try(assignment.voice_vlan_name, null)
            authenticate_template_name = try(assignment.authenticate_template_name, null)
            interface_description      = try(assignment.interface_description, null)
            network_device_id = coalesce(
              try(lookup(local.device_name_to_id, device.name, null), null),
              try(lookup(local.device_name_to_id, device.fqdn_name, null), null),
              try(lookup(local.device_ip_to_id, device.device_ip, null), null),
              "NOT_FOUND"
            )
            fabric_id = try(local.fabric_zone_id_list[device.fabric_zone_name], local.fabric_site_id_list[device.fabric_site_name], null)
          }
          ] : [
          {
            interface_name             = assignment.interface_name
            connected_device_type      = try(assignment.connected_device_type, null)
            data_vlan_name             = try(assignment.data_vlan_name, null)
            voice_vlan_name            = try(assignment.voice_vlan_name, null)
            security_group_name        = try(assignment.security_group_name, null)
            authenticate_template_name = try(assignment.authenticate_template_name, null)
            interface_description      = try(assignment.interface_description, null)
            network_device_id = coalesce(
              try(lookup(local.device_name_to_id, device.name, null), null),
              try(lookup(local.device_name_to_id, device.fqdn_name, null), null),
              try(lookup(local.device_ip_to_id, device.device_ip, null), null),
              "NOT_FOUND"
            )
            fabric_id = try(local.fabric_zone_id_list[device.fabric_zone_name], local.fabric_site_id_list[device.fabric_site_name], null)
          }
        ]
      )
    ]) if length(try(device.port_assignments.interfaces, [])) > 0
  }
}

resource "catalystcenter_fabric_port_assignments" "port_assignments" {
  for_each = { for device in local.fabric_devices_flat : device.name => device if(strcontains(try(device.state, ""), "PROVISION")) && (try(contains(device.fabric_roles, "EDGE_NODE"), false) || contains(keys(local.extended_nodes_to_manage), device.name)) && length(try(device.port_assignments.interfaces, [])) > 0 && contains(local.sites, device.fabric_site_name) }

  fabric_id = try(catalystcenter_fabric_zone.fabric_zone[each.value.fabric_zone_name].id, catalystcenter_fabric_site.fabric_site[each.value.fabric_site_name].id, null)
  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  port_assignments = try(local.device_port_assignments[each.key], null)

  depends_on = [catalystcenter_fabric_extended_node.extended_node, catalystcenter_fabric_device.edge_device, catalystcenter_fabric_device.border_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_devices.fabric_devices_zone, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device, catalystcenter_anycast_gateway.anycast_gateway, catalystcenter_anycast_gateway.anycast_gateway_zone, catalystcenter_anycast_gateway.anycast_gateway_anchoring, catalystcenter_anycast_gateways.anycast_gateways, catalystcenter_anycast_gateways.anycast_gateways_anchoring, catalystcenter_anycast_gateways.anycast_gateways_zone]
}


locals {
  fabric_multicast_configs = {
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) :
    fabric_site.name => {
      fabric_site_name = fabric_site.name
      virtual_networks = [
        for vn in try(fabric_site.multicast.virtual_networks, []) : {
          virtual_network_name = try(vn.name, null)
          fabric_id            = try(local.combined_fabric_id_list[fabric_site.name], null)
          ip_pool_name         = try(vn.ip_pool_name, null)
          ipv4_ssm_ranges      = try(vn.ipv4_ssm_ranges, null)
          multicast_rps = [
            for rp in try(vn.multicast_rps, []) : {
              name               = try(rp.name, null)
              ipv4_address       = try(rp.rp_location, "") != "FABRIC" ? try(rp.ipv4_address, null) : null
              ipv6_address       = try(rp.rp_location, "") != "FABRIC" ? try(rp.ipv6_address, null) : null
              ipv4_asm_ranges    = try(rp.ipv4_asm_ranges, null)
              ipv6_asm_ranges    = try(rp.ipv6_asm_ranges, null)
              is_default_v4_rp   = try(rp.is_default_v4_rp, null)
              is_default_v6_rp   = try(rp.is_default_v6_rp, null)
              rp_device_location = try(rp.rp_location, null)
              network_device_ids = try(rp.rp_location, "") == "FABRIC" ? [
                for device_name in try(rp.fabric_rps, []) :
                try(local.device_name_to_id[device_name], local.device_name_to_id[local.name_to_fqdn_mapping[device_name]], null)
              ] : null
            }
          ]
        }
      ]
    } if try(fabric_site.multicast, null) != null
  }
  fabric_multicast_replication_modes = {
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) :
    fabric_site.name => try(fabric_site.multicast.replication_mode, null)
    if try(fabric_site.multicast.replication_mode, null) != null
  }
}

resource "catalystcenter_fabric_multicast_virtual_networks" "multicast" {
  for_each = {
    for fabric_site, config in local.fabric_multicast_configs :
    fabric_site => config
    if contains(local.sites, fabric_site) && length(config.virtual_networks) > 0
  }

  fabric_id = try(local.combined_fabric_id_list[each.key], null)

  virtual_networks = each.value.virtual_networks

  depends_on = [
    catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site, catalystcenter_ip_pool_reservation.pool_reservation, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device
  ]
}

resource "catalystcenter_fabric_multicast_replication_mode" "replication_mode" {
  for_each = {
    for fabric_site, replication_mode in local.fabric_multicast_replication_modes :
    fabric_site => replication_mode
    if contains(local.sites, fabric_site)
  }

  fabric_id        = try(catalystcenter_fabric_site.fabric_site[each.key].id, null)
  replication_mode = each.value

  depends_on = [
    catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_multicast_virtual_networks.multicast
  ]
}

resource "catalystcenter_wireless_fabric_multicast" "wireless_multicast" {
  for_each = {
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) :
    fabric_site.name => try(fabric_site.multicast.wireless_multicast_enabled, null)
    if try(fabric_site.multicast.wireless_multicast_enabled, null) != null && contains(local.sites, fabric_site.name)
  }

  fabric_id         = try(catalystcenter_fabric_site.fabric_site[each.key].id, null)
  multicast_enabled = each.value

  depends_on = [
    catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_multicast_replication_mode.replication_mode, catalystcenter_fabric_ewlc.ewlc_device, catalystcenter_fabric_device.wireless_controller
  ]
}

locals {
  extranet_policies = flatten([
    for policy in try(local.catalyst_center.fabric.extranet_policies, []) : {
      name                             = try(policy.name, null)
      provider_virtual_network_name    = try(policy.provider_virtual_network, null)
      subscriber_virtual_network_names = try(policy.subscriber_virtual_networks, [])
      fabric_sites                     = try(policy.fabric_sites, [])
      policy_key                       = policy.name

      fabric_ids = length(try(policy.fabric_sites, [])) > 0 ? [
        for site in try(policy.fabric_sites, []) :
        local.combined_fabric_id_list[site]
        if contains(keys(local.combined_fabric_id_list), site)
      ] : null
    }
  ])
}

resource "catalystcenter_extranet_policy" "extranet_policy" {
  for_each = {
    for policy in local.extranet_policies : policy.policy_key => policy
    if try(policy.name, null) != null &&
    try(policy.provider_virtual_network_name, null) != null &&
    length(try(policy.subscriber_virtual_network_names, [])) > 0 && (!var.manage_global_settings && length(var.managed_sites) == 0)
  }

  extranet_policy_name             = each.value.name
  provider_virtual_network_name    = each.value.provider_virtual_network_name
  subscriber_virtual_network_names = toset(each.value.subscriber_virtual_network_names)
  fabric_ids                       = try(each.value.fabric_ids, null) != null ? toset(compact(each.value.fabric_ids)) : null

  depends_on = [catalystcenter_fabric_site.fabric_site, catalystcenter_fabric_l3_virtual_network.l3_vn, catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn, catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site, catalystcenter_fabric_l3_virtual_network.global_l3_vn]
}

locals {
  flat_port_channels = merge([
    for device in local.fabric_devices_flat : {
      for pc in values(merge(
        { for pc in try(local.inventory_by_name[device.name].port_channels, []) : pc.id => pc },
        { for pc in try(device.port_assignments.port_channels, []) : pc.id => pc },
      )) :
      "${device.name}/${pc.id}" => {
        device                = device.name
        connected_device_type = try(pc.connected_device_type, null)
        protocol              = try(pc.protocol, null)
        description           = try(pc.description, null)
        interface_names       = pc.interface_names
        native_vlan_id        = try(pc.native_vlan_id, null)
        allowed_vlan_ranges   = try(pc.allowed_vlan_ranges, null)
        network_device_id = coalesce(
          lookup(local.device_name_to_id, device.name, null),
          lookup(local.device_name_to_id, try(device.fqdn_name, ""), null),
          lookup(local.device_ip_to_id, try(device.device_ip, ""), null)
        )
        fabric_id = try(local.fabric_zone_id_list[device.fabric_zone_name], local.fabric_site_id_list[device.fabric_site_name], null)
      }
      if length(try(pc.interface_names, [])) > 0
    }
    if(try(device.port_assignments.port_channels, null) != null || try(local.inventory_by_name[device.name].port_channels, null) != null)
    && strcontains(try(device.state, ""), "PROVISION")
    && try(contains(device.fabric_roles, "EDGE_NODE"), false)
    && contains(local.sites, device.fabric_site_name)
  ]...)
}

resource "catalystcenter_fabric_port_channel" "port_channel" {
  for_each = local.flat_port_channels

  network_device_id     = each.value.network_device_id
  fabric_id             = each.value.fabric_id
  interface_names       = each.value.interface_names
  connected_device_type = each.value.connected_device_type
  protocol              = each.value.protocol
  description           = each.value.description
  native_vlan_id        = each.value.native_vlan_id
  allowed_vlan_ranges   = each.value.allowed_vlan_ranges

  lifecycle {
    precondition {
      condition     = each.value.network_device_id != null && each.value.fabric_id != null
      error_message = "Cannot create port-channel '${each.key}': could not resolve network_device_id or fabric_id. Check the device's name/fqdn_name/device_ip and fabric_site/fabric_zone."
    }
  }

  depends_on = [catalystcenter_fabric_device.edge_device, catalystcenter_fabric_device.border_device, catalystcenter_fabric_devices.fabric_devices, catalystcenter_fabric_devices.fabric_devices_zone, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device]
}

# Aggregate fabric resources into one dependency for post-fabric deployments.
# Created only when a fabric resource exists; count mirrors depends_on.
resource "terraform_data" "fabric_configuration_complete" {
  count = sum([
    length(catalystcenter_transit_network.transit),
    length(catalystcenter_apply_pending_fabric_events.fabric_pending_events),
    length(catalystcenter_fabric_zone.fabric_zone),
    length(catalystcenter_fabric_l3_virtual_network.global_l3_vn),
    length(catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site),
    length(catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_zone),
    length(catalystcenter_fabric_l3_virtual_network.l3_vn),
    length(catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn),
    length(catalystcenter_fabric_l2_virtual_network.l2_vn),
    length(catalystcenter_fabric_l2_virtual_network.l2_vn_zone),
    length(catalystcenter_anycast_gateway.anycast_gateway),
    length(catalystcenter_anycast_gateway.anycast_gateway_anchoring),
    length(catalystcenter_anycast_gateway.anycast_gateway_zone),
    length(catalystcenter_anycast_gateways.anycast_gateways),
    length(catalystcenter_anycast_gateways.anycast_gateways_anchoring),
    length(catalystcenter_anycast_gateways.anycast_gateways_zone),
    length(catalystcenter_fabric_devices.fabric_devices),
    length(catalystcenter_fabric_devices.fabric_devices_zone),
    length(catalystcenter_fabric_device.border_device),
    length(catalystcenter_fabric_device.control_plane_device),
    length(catalystcenter_fabric_device.wireless_controller),
    length(catalystcenter_fabric_device.edge_device),
    length(catalystcenter_fabric_ewlc.ewlc_device),
    length(catalystcenter_fabric_vlan_to_ssid.vlan_to_ssid),
    length(catalystcenter_fabric_l3_handoff_sda_transit.sda_transit),
    length(catalystcenter_fabric_l3_handoff_ip_transits.l3_handoff_ip_transits),
    length(catalystcenter_fabric_l2_handoff.l2_handoff),
    length(catalystcenter_fabric_l2_handoff.l2_handoff_no_anycast),
    length(catalystcenter_fabric_port_assignments.port_assignments),
    length(catalystcenter_fabric_multicast_virtual_networks.multicast),
    length(catalystcenter_fabric_multicast_replication_mode.replication_mode),
    length(catalystcenter_wireless_fabric_multicast.wireless_multicast),
    length(catalystcenter_extranet_policy.extranet_policy),
    length(catalystcenter_fabric_port_channel.port_channel),
  ]) > 0 ? 1 : 0

  depends_on = [
    catalystcenter_transit_network.transit,
    catalystcenter_apply_pending_fabric_events.fabric_pending_events,
    catalystcenter_fabric_zone.fabric_zone,
    catalystcenter_fabric_l3_virtual_network.global_l3_vn,
    catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_site,
    catalystcenter_virtual_network_to_fabric_site.l3_vn_to_fabric_zone,
    catalystcenter_fabric_l3_virtual_network.l3_vn,
    catalystcenter_fabric_l3_virtual_network.anchored_site_l3_vn,
    catalystcenter_fabric_l2_virtual_network.l2_vn,
    catalystcenter_fabric_l2_virtual_network.l2_vn_zone,
    catalystcenter_anycast_gateway.anycast_gateway,
    catalystcenter_anycast_gateway.anycast_gateway_anchoring,
    catalystcenter_anycast_gateway.anycast_gateway_zone,
    catalystcenter_anycast_gateways.anycast_gateways,
    catalystcenter_anycast_gateways.anycast_gateways_anchoring,
    catalystcenter_anycast_gateways.anycast_gateways_zone,
    catalystcenter_fabric_devices.fabric_devices,
    catalystcenter_fabric_devices.fabric_devices_zone,
    catalystcenter_fabric_device.border_device,
    catalystcenter_fabric_device.control_plane_device,
    catalystcenter_fabric_device.wireless_controller,
    catalystcenter_fabric_device.edge_device,
    catalystcenter_fabric_ewlc.ewlc_device,
    catalystcenter_fabric_vlan_to_ssid.vlan_to_ssid,
    catalystcenter_fabric_l3_handoff_sda_transit.sda_transit,
    catalystcenter_fabric_l3_handoff_ip_transits.l3_handoff_ip_transits,
    catalystcenter_fabric_l2_handoff.l2_handoff,
    catalystcenter_fabric_l2_handoff.l2_handoff_no_anycast,
    catalystcenter_fabric_port_assignments.port_assignments,
    catalystcenter_fabric_multicast_virtual_networks.multicast,
    catalystcenter_fabric_multicast_replication_mode.replication_mode,
    catalystcenter_wireless_fabric_multicast.wireless_multicast,
    catalystcenter_extranet_policy.extranet_policy,
    catalystcenter_fabric_port_channel.port_channel,
  ]
}

# Anchor-role change guard. Blocks at plan time:
#   1. ANCHOR CHANGED - anchored VN moved to another site
#   2. ANCHOR ADDED   - un-anchored VN on fabric sites gains an anchor
#   3. ANCHOR REMOVED - anchored VN loses its anchor (site stages also: its anchor site)
# Single-state: only 2 and 3, and only while the VN has live anycast gateways.

# In multistate these turn into a destroy/create of global_l3_vn or
# anchored_site_l3_vn, which deletes or resets the VN for the other states.
# In single-state l3_vn updates in place, but Catalyst Center rejects anchor
# changes on a VN with anycast gateways. A VN not yet on the controller reads as null.

locals {
  anchor_guard_single_state = !var.manage_global_settings && length(var.managed_sites) == 0
  anchor_guard_site_stage   = !var.manage_global_settings && length(var.managed_sites) != 0

  anchor_guard_vns = toset(keys(local.global_l3_virtual_networks))
}

data "catalystcenter_fabric_l3_virtual_network" "anchor_guard" {
  for_each = local.anchor_guard_site_stage ? toset(keys(local.anchored_global_l3_virtual_networks_anchor_site)) : local.anchor_guard_vns

  virtual_network_name = each.key
}

data "catalystcenter_anycast_gateways" "anchor_guard" {
  for_each = toset(flatten(values(local.guard_anchor_transition_fabric_ids)))

  id        = each.key
  fabric_id = each.key
}

locals {
  guard_live_vn = {
    for name in local.anchor_guard_vns :
    name => try(data.catalystcenter_fabric_l3_virtual_network.anchor_guard[name], data.catalystcenter_fabric_l3_virtual_network.l3_vn[name], null)
  }

  # Resolve the live anchor to a site name via data sources, not fabric_site
  # ids, so the guard stays known at plan time when fabric sites are created.
  guard_fabric_id_to_site_name = {
    for site_name, site_id in local.data_source_site_list :
    local.data_source_fabric_site_id_list[site_id] => site_name
    if contains(keys(local.data_source_fabric_site_id_list), site_id)
  }

  guard_live_anchor_id = {
    for name in local.anchor_guard_vns :
    name => try(local.guard_live_vn[name].anchored_site_id, null)
  }

  # anchored_site_id is null (not "") for an un-anchored VN
  guard_live_is_anchored = {
    for name, anchor_id in local.guard_live_anchor_id :
    name => anchor_id != null && anchor_id != ""
  }

  guard_live_fabric_site_count = {
    for name in local.anchor_guard_vns :
    name => length(compact(coalesce(try(local.guard_live_vn[name].fabric_ids, []), [])))
  }

  guard_live_on_fabric_sites = {
    for name, count in local.guard_live_fabric_site_count : name => count > 0
  }

  guard_live_vn_exists = {
    for name in local.anchor_guard_vns :
    name => try(local.guard_live_vn[name].id, null) != null
  }

  guard_desired_anchor_path = {
    for name in local.anchor_guard_vns :
    name => try(local.anchored_vn_lookup[name], null)
  }

  guard_live_anchor_site = {
    for name, anchor_id in local.guard_live_anchor_id :
    name => local.guard_live_is_anchored[name] ? try(local.guard_fabric_id_to_site_name[anchor_id], null) : null
  }

  # Keeps child-site states from reading their parent's anchor as a move.
  guard_anchor_locally_managed = {
    for name, site in local.guard_live_anchor_site :
    name => site != null && contains(local.sites, site)
  }

  # Site stages only. Clause 1: new anchor is local and differs from the live
  # one. Clause 2: this state owns the live anchor but the new one is elsewhere.
  guard_anchor_changed = {
    for name in local.anchor_guard_vns : name => (
      local.anchor_guard_site_stage &&
      local.guard_live_is_anchored[name] &&
      local.guard_live_on_fabric_sites[name] &&
      (
        (
          local.guard_desired_anchor_path[name] != null &&
          contains(local.sites, local.guard_desired_anchor_path[name]) &&
          local.guard_live_anchor_site[name] != null &&
          local.guard_live_anchor_site[name] != local.guard_desired_anchor_path[name]
        ) ||
        (
          local.guard_anchor_locally_managed[name] &&
          local.guard_desired_anchor_path[name] != null &&
          !contains(local.sites, local.guard_desired_anchor_path[name])
        )
      )
    )
  }

  # Multistate: global_l3_vn / anchored_site_l3_vn change ownership at any site
  # count. A VN on no fabric site is the supported path for adding an anchor.
  guard_anchor_added = {
    for name in local.anchor_guard_vns : name => (
      !local.anchor_guard_single_state &&
      !local.guard_live_is_anchored[name] &&
      local.guard_live_vn_exists[name] &&
      local.guard_live_on_fabric_sites[name] &&
      local.guard_desired_anchor_path[name] != null
    )
  }

  # Keyed on the missing anchor_site, not local ownership, so child-site states
  # are checked too.
  guard_anchor_removed = {
    for name in local.anchor_guard_vns : name => (
      !local.anchor_guard_single_state &&
      local.guard_live_is_anchored[name] &&
      local.guard_desired_anchor_path[name] == null
    )
  }

  # Single-state: Catalyst Center rejects adding or removing an anchor while the
  # VN has anycast gateways (NCSO20386). l3_vn is applied before the gateways,
  # so the live gateways decide, read only while an anchor change is pending.
  guard_anchor_transition_fabric_ids = {
    for name in local.anchor_guard_vns : name => [
      for id in coalesce(try(local.guard_live_vn[name].fabric_ids, []), []) : id
      if local.anchor_guard_single_state && local.guard_live_vn_exists[name] &&
      local.guard_live_is_anchored[name] != (local.guard_desired_anchor_path[name] != null)
    ]
  }

  guard_live_gateway_sites = {
    for name, ids in local.guard_anchor_transition_fabric_ids : name => [
      for id in ids : try(local.guard_fabric_id_to_site_name[id], id)
      if contains([for gw in coalesce(try(data.catalystcenter_anycast_gateways.anchor_guard[id].anycast_gateways, []), []) : gw.virtual_network_name], name)
    ]
  }

  guard_single_state_anchor_added = {
    for name in local.anchor_guard_vns : name => (
      local.anchor_guard_single_state &&
      !local.guard_live_is_anchored[name] &&
      local.guard_desired_anchor_path[name] != null &&
      length(local.guard_live_gateway_sites[name]) > 0
    )
  }

  # Removing the anchor also needs the VN on the anchor site alone (NCHS20464),
  # unless the VN is dropped from every site: the provider then shrinks first.
  guard_single_state_anchor_removed = {
    for name in local.anchor_guard_vns : name => (
      local.anchor_guard_single_state &&
      local.guard_live_is_anchored[name] &&
      local.guard_desired_anchor_path[name] == null &&
      (
        length(local.guard_live_gateway_sites[name]) > 0 ||
        (local.guard_live_fabric_site_count[name] > 1 && length(try(local.l3_virtual_networks[name], [])) > 0)
      )
    )
  }

  anchor_guard_message = {
    for name in local.anchor_guard_vns : name => (
      local.guard_anchor_changed[name] ?
      "Virtual Network '${name}' is anchored to a fabric site and its anchor cannot be moved directly to another site. Remove the VN and its anycast gateways from ALL anchoring (child) fabric sites and apply, remove the VN from the data model and apply, then re-add it with the new anchor_site." :
      local.guard_anchor_added[name] ?
      "Virtual Network '${name}' already exists without an anchor on fabric sites. In a multistate deployment, adding anchor_site to it would delete and recreate the VN instead of updating it. Remove the VN and its anycast gateways from ALL fabric sites it is associated with, apply, then re-add it with anchor_site in a subsequent apply." :
      local.guard_anchor_removed[name] ?
      "Virtual Network '${name}' is anchored. In a multistate deployment, removing anchor_site would delete or reset the VN instead of only removing the anchor. Remove the VN and its anycast gateways from ALL anchoring (child) fabric sites and apply, remove the VN from the data model and apply, then re-add it without anchor_site. If the anchor was configured outside Terraform, declare it with anchor_site instead." :
      local.guard_single_state_anchor_added[name] ?
      "Virtual Network '${name}' has anycast gateways on ${join(", ", local.guard_live_gateway_sites[name])}, and Catalyst Center cannot anchor a virtual network that has anycast gateways. Remove all of its anycast gateways and apply, set anchor_site and apply, then re-add them." :
      local.guard_single_state_anchor_removed[name] ?
      "Virtual Network '${name}' is anchored, and Catalyst Center only removes an anchor when the virtual network has no anycast gateways and is on the anchor site alone. Remove its anycast gateways and remove it from every fabric site except the anchor, and apply, remove anchor_site and apply, then re-add them. If the anchor was configured outside Terraform, declare it with anchor_site instead." :
      ""
    )
  }

  anchor_guard_block = {
    for name in local.anchor_guard_vns :
    name => (
      local.guard_anchor_changed[name] || local.guard_anchor_added[name] || local.guard_anchor_removed[name] ||
      local.guard_single_state_anchor_added[name] || local.guard_single_state_anchor_removed[name]
    )
  }
}

# The anchor site this stage owned at the record's first apply. ignore_changes
# keeps it known at plan once the site leaves local.sites, when config and live
# data alone can no longer tell this stage from a child stage.
resource "terraform_data" "anchor_ownership" {
  for_each = local.anchor_guard_site_stage ? local.anchored_vn_lookup : {}

  input = contains(local.sites, each.value) ? each.value : ""

  lifecycle {
    ignore_changes = [input]
  }
}

locals {
  guard_owned_anchor = {
    for name in local.anchor_guard_vns : name => try(terraform_data.anchor_ownership[name].output, "")
  }

  guard_anchor_ownership_lost = {
    for name, owned in local.guard_owned_anchor : name => (
      owned != "" && !contains(local.sites, owned) &&
      local.guard_live_anchor_site[name] == owned &&
      length([for id in coalesce(try(local.guard_live_vn[name].fabric_ids, []), []) : id if try(local.guard_fabric_id_to_site_name[id], "") != owned]) > 0
    )
  }
}

resource "terraform_data" "anchor_change_validation" {
  for_each = local.anchor_guard_vns

  input = each.key

  lifecycle {
    precondition {
      # Blocked-ness is evaluated here, never in for_each membership
      condition     = !try(local.anchor_guard_block[each.key], false)
      error_message = try(local.anchor_guard_message[each.key], "")
    }

    # Separate, so a not-yet-applied ownership record defers only this check.
    precondition {
      condition     = !try(local.guard_anchor_ownership_lost[each.key], false)
      error_message = "Virtual Network '${each.key}' is anchored at ${try(local.guard_owned_anchor[each.key], "")}, which this state owned but no longer manages, while other fabric sites still use the VN. Applying would destroy anchored_site_l3_vn and delete the VN. Keep the anchor site in managed_sites until the VN is removed from all anchoring (child) fabric sites, or move anchored_site_l3_vn and terraform_data.anchor_ownership to the new state with terraform state commands."
    }
  }
}
