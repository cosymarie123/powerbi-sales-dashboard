param([string]$Server = "localhost")

$dataPath = Join-Path $PSScriptRoot "archive"
sqlcmd -S $Server -E -i "$PSScriptRoot\sql\load_staging.sql" -v DataPath="$dataPath"