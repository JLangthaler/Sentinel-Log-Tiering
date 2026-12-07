// =====================================================================================
// Microsoft Sentinel CEF tiering - Step 2 of 2: DCR splitting Analytics / Data Lake
//
// One DCR collects CEF (Common Event Format via AMA) and fans it out:
//   - Analytics tier : built-in `CommonSecurityLog` table (Microsoft-CommonSecurityLog),
//                      filtered by `cefTransformKql`
//   - Data Lake tier : one dataFlow per source into `Custom-<TableName>_CL`, filtered per flow
//
// PREREQUISITE: every custom table referenced below must already exist
// (deploy cef-datalake-table.bicep first), otherwise DCR validation fails.
//
// Adding another source = one new entry in `dataLakeFlows` (see below).
//
// CEF and Syslog arrive on the same collector. Use different facilities for the CEF DCR and
// the Syslog DCR, or drop CEF from BOTH Syslog flows (Analytics and Data Lake)
// (`ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0"`), otherwise
// messages are ingested twice (CommonSecurityLog + Syslog). The CEF stream itself drops
// non-CEF messages, so no filter is needed on this side.
//
// Deploy:
//   az deployment group create -g <rg> -f cef-tiering-dcr.bicep -p cef-tiering-dcr.bicepparam
// Association to the CEF collector VM/Arc machine is NOT part of this template.
// =====================================================================================

targetScope = 'resourceGroup'

@description('Name of the data collection rule.')
param dcrName string = 'dcr-cef-datalaketiering'

@description('Full resource ID of the Log Analytics workspace. The DCR is created in the workspace\'s region (required by Azure Monitor).')
param workspaceResourceId string

@description('transformKql for the built-in CommonSecurityLog table (Analytics tier). Defines what STAYS in Analytics. Must start with `source`.')
param cefTransformKql string

@description('transformKql for the custom Data Lake table. Defines what goes INTO Data Lake. Must start with `source`.')
param customTableTransformKql string

@description('Custom table name WITHOUT `_CL` (appended automatically). Must match a table created with cef-datalake-table.bicep.')
param customTableName string

// Syslog facility / log level vocabulary accepted by the DCR (Azure Monitor Agent).
// CEF uses syslog as transport, so the CEF data source filters on the same values.
type syslogFacility = 'alert' | 'audit' | 'auth' | 'authpriv' | 'clock' | 'cron' | 'daemon' | 'ftp' | 'kern' | 'local0' | 'local1' | 'local2' | 'local3' | 'local4' | 'local5' | 'local6' | 'local7' | 'lpr' | 'mail' | 'news' | 'nopri' | 'ntp' | 'syslog' | 'user' | 'uucp'
type syslogLogLevel = 'Debug' | 'Info' | 'Notice' | 'Warning' | 'Error' | 'Critical' | 'Alert' | 'Emergency'

@description('Syslog facilities the CEF devices send on. Required - keep them disjoint from the Syslog DCR\'s facilities to avoid duplicates.')
@minLength(1)
param facilityNames syslogFacility[]

@description('Syslog log levels (severities) to collect. Note: each level is collected explicitly, i.e. `Warning` alone does NOT include higher severities.')
@minLength(1)
param logLevels syslogLogLevel[]

// -------------------------------------------------------------------------------------
// Constants
// -------------------------------------------------------------------------------------
var sourceStream = 'Microsoft-CommonSecurityLog'
var laDestinationName = 'la-sentinel'

// -------------------------------------------------------------------------------------
// Data Lake flows - ONE ENTRY PER CUSTOM TABLE
//
// To add a source, create its table first (cef-datalake-table.bicep), then append
// an entry below. Example (table name and filter are placeholders - adjust to your data):
//
//   {
//     tableName: 'PaloAltoTraffic'                       // -> Custom-PaloAltoTraffic_CL
//     transformKql: 'source | where DeviceVendor == "Palo Alto Networks" and Activity == "TRAFFIC"'
//   }
//
// Remember to exclude the same data from `cefTransformKql` if it should NOT also
// land in the Analytics tier (otherwise it is ingested into both tiers).
// -------------------------------------------------------------------------------------
type dataLakeFlow = {
  @description('Custom table name, with or without `_CL` suffix.')
  tableName: string
  @description('Transformation selecting the rows for this table. Must start with `source`.')
  transformKql: string
}

var dataLakeFlows dataLakeFlow[] = [
  {
    tableName: customTableName
    transformKql: customTableTransformKql
  }
  // --- append additional sources below ---
]

// -------------------------------------------------------------------------------------
// Workspace lookup - the DCR must live in the same region as its Log Analytics
// destination, which may differ from the resource group's region.
// Works for workspaces in other resource groups / subscriptions as well.
// -------------------------------------------------------------------------------------
resource workspace 'Microsoft.OperationalInsights/workspaces@2023-09-01' existing = {
  scope: resourceGroup(split(workspaceResourceId, '/')[2], split(workspaceResourceId, '/')[4])
  name: last(split(workspaceResourceId, '/'))
}

// -------------------------------------------------------------------------------------
// Build dataFlows: 1x Analytics (CommonSecurityLog) + Nx Data Lake (Custom-*_CL)
// -------------------------------------------------------------------------------------
var analyticsFlow = {
  streams: [sourceStream]
  destinations: [laDestinationName]
  transformKql: cefTransformKql
  outputStream: sourceStream
}

var customFlows = map(dataLakeFlows, flow => {
  streams: [sourceStream]
  destinations: [laDestinationName]
  transformKql: flow.transformKql
  outputStream: 'Custom-${endsWith(toLower(flow.tableName), '_cl') ? flow.tableName : '${flow.tableName}_CL'}'
})

// Same helper module as the Syslog DCR: a Linux DCR with a syslog-transport data source.
// The stream (Microsoft-CommonSecurityLog) makes AMA parse the messages as CEF.
module dcr 'modules/linux-syslog-transport-dcr.bicep' = {
  name: '${dcrName}-deployment'
  params: {
    dcrName: dcrName
    location: workspace.location // DCR region = workspace region
    workspaceResourceId: workspace.id
    destinationName: laDestinationName
    sourceStream: sourceStream
    facilityNames: facilityNames
    logLevels: logLevels
    dataFlows: concat([analyticsFlow], customFlows)
  }
}

output dcrId string = dcr.outputs.dcrId
output dcrName string = dcr.outputs.dcrName
output dcrLocation string = dcr.outputs.location
output outputStreams string[] = map(customFlows, f => f.outputStream)
