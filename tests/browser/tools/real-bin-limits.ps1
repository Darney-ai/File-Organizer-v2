$v = Get-CimInstance Win32_Volume | Where-Object { $_.Name -eq 'C:\' }
$id = [regex]::Match([string]$v.DeviceID, '\{[0-9A-Fa-f-]{36}\}').Value
$max = (Get-ItemProperty -LiteralPath "Registry::HKEY_CURRENT_USER\Software\Microsoft\Windows\CurrentVersion\Explorer\BitBucket\Volume\$id").MaxCapacity
$limit = [long]$max * 1MB
$margin = [long][Math]::Max([Math]::Ceiling($limit * 0.2), 1GB)
"$limit $margin"
