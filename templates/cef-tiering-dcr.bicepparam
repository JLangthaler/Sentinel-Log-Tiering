// All values in this template are placeholders and should be replaced with actual values for your environment before deployment.
using './cef-tiering-dcr.bicep'

param dcrName = 'dcr-cef-datalaketiering'
param workspaceResourceId = '/subscriptions/<subscription-id>/resourceGroups/<resource-group>/providers/Microsoft.OperationalInsights/workspaces/<workspace-name>'

// Facilities your CEF devices send on - example only, adjust to your devices.
// Keep them disjoint from the Syslog DCR's facilities, otherwise CEF lands in Syslog too.
param facilityNames = [
  'local4'
]

// CEF severities to collect - list every level explicitly (no "minimum level" semantics).
param logLevels = [
  'Debug'
  'Info'
  'Notice'
  'Warning'
  'Error'
  'Critical'
  'Alert'
  'Emergency'
]

// -------------------------------------------------------------------------------------
// EXAMPLE filters - replace with conditions matching your environment
// (or derive them from your analytics rules / workbooks with the dcr-tier-split skill).
// Here: FortiGate traffic logs (log IDs 00000000xx) go to Data Lake, everything else stays
// in Analytics. The Analytics filter is the exact complement of the Data Lake filter
// (`iif(<X>, false, true)`), so every event lands in exactly one tier - also when <X> is null.
// -------------------------------------------------------------------------------------

// Analytics tier (built-in CommonSecurityLog table)
param cefTransformKql = 'source | where iif(DeviceVendor == "Fortinet" and DeviceEventClassID startswith "00000000", false, true)'

// Data Lake tier (custom table created with cef-datalake-table.bicep)
param customTableName = '<custom-table-name>' // example -> Custom-FortiGateTraffic_CL
param customTableTransformKql = 'source | where DeviceVendor == "Fortinet" and DeviceEventClassID startswith "00000000"'
