locals {
  raw_catalyst_center   = try(local.model.catalyst_center, {})
  raw_fabric            = try(local.raw_catalyst_center.fabric, {})
  raw_fabric_sites      = try(local.raw_fabric.fabric_sites, [])
  raw_inventory_devices = try(local.raw_catalyst_center.inventory.devices, [])

  # Combine both supported locations for global network settings. Pool entries
  # with the same name are merged so either location can supply details.
  top_level_network_settings   = try(local.raw_catalyst_center.network_settings, {})
  site_global_network_settings = try(local.raw_catalyst_center.sites.global.network_settings, {})
  top_level_ip_pools_by_name = {
    for pool in try(local.top_level_network_settings.ip_pools, []) : pool.name => pool
  }
  site_global_ip_pools_by_name = {
    for pool in try(local.site_global_network_settings.ip_pools, []) : pool.name => pool
  }
  normalized_network_settings = merge(
    local.top_level_network_settings,
    local.site_global_network_settings,
    # A list under sites.global is a definition collection. A string/object is
    # the Global site's selected setting and must not replace the legacy
    # top-level definition collection used for name resolution. Definitions
    # may have differing attributes, so they cannot be passed through tolist().
    { network = try([for v in [local.site_global_network_settings.network] : v if can(v[0])][0], local.top_level_network_settings.network, []) },
    { aaa_servers = try([for v in [local.site_global_network_settings.aaa_servers] : v if can(v[0])][0], local.top_level_network_settings.aaa_servers, []) },
    { telemetry = try([for v in [local.site_global_network_settings.telemetry] : v if can(v[0])][0], local.top_level_network_settings.telemetry, []) },
    length(setunion(toset(keys(local.top_level_ip_pools_by_name)), toset(keys(local.site_global_ip_pools_by_name)))) > 0 ? {
      ip_pools = [
        for name in sort(tolist(setunion(toset(keys(local.top_level_ip_pools_by_name)), toset(keys(local.site_global_ip_pools_by_name))))) :
        merge(
          try(local.top_level_ip_pools_by_name[name], {}),
          try(local.site_global_ip_pools_by_name[name], {}),
        )
      ]
    } : {},
  )

  # Accept LAN automation as either typed entries or separate collections.
  normalized_lan_automation = {
    devices = concat(try(local.raw_catalyst_center.lan_automation.devices, []), [
      for item in try(tolist(local.raw_catalyst_center.lan_automation), []) : item
      if try(item.type, "devices") == "devices"
    ])
    links = concat(try(local.raw_catalyst_center.lan_automation.links, []), [
      for item in try(tolist(local.raw_catalyst_center.lan_automation), []) : item
      if try(item.type, "") == "links"
    ])
  }

  # Convert template-device associations into template provisioning entries.
  normalized_template_provisioning = {
    for kind, association_type in { dayn_templates = "DAYN", composite_templates = "COMPOSITE", onboarding_templates = "ONBOARDING" } : kind => [
      for association in try(local.raw_catalyst_center.template_device_association.templates, []) : {
        template_name     = association.name
        project_name      = association.project_name
        unmanaged         = try(association.unmanaged, false)
        deploy_order      = try(association.deploy_order, local.raw_catalyst_center.template_device_association.deploy_order, null)
        redeploy_template = try(association.state, "ON_CHANGE")
        variables_file    = try(association.variables.type, "") == "csv" ? association.variables.name : null
        # Kept null when unset so the template definition and defaults apply.
        skip_unreachable_targets = try(association.skip_unreachable_targets, null)
        devices = [
          for device in try(association.devices, []) : {
            name                = device.name
            redeploy_template   = try(device.state, association.state, "ON_CHANGE")
            deploy_order        = try(device.deploy_order, association.deploy_order, local.raw_catalyst_center.template_device_association.deploy_order, null)
            copying_config      = try(device.copying_config, local.defaults.catalyst_center.templates.copying_config, null)
            force_push_template = try(device.force_push_template, local.defaults.catalyst_center.templates.force_push_template, null)
            variables_file      = try(device.variables.type, "") == "csv" ? device.variables.name : null
            # Normalize before selecting a source: scalar/list values otherwise
            # make Terraform unable to unify the conditional's tuple types.
            variables = try(device.variables.type, "") == "local" ? [
              for variable in try(device.variables.values, []) : {
                name          = variable.name
                value         = try(tolist(variable.value), [variable.value])
                template_name = try(variable.template_name, "")
              }
              ] : (try(device.variables.type, "") == "" && try(association.variables.type, "") == "local" ? [
                for variable in try(association.variables.values, []) : {
                  name          = variable.name
                  value         = try(tolist(variable.value), [variable.value])
                  template_name = try(variable.template_name, "")
                }
            ] : [])
          }
        ]
      } if try(association.type, "DAYN") == association_type
    ]
  }

  # Index every supported device-name form before joining fabric and inventory data.
  inventory_device_names = [
    for device in local.raw_inventory_devices : distinct([
      for name in [
        try(device.name, null),
        try(device.device_name, null),
        try(device.fqdn_name, null),
        try(device.hostname, null),
      ] : name if name != null
    ])
  ]

  # Full names must be unique across the inventory.
  inventory_device_full_aliases = {
    for entry in flatten([
      for index, names in local.inventory_device_names : [
        for name in names : { alias = name, index = index }
      ]
    ]) : entry.alias => entry.index
  }

  # Short names (text before the first dot) may be shared by several devices.
  inventory_device_short_aliases = {
    for entry in flatten([
      for index, names in local.inventory_device_names : [
        for name in names : { alias = split(".", name)[0], index = index }
        if strcontains(name, ".")
      ]
    ]) : entry.alias => entry.index...
  }

  # Keep only unambiguous short names; full names take precedence.
  inventory_devices_by_alias = merge(
    {
      for alias, indexes in local.inventory_device_short_aliases : alias => local.raw_inventory_devices[indexes[0]]
      if length(distinct(indexes)) == 1 && !contains(keys(local.inventory_device_full_aliases), alias)
    },
    {
      for alias, index in local.inventory_device_full_aliases : alias => local.raw_inventory_devices[index]
    },
  )

  # Fabric devices referenced by an ambiguous short name (validated in merge.tf).
  ambiguous_fabric_device_references = [
    for device in try(local.raw_fabric.fabric_devices, []) : {
      name = try(device.name, device.device_name, "")
      matches = [
        for index in distinct(local.inventory_device_short_aliases[try(device.name, device.device_name, "")]) : local.inventory_device_names[index][0]
      ]
    }
    if !contains(keys(local.inventory_devices_by_alias), try(device.name, device.device_name, "")) &&
    length(distinct(try(local.inventory_device_short_aliases[try(device.name, device.device_name, "")], []))) > 1
  ]

  # Normalize top-level fabric devices. Devices without an explicit fabric site
  # inherit the most-specific matching prefix from their inventory site.
  master_fabric_devices = [
    for device in try(local.raw_fabric.fabric_devices, []) : merge(device, {
      name = coalesce(try(device.name, null), try(device.device_name, null))
      state = try(
        device.state,
        local.inventory_devices_by_alias[coalesce(try(device.name, null), try(device.device_name, null))].state,
        null,
      )
      device_ip = try(
        device.device_ip,
        local.inventory_devices_by_alias[coalesce(try(device.name, null), try(device.device_name, null))].device_ip,
        null,
      )
      fqdn_name = try(
        device.fqdn_name,
        local.inventory_devices_by_alias[coalesce(try(device.name, null), try(device.device_name, null))].fqdn_name,
        null,
      )
      fabric_site = try(coalesce(
        try(device.fabric_site, null),
        try(split("|", reverse(sort([
          for fabric_site in local.raw_fabric_sites : format("%03d|%s", length(split("/", fabric_site.name)), fabric_site.name)
          if try(local.inventory_devices_by_alias[coalesce(try(device.name, null), try(device.device_name, null))].site, "") == fabric_site.name || startswith(try(local.inventory_devices_by_alias[coalesce(try(device.name, null), try(device.device_name, null))].site, ""), "${fabric_site.name}/")
        ]))[0])[1], null),
      ), null)
      l3_handoffs = [
        for handoff in try(device.l3_handoffs, []) : merge(handoff, {
          ip_transit_name = try(handoff.ip_transit_name, handoff.name)
        })
      ]
      port_assignments = {
        interfaces = [
          for assignment in try(device.port_assignments.interfaces, device.port_assignments, []) : merge(assignment, {
            authenticate_template_name = try(assignment.authenticate_template_name, assignment.authentication_template, null)
          })
        ]
        port_channels = try(device.port_assignments.port_channels, null)
      }
    })
  ]

  normalized_fabric_sites = [
    for fabric_site in local.raw_fabric_sites : merge(fabric_site, {
      anycast_gateways = [
        for gateway in try(fabric_site.anycast_gateways, []) : merge(gateway, {
          ip_pool_name = try(gateway.ip_pool_name, gateway.name)
        })
      ]
      fabric_devices = concat(
        try(fabric_site.fabric_devices, []),
        [
          for device in local.master_fabric_devices : merge(device, {
            # Resolve an anycast handoff's L3 VN name to its site-local IP pool.
            l2_handoffs = merge(try(device.l2_handoffs, {}), {
              l2_with_anycast_gateway = [
                for handoff in try(device.l2_handoffs.l2_with_anycast_gateway, []) : merge(handoff, {
                  l3_virtual_network = try(handoff.l3_virtual_network, handoff.name)
                  ip_pool_name = try(
                    handoff.ip_pool_name,
                    one([
                      for gateway in try(fabric_site.anycast_gateways, []) : try(gateway.ip_pool_name, gateway.name)
                      if try(gateway.l3_virtual_network, null) == try(handoff.l3_virtual_network, handoff.name)
                    ]),
                    null,
                  )
                })
              ]
              l2_without_anycast_gateway = merge(try(device.l2_handoffs.l2_without_anycast_gateway, {}), {
                vlans = [
                  for vlan in try(device.l2_handoffs.l2_without_anycast_gateway.vlans, []) : merge(vlan, {
                    vlan_name = try(vlan.vlan_name, vlan.name)
                  })
                ]
              })
            })
          })
          if try(device.fabric_site, null) == fabric_site.name ||
          (length(local.raw_fabric_sites) == 1 && try(device.fabric_site, null) == null)
        ]
      )
    })
  ]

  # Name-keyed map of every normalized fabric device. Feeds the fabric_roles fold.
  fabric_devices_by_name = {
    for entry in flatten([
      for fabric_site in local.normalized_fabric_sites : [
        for fabric_device in try(fabric_site.fabric_devices, []) : merge(fabric_device, {
          name = try(fabric_device.name, fabric_device.device_name)
        })
      ]
    ]) : entry.name => entry
  }

  catalyst_center = merge(
    local.raw_catalyst_center,
    { fabric = merge(local.raw_fabric, { fabric_sites = local.normalized_fabric_sites }) },
    # design.network_profiles -> top-level network_profiles
    { network_profiles = try(local.model.catalyst_center.design.network_profiles, {}) },
    # sites.global.network_settings -> top-level network_settings
    { network_settings = local.normalized_network_settings },
    # Public template definitions; retain the earlier spelling for direct callers.
    { templates = try(local.model.catalyst_center.cli_templates, local.model.catalyst_center.templates, {}) },
    # cli_templates.feature_templates + top-level feature_templates -> top-level feature_templates
    {
      feature_templates = {
        wireless = {
          cleanair = concat(
            try(local.model.catalyst_center.feature_templates.wireless.cleanair, []),
            try(local.model.catalyst_center.cli_templates.feature_templates.wireless.cleanair, []),
          )
          rrm_fra = concat(
            try(local.model.catalyst_center.feature_templates.wireless.rrm_fra, []),
            try(local.model.catalyst_center.cli_templates.feature_templates.wireless.rrm_fra, []),
          )
        }
      }
    },
    # fabric.authentication_templates -> top-level authentication_templates
    { authentication_templates = try(local.model.catalyst_center.fabric.authentication_templates, []) },
    # typed LAN automation entries -> devices/links collections
    { lan_automation = local.normalized_lan_automation },
    # template-device associations -> template provisioning
    {
      template_provisioning = merge(
        try(local.raw_catalyst_center.template_provisioning, {}),
        {
          for kind in ["dayn_templates", "composite_templates", "onboarding_templates"] : kind => concat(
            try(local.raw_catalyst_center.template_provisioning[kind], []),
            local.normalized_template_provisioning[kind],
          )
        },
      )
    },
    {
      inventory = merge(
        try(local.raw_catalyst_center.inventory, {}),
        {
          devices = [
            for device in try(local.raw_catalyst_center.inventory.devices, []) :
            merge(
              device,
              { name = coalesce(try(device.name, null), try(device.device_name, null)) },
              { for k, v in try(local.fabric_devices_by_name[coalesce(try(device.name, null), try(device.device_name, null))], {}) :
                k => v if k == "fabric_roles"
              },
            )
          ]
        }
      )
    },
  )
}
