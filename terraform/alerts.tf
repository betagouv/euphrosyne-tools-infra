// Security alerts sent by email. Nothing is created while
// alert_email_addresses is empty, which is the case outside production.

variable "alert_email_addresses" {
  description = "Email addresses receiving the security alerts. Leave empty to create no alert."
  type        = list(string)
  default     = []
}

locals {
  alerts_enabled = length(var.alert_email_addresses) > 0
}

resource "azurerm_monitor_action_group" "security" {
  count = local.alerts_enabled ? 1 : 0

  name                = "${var.prefix}-security-ag"
  resource_group_name = azurerm_resource_group.rg.name
  short_name          = "euphro-sec"

  dynamic "email_receiver" {
    for_each = toset(var.alert_email_addresses)

    content {
      name                    = email_receiver.value
      email_address           = email_receiver.value
      use_common_alert_schema = true
    }
  }
}

// Microsoft Defender for Cloud alerts on the resources of the group. Informational
// alerts do not reach the activity log, so they are not notified.
resource "azurerm_monitor_activity_log_alert" "defender" {
  count = local.alerts_enabled ? 1 : 0

  name                = "${var.prefix}-defender-alert"
  resource_group_name = azurerm_resource_group.rg.name
  location            = "global"
  scopes              = [azurerm_resource_group.rg.id]
  description         = "Microsoft Defender for Cloud raised a security alert."

  criteria {
    category = "Security"
  }

  action {
    action_group_id = azurerm_monitor_action_group.security[0].id
  }
}

// Role assignments made on the group or on one of its resources. Assignments made
// at the subscription level are not covered.
resource "azurerm_monitor_activity_log_alert" "role_assignment" {
  for_each = local.alerts_enabled ? toset(["write", "delete"]) : toset([])

  name                = "${var.prefix}-role-assignment-${each.key}-alert"
  resource_group_name = azurerm_resource_group.rg.name
  location            = "global"
  scopes              = [azurerm_resource_group.rg.id]
  description         = "A role assignment was ${each.key == "write" ? "created or updated" : "deleted"}."

  criteria {
    category       = "Administrative"
    operation_name = "Microsoft.Authorization/roleAssignments/${each.key}"
    // Without this filter, each operation also notifies when it starts.
    status = "Succeeded"
  }

  action {
    action_group_id = azurerm_monitor_action_group.security[0].id
  }
}
