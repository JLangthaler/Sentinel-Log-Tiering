// All values in this template are placeholders and should be replaced with actual values for your environment before deployment.
using './cef-datalake-table.bicep'

param workspaceName = '<workspace-name>'

// Example table name - `_CL` is appended automatically (-> FortiGateTraffic_CL)
param tableName = '<custom-table-name>'

// Table plan (see https://learn.microsoft.com/azure/azure-monitor/logs/data-platform-logs#table-plans):
//   'Auxiliary' - "Auxiliary / Lake": Microsoft Sentinel Data Lake tier. Minimal ingestion cost, queries
//                 billed per GB scanned, slower queries, no alerts. For low-touch, verbose,
//                 audit/compliance data. Retention up to 12 years.
//   'Basic'     - Reduced ingestion cost, queries billed per GB scanned, simple log alerts only.
//                 For medium-touch troubleshooting / incident response data.
//   'Analytics' - Standard ingestion cost, queries included, full feature set (analytics rules,
//                 hunting, workbooks). For high-value data used in real-time detection.
// Note: plan changes are limited to one switch per table per week.
param plan = 'Auxiliary'

// Example retention - adjust to your requirements (Data Lake: 30-730 or yearly steps up to 4383)
param totalRetentionInDays = 365
