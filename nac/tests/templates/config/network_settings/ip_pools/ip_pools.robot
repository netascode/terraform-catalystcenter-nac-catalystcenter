{% import 'model.j2' as model with context %}
*** Settings ***
Documentation   Verify Network Settings IP Pools
Suite Setup     Login CatalystCenter
Resource        ../../../catalyst_center_common.resource
Default Tags    config   catalyst_center   network_settings   ip_pools

*** Test Cases ***

Get IP Pools
    ${ip_pools}=   GET All Pages   /dna/intent/api/v1/ipam/globalIpAddressPools
    Set Suite Variable   ${ip_pools}

{% for ip_pool in model.definitions.ip_pools | default([]) %}
Verify IP Pool {{ ip_pool.name }}
    ${pool_info}=   Get Value From Json   ${ip_pools}   $[?(@.name=='{{ ip_pool.name }}')]
    log  ${pool_info}
    Should Not Be Empty   ${pool_info}   IP pool {{ ip_pool.name }} not found after fetching all global IP address pool pages
    ${pool}=   Set Variable   ${pool_info}[0]
    Should Be Equal Value Json String   ${pool}   $.name   {{ ip_pool.name }}
    Should Be Equal As Strings   ${pool}[poolType]   {{ ip_pool.type | default(defaults.catalyst_center.network_settings.ip_pools.type) }}   ignore_case=${True}
    ${address_space}=   Get From Dictionary   ${pool}   addressSpace
    ${rec_dhcp_servers_list}=   Evaluate   $address_space.get('dhcpServers') or []
    ${exp_dhcp_servers_list}=    Create List    {{ ip_pool.dhcp_servers | default([]) | join('   ') }}
    Lists Should Be Equal    ${rec_dhcp_servers_list}    ${exp_dhcp_servers_list}    ignore_order=True    msg=dhcp servers
    ${rec_dns_servers_list}=   Evaluate   $address_space.get('dnsServers') or []
    ${exp_dns_servers_list}=    Create List    {{ ip_pool.dns_servers | default([]) | join('   ') }}
    Lists Should Be Equal    ${rec_dns_servers_list}    ${exp_dns_servers_list}    ignore_order=True    msg=dns servers
    Should Be Equal Value Json String   ${pool}   $.addressSpace.gatewayIpAddress   {{ ip_pool.gateway | default(defaults.catalyst_center.network_settings.ip_pools.gateway) | default('') }}
    ${rec_cidr}=   Evaluate   str(ipaddress.ip_network($address_space['subnet'] + '/' + str($address_space['prefixLength']), strict=False))   modules=ipaddress
    ${exp_cidr}=   Set Variable   {{ ip_pool.ip_pool_cidr }}
    ${exp_cidr}=   Evaluate   str(ipaddress.ip_network($exp_cidr, strict=False))   modules=ipaddress
    Should Be Equal As Strings   ${rec_cidr}   ${exp_cidr}
{% endfor %}
