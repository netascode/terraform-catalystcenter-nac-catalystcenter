## 1.1.0 (unreleased)

**Bug Fixes:**
- Fix the template-level `redeploy_template`, `copying_config` and `force_push_template` of `cli_templates.projects` being ignored when a template is deployed through `template_device_association`; each deployment target now takes its redeploy policy from the device entry `state`, then the association `state`, then the template `redeploy_template`, then the defaults (`NEVER`), and `copying_config` / `force_push_template` from the device entry, then the template, then the defaults
- Fail the plan when the targets of one template deployment resolve to different `copying_config` or `force_push_template` values, where a device without a value takes the template value and then the defaults; both apply to the whole deployment, and previously the first device's value was silently used for all devices. Only the devices deployed by the state count

**Breaking Changes:**
- A `template_device_association` target without `state` (on the device entry or the association) now falls back to the template `redeploy_template` and then to the default `NEVER`, instead of always `ON_CHANGE`. Template content changes are therefore no longer pushed to such targets unless configured: set `state: ON_CHANGE` on the association, `redeploy_template: ON_CHANGE` on the template, or `templates.redeploy_template: ON_CHANGE` in the defaults to keep the previous behavior

## 1.0.1

**Bug Fixes:**
- Add a WLC provisioning dependency to AP provisioning to prevent `NCWL10802` when a managed AP location is newly added and the WLC is reprovisioned in the same apply

## 1.0.0

**New Features:**
- Add `variables` input to render YAML files with Terraform template syntax
- Add `skip_unreachable_targets` to `cli_templates.projects` templates and `template_device_association.templates` to deploy to the reachable devices when a device is unreachable
- Add `map_archive_path` to `sites.areas` to import a map archive (floor images, walls and planned APs) for the area
- Add `deploy_order` support for composite templates in `template_device_association`
- Add support for extended nodes and policy extended nodes
- Add `planned_access_point` to `inventory.devices` to assign access points to planned APs

**Bug Fixes:**
- Fix `interfaces_range` for two-part interface names such as `GigabitEthernet1/5-1/6`
- Fix top-level `fabric_devices[].port_assignments.interfaces` failing the plan without `authenticate_template_name`
- Fix wireless controller provisioning not configuring interfaces and VLANs on the controller; set them with `inventory.devices[].interfaces`
- Fix "Duplicate object key" error when inventory devices share a short name (text before the first dot), such as default AP names

## 0.6.0

**Breaking Changes:**
- Refactor the data model around a nested site hierarchy. YAML written for 0.5.x no longer validates or plans and must be migrated:
  - Sites nest as `sites.areas[].areas[]`, `areas[].buildings[]` and `buildings[].floors[]`. `parent_name` is no longer accepted and full site paths are derived. Building `country` is required
  - Global IP pools, device credentials, AAA, network and telemetry settings move under `sites.global.network_settings`; top-level `network_settings` is removed. AAA, network and telemetry settings are inline lists with at most one definition per site instead of named references
  - IP pools use flat `ip_address_space` and `ip_pool_cidr`. Reservations are full entries with `global_pool` under each site's `network_settings.ip_pools_reservations`
  - `templates` moves to `cli_templates`; template deployments move to `template_device_association`. `network_profiles` moves to `design.network_profiles`
  - Fabric devices (roles, handoffs, port assignments) move under `fabric.fabric_sites[].fabric_devices`. `inventory.devices` only describes devices and requires `name` (was `device_name`). Fabric site L3 virtual network memberships are plain names, and anycast gateways are keyed by `ip_pool_name`
  - LAN automation sessions move under `lan_automation.devices`
  - Wireless SSID attributes are renamed to match the provider (for example `enable_broadcast_ssid` to `broadcast_ssid`, `session_time_out` to `session_timeout`, `fast_transition: Adaptive` to `ADAPTIVE`)
- `defaults.catalyst_center.wireless.enterprise_ssids` is no longer read. Move any overrides, including `client_exclusion_timeout`, to `defaults.catalyst_center.wireless.ssids`
- Check the plan before applying to a state created with 0.5.x: the module defines no `moved` blocks for the refactor

**New Features:**
- Add `template_device_association` for Day-N, composite and onboarding template deployments, with per-template and per-device `state`, variables and device lists
- Add `deploy_order` (`BEFORE_FABRIC` or `AFTER_FABRIC`) on `template_device_association`, its templates and its devices, to deploy a template before or after fabric provisioning. Omit it to keep the existing deployment order
- Add `template_device_association.templates[].unmanaged` to deploy an existing controller template without managing its definition. A plan-time check rejects a template that is both `unmanaged` and defined under `cli_templates.projects`
- Add the `templates_var_directories` module variable to load CSV template variable files, referenced with `variables.type: csv`
- Add `wireless.access_point_configurations[].access_points` to apply a named access point configuration (`admin_status`, `led_status`, `led_brightness_level`, `failover_priority`) to the listed access points by ethernet MAC address
- Support areas nested up to 11 levels below `Global`
- Allow device tags under both `cli_templates.tags` and `inventory.tags`; when a name appears in both, the `inventory.tags` definition is used

**Bug Fixes:**
- Fix `yaml_directories` entries given as relative paths outside the root module not being read

## 0.5.2

**New Features:**
- Add StackWise Virtual (SVL) day-0 onboarding via `inventory.devices[].svl` on `state: PNP` devices, including member, SVL link and optional DAD link configuration. Requires provider `~> 0.6.6` and Catalyst Center 3.2.3 or later

**Bug Fixes:**
- Fix a fabric device whose only role is `CONTROL_PLANE_NODE` being silently skipped when `use_bulk_api` is `false`; it is now added to its fabric site via the new `catalystcenter_fabric_device.control_plane_device` resource
- Fix `Global` in `network_profiles.switching[].sites` and `network_profiles.wireless[].sites` being silently ignored, or failing the plan with `Invalid index` for switching profiles when an area has no `parent_name`; the profile is now assigned to the Global site by the state that manages global settings
- Fix areas nested five or more levels below `Global` (`area_4`..`area_9`) missing from the non-bulk site ID lookup: a switching network profile assigned to such an area failed the plan with `Invalid index`, and site-level network settings on such an area (credentials, NTP, DHCP, DNS, timezone, banner, telemetry, AAA) failed the first plan with a missing `site_id`
- Fix `managed_sites` matching sibling sites that share a name prefix (e.g. `Global/Area/Site_A` also matched `Global/Area/Site_AB`); an entry now matches only that site and its descendants for site scoping and device provisioning grouping
- Fix `Unsupported attribute` plan error for a device with `tags` but without `fqdn_name` (in `ASSIGN` or a provisioning state); the device is now added to its tags by `name` or `device_ip`
- Fix `Inconsistent conditional result types` plan error when two or more fabric sites with `wireless_ssids` are not defined with the same set of attributes; their VLAN-to-SSID mappings are now planned

**Breaking Changes:**
- `managed_sites` now matches on full path segments. A state whose `managed_sites` entry is a name prefix of a sibling site previously also managed that sibling; after upgrading, its plan destroys the sibling's sites, site settings and device provisioning. Check the plan for destroys before applying, and remove those resources from the old state with `terraform state rm` (then `terraform import` them into the correct state if no other state manages them)
- A switching or wireless network profile with `Global` in `sites` was previously not assigned to the Global site. After upgrading, the plan of the state that manages global settings adds Global to the profile's `catalystcenter_network_profile_for_sites_assignments` (an in-place update, or a new resource in a multistate global state). Catalyst Center applies a profile assigned to Global to every site that has no profile of the same type of its own: a switching profile's templates are used when devices at those sites are provisioned, and a wireless profile's SSIDs are delivered there. Sites with their own profile keep it. Check the plan before applying, and remove `Global` from `sites` where the profile must not apply site-wide

## 0.5.1

**New Features:**
- Add write-only Day-N template parameters with `_version_secure` rotation companions for regular and composite templates, omitting secret values from the model output
- Add `wireless_flooding_enabled` to `fabric.fabric_sites.l2_virtual_networks` and `fabric.fabric_sites.anycast_gateways`, covering fabric sites, fabric zones, anchored virtual networks and the bulk (`use_bulk_api`) path. Not applicable to the `FABRIC_AP` and `EXTENDED_NODE` pool types. Requires provider `~> 0.6.2` and Catalyst Center 3.1 or later
- Add `network_settings.device_credentials.preserve_unmanaged_global` data model attribute (default `true`). When managing `Global` device credentials, credential slots configured outside Terraform (e.g. via the GUI) are preserved instead of unsetting the slots not present in the data model, while slots removed from the data model are still unset. This also applies on destroy: removing `Global` credentials from the data model unsets only the Terraform-managed slots and preserves the ones configured outside Terraform. Set it to `false` to instead unset every `Global` slot not present in the data model. Only affects `Global`; child sites always inherit unspecified slots from their parent. Requires provider `~> 0.6.2`
- Add `templates.projects.dayn_templates.deployment_timeout` data model attribute (default `300`, settable per template or once under `defaults.catalyst_center.templates.deployment_timeout`) to set how long, in seconds, Terraform waits for a Day-N template deployment to reach `SUCCESS` or `FAILURE` before reporting a timeout warning. Raise it for deployments to many devices or over slow WAN links. Changing it alone does not redeploy the template. Requires provider `~> 0.6.4`
- Identify the module to Catalyst Center telemetry through a `provider_meta` block declaring the module name and release version (`NAC/<version>`), which the provider appends to the HTTP User-Agent of every API request, so module-driven traffic can be distinguished from bare provider usage. Requires provider `~> 0.6.4`
- Add `inventory.devices[].wireless_management` (`ip_address`, `subnet_mask`, `gateway`, `vlan_id`, `interface_name`) carrying the wireless management interface settings Catalyst Center needs to claim a Catalyst 9800 through Plug and Play. All but `vlan_id` are mandatory on a controller with `state: PNP`, enforced at plan time: otherwise the claim is rejected with `NCOB01330`, or, when `interface_name` is missing, accepted before the Day-0 workflow fails asynchronously with `NCOB02093`. `vlan_id` is optional and leaves management untagged when omitted

**Bug Fixes:**
- Fix a device tag defined under `inventory.tags` (or `templates.tags`) without `system_tag` showing a perpetual `update in-place` on every plan; `system_tag` now defaults to `false` (settable per tag or once under `defaults.catalyst_center.inventory.tags.system_tag`), matching what Catalyst Center returns for user-defined tags
- Fix anchor-role changes on L3 virtual networks that Catalyst Center rejects mid-apply or that delete the virtual network: a plan-time validation now blocks moving, adding or removing an anchor, and dropping the anchor site from the multistate stage that owns it, while the virtual network is in use (in single-state deployments, while it has anycast gateways).
- Fix claiming a wireless controller through Plug and Play (`state: PNP`). A Catalyst 9800 registers as device type `Catalyst WLC` and is rejected with `NCOB01296` unless claimed as `CatalystWLC`, which the module never sent: it passed `inventory.devices[].type` straight through, failing the plan with `Invalid Attribute Value Match` on `type: WirelessController` or claiming as `Default`. `catalystcenter_pnp_device_claim_site` now sends `CatalystWLC`, recognizing a controller by `type: WirelessController` or the `WIRELESS_CONTROLLER_NODE` fabric role (an embedded controller is a Catalyst 9000 switch and still claims as `Default`), and `catalystcenter_pnp_config_preview` skips controllers, since `site-config-preview` has no `CatalystWLC` type
- Fix pre-auth ACL rules (`wireless.security_settings.pre_auth_acls[].rules`) omitting `source_ports` or `destination_ports` failing to deploy because defaults populated `0-65535`, which Catalyst Center rejects with `NCND13014` / `NCND13016` (port must be in `1-65535`); ports now default to `1-65535` and are only sent for `TCP` / `UDP` rules, while for other protocols ports are omitted, because Catalyst Center normalizes them to `0-65535` and would otherwise cause a permanent difference on every plan. Requires provider `~> 0.6.5`

## 0.5.0

**New Features:**
- Add write-only support for secrets; declaring a `<secret>_version` key in the data model routes that secret through the provider's `<secret>_wo` / `<secret>_wo_version` pair instead of the state-storing attribute, so the plaintext value is never persisted to Terraform state. A secret without a version keeps the existing behavior. Requires Terraform `>= 1.15.0` and provider `~> 0.6.1`
- Add `binding` (bound-to-source) support to CLI template variables via a new `templates.projects[].templates[].variables[].binding` attribute, propagated to the `template_params` of the `catalystcenter_template` resource and its regular/composite template versions
- Configure access points from named configurations under `wireless.access_point_configurations`, referenced by `inventory.devices[].access_point.configuration`. Covers admin status, AP mode, failover priority, LED, location, the controller trio and per-radio settings, with human-readable values (`ap_mode: LOCAL`, `channel_width: 80`) translated to the API's integer encodings. Settings resolve the named configuration, then `defaults.catalyst_center.wireless.access_point_configurations`; one API call per configuration
- Reconcile access point hostnames to `inventory.devices[].name` via `inventory.devices[].access_point.manage_hostname` (default `false`, settable per device or once under `defaults`). Requires `serial_number`, since a rename changes the hostname the access point would otherwise be found by. Access points renaming without a configuration are grouped under a reserved `(hostname only)` key
- Validate access point configurations at plan time, over every access point declaring the block rather than only provisioned ones: a `precondition` fails the plan where Catalyst Center would reject the request (undefined configuration reference, `manage_hostname` without `serial_number`, conflicting location settings, NCWL10977, NCWL10959, NCWL10970); a `check` warns where a value is silently ignored, an access point has no ethernet MAC or an ambiguous identifier, or its block awaits a `PROVISION` state
- Resolve access points by `inventory.devices[].serial_number` for site assignment and provisioning, taking precedence over `name` / `fqdn_name` / `device_ip`, so an AP rollout can be described from the bill of materials before the access points are claimed. Name / FQDN / IP resolution is retained as a fallback, so the change is backwards compatible. Unresolvable access points are now reported by a dedicated `access_point_discovery_validation` check naming the serial number instead of failing with a generic error
- Add `inventory.discovery[].create_per_site` opt-in flag so a discovery job defined in site data is created via `catalystcenter_discovery` even in per-site mode (`manage_global_settings = false` with a non-empty `managed_sites`); jobs without the flag keep the existing behavior. Because a per-site state does not manage device credentials, names listed in a flagged job's `global_credential_list` are resolved to IDs via `catalystcenter_credentials_*` data sources
- Add `fabric.fabric_sites.anycast_gateways[].additional_ip_pools` support; anycast gateway resources now accept up to 4 additional (secondary) IP pool names (requires Catalyst Center 3.2.x)
- Add `inventory.devices[].anchor_managed_ap_locations` support for non-fabric Guest Anchor Wireless Controllers. The listed sites are assigned via the new `catalystcenter_assign_anchor_managed_ap_locations` resource and the anchor WLC is provisioned through the wireless-controller path (`catalystcenter_wireless_device_provision`) instead of the regular device provisioning path.

**Bug Fixes:**
- Fix a `Duplicate object key` failure aborting every plan when Catalyst Center inventory reports two devices under one hostname, or two entries for one serial number - an access point and its RMA replacement both appear until the old unit is removed. The access point ethernet MAC lookups now group with `...` before keying, and an identifier resolving to more than one MAC is skipped and reported rather than resolved by guess
- Fix an `Invalid object key` failure when Catalyst Center inventory contains any device whose `serialNumber` or `hostname` is null; the access point ethernet MAC lookups filtered with `try(value, "") != ""`, which only substitutes on an error and not on a null, so such a device survived the filter and produced a null map key
- Fix fabric SSID-to-VLAN mapping (`catalystcenter_fabric_vlan_to_ssid`) being skipped on embedded Wireless Controller (eWLC) / Fabric-in-a-Box sites; `local.wireless_controllers` and the `vlan_to_ssid` `for_each` now treat `EMBEDDED_WIRELESS_CONTROLLER_NODE` the same as a dedicated `WIRELESS_CONTROLLER_NODE`, and the mapping waits for `catalystcenter_fabric_ewlc` so WLANs become operational after eWLC turn-up
- Fix `catalystcenter_network_profile_for_sites_assignments`, `catalystcenter_wireless_profile_site_tag` and `catalystcenter_wireless_profile_policy_tag` sending an empty site list in non-bulk mode when the only referenced site is `Global`
- Fix a create-time race condition (`NCHS20215`) when a fabric-zone anycast gateway is created for an anchored virtual network on a non-anchor (inheriting) site; the zone anycast gateway resources now depend on their corresponding anchoring site-level anycast gateway resources so the fabric-site gateway is always created first
- Fix `Invalid for_each argument` error during `terraform import`/plan on setups with provisioned devices by redesigning the RMA workflow so that all `catalystcenter_device_replacement` / `catalystcenter_device_replacement_workflow` `for_each` keys derive only from static data-model values instead of an apply-time-unknown data source
- Fix wireless-controller provisioning being destroyed when a controller's managed AP locations are removed; provisioning is now keyed on `type: WirelessController` (non-embedded) and the `EMBEDDED_WIRELESS_CONTROLLER_NODE` role (embedded)

**Breaking Changes:**
- Require `inventory.devices[].type: WirelessController` on every non-embedded wireless controller — a standalone WLC, a Guest Anchor WLC, and a fabric device carrying `WIRELESS_CONTROLLER_NODE`. Controller provisioning (`catalystcenter_wireless_device_provision`) is now keyed on this attribute instead of on the presence of managed AP locations, so a device that defines `primary_managed_ap_locations`, `secondary_managed_ap_locations` or `anchor_managed_ap_locations`, or carries the `WIRELESS_CONTROLLER_NODE` role, but omits `type` is rejected at plan time. Migrate by adding `type: WirelessController` to each affected device; the resource key is unchanged, so this is a no-op on an existing deployment and does not replace or re-provision the controller.
- Raise the minimum requirements to Terraform `>= 1.15.0`, provider `CiscoDevNet/catalystcenter ~> 0.6.1` and `netascode/utils >= 2.0.0`. Terraform 1.15 and provider 0.6.1 are required by the write-only secret support; `utils` 2.0 is a major upgrade of the YAML/model helper provider
- Rework the RMA (Return Material Authorization) device replacement workflow into a 3-step process driven by a new `inventory.devices[].rma` block (`action: MARK_FOR_REPLACEMENT` then `action: REPLACE` with `replacement_serial_number`, then remove the block). The device `state` now stays `PROVISION` throughout a replacement, so the `MARK_FOR_REPLACEMENT` device `state` value is removed. Migrate any device using `state: MARK_FOR_REPLACEMENT` to `state: PROVISION` with the corresponding `rma` block

## 0.4.6

**New Features:**
- Add `wireless.ssids[].radius_profiling` and `wireless.ssids[].policy_profile_name` attributes; `radius_profiling` enables RADIUS client profiling on an SSID (requires at least one AAA/PSN server) and `policy_profile_name` sets the WLAN policy profile name (both require Catalyst Center 3.1.3 or later)
- Add `fabric.transits[].create_per_site` opt-in flag so a per-site `IP_BASED_TRANSIT` defined in site data is created via `catalystcenter_transit_network` even in per-site mode (`manage_global_settings = false` with a non-empty `managed_sites`). Flagged transit names are excluded from the `catalystcenter_transit_network` data source lookup so it no longer errors reading a not-yet-created transit. The flag is honored only for `IP_BASED_TRANSIT` (which needs no control-plane devices); SDA transit types ignore it and remain global/lookup-only. Transits without the flag keep the existing behavior (created only in a global apply and referenced per-site).
- Add support for wireless Pre-Auth ACLs under `wireless.security_settings.pre_auth_acls[]` to control the traffic allowed before a client is fully authenticated; ACLs are referenced by name from Guest SSIDs using Layer 3 Web Authentication (CWA/EWA) and from Enterprise-Posturing SSIDs (requires Catalyst Center 3.2.x)
- Add support for anchored anycast gateways (Multi-Site Remote Border); anycast gateways of a virtual network that defines an `anchor_site` are now deployed on the remote fabric sites as anchored gateways, with anchor-site gateways created first and removed last so the ordering required by Catalyst Center is respected. Supported with both `use_bulk_api = true` and `use_bulk_api = false`

**Improvements:**
- Wrap credential and secret fields with `sensitive()` to prevent sensitive values from being exposed in Terraform plan/apply output and state diffs

## 0.4.5

**Bug Fixes:**
-  Improve the managed-AP-location controller-role validation, so it covers both Fabric and non-Fabric use cases

**New Features:**
- Restructure LAN Automation data model into `lan_automation.devices[]` (device discovery sessions) and `lan_automation.links[]` (DAY-N link add/delete operations with `ADD_LINK` / `DELETE_LINK` actions) via new `catalystcenter_lan_automation_link` provider resource

**Breaking Changes:**
- `catalyst_center.lan_automation` is no longer a flat list; migrate device entries under `lan_automation.devices` (remove `type: devices`) and link entries under `lan_automation.links` with `action: ADD_LINK` or `DELETE_LINK` (remove `type: link` and `status: START`)

## 0.4.4

**Bug Fixes:**
- Fix device credential objects failing to delete with `NCIM01100` when they are still assigned to a site. The `catalystcenter_assign_credentials` resource now unassigns credentials when they are removed from the data model.
- Fix `fabric_zones[].l2_virtual_networks` being silently ignored; L2 virtual networks listed by name under a fabric zone are now deployed to the zone (parallel to the existing `l3_virtual_networks` and `anycast_gateways` inheritance) using a new `catalystcenter_fabric_l2_virtual_network.l2_vn_zone` resource keyed `${name}#_#${zone_name}`. The vlan_name/traffic_type/wireless flag and L3 VN association are inherited from the matching site-level L2 VN definition.
- Fix fabric-zone L2 virtual network creation failing with `NCHS20538` ("include the vlanId for this create on fabric zone request") when the parent site L2 VN has no explicit `vlan_id`. Catalyst Center auto-assigns the VLAN id on the fabric site, and the zone create requires the same id; the module now reads the parent site L2 VN's assigned `vlan_id` (via a `catalystcenter_fabric_l2_virtual_network` data source) and applies it to the zone when `vlan_id` is not set in the data model.
- Fix `is_bpdu_guard_enabled` being set on the global authentication profile; the field is not settable at the global level in Catalyst Center (not exposed in the API or UI) and is now always `null` there, while remaining configurable per fabric-site `Closed Authentication` profile
- Fix `catalystcenter_fabric_port_channel` on fabric-zone edge nodes being created before the zone's fabric device exists; `catalystcenter_fabric_devices.fabric_devices_zone` is now included in the resource `depends_on` so port channels on devices inside a fabric zone apply reliably
- Fix credential assignment in multi-state deployments: site-level assignment no longer silently inherits the Global credential when global settings are managed in a separate state (named credentials are now resolved via `catalystcenter_credentials_*` data sources before the Global fallback), and sites/Global entries configured with only SNMPv2 credentials are no longer skipped by the `catalystcenter_assign_credentials` `for_each` filter
- Fix imported L3 virtual networks with no associated fabric sites (e.g. `DEFAULT_VN`) showing a spurious `fabric_ids = []` in-place update on the first plan after import; `catalystcenter_fabric_l3_virtual_network.l3_vn` now emits `null` instead of an empty list when a VN has no fabric site/zone associations, matching the provider's read behavior (which maps an empty `fabricIds` response to `null`)
- Fix PnP device claim `hostname` resolution in `catalystcenter_pnp_device_claim_site`; the device `name` (then `fqdn_name`, then the `defaults.yaml` value) is now used as the claim hostname instead of an unset `hostname` attribute, ensuring the device is named consistently in Catalyst Center inventory
- Fix embedded Wireless Controller (eWLC) / Fabric-in-a-Box provisioning: `EMBEDDED_WIRELESS_CONTROLLER_NODE` devices managing AP locations are now provisioned via both the bulk and non-bulk paths (with `primary` and/or `secondary_managed_ap_locations`), managed-AP-location assignment now waits for provisioning to complete, and the fabric border device ignores `device_roles` changes to avoid a perpetual diff on FIAB deployments

**New Features:**
- Add RRM FRA feature template support under `feature_templates.wireless.rrm_fra[]` via `catalystcenter_wireless_rrm_fra_configuration` resources; data-model `radio_band` values `2.4GHz_5GHz` and `5GHz_6GHz` are mapped to provider enums through `rrm_fra_radio_band_mapping`, `fra_sensitivity` (only for `2.4GHz_5GHz`) is mapped to API title-case through `rrm_fra_sensitivity_mapping`, and templates can be associated with wireless network profiles by listing template names under `network_profiles.wireless[].feature_templates` (requires provider `>= 0.5.20`)
- Add support for deploying built-in or pre-existing CLI templates that are not declared under `templates.projects[]`; reference them using the `<project_name>#<template_name>` form and the module resolves the template via Catalyst Center data sources, exactly like the existing built-in tag flow. Supported for Day-N **regular** (`inventory.devices[].dayn_templates.regular[].name`), Day-N **composite** (`inventory.devices[].dayn_templates.composite[].name`, with members and their versions discovered automatically and per-member variables matched on `template_name`), and **onboarding** (`inventory.devices[].onboarding_template.name`) templates
- Add CleanAir feature template support under `feature_templates.wireless.cleanair[]` (creating `catalystcenter_wireless_cleanair_configuration` resources) and associate them with wireless network profiles by listing template names under `network_profiles.wireless[].feature_templates`.
- Add `system_settings.external_authentication` data model support via `catalystcenter_external_authentication` and `catalystcenter_external_authentication_aaa_attribute` resources to enable external user login and configure the custom AAA attribute for role mapping

**Improvements:**
- Add plan-time pre-condition validation for wireless controllers via a new `terraform_data.wireless_validation` resource: a device with `primary_/secondary_managed_ap_locations` must carry exactly one wireless-controller role (`WIRELESS_CONTROLLER_NODE` or `EMBEDDED_WIRELESS_CONTROLLER_NODE`, never both or neither), and a device with a wireless-controller role must define at least one managed AP location; misconfigurations now fail early with an actionable error instead of a mid-apply failure

## 0.4.3

**Bug Fixes:**
- Fix issue with provisioning WLC devices configured with only `secondary_managed_ap_locations`
- Fix RMA workflow by switching from `catalystcenter_device_detail` to `catalystcenter_device_replacement` data source to correctly retrieve `faulty_device_serial_number`
- Fix L2 Handoff resources being unnecessarily destroyed and recreated when removing an unrelated Anycast Gateway; `internal_vlan_id` is now ignored in lifecycle changes as it is immutable after creation in Catalyst Center
- Fix SDA multicast over transit being incorrectly enabled for `IP_BASED_TRANSIT` type; `is_multicast_over_transit_enabled` is now only set when transit type is `SDA_LISP_PUB_SUB_TRANSIT`
- Fix device-to-tag assignment in multi-state deployments
- Fix `catalystcenter_fabric_port_assignments` incorrectly attempting to apply port assignments on border and control-plane nodes; only edge nodes are now processed
- Fix intermittent apply failures for `catalystcenter_fabric_port_assignments` on edge nodes inside a fabric zone when `use_bulk_api = true`; the resource now correctly waits for `fabric_devices_zone` and `anycast_gateways_zone` to be created first

**New Features:**
- Add `catalyst_center.inventory.tags` data model section to define device tags decoupled from the templates structure; both `inventory.tags` and `templates.tags` are merged when creating tag resources, and any tag referenced by a device (`inventory.devices.tags`) or template (`templates.projects.dayn_templates.tags`) that is not declared under either section is now resolved automatically via the Catalyst Center API (e.g. built-in tags such as `C9KV`)
- Add `catalystcenter_fabric_port_channel` resource to bundle physical interfaces on fabric edge nodes into a logical link, configured per device via `inventory.devices.port_channels`
- Add Wireless Profile Policy Tag support with `catalystcenter_wireless_profile_policy_tag` resource for controlling which AP Zones are active at specific sites
- Add `catalystcenter_wireless_fabric_multicast` resource to enable or disable wireless multicast per fabric site via `multicast.wireless_multicast_enabled`; requires a fabric WLC and fabric-enabled SSID on the site
- Add `catalystcenter_floor_image` resource to upload floor plan images (PNG, JPEG, PDF) for map visualization and RF planning; use `image_path` on floor definitions to specify the local file path
- Add `catalystcenter_planned_access_point_position` resource for Day 0 RF planning with virtual AP markers on floor maps; supports AP type, position coordinates, radio bands, channels, transmit power, and antenna configuration via `planned_access_points` on floor definitions
- Add support for stacked switch provisioning via PnP using `top_of_stack_serial_number` and `cabling_scheme` attributes
- Add VN Anchoring support on L3 virtual networks via the `anchor_site` attribute under `fabric.l3_virtual_networks`

**Improvements:**
- Allow specifying the SWIM image by name (`image_name`) on PnP device claim instead of UUID; the module resolves the name to `image_id` automatically via the `catalystcenter_images` data source (requires provider >= 0.5.16)
- Allow per-device `hostname` override on PnP device claim (`catalystcenter_pnp_device_claim_site`), defaulting to the device's `name`; for Access Points this value becomes the AP name shown in the Catalyst Center inventory

## 0.4.2

**Bug Fixes:**
- Fix AP provisioning for devices without IP address
- Fix issue with provisioning the embedded wireless controller and enabling the edge role in a single Terraform run
- Fix multicast rendezvous point IP addresses being sent for Fabric-internal RPs; `ipv4_address` and `ipv6_address` are now only populated when `rp_location` is not `FABRIC`
- Fix extranet policy to only be managed when not using `manage_global_settings` with `managed_sites`, resolving incorrect state evaluation in single-state deployments
- Fix L3 virtual network global instance to use `merge_fabric_sites` attribute instead of ignoring `fabric_ids` changes via lifecycle

**New Features:**
- Add Return Material Authorization (RMA) device replacement workflow
- Add option to control whether fabric site assignments are merged or replaced when managing L3 virtual networks across multiple sites
- Add `catalystcenter_power_profile` resource for AP power profiles from `catalyst_center.wireless.power_profiles` (rules, description); `catalystcenter_ap_profile` and `catalystcenter_wireless_profile` depend on it when present
- Add `catalystcenter_anchor_group` resource for wireless anchor groups from `catalyst_center.wireless.anchor_groups`; supports managed and external anchors with up to 3 mobility anchors per group
- Add `anchor_group_name` support in wireless profile `ssid_details` to link SSIDs to anchor groups for guest traffic tunneling
- Add `vlan_group_name` support in wireless profile `ssid_details` for client VLAN load-balancing via WLC VLAN Groups (mutually exclusive with `interface_name`)
- Add AP Profile support with `catalystcenter_ap_profile` resource for managing Access Point profiles including management settings (802.1X, SSH, Telnet, CDP), aWIPS, rogue detection, mesh networking, power profiles, and client limits; NaC data model uses `power_profile` for the always-on profile and `power_profile` on each `calendar_power_profiles` row for scheduled profiles
- Add Wireless Profile Site Tag support with `catalystcenter_wireless_profile_site_tag` resource for attaching AP profiles to wireless network profiles per site via site tags
- Add support for updating device management IP address via `catalystcenter_update_device_management_address` resource when `device_ip` in data model differs from current Catalyst Center management IP
- Add support for selecting `replication_mode` as either NATIVE_MULTICAST or HEADEND_REPLICATION

**Improvements:**
- Add support for skipping configuration cleanup during delete to remove unreachable provisioned devices from inventory
- Allow `clean_up_config` to be set as a module-level default in `defaults.yaml` under `catalyst_center.inventory.devices.clean_up_config`, falling back to per-device setting
- Add support for deploying templates with the same name across multiple template projects by using a `project_name#template_name` composite key for resource addressing while preserving backward compatibility when template names are unique

## 0.4.1

**New Features:**
- Add anycast gateway support under fabric_zones

**Bug Fixes:**
- Fix issue with provisioning device under fabric zones
- Fix issue in fabric SSID–to-VLAN assignment in global/common instance while using multi state
- Fix issue with deploying composite templates while using multi state
- Fix wireless SSID `auth_type` value mapping to correctly transform `OPEN_SECURED` to `OPEN-SECURED` for API compatibility
- Add dependency on provision WLC to wait for managed AP locations in bulk site provision scenarios

**Improvements:**
- Ignore device tag check for devices in INIT state
- Allow L2VN anycast gateway creation without specifying vlan id

## 0.4.0

**New Features:**
- Add support for 6 additional site hierarchy area levels, extending total support to 10 area levels enabling deep organizational hierarchies up to `Global/area/area/area/area/area/area/area/area/area/area`
- Add `lldp_level` attribute support for LLDP-based network discovery
- Add 802.11be (WiFi 7) profile support with `catalystcenter_dot11be_profile` resource for creating and managing dot11be profiles with OFDMA and MU-MIMO settings
- Add `dot11be_profile_name` attribute to wireless network profile `ssid_details` for associating 802.11be profiles with SSIDs (requires IOS 17.15+)
- Add support for IP pool to site assignment for sites with additional site hierarchy area levels
- Add support for IP pool to site assignment for fabric sites and fabric zones with additional site hierarchy area levels

**Improvements:**
- Enhance device provisioning grouping logic to support `bulk_site_provisioning` and `managed_sites` with proper hierarchical site matching
- Add bulk site resource support via `use_bulk_api` flag for areas, buildings, and floors using new map-based provider resource (`catalystcenter_areas`, `catalystcenter_buildings`, `catalystcenter_floors`)
- Add sequential dependencies to network settings resources to prevent concurrent operations and "Global Settings Save is in progress" API errors
- Add `device_discovery_validation` check block to validate device presence in Catalyst Center inventory during plan phase, and improve error handling for devices not found in inventory by filtering them out from resource operations instead of failing with coalesce errors
- Add validation for `managed_sites` variable to ensure all sites specified exist in YAML configuration with precondition check
- Add validation for `bulk_site_provisioning` variable to verify site hierarchy format and existence in YAML configuration
- Add universal 802.11be profile resolution supporting both Terraform-managed profiles and pre-existing profiles created outside of Terraform

**Bug Fixes:**
- Fix issue with extranet policies fabric site assignment while using multi state
- Fix device provisioning grouping under managed sites to prevent empty or incorrect site mappings caused by full path matching instead of parent site hierarchy
- Fix template parameter handling to correctly process both single string values and list values during deployment
- Fix issue with L2 virtual networks while using single state deployment
- Fix credential assignment to Global site in multi-state deployments
- Fix `bulk_site_provisioning_validation` to only run when bulk provisioning is enabled
- Fix fabric zones not being created in multi-state deployments due to incorrect site filtering
- Fix L3 virtual networks not being attached to fabric zones in multi-state deployments
- Fix issue with template_id for composite templates provisioning to device while using multi state

## 0.3.0

**New Features:**
- Add support for Fabric Multicast
- Add support for Fabric Extranet Policies
- Add `bulk_site_provisioning` variable for hierarchical device provisioning filtering
- Add `device_name_to_ip` lookup map to support name and FQDN-based device IP resolution for border device mapping
- Add support for system settings Authentication Policy Servers
- Add support for provisioning Access Points
- Add Fabric Embedded_Wireless_Controller_Node support
- Add `interface_description` support for `port_assignments`
- Add `group_based_policy_enforcement_enabled` to `anycast_gateway(s)` for `EXTENDED_NODE` pool types
- Add support for PNP access points
- Add `reconfigure` attribute to `fabric_site` for applying pending fabric configuration events
- Add MD5 checksum to templates variable to trigger redeployment when template variables change
- Add flag `use_bulk_api` to enable bulk API operations for faster execution

**Improvements:**
  - Refactor template deployment mechanism to enable batch deployments (deploy multiple devices with same template in single API call)
  - Consolidate template deployment resources from per-device-template to per-template grouping for improved scalability
  - Add per-device `redeploy_template` control within `target_info` for granular deployment management

**Bug Fixes:**
- Fix issue with Vlan to SSID mappings while using `use_bulk_api`
- Fix issue when creating L2 VN while using multi state
- Fix issue when creating an L3 VN without a fabric site assignment
- Fix issue with sites hierarchy while using multi state
- Fix issue with ip pools reservations while using multi state
- Fix issue with assigning cli credentials to site while using multi state
- Fix idempotency issue during brownfield import of border devices
- Fix issue with assigning ip pool type `management` and `service` in ip pools reservations
- Fix EWLC provisioning
- Fix issue with provision edge device while using embedded wireless controller
- Fix multicast resource to tolerate both hostname and FQDN device names
- Fix floor width, length, height rounding to 3 decimal places
- Fix transit configuration and L2 handoff dependencies

**Breaking Changes:**
- BREAKING CHANGE: Update several resources to align with provider version 0.4.0 schema changes (removal of deprecated and internal API attributes)

## 0.2.0

- Add AP Zones support under Wireless Network Profile
- BREAKING CHANGE: change `hostname` to `fqdn_name` in inventory devices
- BREAKING CHANGE: Modify template redeployment, replace `deploy_state` with `redeploy_template` attribute with values `ALWAYS`, `ON_CHANGE`, `NEVER`
- BREAKING CHANGE: Add `ip_pool_name` and rename `name` to `l3_virtual_network` under `l2_handoff` with anycast gateway
- BREAKING CHANGE: rename `catalystcenter_fabric_l3_handoff_ip_transit` to `catalystcenter_fabric_l3_handoff_ip_transits`
- BREAKING CHANGE: Replace `name` with `ip_pool_name` under Anycast Gateway data model
- BREAKING CHANGE: Modify data model for Lan Automation
- Fix issue with assigning Local to VLAN to wireless profile for Flex Connect Local Switching
- Fix issue with assigning L3 Virtual Networks to Fabric Zones.
- BREAKING_CHANGE: Fix issue with assigning UseLoopBack as preferred_mgmt_ip_method to Discovery.
- Fix issue with assigning global_credential_id_list to Discovery.
- BREAKING CHANGE: Replace resource `catalystcenter_associate_site_to_network_profile` with `catalystcenter_network_profile_for_site_assignments`

## 0.1.1

- Add support for a new hierarchy area level: `Global/area/area/area/area`
- Fix issue with assigning `security_group_name` to fabric port assignments
- BREAKING CHANGE: Change data model struture for `l3_virtual_networks` to support L3 VNs on global level
- Add support for reprovisioning wireless controller device
- Add `manage_global_settings` variable to the module. This flag indicates if global settings should be managed.
- Add `managed_sites` variable to the module. This variable defines a list of site names to manage. If not specified, all sites will be managed by default.
- Add `manage_specific_sites_only` variable to the module. If set to true only sites listed under `managed_sites` will be managed. If false, also all child sites under managed_sites will be managed.
- BREAKING CHANGE: Modify `catalystcenter_fabric_provision_device` resource instance to fix issue with initial provisioning followed by reprovisioning after adding `fabric_site`

## 0.1.0

- Add support for assigning tag to device
- Add support for `CORE` and `DISTRIBUTION` role
- Fix wireless ssid radio type mapping to match API response
- Fix issue with ssid to vlan mapping in fabric
- Add support for same `l3_virtual_network` under multiple `anycast_gateways`
- Add `fabric_zone` support and adding `l3_virtual_networks` under fabric zone
- BREAKING CHANGE: Add support to update `authentication_template` settings globally and on fabric site level
- Add `ASSIGN` state for assigning device to site without provisioning
- Fix pnp issue when adding multiple devices
- Add support for `.vtl` and `.vlt` extensions for velocity templates
- Add support for `INFRA_VN` and `DEFAULT_VN` layer3 virtual networks
- Add support for saving running config to startup config while deploying regular templates
- Fix issue with anycast_gateway dependencies to fabric_vlan_to_ssid

## 0.0.4-beta1

- BREAKING CHANGE: Fix issue with assigning the same VLAN to different anycast gateways from different fabric sites
- Fix issue with provision non fabric wireless controller
- Add support for SDA Transit

## 0.0.3-beta1

- BREAKING CHANGE: add support for multple interfaces under l3_handoffs
- Add redeploy option to `catalystcenter_deploy_template`
- Add non fabric device provisioning
- Update banner settings to use allow banner settings to be assigned to Global area
- BREAKING CHANGE: rename `catalystcenter_fabric_port_assignment` to `catalystcenter_fabric_port_assignments`
- Fix issue with assiging same L3 VN to multiple fabric_sites
- Removed `network_profile` dependencies for deploying templates
- Fix issue with pnp onboarding templates

## 0.0.2-beta1

- BREAKING CHANGE: replace `catalystcenter_fabric_virtual_network` and `catalystcenter_virtual_network_to_fabric_site` resources with `catalystcenter_fabric_l3_virtual_network` resource

## 0.0.1-beta1

- Initial release
