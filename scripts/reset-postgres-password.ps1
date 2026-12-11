# Resets the password of the PostgreSQL 18 "postgres" superuser on this machine.
# Run in PowerShell **as Administrator**:
#   powershell -ExecutionPolicy Bypass -File C:\Users\MyPc\Documents\trabaho_ug_asenso\scripts\reset-postgres-password.ps1
#
# What it does: backs up pg_hba.conf, temporarily allows local login without a password,
# sets the new password, then ALWAYS restores the original pg_hba.conf and restarts the service.

$ErrorActionPreference = 'Stop'
$pgRoot  = 'C:\Program Files\PostgreSQL\18'
$hba     = Join-Path $pgRoot 'data\pg_hba.conf'
$backup  = "$hba.bak-$(Get-Date -Format yyyyMMddHHmmss)"
$psql    = Join-Path $pgRoot 'bin\psql.exe'
$service = 'postgresql-x64-18'

$isAdmin = ([Security.Principal.WindowsPrincipal][Security.Principal.WindowsIdentity]::GetCurrent()).IsInRole(
  [Security.Principal.WindowsBuiltInRole]::Administrator)
if (-not $isAdmin) { Write-Host 'Please run this script in PowerShell opened as Administrator.' -ForegroundColor Red; exit 1 }

$p1 = Read-Host 'New postgres password' -AsSecureString
$p2 = Read-Host 'Type it again' -AsSecureString
$plain1 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p1))
$plain2 = [Runtime.InteropServices.Marshal]::PtrToStringBSTR([Runtime.InteropServices.Marshal]::SecureStringToBSTR($p2))
if ($plain1 -ne $plain2) { Write-Host 'Passwords do not match.' -ForegroundColor Red; exit 1 }
if ($plain1.Length -lt 8) { Write-Host 'Use at least 8 characters.' -ForegroundColor Red; exit 1 }

Copy-Item $hba $backup
Write-Host "Backed up pg_hba.conf to $backup"
try {
  # Temporarily trust local (127.0.0.1 / ::1) connections only.
  (Get-Content $hba) -replace '^(host\s+all\s+all\s+(127\.0\.0\.1/32|::1/128)\s+)\S+', '$1trust' | Set-Content $hba -Encoding ascii
  Restart-Service $service
  Start-Sleep -Seconds 3

  $escaped = $plain1.Replace("'", "''")
  & $psql -U postgres -h localhost -d postgres -w -c "ALTER USER postgres PASSWORD '$escaped';"
  if ($LASTEXITCODE -ne 0) { throw 'psql failed to change the password.' }
  Write-Host 'Password changed.' -ForegroundColor Green
}
finally {
  Copy-Item $backup $hba -Force
  Restart-Service $service
  Write-Host 'Original pg_hba.conf restored and service restarted (password login required again).'
}
