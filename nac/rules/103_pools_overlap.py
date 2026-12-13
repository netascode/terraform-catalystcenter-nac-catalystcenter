import ipaddress

from nac_validate import RuleBase, Violation


class Rule(RuleBase):
    id = "103"
    description = "Verify IP pool subnet overlap across supported global placements"
    severity = "HIGH"

    title = "OVERLAPPING IP POOLS"
    affected_items_label = "Overlapping global IP pools"
    explanation = """\
The global IP pools defined under sites.global.network_settings.ip_pools are
the address space that site reservations are carved from. Catalyst Center
rejects a global pool whose subnet overlaps the subnet of another global pool
of the same address family, so the subnets of different pools must be
disjoint."""
    recommendation = """\
Change the subnet of one of the pools so that they don't overlap:

  sites:
    global:
      network_settings:
        ip_pools:
          - name: POOL_1
            ip_pool_cidr: 10.0.0.0/16
          - name: POOL_2
            ip_pool_cidr: 10.1.0.0/16"""

    POOLS_PATH = "catalyst_center.sites.global.network_settings.ip_pools"

    @staticmethod
    def _global_network_settings(data):
        """Global network settings (sites.global.network_settings): ip_pools, device_credentials, ..."""
        sites = (data.get("catalyst_center") or {}).get("sites") or {}
        return (sites.get("global") or {}).get("network_settings") or {}

    @classmethod
    def match(cls, data):
        networks = []
        for pool in cls._global_network_settings(data).get("ip_pools") or []:
            if pool.get("ip_pool_cidr"):
                networks.append((pool["name"], ipaddress.ip_network(pool["ip_pool_cidr"], strict=False)))
        return [
            Violation(
                message=f"IP pool '{name}' ({network}) overlaps IP pool '{other_name}' ({other})",
                path=f"{cls.POOLS_PATH}[name={name}].ip_pool_cidr",
                details={
                    "ip_pool": name,
                    "network": str(network),
                    "other_ip_pool": other_name,
                    "other_network": str(other),
                },
            )
            for i, (name, network) in enumerate(networks)
            for other_name, other in networks[i + 1 :]
            if name != other_name and network.version == other.version and network.overlaps(other)
        ]
