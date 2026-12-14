"""Offline identity regressions; run with python -m unittest discover -s tests -v.

Evaluate the module's actual HCL locals in an isolated, provider-free console.
Only the controller inventory data reference is replaced with fixture data.
No Catalyst Center connection, provider installation, or Python HCL library is used.
Provider-backed tests use a cached provider with Terraform's mock_provider; run
terraform init in the repository first to enable those tests.
"""

import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[1]
INVENTORY = "data.catalystcenter_network_devices.all_devices.devices"


def expression(source, name):
    """Extract a top-level local using the source's two-space indentation.

    Stop at the next local or block end; trailing comments are valid HCL.
    Fail loudly when a source refactor changes this convention.
    """
    match = re.search(r"(?m)^  " + re.escape(name) + r"\s*=\s*", source)
    if not match:
        raise AssertionError(f"Missing source local: {name}")
    end = re.search(r"(?m)^  \w+\s*=|^}", source[match.end():])
    if not end:
        raise AssertionError(f"Missing end of source local: {name}")
    return source[match.end():match.end() + end.start()].rstrip()


def device(identifier, ip, platform="AIR-AP4800", **extra):
    return dict(id=identifier, management_ip_address=ip, platform_id=platform,
                serial_number="SERIAL-" + identifier, **extra)


@unittest.skipUnless(shutil.which("terraform"), "terraform executable is required")
class DeviceIdentityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.provision = (ROOT / "cc_device_provision.tf").read_text()
        cls.templates = (ROOT / "cc_templates.tf").read_text()

    def configuration(self, devices, requested=(), names=None):
        fixture = {
            "fixture_devices": devices,
            "catalyst_center": {"inventory": {"devices": list(requested)}},
            "sites": ["Global/Test"],
            "device_name_to_id": names or {},
        }
        lines = ["locals {"]
        for key, value in fixture.items():
            # jsondecode preserves nulls and heterogeneous controller records.
            lines.append(f"  {key} = jsondecode({json.dumps(json.dumps(value))})")
        for source, keys in (
            (self.provision, ("device_ip_devices", "device_ip_to_id",
                              "ambiguous_device_ips", "device_serial_to_id",
                              "provisioned_devices")),
            (self.templates, ("tag_devices", "devices_to_tag")),
        ):
            for key in keys:
                value = expression(source, key).replace(INVENTORY, "local.fixture_devices")
                lines.append(f"  {key} = {value}\n")
        return "\n".join(lines) + "\n}\n"

    def evaluate(self, devices, requested=(), names=None):
        with tempfile.TemporaryDirectory(prefix="device-identity-") as directory:
            Path(directory, "main.tf").write_text(self.configuration(devices, requested, names))
            result = subprocess.run(
                ["terraform", "console", "-no-color"], cwd=directory,
                input='jsonencode({ip=local.device_ip_to_id, serial=local.device_serial_to_id, ambiguous=local.ambiguous_device_ips, tags=local.devices_to_tag, generic=local.provisioned_devices})\n',
                text=True, capture_output=True, timeout=30,
            )
            # Some Terraform versions emit a partial value despite diagnostics.
            self.assertEqual(result.returncode, 0, result.stderr)
            self.assertNotIn("Error:", result.stderr, result.stderr)
            return json.loads(json.loads(result.stdout.strip()))

    def test_unique_air_ap_ip_does_not_depend_on_ethernet_mac(self):
        rows = [device("missing-mac", "10.0.0.1"),
                device("with-mac", "10.0.0.2", ap_ethernet_mac_address="aa:bb:cc:dd:ee:ff")]
        actual = self.evaluate(rows)
        self.assertEqual(actual["ip"], {"10.0.0.1": "missing-mac", "10.0.0.2": "with-mac"})
        self.assertEqual(actual["ambiguous"], [])

    def test_distinct_ids_sharing_ip_are_omitted_but_serials_survive(self):
        rows = [device("old-ap", "10.0.0.1"), device("new-ap", "10.0.0.1"),
                device("switch-a", "10.0.0.2", "C9300"),
                device("switch-b", "10.0.0.2", "C9300")]
        actual = self.evaluate(rows)
        self.assertEqual(actual["ip"], {})
        self.assertEqual(actual["ambiguous"], ["10.0.0.1", "10.0.0.2"])
        self.assertEqual(actual["serial"], {row["serial_number"]: row["id"] for row in rows})

    def test_repeated_same_id_is_still_unique(self):
        row = device("same", "10.0.0.1")
        # Isolate IP grouping: duplicate serial keys are a separate legacy map.
        row["serial_number"] = None
        actual = self.evaluate([row, row])
        self.assertEqual(actual["ip"], {"10.0.0.1": "same"})
        self.assertEqual(actual["ambiguous"], [])

    def test_group_before_platform_filter_and_preserve_historical_exclusion(self):
        actual = self.evaluate([
            device("excluded", "10.0.0.1", "C9166I"),
            device("switch", "10.0.0.1", "C9300"),
            device("c91", "10.0.0.2", "C9130AXI"),
            device("cw91", "10.0.0.3", "CW9166I"),
        ])
        self.assertEqual(actual["ip"], {})
        self.assertEqual(actual["ambiguous"], ["10.0.0.1"])
        self.assertEqual(len(actual["serial"]), 4)

    def test_null_empty_ip_and_null_platform(self):
        actual = self.evaluate([device("null-ip", None), device("empty-ip", ""),
                                device("null-platform", "10.0.0.1", None)])
        self.assertEqual(actual["ip"], {"10.0.0.1": "null-platform"})
        self.assertEqual(actual["ambiguous"], [])

    def test_empty_and_null_controller_inventory(self):
        for inventory in ([], None):
            with self.subTest(inventory=inventory):
                actual = self.evaluate(inventory)
                self.assertEqual(actual["ip"], {})
                self.assertEqual(actual["serial"], {})
                self.assertEqual(actual["tags"], [])

    @staticmethod
    def request(name, **extra):
        return dict(name=name, type="AccessPoint", state="PROVISION",
                    site="Global/Test", tags=["office"], **extra)

    def test_tag_prefers_serial_and_generic_provisioning_still_excludes_ap(self):
        requested = [self.request("reused-hostname", serial_number="SERIAL-new"),
                     dict(name="switch", type="Switch", state="PROVISION",
                          site="Global/Test")]
        actual = self.evaluate([device("old", "10.0.0.1"), device("new", "10.0.0.1")],
                               requested, {"reused-hostname": "old"})
        self.assertEqual(actual["tags"][0]["device_ids"], ["new"])
        self.assertEqual([d["name"] for d in actual["generic"]], ["switch"])

    def test_unresolved_tag_blocks_plan_with_actionable_source_precondition(self):
        requested = [self.request("missing-ap", serial_number="unknown")]
        actual = self.evaluate([], requested)
        self.assertEqual(actual["tags"][0]["device_ids"], [None])
        resource = self.templates.split('resource "catalystcenter_assign_devices_to_tag" "device_to_tag" {', 1)[1]
        # Execute the real lifecycle expressions on Terraform's built-in resource;
        # no mock provider download or Catalyst Center credentials are necessary.
        condition = re.search(r"(?m)^      condition\s*= (.+)$", resource).group(1)
        message = re.search(r"(?m)^      error_message\s*= (.+)$", resource).group(1)
        precondition = ("resource \"terraform_data\" \"tag\" {\n"
                        "  for_each = {for tag in local.devices_to_tag : tag.tag_name => tag}\n"
                        "  lifecycle {\n    precondition {\n"
                        f"      condition = {condition}\n      error_message = {message}\n"
                        "    }\n  }\n}\n")
        with tempfile.TemporaryDirectory(prefix="tag-precondition-") as directory:
            Path(directory, "main.tf").write_text(self.configuration([], requested) + precondition)
            initialized = subprocess.run(["terraform", "init", "-backend=false", "-input=false", "-no-color"],
                                         cwd=directory, text=True, capture_output=True, timeout=30)
            self.assertEqual(initialized.returncode, 0, initialized.stderr)
            result = subprocess.run(["terraform", "plan", "-input=false", "-no-color"],
                                    cwd=directory, text=True, capture_output=True, timeout=30)
            self.assertNotEqual(result.returncode, 0)
            diagnostic = result.stdout + result.stderr
            self.assertIn("Resource precondition failed", diagnostic)
            self.assertIn("Cannot assign tag 'office'", diagnostic)
            self.assertIn("missing-ap", diagnostic)
            self.assertIn("serial_number", diagnostic)

    def test_real_provider_mock_plan_rejects_unresolved_tag(self):
        mirror = ROOT / ".terraform" / "providers"
        if not list(mirror.glob("**/terraform-provider-catalystcenter*")):
            self.skipTest("run terraform init in the repository to cache the Catalyst Center provider")
        resource = self.templates.split('resource "catalystcenter_assign_devices_to_tag" "device_to_tag" {', 1)[1]
        resource = resource.split('\nresource "', 1)[0]
        # Keep the actual device_ids assignment and lifecycle block verbatim.
        payload = resource[resource.index("  device_ids ="):]
        fixture = self.configuration([], [self.request("missing-ap", serial_number="unknown")])
        fixture += '''
terraform {
  required_providers {
    catalystcenter = {
      source = "CiscoDevNet/catalystcenter"
      version = "~> 0.6.10"
    }
  }
}
resource "catalystcenter_assign_devices_to_tag" "device_to_tag" {
  for_each = {for tag in local.devices_to_tag : tag.tag_name => tag}
  tag_id = "00000000-0000-0000-0000-000000000001"
''' + payload
        test = '''mock_provider "catalystcenter" {}
run "unresolved_tag_is_blocked" {
  command = plan
  expect_failures = [catalystcenter_assign_devices_to_tag.device_to_tag]
}
'''
        with tempfile.TemporaryDirectory(prefix="tag-provider-mock-") as directory:
            Path(directory, "main.tf").write_text(fixture)
            Path(directory, "identity.tftest.hcl").write_text(test)
            initialized = subprocess.run(
                ["terraform", "init", "-backend=false", "-input=false", "-no-color",
                 f"-plugin-dir={mirror}"], cwd=directory, text=True, capture_output=True, timeout=30)
            self.assertEqual(initialized.returncode, 0, initialized.stdout + initialized.stderr)
            result = subprocess.run(["terraform", "test", "-no-color"], cwd=directory,
                                    text=True, capture_output=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("1 passed, 0 failed", result.stdout)

    def test_existing_generic_ap_state_exposes_delete_and_update_migration_risk(self):
        """A filter change is NOT a state migration or proof of safe unprovisioning.

        Mocked apply seeds synthetic legacy state only. The following plan must
        expose the AP-only generic resource deletion and mixed-site AP removal.
        No real provider apply or controller request is permitted by this test.
        The second scenario seeds the desired state shape, representing an
        independently completed state-only migration, NOT an apply-based recipe.
        """
        mirror = ROOT / ".terraform" / "providers"
        if not list(mirror.glob("**/terraform-provider-catalystcenter*")):
            self.skipTest("run terraform init in the repository to cache the Catalyst Center provider")

        def resource_payload(source, kind, name):
            body = source.split(f'resource "{kind}" "{name}" {{', 1)[1]
            # Dependencies outside this isolated fixture do not alter payloads.
            return f'resource "{kind}" "{name}" {{' + body.split("  depends_on =", 1)[0] + "}\n"

        rows = [dict(name="ap-only", type="AccessPoint", site="Global/AP", state="PROVISION", rf_profile="test"),
                dict(name="ap-mixed", type="AccessPoint", site="Global/Mixed", state="PROVISION", rf_profile="test"),
                dict(name="switch", type="Switch", site="Global/Mixed", state="PROVISION")]
        actual_filter = expression(self.provision, "provisioned_devices")
        fixture = '''terraform {
  required_providers {
    catalystcenter = {
      source = "CiscoDevNet/catalystcenter"
      version = "~> 0.6.10"
    }
  }
}
variable "legacy" { type = bool }
variable "bulk_site_provisioning" { default = null }
variable "managed_sites" { default = [] }
variable "use_bulk_api" { default = true }
locals {
'''
        values = {"catalyst_center": {"inventory": {"devices": rows}},
                  "sites": ["Global/AP", "Global/Mixed"],
                  "device_name_to_id": {row["name"]: row["name"] + "-id" for row in rows},
                  "device_ip_to_id": {}, "device_serial_to_id": {},
                  "site_id_list_bulk": {"Global/AP": "ap-site-id", "Global/Mixed": "mixed-site-id"},
                  "data_source_created_sites_list": {"Global/AP": None, "Global/Mixed": None}, "site_id_list": {},
                  "defaults": {"catalyst_center": {"inventory": {"devices": {"clean_up_config": True}}}}}
        for key, value in values.items():
            fixture += f"  {key} = jsondecode({json.dumps(json.dumps(value))})\n"
        fixture += "  provisioned_devices = var.legacy ? local.catalyst_center.inventory.devices : (\n" + actual_filter + "\n)\n"
        for key in ("provisioned_devices_filtered", "grouping_mode", "provisioned_devices_by_site"):
            fixture += f"  {key} = {expression(self.provision, key)}\n"
        fixture += '''  provisioned_access_points_by_site = {
    for site in local.sites : site => [
      for device in local.catalyst_center.inventory.devices : device
      if device.site == site && device.type == "AccessPoint"
    ]
  }
}
'''
        fixture += resource_payload(self.provision, "catalystcenter_provision_devices", "provision_devices")
        fixture += resource_payload((ROOT / "cc_access_points.tf").read_text(),
                                    "catalystcenter_provision_access_points", "access_points")
        with tempfile.TemporaryDirectory(prefix="ap-state-migration-") as directory:
            Path(directory, "main.tf").write_text(fixture)
            initialized = subprocess.run(
                ["terraform", "init", "-backend=false", "-input=false", "-no-color", f"-plugin-dir={mirror}"],
                cwd=directory, text=True, capture_output=True, timeout=30)
            self.assertEqual(initialized.returncode, 0, initialized.stdout + initialized.stderr)
            for legacy in (True, False):
                with self.subTest(legacy_state=legacy):
                    Path(directory, "migration.tftest.hcl").write_text('''mock_provider "catalystcenter" {}
run "seed_synthetic_state" {
  command = apply
  variables { legacy = ''' + str(legacy).lower() + ''' }
}
run "current_filter_plan" {
  command = plan
  variables { legacy = false }
}
''')
                    result = subprocess.run(["terraform", "test", "-json", "-verbose"], cwd=directory,
                                            text=True, capture_output=True, timeout=30)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    events = [json.loads(line) for line in result.stdout.splitlines() if line.startswith("{")]
                    plans = [event["test_plan"] for event in events if "test_plan" in event]
                    self.assertEqual(len(plans), 1, result.stdout)
                    changes = {change["address"]: change["change"] for change in plans[0]["resource_changes"]}
                    generic_ap = 'catalystcenter_provision_devices.provision_devices["Global/AP"]'
                    generic_mixed = 'catalystcenter_provision_devices.provision_devices["Global/Mixed"]'
                    for site in ("Global/AP", "Global/Mixed"):
                        self.assertEqual(changes[f'catalystcenter_provision_access_points.access_points["{site}"]']["actions"], ["no-op"])
                    if legacy:
                        self.assertEqual(changes[generic_ap]["actions"], ["delete"])
                        old_ap = changes[generic_ap]["before"]["provision_devices"]
                        self.assertEqual([d["network_device_id"] for d in old_ap], ["ap-only-id"])
                        self.assertTrue(all(d["id"] and d["clean_up_config"] for d in old_ap))
                        mixed = changes[generic_mixed]
                        self.assertEqual(mixed["actions"], ["update"])
                        self.assertEqual({d["network_device_id"] for d in mixed["before"]["provision_devices"]}, {"ap-mixed-id", "switch-id"})
                        self.assertEqual({d["network_device_id"] for d in mixed["after"]["provision_devices"]}, {"switch-id"})
                    else:
                        self.assertNotIn(generic_ap, changes)
                        self.assertTrue(all(change["actions"] == ["no-op"] for change in changes.values()))


if __name__ == "__main__":
    unittest.main()
