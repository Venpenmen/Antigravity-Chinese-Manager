# Network acquisition: respect each user's Git/proxy environment; no global config edits.
$ACVRepository='elviscjn-cjn/antigravity-context-viewer'
function Invoke-ACVGit([string[]]$GitArgs,[string]$Cwd,[string]$Purpose,[string]$CloneTarget=''){
 $profiles=@(
  @{name='current-git';args=@()},
  @{name='http11';args=@('-c','http.version=HTTP/1.1')},
  @{name='openssl-http11';args=@('-c','http.sslBackend=openssl','-c','http.version=HTTP/1.1')}
 )
 $errors=@()
 foreach($profile in $profiles){
  Write-Host ('Git transport: '+$profile.name)
  if($CloneTarget -and (Test-Path -LiteralPath $CloneTarget)){
   throw 'Clone destination already exists; refusing to overwrite'
  }
  $tempBase=Join-Path $env:TEMP ('acv-git-'+[guid]::NewGuid().ToString('N'))
  $outFile=$tempBase+'.out'
  $errFile=$tempBase+'.err'
  try{
   $args=@($profile.args)+@('-c','http.lowSpeedLimit=1','-c','http.lowSpeedTime=15')+$GitArgs
   $commandText=($args|ForEach-Object {
    if($_ -match '[\s"]'){'"'+($_ -replace '"','\"')+'"'}else{$_}
   }) -join ' '
   $psi=New-Object System.Diagnostics.ProcessStartInfo
   $psi.FileName='git.exe'
   $psi.Arguments=$commandText
   $psi.WorkingDirectory=$Cwd
   $psi.UseShellExecute=$false
   $psi.CreateNoWindow=$true
   $psi.RedirectStandardOutput=$true
   $psi.RedirectStandardError=$true
   $proc=[Diagnostics.Process]::Start($psi)
   $outputTask=$proc.StandardOutput.ReadToEndAsync()
   $errorTask=$proc.StandardError.ReadToEndAsync()
   $limit=if($Purpose -eq 'clone'){70000}else{25000}
   if(!$proc.WaitForExit($limit)){
    # Kill only the process tree created by this call.
    & taskkill.exe /PID $proc.Id /T /F 2>$null |Out-Null
    $errors+=($profile.name+': timeout')
    continue
   }
   $proc.WaitForExit()
   $output=[string]$outputTask.Result
   $err=[string]$errorTask.Result
   if($proc.ExitCode -eq 0){return @($output -split "`r?`n"|Where-Object{$_})}
   $errors+=($profile.name+': exit '+$proc.ExitCode+' '+(($err -split "`r?`n"|Select-Object -Last 3) -join ' '))
  }catch{
   $errors+=($profile.name+': '+$_.Exception.Message)
  }finally{
   if($CloneTarget -and (Test-Path -LiteralPath $CloneTarget)){
    # Git's failed clone can leave a partial checkout. Never treat it as valid.
    if(!(Test-Path (Join-Path $CloneTarget '.git')) -or
       !(Test-Path (Join-Path $CloneTarget 'cli.js'))){
     Remove-Item -LiteralPath $CloneTarget -Force -Recurse -ErrorAction SilentlyContinue
    }
   }
   Remove-Item $outFile,$errFile -Force -ErrorAction SilentlyContinue
  }
  if($CloneTarget -and (Test-Path -LiteralPath $CloneTarget)){
   Remove-Item -LiteralPath $CloneTarget -Force -Recurse -ErrorAction SilentlyContinue
  }
 }
 throw ('Git '+$Purpose+' failed: '+($errors -join ' | '))
}
function Invoke-ACVApi([string]$Path){
 $uri='https://api.github.com/repos/'+$ACVRepository+'/'+$Path
 try{
  return Invoke-RestMethod -Uri $uri -Method Get -TimeoutSec 25 -Headers @{
   'User-Agent'='Antigravity-Chinese-Manager'
   'Accept'='application/vnd.github+json'
  } -ErrorAction Stop
 }catch{
  # Optional: a user's already-authenticated gh CLI may bypass anonymous API
  # rate limits. Never print tokens or modify GitHub credentials.
  if(Get-Command gh -ErrorAction SilentlyContinue){
   $oldPreference=$ErrorActionPreference
   try{
    $ErrorActionPreference='Continue'
    $response=@(& gh api ('repos/'+$ACVRepository+'/'+$Path) 2>$null)
    $code=$LASTEXITCODE
   }finally{$ErrorActionPreference=$oldPreference}
   if($code -eq 0 -and $response.Count){
    return ($response -join "`n" |ConvertFrom-Json)
   }
  }
  throw
 }
}
function Get-ACVApiTags{
 $list=Invoke-ACVApi 'tags?per_page=100'
 $stable=@($list|Where-Object {$_.name -match '^v\d+\.\d+\.\d+$'}|
  Sort-Object @{Expression={[version]($_.name.Substring(1))}} -Descending)
 if(!$stable.Count){throw 'GitHub API did not return stable semantic tags'}
 $top=$stable[0]
 # Resolve annotated/lightweight tags to a commit, not the tag object's SHA.
 $commit=Invoke-ACVApi ('commits/'+[uri]::EscapeDataString($top.name))
 if([string]$commit.sha -notmatch '^[0-9a-f]{40}$'){throw 'GitHub API returned invalid commit'}
 return [pscustomobject]@{Tag=$top.name;Version=[version]$top.name.Substring(1);Commit=[string]$commit.sha}
}
function Get-ACVBlobHash([string]$File,[bool]$NormalizeCRLF=$false){
 if($NormalizeCRLF){
  # Git archives can export .bat/.cmd with CRLF according to verified
  # .gitattributes; compare the canonical LF bytes to Git's blob SHA1.
  $bytes=[IO.File]::ReadAllBytes($File)
  $list=New-Object 'System.Collections.Generic.List[byte]'
  for($i=0;$i -lt $bytes.Length;$i++){
   if($bytes[$i] -eq 13 -and ($i+1) -lt $bytes.Length -and $bytes[$i+1] -eq 10){continue}
   $list.Add($bytes[$i])
  }
  $stream=New-Object IO.MemoryStream(,$list.ToArray())
 }else{$stream=[IO.File]::OpenRead($File)}
 $sha=[Security.Cryptography.SHA1]::Create()
 try{
  $prefix=[Text.Encoding]::ASCII.GetBytes('blob '+$stream.Length+[char]0)
  [void]$sha.TransformBlock($prefix,0,$prefix.Length,$prefix,0)
  $buffer=New-Object byte[] 65536
  while(($count=$stream.Read($buffer,0,$buffer.Length)) -gt 0){
   [void]$sha.TransformBlock($buffer,0,$count,$buffer,0)
  }
  [void]$sha.TransformFinalBlock((New-Object byte[] 0),0,0)
  return ([BitConverter]::ToString($sha.Hash)).Replace('-','').ToLowerInvariant()
 }finally{$sha.Dispose();$stream.Dispose()}
}
function Assert-ACVTree([string]$Dir,$Tree){
 if($Tree.truncated){throw 'GitHub tree listing is truncated'}
 $expected=@{}
 foreach($item in $Tree.tree){
  if($item.type -eq 'tree'){continue}
  if($item.type -ne 'blob' -or $item.mode -eq '120000'){
   throw ('Unsupported upstream tree entry: '+$item.path)
  }
  $expected[[string]$item.path]=[string]$item.sha
 }
 # Only use Git's CRLF export convention when its .gitattributes is
 # already verified against the immutable upstream Git object.
 $attrsPath=Join-Path $Dir '.gitattributes'
 $batCRLF=$false
 $cmdCRLF=$false
 if($expected.ContainsKey('.gitattributes') -and (Test-Path $attrsPath)){
  if((Get-ACVBlobHash $attrsPath) -ne $expected['.gitattributes']){throw 'Untrusted Git attributes'}
  $attrs=Get-Content $attrsPath -Raw -Encoding UTF8
  $batCRLF=[bool]($attrs -match '(?m)^\*\.bat\s+text\s+eol=crlf\s*$')
  $cmdCRLF=[bool]($attrs -match '(?m)^\*\.cmd\s+text\s+eol=crlf\s*$')
 }
 $real=@(Get-ChildItem -LiteralPath $Dir -Recurse -File)
 foreach($f in $real){
  $relative=$f.FullName.Substring($Dir.TrimEnd('\').Length+1).Replace('\','/')
  if($relative -in @('source-provenance.json','source-tree.json','validation.json')){continue}
  if(!$expected.ContainsKey($relative)){throw ('Unrecognized source file: '+$relative)}
  $actual=Get-ACVBlobHash $f.FullName
  if($actual -ne $expected[$relative]){
   $allowedCRLF=($batCRLF -and $relative -match '\.bat$') -or ($cmdCRLF -and $relative -match '\.cmd$')
   if(!$allowedCRLF -or (Get-ACVBlobHash $f.FullName $true) -ne $expected[$relative]){
    throw ('Git blob mismatch: '+$relative)
   }
  }
  [void]$expected.Remove($relative)
 }
 if($expected.Count){throw ('Archive missing '+$expected.Count+' source files')}
}
function Import-ACVVerifiedArchive([string]$Commit,[string]$Tag,[string]$Target){
 if($Commit -notmatch '^[0-9a-f]{40}$'){throw 'Invalid commit for archive download'}
 if(Test-Path -LiteralPath $Target){throw 'Archive target must not exist'}
 # This API supplies the SHA1 of every Git blob under the exact commit tree.
 $tree=Invoke-ACVApi ('git/trees/'+$Commit+'?recursive=1')
 if($tree.truncated -or !$tree.tree){throw 'Incomplete GitHub source tree'}
 $info=Invoke-ACVApi ('commits/'+$Commit)
 if($info.sha -ne $Commit){throw 'API commit mismatch'}
 $temp=Join-Path $env:TEMP ('acv-archive-'+[guid]::NewGuid().ToString('N'))
 New-Item -ItemType Directory -Path $temp -Force|Out-Null
 try{
  $zip=Join-Path $temp 'source.zip'
  $uri='https://codeload.github.com/'+$ACVRepository+'/zip/'+$Commit
  # curl uses the current proxy environment, verifies TLS certificates and has
  # bounded connect/overall/low-speed timeouts; PowerShell 5.1 IWR may stall.
  $oldPref=$ErrorActionPreference
  try{
   $ErrorActionPreference='Continue'
   $curlLines=@(& curl.exe --fail --location --silent --show-error --connect-timeout 12 --max-time 75 --speed-time 15 --speed-limit 1 --output $zip $uri 2>&1)
   $curlExit=$LASTEXITCODE
  }finally{$ErrorActionPreference=$oldPref}
  if($curlExit -ne 0){throw ('GitHub archive download failed (curl '+$curlExit+'): '+(($curlLines|Out-String).Trim()))}
  $bytes=(Get-Item $zip).Length
  if($bytes -lt 1024 -or $bytes -gt 120MB){throw 'Downloaded archive size outside expected bounds'}
  Add-Type -AssemblyName System.IO.Compression.FileSystem
  $extract=Join-Path $temp 'extract'
  New-Item -ItemType Directory $extract|Out-Null
  $archive=[IO.Compression.ZipFile]::OpenRead($zip)
  try{
   foreach($entry in $archive.Entries){
    $name=$entry.FullName
    if($name.StartsWith('/') -or $name -match '(^|/)\.\.(/|$)' -or $name.Contains('\')){
     throw ('Unsafe ZIP archive entry: '+$name)
    }
   }
  }finally{$archive.Dispose()}
  [IO.Compression.ZipFile]::ExtractToDirectory($zip,$extract)
  $folders=@(Get-ChildItem -LiteralPath $extract -Directory)
  if($folders.Count -ne 1){throw 'Unexpected upstream archive root'}
  Assert-ACVTree $folders[0].FullName $tree
  Move-Item -LiteralPath $folders[0].FullName -Destination $Target
  $provenance=[ordered]@{schema=1;method='github-archive-verified-git-blobs';origin='https://github.com/'+$ACVRepository+'.git';tag=$Tag;commit=$Commit;downloadUri=$uri;verifiedAt=(Get-Date -Format o)}
  $provenance|ConvertTo-Json|Set-Content -LiteralPath (Join-Path $Target 'source-provenance.json') -Encoding UTF8
  $tree|ConvertTo-Json -Depth 8 -Compress|Set-Content -LiteralPath (Join-Path $Target 'source-tree.json') -Encoding UTF8
 }catch{
  if(Test-Path -LiteralPath $Target){Remove-Item -LiteralPath $Target -Recurse -Force -ErrorAction SilentlyContinue}
  throw
 }finally{Remove-Item -LiteralPath $temp -Recurse -Force -ErrorAction SilentlyContinue}
}
