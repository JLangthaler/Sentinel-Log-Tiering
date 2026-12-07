// =====================================================================================
// Microsoft Sentinel Syslog tiering - Step 1 of 2: per-source Data Lake table
//
// Creates a custom Log Analytics table that clones the schema of the built-in `Syslog`
// table. Deploy once per log source / product that should be stored in Data Lake
// (example names: `Firewall`, `VPN`, `PasswordManager`).
//
// The built-in `Syslog` table stays in the Analytics tier; the DCR from step 2
// (syslog-tiering-dcr.bicep) routes selected events into these per-source tables.
//
// The `_CL` suffix is appended by this template. ARM does NOT add it automatically
// (only the Azure portal does), so pass the bare name, e.g. `Firewall` -> `Firewall_CL` (example).
// A name that already ends in `_CL` is accepted as-is.
//
// Deploy at resource group scope (the workspace's resource group):
//   az deployment group create -g <rg> -f syslog-datalake-table.bicep -p syslog-datalake-table.bicepparam
// =====================================================================================

targetScope = 'resourceGroup'

@description('Name of the existing Log Analytics workspace (Sentinel-enabled).')
param workspaceName string

@description('Custom table name WITHOUT the `_CL` suffix (it is appended automatically). Letters, digits and underscores only.')
@minLength(1)
@maxLength(60)
param tableName string

@description('Table plan. `Auxiliary` = Sentinel Data Lake tier (default). `Analytics` / `Basic` for other tiers.')
@allowed([
  'Auxiliary'
  'Analytics'
  'Basic'
])
param plan string = 'Auxiliary'

@description('Total retention in days (4-4383). Omit for table/workspace default. Data Lake allows 30-730 or yearly steps (1095, 1460, ... 4383).')
@minValue(4)
@maxValue(4383)
param totalRetentionInDays int?

@description('Analytics (interactive) retention in days. Only applied for plan `Analytics`; read-only for Auxiliary/Basic. Omit for workspace default.')
@minValue(4)
@maxValue(730)
param analyticsRetentionInDays int?

// -------------------------------------------------------------------------------------
// Name handling: append `_CL` unless already present
// -------------------------------------------------------------------------------------
var fullTableName = endsWith(toLower(tableName), '_cl') ? tableName : '${tableName}_CL'

// -------------------------------------------------------------------------------------
// Syslog schema (from built-in `Syslog` table).
// Excluded on purpose (reserved / system-managed, not allowed in custom tables):
//   TenantId, Type, _BilledSize, _IsBillable, _ResourceId, _SubscriptionId
// Syslog has no `dynamic` or `bool` columns, so no Data Lake type conversion is needed.
// -------------------------------------------------------------------------------------
var syslogColumns = [
  { name: 'TimeGenerated', type: 'dateTime' }
  { name: 'CollectorHostName', type: 'string' }
  { name: 'Computer', type: 'string' }
  { name: 'EventTime', type: 'dateTime' }
  { name: 'Facility', type: 'string' }
  { name: 'HostIP', type: 'string' }
  { name: 'HostName', type: 'string' }
  { name: 'ProcessID', type: 'int' }
  { name: 'ProcessName', type: 'string' }
  { name: 'SeverityLevel', type: 'string' }
  { name: 'SourceSystem', type: 'string' }
  { name: 'SyslogMessage', type: 'string' }
]

resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  name: workspaceName
}

resource table 'Microsoft.OperationalInsights/workspaces/tables@2025-07-01' = {
  parent: workspace
  #disable-next-line BCP334 // fullTableName always has >= 4 chars (name + '_CL')
  name: fullTableName
  properties: {
    plan: plan
    schema: {
      name: fullTableName
      description: 'Per-source Syslog table (clone of the Syslog schema).'
      columns: syslogColumns
    }
    totalRetentionInDays: totalRetentionInDays
    // retentionInDays is read-only for Auxiliary/Basic -> only send it for Analytics
    retentionInDays: plan == 'Analytics' ? analyticsRetentionInDays : null
  }
}

@description('Full table name incl. `_CL` suffix.')
output tableName string = table.name

@description('Value to use as `outputStream` in the DCR dataFlow.')
output outputStream string = 'Custom-${table.name}'
