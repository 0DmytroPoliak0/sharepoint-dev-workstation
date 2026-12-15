#requires -Version 7.4
[CmdletBinding()]
param(
    [Parameter(Mandatory)][ValidateSet('Check','Install')][string]$Action,
    [Parameter(Mandatory)][ValidateSet('HealthBC','Official')][string]$App,
    [Parameter(Mandatory)][string[]]$SiteUrls,
    [Parameter(Mandatory)][string]$LogDirectory
)
$ErrorActionPreference='Stop'
$clientIds=@{
    'legacy-d430274b.example.org'='05620b62-c350-4b76-a9c2-01e9107706d3'
    'legacy-af7ad366.example.org'='9bc3ab49-b65d-410a-85ad-de819febfddc'
}
$definition = if($App -eq 'HealthBC'){
    @{Title='PnP Modern Search - HealthBC - v4';Version='4.23.3.2'}
}else{
    @{Title='PnP Modern Search - Search Web Parts - v4';Version='4.23.3.0'}
}
New-Item -ItemType Directory -Path $LogDirectory -Force|Out-Null
$log=Join-Path $LogDirectory ('app-'+$App.ToLowerInvariant()+'-'+$Action.ToLowerInvariant()+'.jsonl')
foreach($siteUrl in $SiteUrls){
    $uri=[uri]$siteUrl
    if(-not $clientIds.ContainsKey($uri.Host)){throw "Unapproved tenant: $($uri.Host)"}
    try{
        Connect-PnPOnline -Url $siteUrl -Interactive -ClientId $clientIds[$uri.Host] -ErrorAction Stop
        if(([string](Get-PnPWeb).Url).TrimEnd('/') -ne $siteUrl.TrimEnd('/')){throw 'Connected site does not match Sites.json.'}
        $matches=@(Get-PnPApp -Scope Tenant -ErrorAction Stop|Where-Object {
            $_.Title -eq $definition.Title -and [string]$_.AppCatalogVersion -eq $definition.Version -and $_.Deployed -eq $true
        })
        if($matches.Count -ne 1){throw "Expected exactly one deployed '$($definition.Title)' $($definition.Version) app in the tenant catalogue; found $($matches.Count)."}
        $catalogApp=$matches[0]
        $installed=[string]$catalogApp.InstalledVersion
        if($installed -eq $definition.Version){$status='AlreadyInstalled'}
        elseif($installed){throw "Different site version is installed: $installed"}
        elseif($Action -eq 'Check'){$status='NotInstalled'}
        else{
            if((Read-Host "Install $($definition.Title) $($definition.Version) on $siteUrl? Type INSTALL to proceed") -cne 'INSTALL'){throw 'Stopped by operator.'}
            Install-PnPApp -Identity $catalogApp.Id -Scope Tenant -Wait -ErrorAction Stop
            $verify=@(Get-PnPApp -Scope Tenant|Where-Object {$_.Id -eq $catalogApp.Id})
            if($verify.Count -ne 1 -or [string]$verify[0].InstalledVersion -ne $definition.Version){throw 'Installation could not be verified.'}
            $status='Installed'
        }
        Write-Host "[$status] $siteUrl | $($definition.Title)"
        @{Time=(Get-Date).ToString('o');SiteUrl=$siteUrl;App=$App;Version=$definition.Version;Action=$Action;Status=$status}|ConvertTo-Json -Compress|Add-Content -LiteralPath $log
    }catch{
        @{Time=(Get-Date).ToString('o');SiteUrl=$siteUrl;App=$App;Version=$definition.Version;Action=$Action;Status='FailedOrStopped';Detail=$_.Exception.Message}|ConvertTo-Json -Compress|Add-Content -LiteralPath $log
        throw
    }
}
Write-Host "Finished. Log: $log"
