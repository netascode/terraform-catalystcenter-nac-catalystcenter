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
# The `EXTENDED_NODE` fabric device is never sent to the fabric devices API: it
# cannot be created there. It only carries the port assignments.
#
# `state` controls what the module does, not when the node is onboarded:
#   INIT         placeholder, skipped silently (like any other device)
#   PROVISION    provision the node and apply its port assignments
#   REPROVISION  as PROVISION, and re-provision the node on every apply
# Until the serial number is present in inventory the node is skipped with a
# warning, so the same data model can be applied before and after onboarding
# completes. See `check.extended_node_not_onboarded`.

locals {
  extended_node_names = toset(flatten([
    for fabric_site in try(local.catalyst_center.fabric.fabric_sites, []) : [
      for fd in try(fabric_site.fabric_devices, []) : fd.name
      if contains(try(fd.fabric_roles, []), "EXTENDED_NODE")
    ]
  ]))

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

  extended_nodes_not_onboarded = [
    for d in try(local.catalyst_center.inventory.devices, []) :
    "${d.name} (serial number: ${try(d.serial_number, "not set")})"
    if contains(local.extended_node_names, d.name)
    && strcontains(try(d.state, ""), "PROVISION")
    && !contains(keys(local.extended_node_aliases), d.name)
  ]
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
