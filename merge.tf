locals {
  yaml_strings_directories = flatten([
    for dir in var.yaml_directories : [
      for file in fileset(dir, "**/*.{yml,yaml}") :
      length(var.variables) > 0 ? templatefile("${dir}/${file}", var.variables) : file("${dir}/${file}")
    ]
  ])
  yaml_strings_files = [
    for file in var.yaml_files :
    length(var.variables) > 0 ? templatefile(file, var.variables) : file(file)
  ]
  model_strings   = length(keys(var.model)) != 0 ? [yamlencode(var.model)] : []
  model_string    = provider::utils::yaml_merge(concat(local.yaml_strings_directories, local.yaml_strings_files, local.model_strings))
  model           = yamldecode(local.model_string)
  user_defaults   = { "defaults" : try(local.model["defaults"], {}) }
  defaults_string = provider::utils::yaml_merge([file("${path.module}/defaults/defaults.yaml"), yamlencode(local.user_defaults)])
  defaults        = yamldecode(local.defaults_string)["defaults"]
}

locals {
  # Inputs of the template secret check, without CSV content (may be unknown).
  template_associations_present = length(local.tp_template_blocks) > 0 || anytrue([
    for device in try(local.catalyst_center.inventory.devices, []) :
    length(try(device.dayn_templates.regular, [])) + length(try(device.dayn_templates.composite, [])) > 0
  ])
}

locals {
  # Precondition conditions below except the secret check; count reads the same list.
  input_validation_checks = [
    length(var.yaml_directories) != 0 || length(var.yaml_files) != 0 || length(keys(var.model)) != 0,
    alltrue([
      for template in local.tp_template_blocks : !try(template.unmanaged, false) ||
      !contains(keys(local.tp_managed_template_keys), "${template.project_name}#${template.template_name}")
    ]),
    length(local.ambiguous_fabric_device_references) == 0,
  ]
}

# Created when templates are associated or another precondition fails. The
# secret check is gated on templates, as CSV variables may be unknown at plan.
resource "terraform_data" "validation" {
  count = local.template_associations_present || !alltrue(local.input_validation_checks) ? 1 : 0

  lifecycle {
    precondition {
      condition     = length(local.ambiguous_ip_dependent_access_points) == 0
      error_message = "Multiple Catalyst Center device IDs share the management IPs required by these declared access points: ${join(", ", [for device in local.ambiguous_ip_dependent_access_points : format("%s (%s)", coalesce(try(device.name, null), "unnamed"), device.device_ip)])}. Use serial_number or a matching name / fqdn_name for these access points instead."
    }
    precondition {
      condition     = length(local.ambiguous_template_secret_versions) == 0
      error_message = "A secret Day-N parameter cannot also be another parameter's version marker. Rename the conflicting parameter or remove the extra version companion."
    }
    precondition {
      condition     = local.input_validation_checks[0]
      error_message = "Either `yaml_directories`,`yaml_files` or a non-empty `model` value must be provided."
    }
    precondition {
      condition     = local.input_validation_checks[1]
      error_message = "A template association with unmanaged: true must not also have a definition under cli_templates.projects. Remove its definition to use the existing controller template, or omit unmanaged to manage it."
    }
    precondition {
      condition     = local.input_validation_checks[2]
      error_message = "Fabric device names must identify a single inventory device. These names are short names shared by multiple inventory devices; use the full name instead:\n${join("\n", [for ref in local.ambiguous_fabric_device_references : "  - ${ref.name} matches ${join(", ", ref.matches)}"])}"
    }
  }
}

resource "local_sensitive_file" "defaults" {
  count    = var.write_default_values_file != "" ? 1 : 0
  content  = local.defaults_string
  filename = var.write_default_values_file
}
