#requires -Version 7.2
[CmdletBinding()]
param([Parameter(Mandatory)][string]$OutputDirectory)
$ErrorActionPreference = 'Stop'
$web = Get-PnPWeb
$run = Join-Path ([IO.Path]::GetFullPath($OutputDirectory)) ('inventory-' + [guid]::NewGuid().ToString('N'))
New-Item -ItemType Directory -Path $run -Force | Out-Null
$healthIds = @('cd4a15a7-8d3e-44e4-a08d-de346ee0359c','5fc529e8-d90d-46b1-998b-600f363f3e12','08fd311e-62b7-450a-9a83-3bfc283fa7c3','0a5041a0-8b4d-41b1-91d0-5597518060fd')
$sharedIds = @('544c1372-7e5a-49ec-8db6-812f76c375f2','544c1372-42df-47c3-94d6-017428cd2baf','544c1372-fb1d-4e96-bc1e-31fd66979667','544c1372-77ae-40a0-9095-805ae2a0d5e9')
$rows = [Collections.Generic.List[object]]::new()
$errorsFound = [Collections.Generic.List[object]]::new()
$pagesScanned = 0
$libraries = @(Get-PnPList -Includes RootFolder | Where-Object BaseTemplate -eq 119)
if ($libraries.Count -eq 0) { throw 'No Site Pages library found; inventory is incomplete.' }
foreach ($library in $libraries) {
    foreach ($item in @(Get-PnPListItem -List $library.Id -PageSize 200 -Fields FileRef,FileLeafRef,FSObjType)) {
        if ([string]$item['FileRef'] -notmatch '(?i)\.aspx$') { continue }
        $fileRef = [string]$item['FileRef']
        $pageName = $fileRef.Substring(([string]$library.RootFolder.ServerRelativeUrl).TrimEnd('/').Length + 1)
        try {
            $parts = @(Get-PnPPageComponent -Page $pageName)
            $pagesScanned++
            foreach ($part in $parts) {
                $id = ([string]$part.WebPartId).ToLowerInvariant()
                $classification = if ($healthIds -contains $id) { 'HealthBC' } elseif ($sharedIds -contains $id) { 'SharedOfficialOrAequos' } elseif ([string]$part.Title -match '(?i)aequos') { 'OtherAequos' } else { continue }
                $rows.Add([pscustomobject]@{SiteUrl=[string]$web.Url; PageName=$pageName; FileRef=$fileRef; Title=[string]$part.Title; WebPartId=$id; InstanceId=[string]$part.InstanceId; Classification=$classification})
            }
        } catch {
            $errorsFound.Add([pscustomobject]@{PageName=$pageName; Error=$_.Exception.Message})
        }
    }
}
$rows | Export-Csv (Join-Path $run 'components.csv') -NoTypeInformation
$errorsFound | Export-Csv (Join-Path $run 'errors.csv') -NoTypeInformation
$rows | Where-Object Classification -eq HealthBC | Select-Object SiteUrl,PageName -Unique | Export-Csv (Join-Path $run 'candidate-pages.csv') -NoTypeInformation
$summary = [pscustomobject]@{SiteUrl=[string]$web.Url; PagesScanned=$pagesScanned; FailedPages=$errorsFound.Count; HealthBCComponents=@($rows | Where-Object Classification -eq HealthBC).Count; SharedIdComponents=@($rows | Where-Object Classification -eq SharedOfficialOrAequos).Count; OtherAequosComponents=@($rows | Where-Object Classification -eq OtherAequos).Count; Complete=($errorsFound.Count -eq 0); OutputDirectory=$run}
$summary | ConvertTo-Json | Set-Content (Join-Path $run 'summary.json')
$summary
if ($errorsFound.Count -gt 0) { throw 'Inventory incomplete. Resolve every entry in errors.csv before package removal.' }
