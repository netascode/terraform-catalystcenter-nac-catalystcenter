# Upgrading to 1.0.1

## Inventory IP lookup

IP lookup now groups all inventory records by management IP and accepts an address
only when it identifies one distinct device ID. Repeated rows for the same ID do
not make the IP ambiguous. The existing C91 / CW91 platform exclusions remain.

A unique management IP still resolves previously supported AP platforms such as
AIR-AP4800 and AIR-CAP3702I. There is no new serial-number requirement for those
unique-IP configurations. Serial number remains the preferred AP identifier,
especially during hostname changes and replacement.

When different devices share an IP, the module warns and does not choose one.
Provide a matching `serial_number` for an AP or a matching `name` / `fqdn_name`,
or reconcile stale inventory records. AP discovery uses a Terraform `check`, so
an unresolved AP produces a warning and can disappear from assignment or
provisioning configuration. **Do not apply a plan that removes an AP you intend
to keep.** Resolve its identity first. Unresolved requested tag members instead
block the tag assignment with a device-specific precondition error; they are
not silently skipped.

## APs previously tracked by generic provisioning

APs now use only `catalystcenter_provision_access_points`; they are excluded from
the generic `catalystcenter_provision_devices` candidate list. This prevents
`NCSP11183`, which the generic network-device API returns for APs. Dedicated AP
provisioning and hostname configuration are unchanged.

Review existing state before applying this change. Depending on the old state:

| Generic provisioning state | Possible upgrade plan |
| --- | --- |
| No recorded AP entries | No AP removal from generic provisioning |
| AP-only group | Destruction of the obsolete generic resource instance |
| Mixed AP and network-device group | In-place update removing the AP members |

**Do not assume those last two actions are state-only.** In provider 0.6.10,
both resource deletion and removal of a member during update can send an
unprovision `DELETE` when a valid provisioning record is present. The provider
defaults `cleanUpConfig` to `true`. A separate dedicated AP resource does not
protect the controller from that request. See the provider's
[Update and Delete implementations](https://github.com/CiscoDevNet/terraform-provider-catalystcenter/blob/v0.6.10/internal/provider/resource_catalystcenter_provision_devices.go).

Setting `clean_up_config = false` does not suppress unprovisioning; it only
changes the DELETE request's cleanup parameter.

### State-only migration of an obsolete generic record

Perform this manually, with exclusive access to the state and a secured backup.
This procedure is not automated. Applying an ordinary removal plan invokes the
provider and is not a state-only migration.
Use the real resource address and site ID from your own plan/state, not the
illustrative values below.

1. Back up the state. State files can contain credentials; do not commit them.

   ```sh
   umask 077
   terraform state pull > pre-1.0.1.tfstate
   terraform state show 'module.catalyst_center.catalystcenter_provision_devices.provision_devices["Global/Example/Floor"]'
   ```

2. Verify each member's network-device ID against inventory. Record which are
   APs, which are network devices, and which dedicated AP resources already
   manage the APs. Check that the APs still have the intended serials and sites.

3. If this generic instance must lose AP members, detach the **generic instance
   only** from state rather than applying its deletion/removal plan:

   ```sh
   terraform state rm -dry-run 'module.catalyst_center.catalystcenter_provision_devices.provision_devices["Global/Example/Floor"]'
   terraform state rm 'module.catalyst_center.catalystcenter_provision_devices.provision_devices["Global/Example/Floor"]'
   ```

   These commands do not unprovision devices. Do not remove dedicated AP
   provisioning, site assignment, or AP configuration state.

4. For an AP-only group, the generic instance no longer exists in configuration;
   do not import it again. For a mixed group that remains in configuration,
   re-import the generic instance by its site ID before any apply:

   ```sh
   terraform import 'module.catalyst_center.catalystcenter_provision_devices.provision_devices["Global/Example/Floor"]' '<actual-site-id>'
   ```

   Import reads existing provisioning records; it does not provision devices.
   The mixed-group detach/reimport procedure has not been validated end-to-end.
   Compare imported membership against both original state and desired
   configuration; stop if members are added, omitted, or unrelated. Do not apply
   to repair the discrepancy. Import reads the controller's site records, which
   may not match the module's bulk or managed-site grouping scope.
   Inspect the imported members carefully. If they still include APs or unrelated
   network devices, **stop**: applying a plan that removes them can still send
   `DELETE`. Do not repeat removal/import or blindly apply; obtain a targeted
   state migration for that grouping/controller version.

5. Run `terraform plan` again. Confirm there is no AP removal, unprovision, or
   replacement, and no unintended change to remaining network devices. Resolve
   every unexpected action before applying. Restore/recover from the secured
   backup if the state migration did not produce the expected result.

The automated mocked-provider tests exercise existing-state planning, not live
unprovisioning behavior. Controller-specific migration still requires a
dedicated lab AP and an explicitly approved test; do not test it on a production
AP merely to confirm the upgrade.
