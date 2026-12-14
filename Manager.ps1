param(
 [ValidateSet('Menu','Status','Modules','Check','Backup','Verify','Install','InstallUpdate','Chinese','English','Restore','Update','Recover','Emergency')]
 [string]$Action='Menu',
 [ValidateSet('installed','upstream','compat','release')][string]$Candidate='installed'
)
$ErrorActionPreference='Stop'
$Root=$PSScriptRoot
$Upstream=Join-Path $Root 'upstream'
$CandidateBaseCommit='c057717d1fc2cbe15ae0ce59287877d054eed4c2'
$ClientExe=Join-Path $env:LOCALAPPDATA 'Programs\antigravity\Antigravity.exe'
$ClientAsar=Join-Path $env:LOCALAPPDATA 'Programs\antigravity\resources\app.asar'
$BackupDir=Join-Path $Root 'backups'
$LogDir=Join-Path $Root 'logs'
$GateFile=Join-Path $Root 'config\compatibility-approval.json'
$TransactionFile=Join-Path $Root 'config\install-transaction.json'
$ExpectedTag='v0.9.3'
$ExpectedCommit=$CandidateBaseCommit
function SelectCandidate([string]$kind){
 if($kind -eq 'installed'){
  $manifest=Join-Path $env:LOCALAPPDATA 'AntigravityContextMeter\installation.json'
  if(Test-Path -LiteralPath $manifest){
   $item=Get-Content -LiteralPath $manifest -Raw -Encoding UTF8|ConvertFrom-Json
   $source=if($item.installerDir){[IO.Path]::GetFullPath([string]$item.installerDir)}else{''}
   if([string]::Equals($source,[IO.Path]::GetFullPath((Join-Path $Root 'compat-dev')),[StringComparison]::OrdinalIgnoreCase)){$kind='compat'}
   elseif([string]::Equals($source,[IO.Path]::GetFullPath((Join-Path $Root 'upstream')),[StringComparison]::OrdinalIgnoreCase)){$kind='upstream'}
   elseif($source.StartsWith(([IO.Path]::GetFullPath((Join-Path $Root 'updates'))).TrimEnd('\')+'\',[StringComparison]::OrdinalIgnoreCase)){
    $meta=Join-Path $source 'validation.json'
    if(!(Test-Path -LiteralPath $meta)){throw '已安装更新候选缺少验证记录，拒绝继续写入'}
    $record=Get-Content -LiteralPath $meta -Raw -Encoding UTF8|ConvertFrom-Json
    if($record.origin -ne 'https://github.com/elviscjn-cjn/antigravity-context-viewer.git' -or $record.tag -notmatch '^v\d+\.\d+\.\d+$' -or $record.commit -notmatch '^[0-9a-f]{40}$'){throw '更新候选验证记录异常'}
    $script:Upstream=$source
    $script:ExpectedTag=[string]$record.tag
    $script:ExpectedCommit=[string]$record.commit
    $script:Candidate='release'
    return
   }else{throw '当前安装来源不是受管理候选，请先核查来源，不自动切换到其他脚本'}
  }else{$kind='upstream'}
 }
 $script:Candidate=$kind
 if($kind -eq 'compat'){
  $script:Upstream=Join-Path $Root 'compat-dev'
  $script:ExpectedTag='v0.9.3-acv-p8'
  $script:ExpectedCommit='17f46b9d37e7ef293d061ded4f6c95af19309447'
 }else{
  $script:Upstream=Join-Path $Root 'upstream'
  $script:ExpectedTag='v0.9.3'
  $script:ExpectedCommit=$CandidateBaseCommit
 }
}
SelectCandidate $Candidate
foreach($dir in @($BackupDir,$LogDir,(Join-Path $Root 'config'))){if(!(Test-Path -LiteralPath $dir)){New-Item -ItemType Directory -Path $dir -Force|Out-Null}}
function Sha([string]$p){return (Get-FileHash -LiteralPath $p -Algorithm SHA256).Hash.ToLowerInvariant()}
function HostVersion(){if(!(Test-Path -LiteralPath $ClientExe)){throw '未找到 Antigravity.exe'};return (Get-Item -LiteralPath $ClientExe).VersionInfo.FileVersion}
function EnsureResources(){if(!(Test-Path -LiteralPath $ClientAsar)){throw '未找到 Antigravity app.asar'};if(!(Test-Path -LiteralPath (Join-Path $Upstream 'cli.js'))){throw '未找到锁定的上游源码'}}
function PLog([string]$message){$line=('{0} {1}' -f (Get-Date -Format o),$message);Add-Content -LiteralPath (Join-Path $LogDir 'manager.log') -Value $line -Encoding UTF8;Write-Host $message}
function RepoCheck(){
 if($Candidate -eq 'release' -and !(Test-Path (Join-Path $Upstream '.git'))){
  $proofPath=Join-Path $Upstream 'source-provenance.json'
  $treePath=Join-Path $Upstream 'source-tree.json'
  if(!(Test-Path $proofPath) -or !(Test-Path $treePath)){throw '当前候选缺少 Git 仓库和 GitHub 校验记录'}
  $proof=Get-Content $proofPath -Raw -Encoding UTF8|ConvertFrom-Json
  if($proof.origin -ne 'https://github.com/elviscjn-cjn/antigravity-context-viewer.git' -or
     $proof.commit -ne $ExpectedCommit -or $proof.tag -ne $ExpectedTag -or
     $proof.method -ne 'github-archive-verified-git-blobs'){throw '源码来源证明不匹配'}
  . (Join-Path $Root 'scripts\Network-Git.ps1')
  Assert-ACVTree $Upstream (Get-Content $treePath -Raw -Encoding UTF8|ConvertFrom-Json)
  return
 }
 $origin=(& git -C $Upstream remote get-url origin 2>$null|Out-String).Trim()
 $commit=(& git -C $Upstream rev-parse HEAD 2>$null|Out-String).Trim()
 if($LASTEXITCODE -ne 0 -or $origin -ne 'https://github.com/elviscjn-cjn/antigravity-context-viewer.git' -or $commit -ne $ExpectedCommit){throw ('源码来源或提交不匹配。origin={0}; HEAD={1}' -f $origin,$commit)}
 $changed=@(& git -C $Upstream status --porcelain)
 $unapproved=if($Candidate -eq 'compat'){@($changed)}elseif($Candidate -eq 'release'){@($changed|Where-Object{$_ -ne '?? validation.json'})}else{@($changed|Where-Object {$_ -notmatch '^ M RELEASE_NOTES\.md$'})}
 if($unapproved.Count -gt 0){throw ('上游源码存在未批准的改动，拒绝操作：'+($unapproved -join ', '))}
}
function InvokeCli([string[]]$arguments){
 EnsureResources;RepoCheck
 Push-Location $Upstream
 try{
  $safeCommand=[regex]::Replace([string]$arguments[0],'[^A-Za-z0-9_-]','-')
  $outfile=Join-Path $LogDir ('cli-{0}-{1}.log' -f $safeCommand,(Get-Date -Format 'yyyyMMdd-HHmmss-fff'))
  & node (Join-Path $Upstream 'cli.js') @arguments 2>&1 | Tee-Object -FilePath $outfile
  $ec=$LASTEXITCODE
  if($ec -ne 0){throw ('node cli.js {0} 退出码 {1}，日志 {2}' -f $arguments[0],$ec,$outfile)}
  return $outfile
 }finally{Pop-Location}
}
function AssertInstalledCandidate(){
 $mp=Join-Path $env:LOCALAPPDATA 'AntigravityContextMeter\installation.json'
 if(!(Test-Path -LiteralPath $mp -PathType Leaf)){throw '找不到正式安装清单，禁止用所选候选修改现有资源'}
 $m=Get-Content -LiteralPath $mp -Raw -Encoding UTF8|ConvertFrom-Json
 if($m.version -ne (HostVersion) -or !$m.originalSha256 -or !$m.installerDir){throw '正式安装清单不完整或版本不匹配'}
 $expected=[IO.Path]::GetFullPath($Upstream)
 $actual=[IO.Path]::GetFullPath([string]$m.installerDir)
 if(![string]::Equals($expected,$actual,[StringComparison]::OrdinalIgnoreCase)){
  throw ('所选候选与已安装版本来源不一致：当前已安装于 {0}；请切换至正确候选后操作' -f $actual)
 }
 return $m
}
function PluginStatus(){
 EnsureResources;RepoCheck
 $result=& node (Join-Path $Upstream 'cli.js') status 2>&1
 if($LASTEXITCODE -ne 0){throw ('上游 status 失败: '+($result|Out-String))}
 return ($result|Out-String|ConvertFrom-Json)
}
function GetSummary(){
 $v=HostVersion
 if(!(Test-Path -LiteralPath $ClientAsar)){throw '客户端资源文件不存在'}
 $h=Sha $ClientAsar
 $manifestPath=Join-Path $env:LOCALAPPDATA 'AntigravityContextMeter\installation.json'
 $cfgPath=Join-Path $env:LOCALAPPDATA 'AntigravityContextMeter\modules.json'
 $m=if(Test-Path -LiteralPath $manifestPath){Get-Content -LiteralPath $manifestPath -Raw -Encoding UTF8|ConvertFrom-Json}else{$null}
 $c=if(Test-Path -LiteralPath $cfgPath){Get-Content -LiteralPath $cfgPath -Raw -Encoding UTF8|ConvertFrom-Json}else{$null}
 $patched=[bool]($m -and $m.version -eq $v -and $m.patchedSha256 -eq $h)
 $original=[bool]($m -and $m.version -eq $v -and $m.originalSha256 -eq $h)
 $hostChanged=[bool]($m -and $m.version -ne $v)
 $language='未确认'
 $meter='未确认'
 if($patched -and $c -and $c.modules.chinese){
  if($c.modules.chinese.enabled -and $c.modules.chinese.language -eq 'zh-CN'){$language='简体中文'}
  elseif(!$c.modules.chinese.enabled -and $c.modules.chinese.language -eq 'en'){$language='英文'}
  $meter=if($c.modules.meter.enabled){'已启用'}else{'已关闭'}
 }elseif($original){$language='英文原版';$meter='未安装'}
 elseif($hostChanged){$language='客户端已更新，待重新适配';$meter='待核验'}
 elseif(!$m){$language='未安装或来源未登记';$meter='未确认'}
 return [pscustomobject]@{
  Version=$v; Language=$language; Meter=$meter
  PluginVersion=if($patched -and $m.meterVersion){'v'+$m.meterVersion}elseif($hostChanged){'待重新适配'}elseif($original){'未安装'}else{'未确认'}
  Patched=$patched; Original=$original; HostChanged=$hostChanged
  Healthy=[bool]($patched -and $language -ne '未确认')
  Manifest=$m; CurrentSha=$h
 }
}
function Status(){
 $s=GetSummary
 Write-Host ('客户端版本：{0}' -f $s.Version)
 Write-Host ('当前语言：{0}' -f $s.Language)
 Write-Host ('汉化组件：{0}' -f $s.PluginVersion)
 Write-Host ('额度监控：{0}' -f $s.Meter)
 if($s.Language -eq '未确认' -or $s.HostChanged){Write-Host '提示：资源状态需要核验，请查看高级维护中的详细诊断。' -ForegroundColor Yellow}
}
function DetailStatus(){
 Status
 EnsureResources;RepoCheck
 $s=GetSummary
 $st=PluginStatus
 Write-Host ('资源 SHA256：{0}' -f $s.CurrentSha)
 Write-Host ('管理源码：{0} @ {1} ({2})' -f $ExpectedTag,$ExpectedCommit.Substring(0,12),$Candidate)
 Write-Host ('磁盘补丁识别：{0}；恢复状态：{1}' -f [bool]$st.asarPatched,$st.hostRecovery.state)
 Write-Host ('客户端运行：{0}；CDP连接：{1}' -f [bool]@(Get-Process Antigravity -ErrorAction SilentlyContinue),[bool]$st.liveWindow.cdpEnabled)
 if($s.Patched){
  try{AssertInstalledCandidate|Out-Null;Write-Host '已安装来源：匹配'}
  catch{Write-Host ('已安装来源：不匹配；'+$_.Exception.Message) -ForegroundColor Yellow}
 }
 $tx=TransactionRead
 Write-Host ('安装事务：{0}' -f $(if($tx){$tx.phase}else{'无'}))
 Write-Host ('日志目录：{0}' -f $LogDir)
}
function BackupPath(){
 $v=HostVersion;$h=Sha $ClientAsar
 return Join-Path (Join-Path $BackupDir $v) ('baseline-{0}.asar' -f $h)
}
function Backup(){
 EnsureResources;RepoCheck
 $st=PluginStatus
 if([bool]$st.asarPatched){throw '检测到已经注入的资源，拒绝登记为安装前基线'}
 $v=HostVersion;$h=Sha $ClientAsar
 $target=BackupPath
 $parent=Split-Path -Parent $target
 New-Item -ItemType Directory -Path $parent -Force|Out-Null
 if(Test-Path -LiteralPath $target){
  if((Sha $target) -ne $h){throw '存在同名但内容不同的备份，不得覆盖'}
 }else{
  [IO.File]::Copy($ClientAsar,$target,$false)
 }
 if((Sha $target) -ne $h){throw '备份校验失败'}
 $manifest=Join-Path $parent ('baseline-{0}.json' -f $h)
 if(!(Test-Path -LiteralPath $manifest)){
  $obj=[ordered]@{hostVersion=$v;sha256=$h;path=$target;capturedAt=(Get-Date -Format o);source='captured-current-client';officialOriginalConfirmed=$false;note='仅为安装前资源快照，是否官方原版尚未独立证实'}
  $obj|ConvertTo-Json -Depth 4|Set-Content -LiteralPath $manifest -Encoding UTF8
 }
 PLog ('备份校验通过: {0}; SHA256={1}（官方原版来源未独立证实）' -f $target,$h)
}
function Verify(){
 EnsureResources;RepoCheck
 $v=HostVersion;$h=Sha $ClientAsar
 $dir=Join-Path $BackupDir $v
 if(!(Test-Path -LiteralPath $dir)){throw ('当前版本 {0} 尚无独立基线快照' -f $v)}
 $count=0
 foreach($m in @(Get-ChildItem -LiteralPath $dir -Filter 'baseline-*.json' -ErrorAction SilentlyContinue)){
  $x=Get-Content -LiteralPath $m.FullName -Raw|ConvertFrom-Json
  if($x.hostVersion -ne $v -or !$x.path -or !(Test-Path -LiteralPath $x.path) -or (Sha $x.path) -ne $x.sha256){throw ('备份记录未通过校验：{0}' -f $m.FullName)}
  $count++
 }
 if($count -eq 0){throw '未找到可校验的备份清单，不能声称备份通过'}
 PLog ('备份校验通过 {0} 项；当前资源 SHA256={1}' -f $count,$h)
}
function Gate([switch]$AllowPatched){
 EnsureResources;RepoCheck
 $v=HostVersion;$h=Sha $ClientAsar
 if($AllowPatched){
  $st=PluginStatus
  if(![bool]$st.asarPatched){throw '当前不存在已验证的增强安装，拒绝启用汉化'}
  $installManifest=Join-Path $env:LOCALAPPDATA 'AntigravityContextMeter\installation.json'
  if(!(Test-Path -LiteralPath $installManifest)){throw '未找到第三方安装清单，拒绝启用汉化'}
  $m=AssertInstalledCandidate
  if($m.version -ne $v -or !$m.originalSha256){throw '第三方安装清单版本或原版哈希无效'}
  $h=[string]$m.originalSha256
 }
 if($Candidate -eq 'release'){
  $recordPath=Join-Path $Upstream 'validation.json'
  if(!(Test-Path $recordPath)){throw '更新版本缺少隔离验证清单'}
  $rec=Get-Content -LiteralPath $recordPath -Raw -Encoding UTF8|ConvertFrom-Json
  if($rec.tag -ne $ExpectedTag -or $rec.commit -ne $ExpectedCommit -or $rec.hostVersion -ne $v -or $rec.baseSha256 -ne $h){throw '更新候选的版本或原始资源哈希不匹配'}
  return
 }
 if(!(Test-Path -LiteralPath $GateFile)){throw 'P5.0 兼容性阻塞：暂无作者/发行说明明确确认当前宿主的审批记录；禁止正式安装'}
 $x=Get-Content -LiteralPath $GateFile -Raw|ConvertFrom-Json
 if($x.approved -cne $true -or $x.hostVersion -ne $v -or $x.hostSha256 -ne $h -or $x.pluginTag -ne $ExpectedTag -or $x.commit -ne $ExpectedCommit){throw '兼容审批不匹配，拒绝操作'}
 if($Candidate -eq 'compat'){
  if($x.approvalMode -ne 'local-user-risk-accepted' -or $x.localRiskAccepted -cne $true -or $x.evidenceUrl -notmatch '^local://acv-p8/'){throw '本地适配候选必须明确记录用户接受剩余兼容风险及本地验收证据'}
 }elseif($x.evidenceUrl -notmatch '^https://github\.com/elviscjn-cjn/antigravity-context-viewer/(releases|issues|pull)/'){throw '兼容证据必须来自上游项目，拒绝操作'}
 if([string]::IsNullOrWhiteSpace([string]$x.confirmedBy)){throw '兼容审批必须记录核验人'}
}
function TransactionRead(){
 if(!(Test-Path -LiteralPath $TransactionFile)){return $null}
 return Get-Content -LiteralPath $TransactionFile -Raw -Encoding UTF8 | ConvertFrom-Json
}
function TransactionWrite([string]$phase,[string]$beforeSha,[string]$detail){
 $x=[ordered]@{schema=1;hostVersion=(HostVersion);beforeSha256=$beforeSha;phase=$phase;detail=$detail;updatedAt=(Get-Date -Format o)}
 $tmp=$TransactionFile+'.tmp'
 $x|ConvertTo-Json -Depth 4 |Set-Content -LiteralPath $tmp -Encoding UTF8
 Move-Item -LiteralPath $tmp -Destination $TransactionFile -Force
}
function Recover(){
 $x=TransactionRead
 if(!$x){Write-Host '未发现未完成安装事务';return}
 EnsureResources;RepoCheck
 $v=HostVersion;$current=Sha $ClientAsar
 Write-Host ('事务阶段: {0}; 宿主版本: {1}; 当前资源哈希: {2}' -f $x.phase,$v,$current)
 if($x.hostVersion -ne $v){throw '宿主版本已变化，保留事务供人工排查，禁止自动恢复'}
 $b=Join-Path (Join-Path $BackupDir $v) ('baseline-'+$x.beforeSha256+'.asar')
 if(!(Test-Path -LiteralPath $b) -or (Sha $b) -ne $x.beforeSha256){throw '独立基线快照不存在或哈希错误，禁止自动恢复'}
 if($current -eq $x.beforeSha256){
  PLog '事务中断后资源仍与安装前基线一致，安全完成清理；保留事务日志'
  Move-Item -LiteralPath $TransactionFile -Destination (Join-Path $LogDir ('transaction-resolved-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.json'))
  return
 }
 if($x.phase -eq 'installed-needs-live-verification'){
  $m=AssertInstalledCandidate
  $st=PluginStatus
  if($m.originalSha256 -ne $x.beforeSha256 -or $m.patchedSha256 -ne $current -or ![bool]$st.asarPatched -or [bool]$st.hostRecovery.needsRecovery){
   throw '安装后校验未通过：资源哈希或增强插件状态异常；保留事务待人工核查'
  }
  PLog '安装事务检查通过：磁盘注入及哈希正常，当前处于等待实机验收阶段；无需恢复'
  return
 }
 throw '检测到中断事务且宿主资源已改变，禁止直接复制旧备份或继续安装；请先人工核验宿主版本、第三方安装清单与文件哈希'
}
function Install(){
 Gate
 $st=PluginStatus
 if([bool]$st.asarPatched){throw '检测到已注入组件，先核查现有安装状态'}
 if(TransactionRead){throw '存在未完成的安装事务；请执行 Recover 检查，不得重复安装'}
 Backup;Verify
 if(Get-Process *antigravity* -ErrorAction SilentlyContinue){throw 'Antigravity 仍在运行。请用户手动完全退出包括托盘后重新操作；不强制结束进程'}
 InvokeCli @('check')|Out-Null
 $before=Sha $ClientAsar
 TransactionWrite 'installing' $before '调用第三方安装器前的事务快照'
 try {
  InvokeCli @('install')|Out-Null
  $st2=PluginStatus
  if(![bool]$st2.asarPatched){throw '安装命令返回但磁盘状态未显示已注入'}
  TransactionWrite 'installed-needs-live-verification' $before '磁盘安装通过，等待客户端重启和窗口验收'
  PLog '磁盘安装命令执行完成；需用户手动重启并核验实际界面与额度'
 } catch {
  PLog ('安装失败且事务已保留：'+$_.Exception.Message)
  throw
 }
}
function Chinese(){
 Gate -AllowPatched
 $st=PluginStatus
 if(![bool]$st.asarPatched){throw '尚未正式安装增强模块'}
 $cfgFile=Join-Path $env:LOCALAPPDATA 'AntigravityContextMeter\modules.json'
 if(!(Test-Path $cfgFile)){throw '汉化设置文件不存在'}
 $cfg=Get-Content $cfgFile -Raw -Encoding UTF8|ConvertFrom-Json
 if($cfg.modules.chinese.enabled -and $cfg.modules.chinese.language -eq 'zh-CN'){PLog '当前已经启用简体中文，无需重复安装';return}
 if(Get-Process *antigravity* -ErrorAction SilentlyContinue){throw '请手动完全退出 Antigravity（包含托盘），然后再启用中文'}
 $before=Sha $ClientAsar;$oldBytes=[IO.File]::ReadAllBytes($cfgFile)
 try{
  InvokeCli @('chinese:enable')|Out-Null
  $after=Get-Content $cfgFile -Raw -Encoding UTF8|ConvertFrom-Json
  $st2=PluginStatus
  if(!$after.modules.chinese.enabled -or $after.modules.chinese.language -ne 'zh-CN' -or ![bool]$st2.asarPatched){throw '启用中文后配置或补丁校验失败'}
 }catch{
  if((Sha $ClientAsar) -eq $before){[IO.File]::WriteAllBytes($cfgFile,$oldBytes)}
  throw
 }
 PLog '简体中文已启用，请手动重启 Antigravity 验收界面'
}
function Restore(){
 EnsureResources;RepoCheck
 $st=PluginStatus
 if(![bool]$st.asarPatched){Write-Host '当前未检测到正式安装，无需恢复';return}
 AssertInstalledCandidate|Out-Null
 if(Get-Process *antigravity* -ErrorAction SilentlyContinue){throw '请用户先手动完全退出 Antigravity'}
 $v=HostVersion
 Verify
 $bdir=Join-Path $BackupDir $v
 $records=@(Get-ChildItem -LiteralPath $bdir -Filter 'baseline-*.json')
 if($records.Count -ne 1){throw '独立备份数量不唯一，需先人工核对后恢复'}
 $snapshot=Get-Content -LiteralPath $records[0].FullName -Raw|ConvertFrom-Json
 # Third-party restore enforces installed hash and host version. Verify result against independent captured baseline.
 InvokeCli @('restore')|Out-Null
 if((Sha $ClientAsar) -ne $snapshot.sha256){throw '上游恢复命令已返回，但恢复结果与安装前快照哈希不一致，需人工排查'}
 $tx=TransactionRead
 if($tx){
  Move-Item -LiteralPath $TransactionFile -Destination (Join-Path $LogDir ('transaction-restored-'+(Get-Date -Format 'yyyyMMdd-HHmmss')+'.json'))
 }
 PLog '已执行上游恢复，当前资源与安装前独立快照哈希一致；请手动重启客户端'
}
function Emergency(){
 if(!(Test-Path -LiteralPath $ClientAsar -PathType Leaf)){throw '正式客户端 ASAR 不存在'}
 if(Get-Process *antigravity* -ErrorAction SilentlyContinue){throw 'Antigravity 仍在运行，请先手动完全退出'}
 $v=HostVersion
 $bdir=Join-Path $BackupDir $v
 if(!(Test-Path -LiteralPath $bdir)){throw '当前宿主版本没有独立备份'}
 $records=@(Get-ChildItem -LiteralPath $bdir -Filter 'baseline-*.json')
 if($records.Count -ne 1){throw '备份记录不唯一，请人工核对'}
 $current=Sha $ClientAsar
 $script=Join-Path $Root 'scripts\Emergency-Restore.ps1'
 $arg=@('-NoProfile','-ExecutionPolicy','RemoteSigned','-File',$script,'-TargetAsar',$ClientAsar,'-BackupManifest',$records[0].FullName,'-ExpectedCurrentSha256',$current)
 & powershell.exe @arg
 if($LASTEXITCODE -ne 0){throw '独立紧急恢复预检失败，拒绝写入'}
 $confirmation=Read-Host ('输入 RESTORE-'+$v+'-'+$current.Substring(0,8)+' 确认独立紧急恢复')
 if($confirmation -cne ('RESTORE-'+$v+'-'+$current.Substring(0,8))){throw '用户未确认，取消恢复'}
 & powershell.exe @arg -Execute
 if($LASTEXITCODE -ne 0){throw '独立紧急恢复失败，请保留现场和隔离备份'}
 PLog '独立紧急恢复已完成，请手动重启客户端核验'
}
function Update(){
 $helper=Join-Path $Root 'scripts\Manage-Updates.ps1'
 & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $helper -Mode Check
 if($LASTEXITCODE -ne 0){throw '上游更新查询失败，当前汉化保持不变'}
}
function InstallUpdate(){
 $helper=Join-Path $Root 'scripts\Manage-Updates.ps1'
 & powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $helper -Mode Apply
 if($LASTEXITCODE -ne 0){throw '新版下载安装被拒绝或未完成，详情见以上输出'}
}
function Modules(){InvokeCli @('modules')|Out-Host}
function English(){
 EnsureResources;RepoCheck
 $st=PluginStatus
 if(![bool]$st.asarPatched){throw '正式客户端未安装增强模块，无需切换汉化'}
 AssertInstalledCandidate|Out-Null
 $cfgFile=Join-Path $env:LOCALAPPDATA 'AntigravityContextMeter\modules.json'
 if(!(Test-Path $cfgFile)){throw '汉化设置文件不存在'}
 $cfg=Get-Content $cfgFile -Raw -Encoding UTF8|ConvertFrom-Json
 if(!$cfg.modules.chinese.enabled -and $cfg.modules.chinese.language -eq 'en'){PLog '当前已是英文模式，无需重复修改';return}
 if(Get-Process *antigravity* -ErrorAction SilentlyContinue){throw '请手动完全退出 Antigravity（包含托盘），然后再切换英文'}
 $before=Sha $ClientAsar;$oldBytes=[IO.File]::ReadAllBytes($cfgFile)
 try{
  InvokeCli @('chinese:disable')|Out-Null
  $after=Get-Content $cfgFile -Raw -Encoding UTF8|ConvertFrom-Json
  $st2=PluginStatus
  if($after.modules.chinese.enabled -or $after.modules.chinese.language -ne 'en' -or ![bool]$st2.asarPatched){throw '切换英文后配置或补丁校验失败'}
 }catch{
  if((Sha $ClientAsar) -eq $before){[IO.File]::WriteAllBytes($cfgFile,$oldBytes)}
  throw
 }
 PLog '已切换英文模式（额度监控保留），请手动重启 Antigravity 验收界面'
}
function Check(){InvokeCli @('check')|Out-Null;PLog '本地预检已通过；不代表上游发布了正式兼容声明'}

# 日常菜单只做状态分流；正式写入仍交由原有安装、切换、恢复函数。
function ShowUpdateShort(){
 $helper=Join-Path $Root 'scripts\Manage-Updates.ps1'
 $all=@(& powershell.exe -NoProfile -ExecutionPolicy RemoteSigned -File $helper -Mode Check 2>&1)
 $ec=$LASTEXITCODE
 $log=Join-Path $LogDir ('menu-update-'+(Get-Date -Format 'yyyyMMdd-HHmmss-fff')+'.log')
 $all|Out-File -LiteralPath $log -Encoding UTF8
 if($ec -ne 0){throw ('更新查询失败，详情见 '+$log)}
 $s=GetSummary
 $latestLine=[string]($all|ForEach-Object{[string]$_}|Where-Object{$_ -match 'v\d+\.\d+\.\d+\s*@'}|Select-Object -Last 1)
 $hit=[regex]::Match($latestLine,'(v\d+\.\d+\.\d+)\s*@')
 if(!$hit.Success){throw ('无法识别上游稳定版本，日志：'+$log)}
 $latest=$hit.Groups[1].Value
 $script:LastUpdate=if($s.PluginVersion -eq $latest -and !$s.HostChanged){'已是最新（'+$latest+'）'}else{'发现版本差异（'+$latest+'）'}
 Write-Host ('当前插件：{0}' -f $s.PluginVersion)
 Write-Host ('上游稳定版：{0}' -f $latest)
 if($s.HostChanged){Write-Host '客户端已升级，安装前需要重新检查兼容性。' -ForegroundColor Yellow}
 elseif($s.PluginVersion -eq $latest){Write-Host '当前已是最新稳定版。' -ForegroundColor Green}
 else{Write-Host '发现版本差异。可使用主菜单 3 执行适配检查和更新。' -ForegroundColor Yellow}
}
function RunMenuInstall(){
 if(!(Get-Command git -ErrorAction SilentlyContinue) -or !(Get-Command node -ErrorAction SilentlyContinue)){throw 'Git and Node.js 22.4+ are required.'}
 if([version]((& node -p 'process.versions.node')|Select-Object -Last 1) -lt [version]'22.4'){throw 'Node.js 22.4+ is required.'}
 InstallUpdate
 SelectCandidate 'installed'
}
function RunMenuLanguage(){
 $s=GetSummary
 if(!$s.Patched){throw '当前未安装可切换的汉化组件，请先检查或安装'}
 AssertInstalledCandidate|Out-Null
 if($s.Language -eq '简体中文'){English}
 elseif($s.Language -eq '英文'){Chinese}
 else{throw '当前语言配置不明确，请查看高级诊断'}
}
function RunMenuQuiet([string]$label,[scriptblock]$task){
 $path=Join-Path $LogDir ('menu-'+$label+'-'+(Get-Date -Format 'yyyyMMdd-HHmmss-fff')+'.log')
 $transcriptStarted=$false
 try{
  if($label -eq '安装更新'){
   # Installation has explicit Read-Host confirmations. Do not redirect its
   # streams into a file: that hides the prompts and leaves the user unable
   # to provide the required approval. Transcript preserves visible I/O.
   Start-Transcript -LiteralPath $path -Force|Out-Null
   $transcriptStarted=$true
   & $task
  }else{
   & $task *>&1|Out-File -LiteralPath $path -Encoding UTF8
  }
  $details=if(Test-Path -LiteralPath $path){Get-Content -LiteralPath $path -Raw -Encoding UTF8}else{''}
  if($label -eq '安装更新' -and $details -match '当前已是最新稳定版本|不需要安装更新'){
   Write-Host '当前已安装最新稳定版，无需更新。' -ForegroundColor Green
   return
  }
  Write-Host ('操作完成：{0}' -f $label) -ForegroundColor Green
  if($label -eq '语言切换'){Write-Host ('当前语言：'+(GetSummary).Language)}
  if($label -in @('语言切换','安装更新')){Write-Host '若资源已发生变化，请重新打开 Antigravity 验证界面。'}
 }catch{
  # Stop the transcript before appending the failure detail; otherwise the
  # transcript's exclusive file handle can make Add-Content fail and mask
  # the original installation error.
  if($transcriptStarted){Stop-Transcript|Out-Null;$transcriptStarted=$false}
  Add-Content -LiteralPath $path -Value $_.Exception.ToString() -Encoding UTF8
  throw ('{0}未完成：{1}；详细日志：{2}' -f $label,$_.Exception.Message,$path)
 }finally{
  if($transcriptStarted){Stop-Transcript|Out-Null}
 }
}
function Execute([string]$a){
 try{
  switch($a){
   'Status' {Status}
   'Modules' {Modules}
   'Check' {Check}
   'Backup' {Backup}
   'Verify' {Verify}
   'Install' {Install}
   'InstallUpdate' {InstallUpdate}
   'Chinese' {Chinese}
   'English' {English}
   'Restore' {Restore}
   'Recover' {Recover}
   'Emergency' {Emergency}
   'Update' {Update}
   'SwitchCandidate' {
    $next=if($Candidate -eq 'upstream'){'compat'}else{'upstream'}
    SelectCandidate $next
    PLog ('管理候选已切换为 '+$Candidate+'；未安装任何组件')
   }
  }
 }catch{PLog ('失败或阻塞：'+$_.Exception.Message);if($Action -ne 'Menu'){exit 1}}
}
if($Action -eq 'Menu'){
 $script:LastUpdate='尚未查询'
 while($true){
  Write-Host ''
  Write-Host '====== Antigravity 汉化管理 ======' -ForegroundColor Cyan
  try{
   Status
   Write-Host ('更新状态：{0}' -f $script:LastUpdate)
   $brief=GetSummary
  }catch{
   $brief=$null
   Write-Host ('状态检测失败：'+$_.Exception.Message) -ForegroundColor Yellow
  }
  Write-Host '-------------------------------'
  Write-Host '1. 刷新当前状态'
  Write-Host '2. 查询在线更新'
  Write-Host '3. 安装 / 更新汉化'
  if($brief -and $brief.Language -eq '英文'){Write-Host '4. 切换为简体中文'}
  elseif($brief -and $brief.Language -eq '简体中文'){Write-Host '4. 切换为英文界面'}
  else{Write-Host '4. 切换语言'}
  Write-Host '5. 高级维护'
  Write-Host '0. 退出'
  $pick=(Read-Host '请选择').Trim()
  if($pick -eq '0'){break}
  try{
   switch($pick){
    '1' {Write-Host '状态已刷新。'}
    '2' {ShowUpdateShort}
    '3' {RunMenuInstall}
    '4' {RunMenuQuiet '语言切换' {RunMenuLanguage}}
    '5' {
     while($true){
      Write-Host ''
      Write-Host '====== 高级维护 ======' -ForegroundColor Cyan
      Write-Host '1. 完全恢复原版（移除增强模块）'
      Write-Host '2. 检查备份完整性'
      Write-Host '3. 查看详细诊断'
      Write-Host '0. 返回主菜单'
      $a=(Read-Host '请选择').Trim()
      if($a -eq '0'){break}
      try{
       switch($a){
        '1' {
         Write-Host '此操作会移除汉化和额度监控，恢复安装前资源。' -ForegroundColor Yellow
         $confirm=Read-Host '输入 RESTORE 确认，或直接回车取消'
         if($confirm -cne 'RESTORE'){Write-Host '已取消';break}
         Restore
        }
        '2' {Verify}
        '3' {DetailStatus}
        default {Write-Host '无效选项'}
       }
      }catch{PLog ('操作未完成：'+$_.Exception.Message)}
     }
    }
    default {Write-Host '无效选项'}
   }
  }catch{PLog ('操作未完成：'+$_.Exception.Message)}
 }
}else{Execute $Action}
