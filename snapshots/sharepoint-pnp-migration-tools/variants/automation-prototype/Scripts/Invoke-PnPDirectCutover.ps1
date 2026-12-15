#requires -Version 7.4
[CmdletBinding(SupportsShouldProcess=$true)]
param([string]$PageName,[string]$OutputDirectory,[string]$OfficialPackageScope='Tenant',[string]$OfficialPackageVersion='4.23.3.0',[switch]$Apply,[switch]$Publish,[switch]$StepByStep,[switch]$CreateBackup,[string]$OfflineCanvas)
$ErrorActionPreference='Stop'
$map=@{
 'cd4a15a7-8d3e-44e4-a08d-de346ee0359c'='544c1372-7e5a-49ec-8db6-812f76c375f2'
 '5fc529e8-d90d-46b1-998b-600f363f3e12'='544c1372-42df-47c3-94d6-017428cd2baf'
 '08fd311e-62b7-450a-9a83-3bfc283fa7c3'='544c1372-fb1d-4e96-bc1e-31fd66979667'
 '0a5041a0-8b4d-41b1-91d0-5597518060fd'='544c1372-77ae-40a0-9095-805ae2a0d5e9'
}
function Plan([string]$canvas){
 if(-not $canvas.TrimStart().StartsWith('<')){throw 'Expected stored HTML canvas.'}
 $parts=@([regex]::Matches($canvas,'data-sp-webpartdata="([^"]*)"')|ForEach-Object {[Net.WebUtility]::HtmlDecode($_.Groups[1].Value)|ConvertFrom-Json -AsHashtable})
 if(@($parts|Where-Object {$null -eq $_.id}).Count){throw 'Existing malformed web part. Repair before conversion.'}
 if(@($parts|Group-Object instanceId|Where-Object Count -gt 1).Count){throw 'Duplicate instance IDs.'}
 foreach($part in $parts){
  foreach($ref in [regex]::Matches(($part.dynamicDataPaths|ConvertTo-Json -Depth 100),'WebPart\.([0-9a-f-]{36})\.([0-9a-f-]{36})','IgnoreCase')){
   if(@($parts|Where-Object {$_.id -eq $ref.Groups[1].Value -and $_.instanceId -eq $ref.Groups[2].Value}).Count -ne 1){throw 'Invalid connection source.'}
  }
 }
 $changed=@($parts|Where-Object {$map.ContainsKey([string]$_.id)})
 if(-not $changed.Count -and -not @($parts|Where-Object {$map.Values -contains $_.id}).Count){throw 'No PnP components found.'}
 # Preserve all bytes except known GUIDs within metadata attributes. Never import a page.
 $updated=[regex]::Replace($canvas,'data-sp-(?:controldata|webpartdata|componentid)="[^"]*"',{
  param($m)
  $value=$m.Value
  foreach($key in $map.Keys){$value=[regex]::Replace($value,[regex]::Escape($key),$map[$key],'IgnoreCase')}
  $value
 })
 [pscustomobject]@{Canvas=$updated;Count=$changed.Count;Required=@($changed|ForEach-Object {$map[[string]$_.id]}|Select-Object -Unique)}
}
function Same([string]$a,[string]$b){[Net.WebUtility]::HtmlDecode($a).TrimEnd() -ceq [Net.WebUtility]::HtmlDecode($b).TrimEnd()}
if($OfflineCanvas){if($Apply -or $Publish){throw 'Offline cannot apply.'};Plan (Get-Content -LiteralPath $OfflineCanvas -Raw);return}
if($PageName -notmatch '^[A-Za-z0-9][A-Za-z0-9._() -]*\.aspx$'){throw 'Unsupported page name.'}
$site=([string](Get-PnPWeb).Url).TrimEnd('/')
$apps=@(Get-PnPApp -Scope $OfficialPackageScope)
if(@($apps|Where-Object {$_.Title -eq 'aequos - Modern Data Visualizer Web Parts' -and $_.InstalledVersion}).Count){throw 'Aequos remains installed.'}
if(@($apps|Where-Object {$_.Title -eq 'PnP Modern Search - Search Web Parts - v4' -and $_.Deployed -and [string]$_.InstalledVersion -eq $OfficialPackageVersion -and [string]$_.AppCatalogVersion -eq $OfficialPackageVersion}).Count -ne 1){throw 'Official package not verified.'}
$url=([uri]$site).AbsolutePath.TrimEnd('/')+'/SitePages/'+$PageName
$item=Get-PnPFile -Url $url -AsListItem
$original=[string]$item['CanvasContent1'];$plan=Plan $original
if(-not $plan.Count){[pscustomobject]@{Status='AlreadyOfficial';Published=$false};return}
$available=@(Get-PnPAvailablePageComponents -Page $PageName|ForEach-Object {([string]$_.Id).Trim('{}').ToLowerInvariant()})
foreach($id in $plan.Required){if($available -notcontains $id){throw "Component unavailable: $id"}}
New-Item -ItemType Directory -Path $OutputDirectory -Force|Out-Null
$log=Join-Path $OutputDirectory ($PageName+'-events-'+[guid]::NewGuid().ToString('N')+'.jsonl')
function Stage($name,$message){Write-Host "[$name] $message";@{Time=(Get-Date).ToString('o');Stage=$name;Message=$message}|ConvertTo-Json -Compress|Add-Content -LiteralPath $log}
Stage 'Prepared' 'Direct ID update ready. Layout and instance IDs preserved.'
if($CreateBackup){[IO.File]::WriteAllText(($log+'.before.txt'),$original)}
if(-not $Apply){[pscustomobject]@{Status='PreparedOnly';ConvertedComponents=$plan.Count;LogFile=$log};return}
if(-not $PSCmdlet.ShouldProcess($url,'Update PnP IDs')){return}
if($StepByStep -and (Read-Host "Ready to update $site/SitePages/$PageName. Publish after verification: $([bool]$Publish). Type CONTINUE to proceed; anything else stops") -cne 'CONTINUE'){throw 'Stopped by operator.'}
try{
 $fresh=Get-PnPFile -Url $url -AsListItem
 if([string]$fresh['CanvasContent1'] -cne $original -or [string]$fresh['_UIVersionString'] -cne [string]$item['_UIVersionString']){throw 'Page changed since preparation. Stopping.'}
 Stage 'Applying' 'Updating IDs without importing or rebuilding page.'
 $fresh['CanvasContent1']=$plan.Canvas;$fresh.Update();Invoke-PnPQuery
 $saved=Get-PnPFile -Url $url -AsListItem
 if(-not (Same ([string]$saved['CanvasContent1']) $plan.Canvas)){throw 'Saved canvas mismatch. Not publishing.'}
 Stage 'Verified' 'Saved layout, IDs and connections match intended update.'
 if($Publish){
  $ctx=Get-PnPContext;$file=$ctx.Web.GetFileByServerRelativeUrl($url)
  $file.Publish('Converted HealthBC PnP IDs to official PnP IDs');Invoke-PnPQuery
  $saved=Get-PnPFile -Url $url -AsListItem
  if(-not (Same ([string]$saved['CanvasContent1']) $plan.Canvas) -or [string]$saved['_UIVersionString'] -notmatch '^\d+\.0$'){throw 'Published page verification failed.'}
  Stage 'Published' 'Published content verified.'
 }
 Stage 'Complete' 'Check search and Edit mode in browser.'
 [pscustomobject]@{Status='ConvertedAndVerified';ConvertedComponents=$plan.Count;Published=[bool]$Publish;LogFile=$log}
}catch{Stage 'FailedOrStopped' $_.Exception.Message;throw}
