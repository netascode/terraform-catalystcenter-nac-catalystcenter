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
# alias wins over a real hostname (a device that happens to carry the same name
# must not take the node's place), and is limited to extended nodes so that no
# other device changes how it resolves.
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
# The node must already be onboarded: a PROVISION node whose serial number is not
# in inventory fails with a clear error (keep it in INIT until it is onboarded).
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

  # Serial number -> inventory ID, one entry per serial. A stack is reported as a
  # comma-separated list ("FOC1, FOC2"), so each member serial resolves to the
  # stack's inventory ID.
  extended_node_serial_to_id = merge([
    for device in coalesce(data.catalystcenter_network_devices.all_devices.devices, []) : {
      for serial in split(",", try(device.serial_number, "") == null ? "" : try(device.serial_number, "")) :
      trimspace(serial) => device.id if trimspace(serial) != ""
    }
  ]...)

  # Data-model name (and FQDN, when set) -> inventory ID, by serial number. The
  # explicit null tests matter: a serial number missing from inventory must drop
  # the entry, not produce a null value that `coalesce` would trip over.
  extended_node_aliases = merge([
    for d in try(local.catalyst_center.inventory.devices, []) : merge(
      { (d.name) = local.extended_node_serial_to_id[trimspace(d.serial_number)] },
      try(d.fqdn_name, null) != null ? { (d.fqdn_name) = local.extended_node_serial_to_id[trimspace(d.serial_number)] } : {}
    )
    if contains(local.extended_node_names, d.name)
    && try(d.serial_number, null) != null
    && lookup(local.extended_node_serial_to_id, trimspace(d.serial_number), null) != null
  ]...)

  # Extended nodes set to ASSIGN. Not allowed: moving a provisioned node to ASSIGN
  # would drop it from the resource keys and plan its removal from the fabric.
  extended_nodes_assign = [
    for d in try(local.catalyst_center.inventory.devices, []) : d.name
    if contains(local.extended_node_names, d.name) && try(d.state, "") == "ASSIGN"
  ]

  # Inventory devices of an extended node that are asked to be provisioned.
  extended_nodes_to_manage = {
    for d in try(local.catalyst_center.inventory.devices, []) : d.name => d
    if contains(local.extended_node_names, d.name)
    && strcontains(try(d.state, ""), "PROVISION")
    && contains(local.sites, local.extended_node_site_names[d.name])
  }

  # Fabric zone of each extended node, like its port assignments (cc_fabric.tf):
  # a node placed under a fabric zone belongs to the zone's fabric, otherwise to
  # the fabric site's.
  extended_node_zone_names = {
    for fd in local.fabric_devices_flat : fd.name => fd.fabric_zone_name
    if contains(local.extended_node_names, fd.name)
  }
}

# Adopts the fabric membership that Catalyst Center created when it onboarded the
# node. Never writes to Catalyst Center; destroying it removes the node from the
# fabric. Created together with the first provisioning (it depends on it), and
# destroyed before the provisioning is.
#
# The keys come from the data model only (extended node name and a PROVISION
# state), never from a live read: a short API gap or an unresolved serial number
# must not drop a key, because that would plan the removal of the node from the
# fabric. A node that is not onboarded yet fails the precondition instead.
resource "catalystcenter_fabric_extended_node" "extended_node" {
  for_each = local.extended_nodes_to_manage

  network_device_id = lookup(local.extended_node_aliases, each.key, null)
  fabric_id = try(
    catalystcenter_fabric_zone.fabric_zone[local.extended_node_zone_names[each.key]].id,
    catalystcenter_fabric_site.fabric_site[local.extended_node_site_names[each.key]].id,
    null
  )

  lifecycle {
    precondition {
      condition     = lookup(local.extended_node_aliases, each.key, null) != null
      error_message = "The extended node ${each.key} (serial number: ${try(each.value.serial_number, "not set")}) is not in Catalyst Center inventory. Catalyst Center onboards an extended node itself once a factory-default switch is cabled to a fabric edge in a site with an EXTENDED_NODE pool in INFRA_VN. Wait for the extended node workflow in Activities to complete, then apply again, or set the state to INIT until then."
    }
  }

  depends_on = [catalystcenter_provision_device.provision_device, catalystcenter_provision_devices.provision_devices]
}

locals {
  # Precondition conditions below, by index; count reads the same list.
  extended_node_assign_checks = [
    length(local.extended_nodes_assign) == 0,
  ]
}

# Fails the plan before any destroy is planned. Catalyst Center onboards an
# extended node into the fabric itself, so there is nothing to assign, and the
# ASSIGN state would otherwise unprovision a provisioned node.
# Created only when a precondition fails.
resource "terraform_data" "extended_node_assign_validation" {
  count = alltrue(local.extended_node_assign_checks) ? 0 : 1

  lifecycle {
    precondition {
      condition     = local.extended_node_assign_checks[0]
      error_message = "The state ASSIGN is not allowed for the extended nodes: ${join(", ", local.extended_nodes_assign)}. Catalyst Center onboards an extended node into the fabric itself. Use INIT, PROVISION or REPROVISION. Moving a provisioned node to ASSIGN would remove it from the fabric and delete it from inventory."
    }
  }
}
