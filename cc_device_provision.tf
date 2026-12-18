locals {
  device_ip_devices = {
    for device in coalesce(data.catalystcenter_network_devices.all_devices.devices, []) :
    device.management_ip_address => device...
    if device.management_ip_address != null
    && device.management_ip_address != ""
  }

  # Consider every controller record before filtering platforms: a shared IP must
  # never select an arbitrary device. Repeated rows for the same ID are safe.
  device_ip_to_id = {
    for ip, devices in local.device_ip_devices : ip => devices[0].id
    if length(distinct([for device in devices : device.id])) == 1
    && alltrue([for device in devices :
      !try(startswith(device.platform_id, "C91"), false)
      && !try(startswith(device.platform_id, "CW91"), false)
    ])
  }

  # Validate IP ambiguity only for declared, active APs in managed sites.
  # Keep the grouping above inventory-wide: an out-of-scope record still makes
  # an IP unsafe when it belongs to a different controller device ID.
  # Preserve heterogeneous YAML tuples; coalesce with [] requires a common type.
  active_ip_access_points = [
    for device in try([for declared in local.catalyst_center.inventory.devices : declared], []) : device
    if try(device.type, null) == "AccessPoint"
    && try(contains(local.sites, device.site), false)
    && (try(device.state == "ASSIGN", false)
    || try(strcontains(device.state, "PROVISION"), false))
    && try(device.device_ip != null && device.device_ip != "", false)
  ]

  ambiguous_access_point_ips = distinct([
    for device in local.active_ip_access_points : device.device_ip
    if try(length(distinct([for record in local.device_ip_devices[device.device_ip] : record.id])) > 1, false)
  ])

  ambiguous_ip_dependent_access_points = [
    for device in local.active_ip_access_points : device
    if contains(local.ambiguous_access_point_ips, device.device_ip)
    && try(local.device_name_to_id[device.name], null) == null
    && try(local.device_name_to_id[device.fqdn_name], null) == null
    && try(local.device_serial_to_id[device.serial_number], null) == null
  ]

  # AP hostnames and management IPs can change; serial is preferred. Preserve the
  # historical C91/CW91 platform exclusion from IP lookup.
  device_serial_to_id = {
    for device in coalesce(data.catalystcenter_network_devices.all_devices.devices, []) :
    device.serial_number => device.id
    if try(device.serial_number, null) != null
    && try(device.serial_number, "") != ""
  }

  name_to_fqdn_mapping = try({
    for device in local.catalyst_center.inventory.devices : device.name => try(device.fqdn_name, device.name, null)
  }, {})

  all_devices = {
    for device in try(local.catalyst_center.inventory.devices, []) : device.name => merge(device,
      {
        dayn_templates_map = merge(
          {
            for template in try(device.dayn_templates.regular, []) : try("${template.project_name}#${template.name}", template.name) => {
              name                = try(template.name, null)
              variables           = try(template.variables, [])
              copying_config      = try(template.copying_config, null)
              force_push_template = try(template.force_push_template, null)
            }
          },
          {
            for template in try(device.dayn_templates.composite, []) : try("${template.project_name}#${template.name}", template.name) => {
              name                = try(template.name, null)
              variables           = try(template.variables, [])
              copying_config      = try(template.copying_config, null)
              force_push_template = try(template.force_push_template, null)
            }
          },
          try(local.provisioning_dayn_templates_map_by_device[device.name], {})
        )
      }
    )
  }

  provisioned_devices = [
    for device in try(local.catalyst_center.inventory.devices, []) : device if(strcontains(device.state, "PROVISION")) && try(device.type, null) != "AccessPoint" && (try(device.type, null) != "WirelessController" || contains(try(device.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE")) && ((try(device.primary_managed_ap_locations, null) == null && try(device.secondary_managed_ap_locations, null) == null && try(device.anchor_managed_ap_locations, null) == null && !contains(try(device.fabric_roles, []), "WIRELESS_CONTROLLER_NODE") && !contains(try(device.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE")) || contains(try(device.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE")) && contains(local.sites, try(device.site, "NONE"))
  ]

  all_provisioned_devices = [
    for device in try(local.catalyst_center.inventory.devices, []) : device if(strcontains(device.state, "PROVISION")) && try(device.primary_managed_ap_locations, null) == null
  ]

  provisioned_devices_filtered = [
    for d in local.provisioned_devices : d
    if var.bulk_site_provisioning == null || d.site == var.bulk_site_provisioning || (var.bulk_site_provisioning != null ? startswith(d.site, format("%s/", var.bulk_site_provisioning)) : false)
  ]

  grouping_mode = (
    var.bulk_site_provisioning != null ? "bulk" :
    length(var.managed_sites) > 0 ? "managed" :
    "default"
  )

  provisioned_devices_by_site = {
    for site in distinct([
      for d in local.provisioned_devices_filtered :
      local.grouping_mode == "bulk" ? var.bulk_site_provisioning :
      local.grouping_mode == "managed" ? one([
        for ms in var.managed_sites :
        ms if d.site == ms || startswith(d.site, "${ms}/")
      ]) :
      d.site
    ]) :
    site => [
      for d in local.provisioned_devices_filtered :
      d if
      local.grouping_mode == "bulk" ? true :
      local.grouping_mode == "managed" ?
      anytrue([
        for ms in var.managed_sites :
        (d.site == ms || startswith(d.site, "${ms}/")) && ms == site
      ]) :
      d.site == site
    ]
  }

  provisioned_sda_transit_cp_devices = flatten([
    for transit in try(local.catalyst_center.fabric.transits, []) : [
      for device in try(transit.control_plane_devices, []) :
      device
      if anytrue([
        for prov in local.all_provisioned_devices :
        prov.name == device && prov.state == "PROVISION"
      ])
    ]
  ])

  assigned_devices_map = {
    for d in try(local.catalyst_center.inventory.devices, []) :
    d.site => {
      name      = d.name
      fqdn_name = try(d.fqdn_name, d.name)
      device_ip = try(d.device_ip, null)
    }... if d.state == "ASSIGN" && contains(local.sites, try(d.site, "NONE")) && try(d.type, null) != "AccessPoint"
    && !contains(local.extended_node_names, d.name)
    && (
      lookup(local.device_name_to_id, d.name, null) != null ||
      lookup(local.device_name_to_id, try(d.fqdn_name, ""), null) != null ||
      lookup(local.device_ip_to_id, try(d.device_ip, ""), null) != null
    )
  }

  wireless_devices_map = {
    for d in try(local.catalyst_center.inventory.devices, []) :
    d.site => {
      name      = d.name
      fqdn_name = try(d.fqdn_name, d.name)
      device_ip = try(d.device_ip, null)
    }... if(strcontains(d.state, "PROVISION")) && try(d.type, null) == "WirelessController" && !contains(try(d.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE") && contains(local.sites, try(d.site, "NONE"))
    && (
      lookup(local.device_name_to_id, d.name, null) != null ||
      lookup(local.device_name_to_id, try(d.fqdn_name, ""), null) != null ||
      lookup(local.device_ip_to_id, try(d.device_ip, ""), null) != null
    )
  }
}

data "catalystcenter_network_devices" "all_devices" {
}

locals {
  missing_devices = [
    for device in try(local.catalyst_center.inventory.devices, []) :
    device
    if(strcontains(device.state, "PROVISION") || device.state == "ASSIGN")
    && !contains(local.extended_node_names, device.name)
    && try(device.type, null) != "AccessPoint"
    && lookup(local.device_name_to_id, device.name, null) == null
    && lookup(local.device_name_to_id, try(device.fqdn_name, ""), null) == null
    && lookup(local.device_ip_to_id, try(device.device_ip, ""), null) == null
  ]

  missing_devices_error = length(local.missing_devices) > 0 ? "❌ The following devices are not found in Catalyst Center inventory:\n\n${join("\n", [for d in local.missing_devices : "  • ${d.name} (IP: ${try(d.device_ip, "N/A")}, FQDN: ${try(d.fqdn_name, "N/A")}, Site: ${d.site})"])}\n\nAction required: Ensure all devices are discovered in Catalyst Center before running Terraform." : ""

  # Devices Terraform will actually provision — same scope as the AP-location /
  # controller resources, so the guard fires only when the destructive delete is
  # possible.
  provisioned_wireless_candidate_devices = [
    for device in try(local.catalyst_center.inventory.devices, []) : device
  if strcontains(try(device.state, ""), "PROVISION")]

  # Per-device wireless facts, computed once to avoid repeating the
  # contains(coalesce(try(...))) role lookups.
  wireless_device_facts = [
    for device in local.provisioned_wireless_candidate_devices : {
      name            = device.name
      roles           = coalesce(try(device.fabric_roles, []), [])
      has_embedded    = contains(coalesce(try(device.fabric_roles, []), []), "EMBEDDED_WIRELESS_CONTROLLER_NODE")
      has_wlc         = contains(coalesce(try(device.fabric_roles, []), []), "WIRELESS_CONTROLLER_NODE")
      has_ap_locs     = try(device.primary_managed_ap_locations, null) != null || try(device.secondary_managed_ap_locations, null) != null
      has_anchor_locs = try(device.anchor_managed_ap_locations, null) != null
      is_fabric       = length(coalesce(try(device.fabric_roles, []), [])) > 0
      has_type_wc     = try(device.type, null) == "WirelessController"
    }
  ]

  # Rule: a FABRIC device (has any fabric_roles) WITH managed AP locations must
  # carry EXACTLY ONE wireless-controller role — EMBEDDED_WIRELESS_CONTROLLER_NODE
  # or WIRELESS_CONTROLLER_NODE, never both and never neither.
  # `has_embedded == has_wlc` is true when the device carries both roles or
  # neither, both of which are invalid for a fabric device managing APs.
  # Non-fabric devices (no fabric_roles, e.g. a standalone C9800 in ACCESS role)
  # legitimately manage AP locations without any fabric controller role and are
  # therefore exempt from this rule.
  wireless_devices_with_invalid_controller_role = [
    for d in local.wireless_device_facts : d
    if d.has_ap_locs && d.is_fabric && (d.has_embedded == d.has_wlc)
  ]

  wireless_invalid_controller_role_error = length(local.wireless_devices_with_invalid_controller_role) > 0 ? "❌ The following fabric devices have managed AP locations but do not carry exactly one wireless-controller role:\n\n${join("\n", [for d in local.wireless_devices_with_invalid_controller_role : "  • ${d.name} (roles: ${join(", ", d.roles)})"])}\n\nA fabric device (one with fabric_roles) that has primary_managed_ap_locations or secondary_managed_ap_locations MUST contain exactly one of EMBEDDED_WIRELESS_CONTROLLER_NODE or WIRELESS_CONTROLLER_NODE (never both, never neither).\n\nAction required: Add the appropriate wireless-controller role (or remove the managed AP locations), so each fabric wireless device is exactly one kind of controller. Non-fabric wireless controllers must have no fabric_roles at all." : ""

  # Rule: a wireless controller (declared by an EMBEDDED_WIRELESS_CONTROLLER_NODE
  # or WIRELESS_CONTROLLER_NODE fabric role, or by type: WirelessController) must
  # define at least one managed AP location. Fabric/embedded controllers use
  # primary/secondary; a non-fabric Guest Anchor WLC may instead use anchor
  # locations (anchor-on-fabric is separately rejected). Catalyst Center requires
  # this (NCWL10085 "at least one managed site is mandatory").
  wireless_controller_missing_ap_locations = [
    for d in local.wireless_device_facts : d
    if(d.has_embedded || d.has_wlc || d.has_type_wc) && !d.has_ap_locs && !d.has_anchor_locs
  ]

  wireless_controller_missing_ap_locations_error = length(local.wireless_controller_missing_ap_locations) > 0 ? "❌ The following devices are wireless controllers but have no managed AP locations:\n\n${join("\n", [for d in local.wireless_controller_missing_ap_locations : "  • ${d.name} (roles: ${join(", ", d.roles)})"])}\n\nA wireless controller — a device with EMBEDDED_WIRELESS_CONTROLLER_NODE, WIRELESS_CONTROLLER_NODE, or type: WirelessController — MUST define at least one managed AP location. Use primary_managed_ap_locations and/or secondary_managed_ap_locations for standalone / fabric / embedded controllers, or anchor_managed_ap_locations for a non-fabric Guest Anchor WLC.\n\nAction required: Add the appropriate managed AP locations, or remove the wireless-controller role / type if the device is not a controller." : ""

  # Rule: anchor managed AP locations describe a NON-FABRIC Guest Anchor WLC.
  # The anchor WLC terminates tunneled guest traffic in a DMZ segment; it is not
  # assigned to a fabric_site and carries no fabric_roles. A fabric device with
  # anchor_managed_ap_locations would be skipped by every provisioning path (it is
  # excluded from catalystcenter_provision_device / catalystcenter_provision_devices,
  # and an embedded controller is excluded from catalystcenter_wireless_device_provision),
  # so reject the combination at plan time instead of silently not provisioning it.
  fabric_devices_with_anchor_ap_locations = [
    for d in local.wireless_device_facts : d
    if d.has_anchor_locs && d.is_fabric
  ]

  fabric_anchor_ap_locations_error = length(local.fabric_devices_with_anchor_ap_locations) > 0 ? "❌ The following devices define anchor managed AP locations but carry fabric roles:\n\n${join("\n", [for d in local.fabric_devices_with_anchor_ap_locations : "  • ${d.name} (roles: ${join(", ", d.roles)})"])}\n\nanchor_managed_ap_locations applies only to non-fabric Guest Anchor Wireless Controllers. Such a device must not be assigned to a fabric_site and must carry no fabric_roles.\n\nAction required: Remove the fabric_roles (and fabric_site) from the anchor WLC, or use primary_managed_ap_locations / secondary_managed_ap_locations if the device is a fabric wireless controller." : ""

  # Rule: a device that IS a wireless controller declared via type must set it.
  # That covers a non-fabric device with managed AP locations (standalone / anchor
  # WLC) and a fabric device carrying WIRELESS_CONTROLLER_NODE, because type is the
  # key that provisions them via catalystcenter_wireless_device_provision. Embedded
  # controllers are exempt (provisioned by catalystcenter_fabric_ewlc, keyed on the
  # EMBEDDED_WIRELESS_CONTROLLER_NODE role). A fabric device that has AP locations
  # but no wireless-controller role is NOT flagged here — that contradictory config
  # is reported by wireless_devices_with_invalid_controller_role instead.
  wireless_controller_missing_type = [
    for d in local.wireless_device_facts : d
    if((((d.has_ap_locs || d.has_anchor_locs) && !d.is_fabric) || d.has_wlc) && !d.has_embedded && !d.has_type_wc)
  ]

  wireless_controller_missing_type_error = length(local.wireless_controller_missing_type) > 0 ? "❌ The following devices look like wireless controllers but are missing type: WirelessController:\n\n${join("\n", [for d in local.wireless_controller_missing_type : "  • ${d.name} (roles: ${join(", ", d.roles)})"])}\n\nA non-fabric or fabric wireless controller that defines *managed_ap_locations in its device data model, MUST also have type: WirelessController (exact spelling) specified in its device data model. Embedded Wireless Controllers do not require the type attribute.\n\nAction required: Add type: WirelessController to each device above, or remove its managed AP locations / wireless-controller fabric role if it is not a wireless controller." : ""
}

check "device_discovery_validation" {
  assert {
    condition     = length(local.missing_devices) == 0
    error_message = local.missing_devices_error
  }
}

locals {
  # Precondition conditions below, by index; count reads the same list.
  wireless_checks = [
    length(local.wireless_devices_with_invalid_controller_role) == 0,
    length(local.wireless_controller_missing_ap_locations) == 0,
    length(local.fabric_devices_with_anchor_ap_locations) == 0,
    length(local.wireless_controller_missing_type) == 0,
  ]
}

# Created only when a precondition fails.
resource "terraform_data" "wireless_validation" {
  count = alltrue(local.wireless_checks) ? 0 : 1

  lifecycle {
    precondition {
      condition     = local.wireless_checks[0]
      error_message = local.wireless_invalid_controller_role_error
    }
    precondition {
      condition     = local.wireless_checks[1]
      error_message = local.wireless_controller_missing_ap_locations_error
    }
    precondition {
      condition     = local.wireless_checks[2]
      error_message = local.fabric_anchor_ap_locations_error
    }
    precondition {
      condition     = local.wireless_checks[3]
      error_message = local.wireless_controller_missing_type_error
    }
  }
}

resource "terraform_data" "bulk_site_provisioning_validation" {
  count = var.bulk_site_provisioning != null && var.use_bulk_api ? 1 : 0

  lifecycle {
    precondition {
      condition     = contains(local.sites, var.bulk_site_provisioning)
      error_message = <<-EOT
        ❌ The bulk_site_provisioning site '${var.bulk_site_provisioning}' is not defined in your YAML configuration.

        Available sites in your configuration:
        ${join("\n  ", sort(local.sites))}

        Action required: Ensure the site exists in your YAML configuration or adjust the bulk_site_provisioning variable.
      EOT
    }
  }
}

resource "catalystcenter_update_device_management_address" "management_ip" {
  for_each = {
    for device in try(local.catalyst_center.inventory.devices, []) : device.name => device
    if try(device.device_ip, null) != null
    && try(device.type, null) != "AccessPoint"
    && contains(local.sites, try(device.site, "NONE"))
    && (
      lookup(local.device_name_to_id, device.name, null) != null ||
      lookup(local.device_name_to_id, try(device.fqdn_name, ""), null) != null
    )
    && lookup(local.device_ip_to_id, try(device.device_ip, ""), null) == null
  }

  device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null)
  )
  new_ip = try(each.value.device_ip, null)
}

resource "catalystcenter_assign_device_to_site" "devices_to_site" {
  for_each = local.assigned_devices_map

  device_ids = [
    for device in each.value :
    try(local.device_name_to_id[device.name], local.device_name_to_id[device.fqdn_name], local.device_ip_to_id[device.device_ip])
    if(
      lookup(local.device_name_to_id, device.name, null) != null ||
      lookup(local.device_name_to_id, try(device.fqdn_name, ""), null) != null ||
      lookup(local.device_ip_to_id, try(device.device_ip, ""), null) != null
    )
  ]
  site_id = var.use_bulk_api ? coalesce(local.site_id_list_bulk[each.key], local.data_source_created_sites_list[each.key]) : local.site_id_list[each.key]
}

resource "catalystcenter_device_role" "role" {
  for_each = {
    for device in try(local.catalyst_center.inventory.devices, []) :
    device.name => device
    if(strcontains(device.state, "PROVISION") || device.state == "ASSIGN")
    && contains(local.sites, try(device.site, "NONE"))
    && try(device.type, null) != "AccessPoint"
    && !(device.state == "ASSIGN" && contains(local.extended_node_names, device.name))
    && (
      contains(local.extended_node_names, device.name) ||
      lookup(local.device_name_to_id, device.name, null) != null ||
      lookup(local.device_name_to_id, try(device.fqdn_name, ""), null) != null ||
      lookup(local.device_ip_to_id, try(device.device_ip, ""), null) != null
    )
  }

  device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  role        = try(each.value.device_role, local.defaults.catalyst_center.inventory.devices.device_role, null)
  role_source = try(each.value.role_source, local.defaults.catalyst_center.inventory.devices.role_source, null)

  depends_on = [data.catalystcenter_network_devices.all_devices, catalystcenter_floor.floor, catalystcenter_building.building, catalystcenter_area.area_0, catalystcenter_area.area_1, catalystcenter_area.area_2, catalystcenter_area.area_3, catalystcenter_area.area_4, catalystcenter_area.area_5, catalystcenter_area.area_6, catalystcenter_area.area_7, catalystcenter_area.area_8, catalystcenter_area.area_9, catalystcenter_area.area_10, data.catalystcenter_sites.created_sites]

  lifecycle {
    precondition {
      condition     = !contains(local.extended_node_names, each.key) || lookup(local.extended_node_aliases, each.key, null) != null
      error_message = "The extended node ${each.key} is not in Catalyst Center inventory (looked up by serial number). Wait for its onboarding to complete, or set its state to INIT."
    }
  }
}

resource "catalystcenter_provision_device" "provision_device" {
  for_each = { for device in try(local.catalyst_center.inventory.devices, []) : device.name => device if(strcontains(device.state, "PROVISION")) && ((try(device.primary_managed_ap_locations, null) == null && try(device.secondary_managed_ap_locations, null) == null && try(device.anchor_managed_ap_locations, null) == null && !contains(try(device.fabric_roles, []), "WIRELESS_CONTROLLER_NODE") && !contains(try(device.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE")) || contains(try(device.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE")) && contains(local.sites, try(device.site, "NONE")) && var.use_bulk_api == false && try(device.type, null) != "AccessPoint" && (try(device.type, null) != "WirelessController" || contains(try(device.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE")) }

  site_id           = var.use_bulk_api ? coalesce(local.site_id_list_bulk[each.value.site], local.data_source_created_sites_list[each.value.site]) : local.site_id_list[each.value.site]
  network_device_id = try(local.device_name_to_id[each.value.name], local.device_name_to_id[each.value.fqdn_name], local.device_ip_to_id[each.value.device_ip])
  reprovision       = try(each.value.state, null) == "REPROVISION" ? true : false
  clean_up_config   = try(each.value.clean_up_config, local.defaults.catalyst_center.inventory.devices.clean_up_config, null)
  depends_on        = [catalystcenter_device_role.role, catalystcenter_assign_device_to_site.devices_to_site]

  lifecycle {
    precondition {
      condition     = !contains(local.extended_node_names, each.key) || lookup(local.extended_node_aliases, each.key, null) != null
      error_message = "The extended node ${each.key} is not in Catalyst Center inventory (looked up by serial number). Wait for its onboarding to complete, or set its state to INIT."
    }
  }
}

resource "catalystcenter_provision_devices" "provision_devices" {
  for_each = { for site, devices in try(local.provisioned_devices_by_site, {}) : site => devices if length(devices) > 0 && var.use_bulk_api }

  site_id = coalesce(local.site_id_list_bulk[each.key], local.data_source_created_sites_list[each.key])
  provision_devices = [
    for device in each.value : {
      network_device_id = coalesce(
        try(lookup(local.device_name_to_id, device.name, null), null),
        try(lookup(local.device_name_to_id, device.fqdn_name, null), null),
        try(lookup(local.device_ip_to_id, device.device_ip, null), null)
      )
      site_id         = coalesce(local.site_id_list_bulk[device.site], local.data_source_created_sites_list[device.site])
      reprovision     = try(device.state, null) == "REPROVISION" ? true : false
      clean_up_config = try(device.clean_up_config, local.defaults.catalyst_center.inventory.devices.clean_up_config, null)
    }
    if(
      lookup(local.device_name_to_id, device.name, null) != null ||
      lookup(local.device_name_to_id, try(device.fqdn_name, ""), null) != null ||
      lookup(local.device_ip_to_id, try(device.device_ip, ""), null) != null
    )
  ]

  depends_on = [catalystcenter_device_role.role, catalystcenter_assign_device_to_site.devices_to_site]
}

resource "catalystcenter_assign_device_to_site" "wireless_devices_to_site" {
  for_each = local.wireless_devices_map

  device_ids = [
    for device in each.value :
    try(local.device_name_to_id[device.name], local.device_name_to_id[device.fqdn_name], local.device_ip_to_id[device.device_ip])
    if(
      lookup(local.device_name_to_id, device.name, null) != null ||
      lookup(local.device_name_to_id, try(device.fqdn_name, ""), null) != null ||
      lookup(local.device_ip_to_id, try(device.device_ip, ""), null) != null
    )
  ]

  site_id = var.use_bulk_api ? coalesce(local.site_id_list_bulk[each.key], local.data_source_created_sites_list[each.key]) : local.site_id_list[each.key]
}

resource "catalystcenter_wireless_device_provision" "wireless_controller" {
  for_each = { for device in try(local.catalyst_center.inventory.devices, []) : device.name => device if(strcontains(device.state, "PROVISION")) && try(device.type, null) == "WirelessController" && !contains(try(device.fabric_roles, []), "EMBEDDED_WIRELESS_CONTROLLER_NODE") && contains(local.sites, try(device.site, "NONE")) }

  network_device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )
  reprovision = try(each.value.state, null) == "REPROVISION" ? true : false

  interfaces = try([for interface in each.value.interfaces : {
    interface_name       = try(interface.name, local.defaults.catalyst_center.inventory.devices.interfaces.name, null)
    vlan_id              = try(interface.vlan_id, local.defaults.catalyst_center.inventory.devices.interfaces.vlan_id, null)
    interface_ip_address = try(interface.ip_address, local.defaults.catalyst_center.inventory.devices.interfaces.ip_address, null)
    interface_netmask    = try(interface.netmask, local.defaults.catalyst_center.inventory.devices.interfaces.netmask, null)
    interface_gateway    = try(interface.gateway, local.defaults.catalyst_center.inventory.devices.interfaces.gateway, null)
    lag_or_port_number   = try(interface.lag_or_port_number, local.defaults.catalyst_center.inventory.devices.interfaces.lag_or_port_number, null)
  }], null)

  depends_on = [catalystcenter_building.building, catalystcenter_floor.floor, catalystcenter_area.area_0, catalystcenter_area.area_1, catalystcenter_area.area_2, catalystcenter_area.area_3, catalystcenter_area.area_4, catalystcenter_area.area_5, catalystcenter_area.area_6, catalystcenter_area.area_7, catalystcenter_area.area_8, catalystcenter_area.area_9, catalystcenter_area.area_10, time_sleep.wait_for_managed_ap_locations, catalystcenter_assign_managed_ap_locations.managed_ap_locations, catalystcenter_assign_anchor_managed_ap_locations.anchor_managed_ap_locations, catalystcenter_assign_device_to_site.wireless_devices_to_site, catalystcenter_wireless_ssid.ssid, catalystcenter_wireless_profile.wireless_profile, data.catalystcenter_sites.created_sites]
}

# Derived from the data model only, so counts based on them are known
# without other resources being planned (e.g. during `terraform import`).
locals {
  managed_ap_location_devices        = { for device in try(local.catalyst_center.inventory.devices, []) : device.name => device if(strcontains(device.state, "PROVISION")) && (contains(try(device.fabric_roles, []), "WIRELESS_CONTROLLER_NODE") || try(device.primary_managed_ap_locations, null) != null || try(device.secondary_managed_ap_locations, null) != null) && contains(local.sites, try(device.site, "NONE")) }
  anchor_managed_ap_location_devices = { for device in try(local.catalyst_center.inventory.devices, []) : device.name => device if(strcontains(device.state, "PROVISION")) && try(device.anchor_managed_ap_locations, null) != null && contains(local.sites, try(device.site, "NONE")) }
}

resource "catalystcenter_assign_managed_ap_locations" "managed_ap_locations" {
  for_each = local.managed_ap_location_devices

  primary_managed_ap_locations_site_ids   = [for site in try(each.value.primary_managed_ap_locations, []) : try(local.site_id_list[each.value.primary_managed_ap_locations], local.site_id_list[site], coalesce(local.site_id_list_bulk[site], local.data_source_created_sites_list[site]), null)]
  secondary_managed_ap_locations_site_ids = [for site in try(each.value.secondary_managed_ap_locations, []) : try(local.site_id_list[each.value.secondary_managed_ap_locations], local.site_id_list[site], coalesce(local.site_id_list_bulk[site], local.data_source_created_sites_list[site]), null)]
  device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )

  depends_on = [catalystcenter_assign_device_to_site.wireless_devices_to_site, catalystcenter_network_profile_for_sites_assignments.site_to_wireless_network_profile, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device]
}

resource "catalystcenter_assign_anchor_managed_ap_locations" "anchor_managed_ap_locations" {
  for_each = local.anchor_managed_ap_location_devices

  anchor_managed_ap_locations_site_ids = [for site in try(each.value.anchor_managed_ap_locations, []) : try(local.site_id_list[site], local.site_id_list_bulk[site], local.data_source_created_sites_list[site], null)]
  device_id = coalesce(
    try(lookup(local.device_name_to_id, each.value.name, null), null),
    try(lookup(local.device_name_to_id, each.value.fqdn_name, null), null),
    try(lookup(local.device_ip_to_id, each.value.device_ip, null), null)
  )

  depends_on = [catalystcenter_assign_device_to_site.wireless_devices_to_site, catalystcenter_network_profile_for_sites_assignments.site_to_wireless_network_profile, catalystcenter_provision_devices.provision_devices, catalystcenter_provision_device.provision_device]
}

# Waits only when managed AP locations are assigned.
resource "time_sleep" "wait_for_managed_ap_locations" {
  count = length(local.managed_ap_location_devices) + length(local.anchor_managed_ap_location_devices) > 0 ? 1 : 0

  depends_on = [catalystcenter_assign_managed_ap_locations.managed_ap_locations, catalystcenter_assign_anchor_managed_ap_locations.anchor_managed_ap_locations]

  create_duration = "10s"
}

resource "time_sleep" "provision_device_wait" {
  count = length(try(local.provisioned_devices, [])) > 0 && !var.manage_global_settings ? 1 : 0

  create_duration = "10s"

  depends_on = [catalystcenter_provision_device.provision_device, catalystcenter_provision_devices.provision_devices, catalystcenter_wireless_device_provision.wireless_controller]
}
