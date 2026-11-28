param(
 [Parameter(Mandatory=$true)][string]$TargetAsar,
 [Parameter(Mandatory=$true)][string]$BackupManifest,
 [Parameter(Mandatory=$true)][string]$ExpectedCurrentSha256,
 [switch]$Execute,
 [switch]$TestMode
)
$ErrorActionPreference='Stop'
function Sha([string]$path){
 return (Get-FileHash -LiteralPath $path -Algorithm SHA256).Hash.ToLowerInvariant()
}
function RequireHash([string]$h,[string]$label){
 if($h -notmatch '^[0-9a-fA-F]{64}$'){throw ('Invalid {0} SHA256' -f $label)}
 return $h.ToLowerInvariant()
}
$target=[IO.Path]::GetFullPath($TargetAsar)
$manifestFile=[IO.Path]::GetFullPath($BackupManifest)
if(!(Test-Path -LiteralPath $target -PathType Leaf)){throw 'Target app.asar does not exist'}
if(!(Test-Path -LiteralPath $manifestFile -PathType Leaf)){throw 'Backup manifest does not exist'}
$m=Get-Content -LiteralPath $manifestFile -Raw -Encoding UTF8|ConvertFrom-Json
if(!$m.path -or !$m.hostVersion -or !$m.sha256){throw 'Incomplete backup manifest'}
$backup=[IO.Path]::GetFullPath([string]$m.path)
if(!(Test-Path -LiteralPath $backup -PathType Leaf)){throw 'Backup resource does not exist'}
$backupHash=RequireHash ([string]$m.sha256) 'backup manifest'
$currentExpected=RequireHash $ExpectedCurrentSha256 'expected current'
$actualBackup=Sha $backup
$actualCurrent=Sha $target
if($actualBackup -ne $backupHash){throw 'Backup SHA256 mismatch: refusing recovery'}
if($actualCurrent -ne $currentExpected){throw 'Target SHA256 mismatch: source changed; refusing recovery'}
if($actualBackup -eq $actualCurrent){Write-Output 'NOOP: target already matches backup';exit 0}
if($TestMode){
 $tempRoot=[IO.Path]::GetFullPath([IO.Path]::GetTempPath()).TrimEnd('\')
 if(!$target.StartsWith($tempRoot+[IO.Path]::DirectorySeparatorChar,[StringComparison]::OrdinalIgnoreCase)){
  throw 'TestMode target must be under system Temp'
 }
}else{
 $exe=Join-Path $env:LOCALAPPDATA 'Programs\antigravity\Antigravity.exe'
 $expectedTarget=Join-Path $env:LOCALAPPDATA 'Programs\antigravity\resources\app.asar'
 $expectedTarget=[IO.Path]::GetFullPath($expectedTarget)
 if(![string]::Equals($expectedTarget,$target,[StringComparison]::OrdinalIgnoreCase)){
  throw 'Production recovery target must be official Antigravity app.asar'
 }
 if(!(Test-Path -LiteralPath $exe -PathType Leaf)){throw 'Official Antigravity executable missing'}
 $version=(Get-Item -LiteralPath $exe).VersionInfo.FileVersion
 if([string]$m.hostVersion -ne $version){throw 'Backup version differs from current Antigravity version'}
 if(Get-Process *antigravity* -ErrorAction SilentlyContinue){
  throw 'Antigravity is running: exit manually before recovery'
 }
}
Write-Output ('HOST_VERSION='+$m.hostVersion)
Write-Output ('TARGET_SHA='+$actualCurrent)
Write-Output ('BACKUP_SHA='+$actualBackup)
Write-Output ('TARGET='+$target)
Write-Output ('BACKUP='+$backup)
if(!$Execute){Write-Output 'DRY_RUN_PASS: pass -Execute explicitly for atomic restoration';exit 0}
$stamp=(Get-Date -Format 'yyyyMMdd-HHmmss-fff')
$tmp=$target+'.acv-restore-tmp-'+$stamp
$quarantine=$target+'.acv-pre-restore-'+$stamp+'.bak'
if((Test-Path -LiteralPath $tmp) -or (Test-Path -LiteralPath $quarantine)){throw 'Unique staging path already exists'}
try{
 [IO.File]::Copy($backup,$tmp,$false)
 if((Sha $tmp) -ne $actualBackup){throw 'Staging SHA256 mismatch'}
 [IO.File]::Replace($tmp,$target,$quarantine)
 if((Sha $target) -ne $actualBackup){
  throw ('Post-replace SHA256 mismatch; previous target preserved at '+$quarantine)
 }
 Write-Output ('RESTORE_PASS; QUARANTINED_PREVIOUS='+$quarantine)
}catch{
 Write-Output ('RECOVERY_ERROR='+$_.Exception.Message)
 throw
}finally{
 if(Test-Path -LiteralPath $tmp){Remove-Item -LiteralPath $tmp -ErrorAction SilentlyContinue}
}
