// =====================================================================================
// Microsoft Sentinel CEF tiering - Step 1 of 2: per-source Data Lake table
//
// Creates a custom Log Analytics table that clones the schema of the built-in
// `CommonSecurityLog` table (CEF via AMA). Deploy once per log source / product that
// should be stored in Data Lake (example names: `FortiGateTraffic`, `PaloAltoTraffic`).
//
// The built-in `CommonSecurityLog` table stays in the Analytics tier; the DCR from step 2
// (cef-tiering-dcr.bicep) routes selected events into these per-source tables.
//
// The `_CL` suffix is appended by this template. ARM does NOT add it automatically
// (only the Azure portal does), so pass the bare name, e.g. `FortiGateTraffic` -> `FortiGateTraffic_CL` (example).
// A name that already ends in `_CL` is accepted as-is.
//
// Deploy at resource group scope (the workspace's resource group):
//   az deployment group create -g <rg> -f cef-datalake-table.bicep -p cef-datalake-table.bicepparam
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
// CommonSecurityLog schema (from built-in `CommonSecurityLog` table, 157 columns, 2026-12).
// Excluded on purpose (reserved / system-managed, not allowed in custom tables):
//   TenantId, Type, _BilledSize, _IsBillable, _ResourceId, _SubscriptionId
// CommonSecurityLog has no `dynamic` or `bool` columns (only string, int, long, real,
// dateTime), so no Data Lake type conversion is needed. Column names and types must match
// the built-in table exactly, otherwise the DCR rejects the Data Lake flow.
// -------------------------------------------------------------------------------------
var cefColumns = [
  { name: 'TimeGenerated', type: 'dateTime' }
  { name: 'Activity', type: 'string' }
  { name: 'AdditionalExtensions', type: 'string' }
  { name: 'ApplicationProtocol', type: 'string' }
  { name: 'CollectorHostName', type: 'string' }
  { name: 'CommunicationDirection', type: 'string' }
  { name: 'Computer', type: 'string' }
  { name: 'DestinationDnsDomain', type: 'string' }
  { name: 'DestinationHostName', type: 'string' }
  { name: 'DestinationIP', type: 'string' }
  { name: 'DestinationMACAddress', type: 'string' }
  { name: 'DestinationNTDomain', type: 'string' }
  { name: 'DestinationPort', type: 'int' }
  { name: 'DestinationProcessId', type: 'int' }
  { name: 'DestinationProcessName', type: 'string' }
  { name: 'DestinationServiceName', type: 'string' }
  { name: 'DestinationTranslatedAddress', type: 'string' }
  { name: 'DestinationTranslatedPort', type: 'int' }
  { name: 'DestinationUserID', type: 'string' }
  { name: 'DestinationUserName', type: 'string' }
  { name: 'DestinationUserPrivileges', type: 'string' }
  { name: 'DeviceAction', type: 'string' }
  { name: 'DeviceAddress', type: 'string' }
  { name: 'DeviceCustomDate1', type: 'string' }
  { name: 'DeviceCustomDate1Label', type: 'string' }
  { name: 'DeviceCustomDate2', type: 'string' }
  { name: 'DeviceCustomDate2Label', type: 'string' }
  { name: 'DeviceCustomFloatingPoint1', type: 'real' }
  { name: 'DeviceCustomFloatingPoint1Label', type: 'string' }
  { name: 'DeviceCustomFloatingPoint2', type: 'real' }
  { name: 'DeviceCustomFloatingPoint2Label', type: 'string' }
  { name: 'DeviceCustomFloatingPoint3', type: 'real' }
  { name: 'DeviceCustomFloatingPoint3Label', type: 'string' }
  { name: 'DeviceCustomFloatingPoint4', type: 'real' }
  { name: 'DeviceCustomFloatingPoint4Label', type: 'string' }
  { name: 'DeviceCustomIPv6Address1', type: 'string' }
  { name: 'DeviceCustomIPv6Address1Label', type: 'string' }
  { name: 'DeviceCustomIPv6Address2', type: 'string' }
  { name: 'DeviceCustomIPv6Address2Label', type: 'string' }
  { name: 'DeviceCustomIPv6Address3', type: 'string' }
  { name: 'DeviceCustomIPv6Address3Label', type: 'string' }
  { name: 'DeviceCustomIPv6Address4', type: 'string' }
  { name: 'DeviceCustomIPv6Address4Label', type: 'string' }
  { name: 'DeviceCustomNumber1', type: 'int' }
  { name: 'DeviceCustomNumber1Label', type: 'string' }
  { name: 'DeviceCustomNumber2', type: 'int' }
  { name: 'DeviceCustomNumber2Label', type: 'string' }
  { name: 'DeviceCustomNumber3', type: 'int' }
  { name: 'DeviceCustomNumber3Label', type: 'string' }
  { name: 'DeviceCustomString1', type: 'string' }
  { name: 'DeviceCustomString1Label', type: 'string' }
  { name: 'DeviceCustomString2', type: 'string' }
  { name: 'DeviceCustomString2Label', type: 'string' }
  { name: 'DeviceCustomString3', type: 'string' }
  { name: 'DeviceCustomString3Label', type: 'string' }
  { name: 'DeviceCustomString4', type: 'string' }
  { name: 'DeviceCustomString4Label', type: 'string' }
  { name: 'DeviceCustomString5', type: 'string' }
  { name: 'DeviceCustomString5Label', type: 'string' }
  { name: 'DeviceCustomString6', type: 'string' }
  { name: 'DeviceCustomString6Label', type: 'string' }
  { name: 'DeviceDnsDomain', type: 'string' }
  { name: 'DeviceEventCategory', type: 'string' }
  { name: 'DeviceEventClassID', type: 'string' }
  { name: 'DeviceExternalID', type: 'string' }
  { name: 'DeviceFacility', type: 'string' }
  { name: 'DeviceInboundInterface', type: 'string' }
  { name: 'DeviceMacAddress', type: 'string' }
  { name: 'DeviceName', type: 'string' }
  { name: 'DeviceNtDomain', type: 'string' }
  { name: 'DeviceOutboundInterface', type: 'string' }
  { name: 'DevicePayloadId', type: 'string' }
  { name: 'DeviceProduct', type: 'string' }
  { name: 'DeviceTimeZone', type: 'string' }
  { name: 'DeviceTranslatedAddress', type: 'string' }
  { name: 'DeviceVendor', type: 'string' }
  { name: 'DeviceVersion', type: 'string' }
  { name: 'EndTime', type: 'dateTime' }
  { name: 'EventCount', type: 'int' }
  { name: 'EventOutcome', type: 'string' }
  { name: 'EventType', type: 'int' }
  { name: 'ExternalID', type: 'int' }
  { name: 'ExtID', type: 'string' }
  { name: 'FieldDeviceCustomNumber1', type: 'long' }
  { name: 'FieldDeviceCustomNumber2', type: 'long' }
  { name: 'FieldDeviceCustomNumber3', type: 'long' }
  { name: 'FileCreateTime', type: 'string' }
  { name: 'FileHash', type: 'string' }
  { name: 'FileID', type: 'string' }
  { name: 'FileModificationTime', type: 'string' }
  { name: 'FileName', type: 'string' }
  { name: 'FilePath', type: 'string' }
  { name: 'FilePermission', type: 'string' }
  { name: 'FileSize', type: 'int' }
  { name: 'FileType', type: 'string' }
  { name: 'FlexDate1', type: 'string' }
  { name: 'FlexDate1Label', type: 'string' }
  { name: 'FlexNumber1', type: 'int' }
  { name: 'FlexNumber1Label', type: 'string' }
  { name: 'FlexNumber2', type: 'int' }
  { name: 'FlexNumber2Label', type: 'string' }
  { name: 'FlexString1', type: 'string' }
  { name: 'FlexString1Label', type: 'string' }
  { name: 'FlexString2', type: 'string' }
  { name: 'FlexString2Label', type: 'string' }
  { name: 'IndicatorThreatType', type: 'string' }
  { name: 'LogSeverity', type: 'string' }
  { name: 'MaliciousIP', type: 'string' }
  { name: 'MaliciousIPCountry', type: 'string' }
  { name: 'MaliciousIPLatitude', type: 'real' }
  { name: 'MaliciousIPLongitude', type: 'real' }
  { name: 'Message', type: 'string' }
  { name: 'OldFileCreateTime', type: 'string' }
  { name: 'OldFileHash', type: 'string' }
  { name: 'OldFileID', type: 'string' }
  { name: 'OldFileModificationTime', type: 'string' }
  { name: 'OldFileName', type: 'string' }
  { name: 'OldFilePath', type: 'string' }
  { name: 'OldFilePermission', type: 'string' }
  { name: 'OldFileSize', type: 'int' }
  { name: 'OldFileType', type: 'string' }
  { name: 'OriginalLogSeverity', type: 'string' }
  { name: 'ProcessID', type: 'int' }
  { name: 'ProcessName', type: 'string' }
  { name: 'Protocol', type: 'string' }
  { name: 'Reason', type: 'string' }
  { name: 'ReceiptTime', type: 'string' }
  { name: 'ReceivedBytes', type: 'long' }
  { name: 'RemoteIP', type: 'string' }
  { name: 'RemotePort', type: 'string' }
  { name: 'ReportReferenceLink', type: 'string' }
  { name: 'RequestClientApplication', type: 'string' }
  { name: 'RequestContext', type: 'string' }
  { name: 'RequestCookies', type: 'string' }
  { name: 'RequestMethod', type: 'string' }
  { name: 'RequestURL', type: 'string' }
  { name: 'SentBytes', type: 'long' }
  { name: 'SimplifiedDeviceAction', type: 'string' }
  { name: 'SourceDnsDomain', type: 'string' }
  { name: 'SourceHostName', type: 'string' }
  { name: 'SourceIP', type: 'string' }
  { name: 'SourceMACAddress', type: 'string' }
  { name: 'SourceNTDomain', type: 'string' }
  { name: 'SourcePort', type: 'int' }
  { name: 'SourceProcessId', type: 'int' }
  { name: 'SourceProcessName', type: 'string' }
  { name: 'SourceServiceName', type: 'string' }
  { name: 'SourceSystem', type: 'string' }
  { name: 'SourceTranslatedAddress', type: 'string' }
  { name: 'SourceTranslatedPort', type: 'int' }
  { name: 'SourceUserID', type: 'string' }
  { name: 'SourceUserName', type: 'string' }
  { name: 'SourceUserPrivileges', type: 'string' }
  { name: 'StartTime', type: 'dateTime' }
  { name: 'ThreatConfidence', type: 'string' }
  { name: 'ThreatDescription', type: 'string' }
  { name: 'ThreatSeverity', type: 'int' }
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
      description: 'Per-source CEF table (clone of the CommonSecurityLog schema).'
      columns: cefColumns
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
