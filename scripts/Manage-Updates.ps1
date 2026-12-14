param(
 [ValidateSet('Check','Apply','DryRun')][string]$Mode='Check',
 [string]$Root=(Split-Path -Parent $PSScriptRoot),
 [switch]$ApproveInstall
)
$ErrorActionPreference='Stop'
$Origin='https://github.com/elviscjn-cjn/antigravity-context-viewer.git'
$ClientDir=Join-Path $env:LOCALAPPDATA 'Programs\antigravity'
$Exe=Join-Path $ClientDir 'Antigravity.exe'
$Asar=Join-Path $ClientDir 'resources\app.asar'
$StateDir=if($env:AG_METER_STATE_DIR){$env:AG_METER_STATE_DIR}else{Join-Path $env:LOCALAPPDATA 'AntigravityContextMeter'}
$InstallManifest=Join-Path $StateDir 'installation.json'
$UpdatesDir=Join-Path $Root 'updates'
. (Join-Path $PSScriptRoot 'Network-Git.ps1')
function Hash([string]$p){(Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function SafeCommand([string]$file,[string[]]$arguments,[string]$cwd){
 Push-Location $cwd
 try{
  # Git writes normal progress such as "Cloning into ..." to stderr.
  # With ErrorActionPreference=Stop, PowerShell can promote that stderr
  # record to a terminating error even when the native process exits 0.
  # Merge stderr into captured output and decide success only by exit code.
  $previousErrorActionPreference=$ErrorActionPreference
  try{
   # Windows PowerShell may still promote native stderr records before 2>&1
   # can merge them. Temporarily keep them non-terminating; exit code remains
   # the sole success/failure signal for the native command.
   $ErrorActionPreference='Continue'
   $nativeOutput=@(& $file @arguments 2>&1)
   $exitCode=$LASTEXITCODE
  }finally{$ErrorActionPreference=$previousErrorActionPreference}
  if($exitCode -ne 0){
   $detail=($nativeOutput|Out-String).Trim()
   throw ("Command failed ({0}): {1} {2}`n{3}" -f $exitCode,$file,($arguments -join ' '),$detail)
  }
  return $nativeOutput
 }finally{Pop-Location}
}
function GetReleaseInfo {
 try{
  $raw=@(Invoke-ACVGit @('ls-remote','--tags',$Origin,'refs/tags/v*') $Root 'tags')
 }catch{
  Write-Host 'Git 标签查询暂不可用，尝试官方 GitHub API。'
  try{return Get-ACVApiTags}catch{throw ('无法验证 GitHub 稳定版标签：'+$_.Exception.Message)}
 }
 $tags=@{}
 foreach($line in $raw){
  if($line -notmatch '^([0-9a-f]{40})\s+refs/tags/(v[0-9]+\.[0-9]+\.[0-9]+)(\^\{\})?$'){continue}
  $tag=$Matches[2]
  if(!$tags.ContainsKey($tag)){$tags[$tag]=@{tag=$tag;object='';commit=''}}
  if($Matches[3]){$tags[$tag].commit=$Matches[1]}else{$tags[$tag].object=$Matches[1]}
 }
 $all=@($tags.Values|Where-Object{$_.object}|ForEach-Object {
  [pscustomobject]@{Tag=$_.tag;Version=[version]($_.tag.Substring(1));Commit=if($_.commit){$_.commit}else{$_.object}}
 })
 if(!$all.Count){throw '远端没有符合 vX.Y.Z 的稳定发布标签'}
 return $all|Sort-Object Version -Descending|Select-Object -First 1
}
function GetClientState {
 if(!(Test-Path $Exe) -or !(Test-Path $Asar)){throw '未找到官方 Antigravity 安装文件'}
 $v=(Get-Item $Exe).VersionInfo.FileVersion
 if($v -notmatch '^\d+\.\d+\.\d+$'){throw '无法识别 Antigravity 客户端版本'}
 $manifest=if(Test-Path $InstallManifest){Get-Content $InstallManifest -Raw -Encoding UTF8|ConvertFrom-Json}else{$null}
 return [pscustomobject]@{Version=$v;Sha=(Hash $Asar);Manifest=$manifest}
}
function GetCleanBase($clientState){
 $m=$clientState.Manifest
 if($m -and $m.version -eq $clientState.Version -and $m.patchedSha256 -eq $clientState.Sha){
  $backup=Join-Path (Join-Path $Root 'backups') (Join-Path $clientState.Version ('baseline-'+$m.originalSha256+'.asar'))
  if(!(Test-Path $backup) -or (Hash $backup) -ne $m.originalSha256){throw '当前版本的原始快照缺失或校验失败，禁止更新'}
  return [pscustomobject]@{Path=$backup;Sha=[string]$m.originalSha256;Mode='patched'}
 }
 if($m -and $m.version -eq $clientState.Version -and $m.originalSha256 -eq $clientState.Sha){
  return [pscustomobject]@{Path=$Asar;Sha=$clientState.Sha;Mode='unpatched'}
 }
 if($m -and $m.version -ne $clientState.Version){
  $backup=Join-Path (Join-Path $Root 'backups') (Join-Path $clientState.Version ('baseline-'+$clientState.Sha+'.asar'))
  if(Test-Path -LiteralPath $backup){
   if((Hash $backup) -ne $clientState.Sha){throw '新版客户端已有备份，但 SHA256 异常'}
   return [pscustomobject]@{Path=$backup;Sha=$clientState.Sha;Mode='host-updated-backed-up'}
  }
  Write-Host '检测到 Antigravity 客户端版本变化；仅将当前新版 ASAR 用于隔离兼容性测试。正式安装前将单独确认原版来源并创建备份。'
  return [pscustomobject]@{Path=$Asar;Sha=$clientState.Sha;Mode='host-updated-unregistered'}
 }
 if(!$m){return [pscustomobject]@{Path=$Asar;Sha=$clientState.Sha;Mode='host-updated-unregistered'}}
 throw 'ASAR 与安装清单不匹配，拒绝更新并保留客户端现状'
}
function VerifySource($dir,$tag,$commit){
 if(!(Test-Path (Join-Path $dir 'cli.js'))){throw '更新候选缺少 CLI'}
 if(Test-Path (Join-Path $dir '.git')){
  $origin=(& git -C $dir remote get-url origin|Out-String).Trim()
  $head=(& git -C $dir rev-parse HEAD|Out-String).Trim()
  $dirty=@(& git -C $dir status --porcelain|Where-Object{$_ -ne '?? validation.json'})
  if($origin -ne $Origin -or $head -ne $commit -or $dirty.Count -gt 0){throw '源码来源、提交或清洁状态与远端版本不一致'}
 }else{
  $proofPath=Join-Path $dir 'source-provenance.json'
  $treePath=Join-Path $dir 'source-tree.json'
  if(!(Test-Path $proofPath) -or !(Test-Path $treePath)){throw '缺少 Git 记录与已验证的 GitHub 源码证明'}
  $proof=Get-Content $proofPath -Raw -Encoding UTF8|ConvertFrom-Json
  if($proof.origin -ne $Origin -or $proof.tag -ne $tag -or $proof.commit -ne $commit -or $proof.method -ne 'github-archive-verified-git-blobs'){throw '源码来源证明不匹配'}
  $tree=Get-Content $treePath -Raw -Encoding UTF8|ConvertFrom-Json
  Assert-ACVTree $dir $tree
 }
 $pkg=Get-Content (Join-Path $dir 'package.json') -Raw -Encoding UTF8|ConvertFrom-Json
 if($pkg.version -ne $tag.Substring(1)){throw '代码版本与稳定标签不一致'}
 # Validate the public CLI, not the upstream internal folder layout.
 SafeCommand node @('--check','cli.js') $dir |Out-Null
}
function StageRelease($release,$base,[bool]$persist){
 $dir=if($persist){Join-Path $UpdatesDir ($release.Tag+'-'+$release.Commit.Substring(0,12))}else{Join-Path $env:TEMP ('acv-update-smoke-'+[guid]::NewGuid().ToString('N'))}
 if(Test-Path $dir){
  $recordPath=Join-Path $dir 'validation.json'
  if(!(Test-Path $recordPath)){throw '更新目录已存在但无验证记录，拒绝覆盖'}
  $record=Get-Content $recordPath -Raw|ConvertFrom-Json
  if($record.tag -ne $release.Tag -or $record.commit -ne $release.Commit -or $record.hostVersion -ne $client.Version -or $record.baseSha256 -ne $base.Sha){throw '缓存候选版本或宿主哈希与当前不一致'}
  VerifySource $dir $release.Tag $release.Commit
  return $dir
 }
 $parent=Split-Path $dir -Parent
 if(!(Test-Path $parent)){New-Item -ItemType Directory -Path $parent -Force|Out-Null}
 $cloneCreated=$false
 try{
  try{
   Invoke-ACVGit @('clone','--depth','1','--branch',$release.Tag,'--single-branch','--no-tags',$Origin,$dir) $Root 'clone' $dir|Out-Null
   $cloneCreated=$true
  }catch{
   Write-Host 'Git 克隆未成功，尝试 GitHub 官方源码归档及逐文件 Git 哈希校验。'
   Import-ACVVerifiedArchive $release.Commit $release.Tag $dir
   $cloneCreated=$true
  }
  VerifySource $dir $release.Tag $release.Commit
  $sandbox=Join-Path $env:TEMP ('acv-vfy-'+[guid]::NewGuid().ToString('N').Substring(0,8))
  $testAsar=Join-Path $sandbox 'resources\app.asar'
  $testState=Join-Path $sandbox 'state'
  $oldState=$env:AG_METER_STATE_DIR
  $oldAppData=$env:APPDATA
  $oldLocalAppData=$env:LOCALAPPDATA
  $oldHome=$env:HOME
  $oldUserProfile=$env:USERPROFILE
  $oldHomeDrive=$env:HOMEDRIVE
  $oldHomePath=$env:HOMEPATH
  $oldTestMode=$env:AG_METER_TEST_MODE
  try{
   New-Item -ItemType Directory -Path (Split-Path $testAsar -Parent) -Force|Out-Null
   New-Item -ItemType Directory -Path $testState -Force|Out-Null
   [IO.File]::Copy($base.Path,$testAsar,$false)
   # The ASAR header refers to unpacked files; copy the sidecar for the sandbox.
   # This preserves the upstream per-file integrity verification.
   $unpackedSource=$base.Path+'.unpacked'
   $installedUnpacked=$Asar+'.unpacked'
   if(!(Test-Path -LiteralPath $unpackedSource) -and (Test-Path -LiteralPath $installedUnpacked)){
    $unpackedSource=$installedUnpacked
   }
   if(Test-Path -LiteralPath $unpackedSource){
    & robocopy.exe $unpackedSource ($testAsar+'.unpacked') /E /NFL /NDL /NJH /NJS /NC /NS /NP | Out-Null
    if($LASTEXITCODE -gt 7){throw '隔离测试复制解包资源失败，拒绝继续安装'}
   }
   if((Hash $testAsar) -ne $base.Sha){throw '隔离原始文件校验失败'}
   $env:AG_METER_STATE_DIR=$testState
   $env:APPDATA=Join-Path $sandbox 'appdata'
   $env:LOCALAPPDATA=Join-Path $sandbox 'localappdata'
   $env:USERPROFILE=Join-Path $sandbox 'userprofile'
   $env:HOME=$env:USERPROFILE
   $env:HOMEDRIVE=[IO.Path]::GetPathRoot($env:USERPROFILE).TrimEnd([char]92)
   $env:HOMEPATH=$env:USERPROFILE.Substring($env:HOMEDRIVE.Length)
   $env:AG_METER_TEST_MODE='1'
   foreach($folder in @($env:APPDATA,$env:LOCALAPPDATA,$env:USERPROFILE)){
    New-Item -ItemType Directory -Path $folder -Force|Out-Null
   }
   SafeCommand node @('cli.js','check','--path',$testAsar) $dir | Out-Null
   SafeCommand node @('cli.js','install','--path',$testAsar,'--disk-only') $dir | Out-Null
   SafeCommand node @('cli.js','chinese:enable','--path',$testAsar) $dir | Out-Null
   $testManifestPath=Join-Path $testState 'installation.json'
   if(!(Test-Path $testManifestPath)){throw '隔离安装缺少安装清单'}
   $tm=Get-Content $testManifestPath -Raw -Encoding UTF8|ConvertFrom-Json
   if($tm.version -ne $client.Version -or $tm.originalSha256 -ne $base.Sha -or $tm.patchedSha256 -ne (Hash $testAsar) -or [int]$tm.originalFilesVerified -le 0){throw '隔离安装版本、哈希或原文件校验失败'}
   $modules=Get-Content (Join-Path $testState 'modules.json') -Raw -Encoding UTF8|ConvertFrom-Json
   if(!$modules.modules.chinese.enabled -or $modules.modules.chinese.language -ne 'zh-CN'){throw '隔离汉化配置未启用'}
   $record=[ordered]@{schema=1;tag=$release.Tag;commit=$release.Commit;origin=$Origin;hostVersion=$client.Version;baseSha256=$base.Sha;validatedAt=(Get-Date -Format o);method='isolated-check-and-disk-install-enable-chinese';screenVerification='not-tested';compatibilityNote='Structural smoke test only, full host UI compatibility requires restart verification'}
   $record|ConvertTo-Json -Depth 5 | Set-Content (Join-Path $dir 'validation.json') -Encoding UTF8
   Write-Host ('隔离预检通过：'+$release.Tag+' / '+$client.Version)
  }finally{
   $env:AG_METER_STATE_DIR=$oldState
   $env:APPDATA=$oldAppData
   $env:LOCALAPPDATA=$oldLocalAppData
   $env:HOME=$oldHome
   $env:USERPROFILE=$oldUserProfile
   $env:HOMEDRIVE=$oldHomeDrive
   $env:HOMEPATH=$oldHomePath
   $env:AG_METER_TEST_MODE=$oldTestMode
   Remove-Item -LiteralPath $sandbox -Recurse -Force -ErrorAction SilentlyContinue
  }
  return $dir
 }catch{
  if($cloneCreated -and (Test-Path $dir)){Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue}
  throw
 }
}
function ApplyRelease($release,$dir,$base,$clientState){
 if(Get-Process *antigravity* -ErrorAction SilentlyContinue){throw '请先手动完全退出 Antigravity（包括托盘），不会自动结束进程'}
 $m=$clientState.Manifest
 if($clientState.Version -ne $client.Version -or (Hash $Asar) -ne $clientState.Sha){throw '安装前发现客户端或资源变化，已停止'}
 $confirmation=if($ApproveInstall){'INSTALL-'+$release.Tag}else{Read-Host ('即将把 '+$release.Tag+' 安装到 Antigravity '+$clientState.Version+'；输入 INSTALL-'+$release.Tag+' 确认')}
 # Normalize only surrounding console whitespace; token comparison remains case-sensitive.
 $confirmation=([string]$confirmation).Trim()
 if($confirmation -cne ('INSTALL-'+$release.Tag)){throw '未确认更新安装，未改动客户端'}
 if($base.Mode -eq 'host-updated-unregistered'){
  $original=(Read-Host ('确认新版 Antigravity '+$clientState.Version+' 的当前 ASAR 来自官方更新且未修改，请输入 ORIGINAL-'+$clientState.Version)).Trim()
  if($original -cne ('ORIGINAL-'+$clientState.Version)){throw '未确认新版原版来源，拒绝安装'}
  if((Hash $Asar) -ne $clientState.Sha){throw '确认期间 ASAR 已变化，拒绝安装'}
  $backupDir=Join-Path (Join-Path $Root 'backups') $clientState.Version
  if(!(Test-Path $backupDir)){New-Item -ItemType Directory -Path $backupDir -Force|Out-Null}
  $backup=Join-Path $backupDir ('baseline-'+$clientState.Sha+'.asar')
  if(!(Test-Path -LiteralPath $backup)){[IO.File]::Copy($Asar,$backup,$false)}
  if((Hash $backup) -ne $clientState.Sha){throw '新版原版备份失败或哈希不一致'}
  $backupMeta=Join-Path $backupDir ('baseline-'+$clientState.Sha+'.json')
  if(!(Test-Path $backupMeta)){
   [ordered]@{hostVersion=$clientState.Version;sha256=$clientState.Sha;path=$backup;capturedAt=(Get-Date -Format o);source='confirmed-current-client';officialOriginalConfirmed=$false;userConfirmedOriginal=$true}|ConvertTo-Json|Set-Content $backupMeta -Encoding UTF8
  }
  $base.Path=$backup
 }
 $captureDir=Join-Path $UpdatesDir 'rollback-snapshots'
 if(!(Test-Path $captureDir)){New-Item -ItemType Directory -Path $captureDir -Force|Out-Null}
 $stamp=Get-Date -Format 'yyyyMMdd-HHmmss-fff'
 $pre=Join-Path $captureDir ('pre-'+$clientState.Version+'-'+$stamp+'.asar')
 $preMeta=Join-Path $captureDir ('pre-'+$clientState.Version+'-'+$stamp+'.installation.json')
 $preModules=Join-Path $captureDir ('pre-'+$clientState.Version+'-'+$stamp+'.modules.json')
 [IO.File]::Copy($Asar,$pre,$false)
 if((Hash $pre) -ne $clientState.Sha){throw '更新前资源快照校验失败'}
 if(Test-Path $InstallManifest){Copy-Item $InstallManifest $preMeta}
 $mp=Join-Path $StateDir 'modules.json'
 if(Test-Path $mp){Copy-Item $mp $preModules}
 try{
  SafeCommand node @('cli.js','install','--disk-only','--backup',$base.Path) $dir
  SafeCommand node @('cli.js','chinese:enable') $dir
  $actual=Hash $Asar
  $next=Get-Content $InstallManifest -Raw -Encoding UTF8|ConvertFrom-Json
  $mods=Get-Content $mp -Raw -Encoding UTF8|ConvertFrom-Json
  if($next.version -ne $clientState.Version -or $next.originalSha256 -ne $base.Sha -or $next.patchedSha256 -ne $actual -or $next.meterVersion -ne $release.Tag.Substring(1) -or !$mods.modules.chinese.enabled -or $mods.modules.chinese.language -ne 'zh-CN' -or [IO.Path]::GetFullPath($next.installerDir) -ne [IO.Path]::GetFullPath($dir)){throw '更新安装返回后校验失败'}
  Write-Output ('安装更新成功：'+$release.Tag+'，原始备份保留。请手动重启 Antigravity 查看中文界面')
  Write-Output ('安装前回退快照：'+$pre)
 }catch{
  Write-Output ('更新安装失败：'+$_.Exception.Message+'，尝试恢复更新前快照')
  if(Get-Process *antigravity* -ErrorAction SilentlyContinue){throw '客户端在安装过程中启动，禁止自动回退以免误覆盖；保留快照'}
  $tmp=$Asar+'.acv-upgrade-stage-'+$stamp
  $quarantine=$Asar+'.acv-upgrade-failed-'+$stamp+'.bak'
  [IO.File]::Copy($pre,$tmp,$false)
  if((Hash $tmp) -ne $clientState.Sha){throw '回退副本校验失败；保留原资源及快照'}
  [IO.File]::Replace($tmp,$Asar,$quarantine)
  if((Hash $Asar) -ne $clientState.Sha){throw '更新回退后哈希异常，需人工处理'}
  if(Test-Path $preMeta){Copy-Item $preMeta $InstallManifest -Force}else{Remove-Item $InstallManifest -Force -ErrorAction SilentlyContinue}
  if(Test-Path $preModules){Copy-Item $preModules $mp -Force}else{Remove-Item $mp -Force -ErrorAction SilentlyContinue}
  throw '更新失败，已恢复更新前 ASAR 和安装配置（异常资源已隔离）'
 }
}
$client=GetClientState
$latest=GetReleaseInfo
$installed=if($client.Manifest -and $client.Manifest.meterVersion){[version]$client.Manifest.meterVersion}else{[version]'0.0.0'}
Write-Output ('Antigravity 客户端：'+$client.Version)
Write-Output ('当前增强插件：'+$installed)
Write-Output ('上游最新稳定版：'+$latest.Tag+' @ '+$latest.Commit.Substring(0,12))
$hostChanged=[bool]($client.Manifest -and $client.Manifest.version -ne $client.Version)
$needsUpdate=$latest.Version -gt $installed
if($needsUpdate){Write-Output '在线更新：发现较新稳定版；安装前还需核对当前客户端兼容性'}
elseif($hostChanged){Write-Output '客户端已升级而增强安装记录仍属旧版；可尝试对当前稳定版做隔离兼容性检查'}
else{Write-Output '在线更新：没有较新稳定版本'}
if($Mode -eq 'Check'){return}
if($Mode -eq 'Apply' -and !$needsUpdate -and !$hostChanged){Write-Output '当前已是最新稳定版本，不需要安装更新。';return}
$base=GetCleanBase $client
$dir=StageRelease $latest $base ($Mode -eq 'Apply')
if($Mode -eq 'DryRun'){Write-Output '离线安装路径验证通过；没有修改正式客户端。';Remove-Item -LiteralPath $dir -Recurse -Force -ErrorAction SilentlyContinue;return}
ApplyRelease $latest $dir $base $client
