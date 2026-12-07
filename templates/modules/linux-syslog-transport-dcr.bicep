// =====================================================================================
// Helper module - deploys a Linux DCR with a syslog-transport data source.
// Shared by Syslog (stream Microsoft-Syslog) and CEF (stream Microsoft-CommonSecurityLog).
// Do not deploy directly; use ../syslog-tiering-dcr.bicep or ../cef-tiering-dcr.bicep.
//
// Exists only so the DCR location can be taken from the workspace at deployment time
// (Bicep does not allow runtime values for a resource's `location` in the same file,
// but does allow them as module parameters).
// =====================================================================================

targetScope = 'resourceGroup'

param dcrName string
param location string
param workspaceResourceId string
param destinationName string
param sourceStream string
param facilityNames string[]
param logLevels string[]
param dataFlows object[]

resource dcr 'Microsoft.Insights/dataCollectionRules@2024-03-11' = {
  name: dcrName
  location: location
  kind: 'Linux'
  properties: {
    dataSources: {
      syslog: [
        {
          name: 'sysLogsDataSource'
          streams: [sourceStream]
          facilityNames: facilityNames
          logLevels: logLevels
        }
      ]
    }
    destinations: {
      logAnalytics: [
        {
          name: destinationName
          workspaceResourceId: workspaceResourceId
        }
      ]
    }
    dataFlows: dataFlows
  }
}

output dcrId string = dcr.id
output dcrName string = dcr.name
output location string = dcr.location
