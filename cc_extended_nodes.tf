# Extended nodes (EN) — resolved by serial number.
#
# An extended node cannot be added to a fabric through the API. Catalyst Center
# onboards it on its own once a factory-default switch reports through PnP behind
# a fabric edge whose site has an `EXTENDED_NODE` pool in INFRA_VN; the module
# only prepares those preconditions (`fabric_sites[].anycast_gateways` with
# `pool_type: EXTENDED_NODE`, and optionally `port_assignments.port_channels` on
# the edge). The onboarded switch appears in inventory as `SN-<serial>.<domain>`.
#
# That hostname, and the management IP the switch takes from the EN pool, are
# not under the operator's control, so an extended node is identified by serial
# number — the same reason access points are (see cc_access_points.tf). It is
# modelled like any other switch:
#
#   inventory:
#     devices:
#       - name: EN-KRK-01                    # data-model reference name
#         serial_number: FCW2716Y9T8
#         site: Global/Poland/Krakow/Bld A
#         state: PROVISION                   # INIT | PROVISION | REPROVISION
#         device_role: ACCESS
#   fabric:
#     fabric_sites:
#       - name: Global/Poland/Krakow
#         fabric_devices:
#           - name: EN-KRK-01
#             fabric_roles: [EXTENDED_NODE]  # port assignments only
#             port_assignments:
#               interfaces:
#                 - interfaces_range: GigabitEthernet1/5-1/6
#                   connected_device_type: USER_DEVICE
#                   data_vlan_name: DATA
#
# Rather than teach every resource a serial-number lookup, the data-model name of
# an extended node is aliased to the inventory ID resolved from its serial number
# and added to `device_name_to_id` (cc_fabric.tf). Device role, provisioning and
# port assignments then find the node through their existing name lookup. The
# alias never overrides a real hostname, and is limited to extended nodes so that
# no other device changes how it resolves.
#
# The `EXTENDED_NODE` (or `POLICY_EXTENDED_NODE`) fabric device is never sent to
# the fabric devices API: it cannot be created there. Catalyst Center adds the
# node to the fabric itself when it onboards it. The fabric device entry carries
# the port assignments, and an adopt-only `catalystcenter_fabric_extended_node`
# resource takes over the existing fabric membership so that it can be removed
# again.
#
# `state` controls what the module does, not when the node is onboarded:
#   INIT         nothing: placeholder, skipped silently (like any other device)
#   PROVISION    first time: provision the node, then adopt its fabric
#                membership and apply its port assignments. Afterwards a plain
#                PROVISION changes nothing.
#   REPROVISION  as PROVISION, and re-provision the node on every apply (set the
#                state back to PROVISION once it has been re-provisioned)
# Until the serial number is in inventory, and the node is in the fabric, the
# node is skipped with a warning, so the same data model can be applied before
# and after onboarding completes. See `check.extended_node_not_onboarded` and
# `check.extended_node_not_in_fabric`.
#
# Removing the node from the data model, or setting it back to `INIT`, destroys
# in dependency order: the port assignments, then the fabric membership (the
# node is removed from the fabric), then the provisioning (the node is deleted
# from inventory). Removing a node from the fabric cannot be undone through the
# API: the switch has to be reset and onboarded again.

locals {
  # Fabric device roles Catalyst Center reports for an extended node and a policy
  # extended node.
  extended_node_roles = ["EXTENDED_NODE", "POLICY_EXTENDED_NODE"]

  extended_node_sites = {
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : fabric_site.name => fabric_site
    if anytrue([
      for fd in try(fabric_site.fabric_devices, []) :
      anytrue([for role in try(fd.fabric_roles, []) : contains(local.extended_node_roles, role)])
    ])
  }

  extended_node_names = toset(flatten([
    for fabric_site in values(local.extended_node_sites) : [
      for fd in try(fabric_site.fabric_devices, []) : fd.name
      if anytrue([for role in try(fd.fabric_roles, []) : contains(local.extended_node_roles, role)])
    ]
  ]))

  # Data-model name -> fabric site name, for the extended nodes.
  extended_node_site_names = merge([
    for site_name, fabric_site in local.extended_node_sites : {
      for fd in try(fabric_site.fabric_devices, []) : fd.name => site_name
      if anytrue([for role in try(fd.fabric_roles, []) : contains(local.extended_node_roles, role)])
    }
  ]...)

  # Data-model name (and FQDN, when set) -> inventory ID, by serial number. The
  # explicit null tests matter: a serial number missing from inventory must drop
  # the entry, not produce a null value that `coalesce` would trip over.
  extended_node_aliases = merge([
    for d in try(local.catalyst_center.inventory.devices, []) : merge(
      { (d.name) = local.device_serial_to_id[trimspace(d.serial_number)] },
      try(d.fqdn_name, null) != null ? { (d.fqdn_name) = local.device_serial_to_id[trimspace(d.serial_number)] } : {}
    )
    if contains(local.extended_node_names, d.name)
    && try(d.serial_number, null) != null
    && lookup(local.device_serial_to_id, trimspace(d.serial_number), null) != null
  ]...)

  # Fabric of each fabric site that has extended nodes. Taken from the fabric
  # sites data source, which is read at plan time, so that the membership below
  # is known when the resource keys are evaluated.
  extended_node_fabric_ids = {
    for site_name in keys(local.extended_node_sites) : site_name => local.data_source_fabric_site_id_list[local.data_source_site_list[site_name]]
    if try(local.data_source_fabric_site_id_list[local.data_source_site_list[site_name]], null) != null
  }

  # Network device IDs that are extended nodes of their fabric, per site.
  extended_node_fabric_members = {
    for site_name, devices in data.catalystcenter_fabric_devices.extended_node_sites : site_name => [
      for device in devices.fabric_devices : device.network_device_id
      if anytrue([for role in device.device_roles : contains(local.extended_node_roles, role)])
    ]
  }

  # Inventory devices of an extended node that are asked to be provisioned.
  extended_nodes_to_manage = {
    for d in try(local.catalyst_center.inventory.devices, []) : d.name => d
    if contains(local.extended_node_names, d.name)
    && strcontains(try(d.state, ""), "PROVISION")
  }

  # ... that Catalyst Center has onboarded into inventory.
  extended_nodes_in_inventory = {
    for name, d in local.extended_nodes_to_manage : name => d
    if contains(keys(local.extended_node_aliases), name)
  }

  # ... and that are already extended nodes of their fabric. Only these can be
  # adopted, and only these get port assignments.
  extended_nodes_in_fabric = {
    for name, d in local.extended_nodes_in_inventory : name => d
    if contains(try(local.extended_node_fabric_members[local.extended_node_site_names[name]], []), local.extended_node_aliases[name])
  }

  extended_nodes_not_onboarded = [
    for name, d in local.extended_nodes_to_manage :
    "${name} (serial number: ${try(d.serial_number, "not set")})"
    if !contains(keys(local.extended_nodes_in_inventory), name)
  ]

  extended_nodes_not_in_fabric = [
    for name, d in local.extended_nodes_in_inventory :
    "${name} (serial number: ${try(d.serial_number, "not set")}, fabric site: ${local.extended_node_site_names[name]})"
    if !contains(keys(local.extended_nodes_in_fabric), name)
  ]
}

# The members of each fabric that has extended nodes, to tell whether Catalyst
# Center has already added a node to the fabric.
data "catalystcenter_fabric_devices" "extended_node_sites" {
  for_each = local.extended_node_fabric_ids

  fabric_id = each.value
}

# Adopts the fabric membership that Catalyst Center created when it onboarded the
# node. Never writes to Catalyst Center; destroying it removes the node from the
# fabric. Created together with the first provisioning (it depends on it), and
# destroyed before the provisioning is.
resource "catalystcenter_fabric_extended_node" "extended_node" {
  for_each = local.extended_nodes_in_fabric

  network_device_id = local.extended_node_aliases[each.key]
  fabric_id         = local.extended_node_fabric_ids[local.extended_node_site_names[each.key]]

  depends_on = [catalystcenter_provision_device.provision_device]
}

# A warning rather than an error: an extended node is onboarded by Catalyst
# Center after the module has prepared the site, so on a first apply the serial
# number is legitimately absent from inventory.
check "extended_node_not_onboarded" {
  assert {
    condition     = length(local.extended_nodes_not_onboarded) == 0
    error_message = "The following extended nodes are not in Catalyst Center inventory yet, so their provisioning and port assignments were skipped:\n\n${join("\n", [for n in local.extended_nodes_not_onboarded : "  • ${n}"])}\n\nCatalyst Center onboards an extended node itself once a factory-default switch is cabled to a fabric edge in a site with an EXTENDED_NODE pool in INFRA_VN. Wait for the 'Extended node workflow' activity to complete, then apply again."
  }
}

check "extended_node_not_in_fabric" {
  assert {
    condition     = length(local.extended_nodes_not_in_fabric) == 0
    error_message = "The following extended nodes are in inventory but are not extended nodes of their fabric yet, so their fabric membership and port assignments were skipped:\n\n${join("\n", [for n in local.extended_nodes_not_in_fabric : "  • ${n}"])}\n\nCatalyst Center adds the node to the fabric as the last step of the extended node onboarding workflow. Wait for it to complete (or check Activities for a failure), then apply again."
  }
}
