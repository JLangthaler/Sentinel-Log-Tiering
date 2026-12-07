// All values in this template are placeholders and should be replaced with actual values for your environment before deployment.
using './syslog-tiering-dcr.bicep'

param dcrName = 'dcr-syslog-datalaketiering'
param workspaceResourceId = '/subscriptions/<subscription-id>/resourceGroups/<resource-group>/providers/Microsoft.OperationalInsights/workspaces/<workspace-name>'

// Syslog facilities to collect - remove the ones you don't need.
param facilityNames = [
  'alert'
  'audit'
  'auth'
  'authpriv'
  'clock'
  'cron'
  'daemon'
  'ftp'
  'kern'
  'local0'
  'local1'
  'local2'
  'local3'
  'local4'
  'local5'
  'local6'
  'local7'
  'lpr'
  'mail'
  'news'
  'nopri'
  'ntp'
  'syslog'
  'user'
  'uucp'
]

// Syslog severities to collect - list every level explicitly (no "minimum level" semantics).
// Example: 'Warning' and above = Warning, Error, Critical, Alert, Emergency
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
// EXAMPLE filters - replace with conditions matching your environment.
// Here: devices with hostnames starting with "fw-" go to Data Lake, everything else stays
// in Analytics. CEF events are dropped from BOTH Syslog flows (collected by the CEF connector
// instead) - only needed if Syslog and CEF arrive via the same collector.
// Both filters should be complementary, otherwise events land in both tiers (or neither).
// -------------------------------------------------------------------------------------

// Analytics tier (built-in Syslog table)
param syslogTransformKql = 'source | where HostName !startswith "fw-" | where ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0"'

// Data Lake tier (custom table created with syslog-datalake-table.bicep)
param customTableName = '<custom-table-name>' // example -> Custom-Firewall_CL
param customTableTransformKql = 'source | where HostName startswith "fw-" | where ProcessName !contains "CEF" and SyslogMessage !contains "CEF:0"'
