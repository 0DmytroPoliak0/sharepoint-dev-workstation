#requires -Version 7.4
$ErrorActionPreference='Stop'
$path=Join-Path $PSScriptRoot '../PnP-Migration/Scripts/Invoke-PnPDirectCutover.ps1'
$tokens=$null;$errors=$null
$ast=[Management.Automation.Language.Parser]::ParseFile($path,[ref]$tokens,[ref]$errors)
if($errors.Count){throw $errors}
# Load only the pure planning functions and ID map; never execute online code.
$assignment=$ast.Find({param($n) $n -is [Management.Automation.Language.AssignmentStatementAst] -and $n.Left.Extent.Text -eq '$map'},$true)
Invoke-Expression $assignment.Extent.Text
$ast.FindAll({param($n) $n -is [Management.Automation.Language.FunctionDefinitionAst] -and $n.Name -in @('Plan','Same')},$true)|ForEach-Object {Invoke-Expression $_.Extent.Text}
$official=Get-Content (Join-Path $PSScriptRoot 'test-results/TopicHome-stored-canvas-20260915-131147.txt') -Raw
$transitional=$official
foreach($key in $map.Keys){$transitional=$transitional.Replace($map[$key],$key)}
$plan=Plan $transitional
if($plan.Count -ne 2 -or $plan.Canvas -cne $official){throw 'Round trip changed layout, instance IDs or configuration.'}
if((Plan $official).Count -ne 0){throw 'Already-official not detected.'}
$bad=$transitional.Replace('062beee9-418e-4f5a-9301-5a71ce17cf1a&#58;pnpSearchBoxWebPart','00000000-0000-0000-0000-000000000000&#58;pnpSearchBoxWebPart')
$rejected=$false;try{$null=Plan $bad}catch{$rejected=$true};if(-not $rejected){throw 'Missing connection accepted.'}
$malformed=Get-Content (Join-Path $PSScriptRoot 'test-results/TopicHome-stored-canvas-20260915-122322.txt') -Raw
$rejected=$false;try{$null=Plan $malformed}catch{$rejected=$true};if(-not $rejected){throw 'Malformed page accepted.'}
if(-not (Same $official ($official.Replace('&#123;','{')))){throw 'Entity normalization rejected.'}
if(Same $official ($official.Replace('PNP','changed'))){throw 'Unexpected content accepted.'}
Write-Host 'PASS: six offline checks. Real page round trip is byte-for-byte identical; IDs/connections converted; malformed data rejected. No SharePoint calls.'
