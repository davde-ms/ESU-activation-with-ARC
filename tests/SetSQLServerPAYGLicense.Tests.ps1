$scriptPath = Join-Path $PSScriptRoot '..\Scripts\sql\SetSQLServerPAYGLicense.ps1'
$subscriptionId = '00000000-0000-0000-0000-000000000001'
$tenantId = '00000000-0000-0000-0000-000000000002'
$appId = '00000000-0000-0000-0000-000000000003'
$csvHeader = 'SubscriptionId,ServerResourceGroupName,ARCServerName,CurrentLicenseType,AcceptPaygBilling,ConsentToRecurringPAYG,ConfirmPhysicalCoreLicensePayg'

function Invoke-PaygScenario {
    param(
        [ValidateSet('Paid', 'Empty', 'Missing', 'LicenseOnly', 'AlreadyPAYG', 'OtherValue', 'EsuEnabled', 'ExistingConsent', 'PhysicalCore', 'PhysicalCoreBoolean', 'PhysicalCoreOff', 'Enterprise', 'FreeOnly', 'NoInventory', 'Async', 'VerificationMismatch', 'Disconnected', 'MonitorMode', 'WrongIdentity', 'SecondHostLicenseOnly', 'DriftOtherValue', 'DriftSameValue', 'DriftSetting')]
        [string]$Scenario = 'Paid',
        [string]$AdditionalArguments = '-CurrentLicenseType Paid -AcceptPaygBilling',
        [string]$CsvContent,
        [string]$PhysicalCoreSettingJson,
        [string]$Culture,
        [switch]$ServicePrincipal
    )

    $recordPath = Join-Path $PSScriptRoot "sql-payg-record-$PID-$([guid]::NewGuid().ToString('N')).jsonl"
    $csvPath = Join-Path $PSScriptRoot "sql-payg-input-$PID-$([guid]::NewGuid().ToString('N')).csv"
    if (-not [string]::IsNullOrWhiteSpace($CsvContent)) { Set-Content -LiteralPath $csvPath -Value $CsvContent }

    $escapedScriptPath = $scriptPath.Replace("'", "''")
    $escapedRecordPath = $recordPath.Replace("'", "''")
    $escapedCsvPath = $csvPath.Replace("'", "''")
    $escapedPhysicalCoreSettingJson = ([string]$PhysicalCoreSettingJson).Replace("'", "''")
    $authenticationArguments = if ($ServicePrincipal) {
        "-tenantId '$tenantId' -appID '$appId' -clientSecret 'fictitious-client-secret'"
    } else {
        '-userToken $token'
    }
    $targetArguments = if ([string]::IsNullOrWhiteSpace($CsvContent)) {
        "-subscriptionId '$subscriptionId' -serverResourceGroupName 'server-rg' -ARCServerName 'server-01' $AdditionalArguments"
    } else {
        "-subscriptionId '$subscriptionId' -csvFilePath '$escapedCsvPath' $AdditionalArguments"
    }

    $command = @"
`$global:mockScenario = '$Scenario'
`$global:physicalCoreSettingJson = '$escapedPhysicalCoreSettingJson'
`$global:requestCounts = @{}
`$global:updatedBodies = @{}
`$global:extensionGets = @{}

function global:New-MockWebResponse {
    param([int]`$StatusCode, [object]`$Content, [hashtable]`$Headers = @{})
    `$serialized = if (`$null -eq `$Content) { '' } elseif (`$Content -is [string]) { `$Content } else { `$Content | ConvertTo-Json -Depth 100 -Compress }
    return [pscustomobject]@{ StatusCode = `$StatusCode; Content = `$serialized; Headers = `$Headers }
}

function global:New-MockSettings {
    param([string]`$MachineName)
    `$settings = [ordered]@{
        SqlManagement = [ordered]@{ IsEnabled = `$true; Nested = [ordered]@{ FutureFlag = 'preserve-me' } }
        LicenseType = 'Paid'
        ExcludedSqlInstances = @('ARCHIVE', 'LEGACY')
        enableExtendedSecurityUpdates = (`$global:mockScenario -eq 'EsuEnabled')
        esuLastUpdatedTimestamp = '2026-08-01T00:00:00.000Z'
        AzureDefender = [ordered]@{ IsEnabled = `$true; Rules = @([ordered]@{ Name = 'A'; Value = 1 }) }
    }
    switch (`$global:mockScenario) {
        'Empty' { `$settings.LicenseType = '' }
        'Missing' { `$settings.Remove('LicenseType') }
        'LicenseOnly' { `$settings.LicenseType = 'LicenseOnly' }
        'AlreadyPAYG' { `$settings.LicenseType = 'PAYG' }
        'OtherValue' { `$settings.LicenseType = 'Unexpected' }
        'ExistingConsent' { `$settings.ConsentToRecurringPAYG = [ordered]@{ Consented = `$true; ConsentTimestamp = '2025-01-01T00:00:00Z' } }
        'PhysicalCore' { `$settings.UsePhysicalCoreLicense = [ordered]@{ IsApplied = `$true; LastUpdatedTimestamp = '2026-05-01T00:00:00.000Z' } }
        'PhysicalCoreBoolean' { `$settings.UsePhysicalCoreLicense = `$true }
        'PhysicalCoreOff' { `$settings.UsePhysicalCoreLicense = [ordered]@{ IsApplied = `$false; LastUpdatedTimestamp = '2026-05-01T00:00:00.000Z' } }
    }
    if (-not [string]::IsNullOrEmpty(`$global:physicalCoreSettingJson)) { `$settings.UsePhysicalCoreLicense = `$global:physicalCoreSettingJson | ConvertFrom-Json -Depth 10 }
    if (`$global:mockScenario -eq 'SecondHostLicenseOnly' -and `$MachineName -eq 'server-02') { `$settings.LicenseType = 'LicenseOnly' }
    # Drift scenarios change the extension only on reads after preflight (before the PUT).
    if (`$global:extensionGets[`$MachineName] -ge 2 -and -not `$global:updatedBodies.ContainsKey(`$MachineName)) {
        if (`$global:mockScenario -eq 'DriftOtherValue') { `$settings.LicenseType = 'LicenseOnly' }
        if (`$global:mockScenario -eq 'DriftSameValue') { `$settings.LicenseType = 'PAYG' }
        if (`$global:mockScenario -eq 'DriftSetting') { `$settings.esuLastUpdatedTimestamp = '2026-09-01T00:00:00.000Z' }
    }
    return `$settings
}

function global:New-MockExtension {
    param([string]`$MachineName = 'server-01', [switch]`$Final)
    `$settings = New-MockSettings -MachineName `$MachineName
    if (`$Final -and `$global:updatedBodies.ContainsKey(`$MachineName)) {
        `$settings = `$global:updatedBodies[`$MachineName].properties.settings | ConvertTo-Json -Depth 100 -Compress | ConvertFrom-Json -Depth 100 -DateKind String
        if (`$global:mockScenario -eq 'VerificationMismatch') { `$settings.LicenseType = 'Paid' }
    }
    return [ordered]@{
        id = "/subscriptions/$subscriptionId/resourceGroups/server-rg/providers/Microsoft.HybridCompute/machines/`$MachineName/extensions/WindowsAgent.SqlServer"
        name = 'WindowsAgent.SqlServer'
        type = 'Microsoft.HybridCompute/machines/extensions'
        location = 'westus2'
        tags = @{ owner = 'dba-team' }
        properties = [ordered]@{
            publisher = if (`$global:mockScenario -eq 'WrongIdentity') { 'Contoso.Unsupported' } else { 'Microsoft.AzureData' }
            type = 'WindowsAgent.SqlServer'
            typeHandlerVersion = '1.1.3518.465'
            autoUpgradeMinorVersion = `$true
            enableAutomaticUpgrade = `$true
            provisioningState = 'Succeeded'
            instanceView = @{ typeHandlerVersion = '1.1.3518.465' }
            protectedSettings = @{ secret = 'must-not-copy' }
            settings = `$settings
        }
    }
}

function global:New-MockInstance {
    param([string]`$MachineName, [string]`$Name, [string]`$Version, [string]`$Edition)
    return [ordered]@{
        id = "/subscriptions/$subscriptionId/resourceGroups/server-rg/providers/Microsoft.AzureArcData/sqlServerInstances/`$MachineName-`$Name"
        name = `$Name
        properties = [ordered]@{
            containerResourceId = "/subscriptions/$subscriptionId/resourceGroups/server-rg/providers/Microsoft.HybridCompute/machines/`$MachineName"
            version = `$Version
            edition = `$Edition
            hostType = 'Virtual Machine'
            vCore = 8
        }
    }
}

function global:Start-Sleep {
    param([int]`$Seconds)
}

function global:Invoke-WebRequest {
    param(`$Uri, `$Method, `$Headers, `$Body, `$ContentType, `$ErrorAction, `$SkipHttpErrorCheck)
    [pscustomobject]@{ Uri = [string]`$Uri; Method = [string]`$Method; Body = [string]`$Body } | ConvertTo-Json -Compress -Depth 5 | Add-Content -LiteralPath '$escapedRecordPath'
    `$key = "`$Method `$Uri"
    if (-not `$global:requestCounts.ContainsKey(`$key)) { `$global:requestCounts[`$key] = 0 }
    `$global:requestCounts[`$key]++

    if ([string]`$Uri -like 'https://login.microsoftonline.com/*') { return New-MockWebResponse 200 @{ access_token = 'fictitious-access-token' } }
    if ([string]`$Uri -eq 'https://management.azure.com/operations/payg-01') {
        if (`$global:requestCounts[`$key] -eq 1) { return New-MockWebResponse 202 @{ status = 'InProgress' } @{ 'Retry-After' = '0' } }
        return New-MockWebResponse 200 @{ status = 'Succeeded' }
    }
    if ([string]`$Uri -match '/providers/Microsoft\.(HybridCompute|AzureArcData)\?api-version=2021-04-01$') {
        return New-MockWebResponse 200 @{ registrationState = 'Registered' }
    }
    if ([string]`$Uri -match '/providers/Microsoft\.AzureArcData/sqlServerInstances\?api-version=2026-01-01$') {
        if (`$global:mockScenario -eq 'NoInventory') { return New-MockWebResponse 200 @{ value = @() } }
        `$edition = switch (`$global:mockScenario) { 'Enterprise' { 'Enterprise' } 'FreeOnly' { 'Developer' } default { 'Standard' } }
        `$secondEdition = if (`$global:mockScenario -eq 'FreeOnly') { 'Express' } else { 'Standard' }
        `$instances = @()
        foreach (`$machine in @('server-01', 'server-02')) {
            `$instances += New-MockInstance -MachineName `$machine -Name 'MSSQLSERVER' -Version 'SQL Server 2016' -Edition `$edition
            `$instances += New-MockInstance -MachineName `$machine -Name 'SQL2022' -Version 'SQL Server 2022' -Edition `$secondEdition
        }
        return New-MockWebResponse 200 @{ value = `$instances }
    }
    if ([string]`$Uri -match '/machines/([^/?]+)/extensions/WindowsAgent\.SqlServer\?api-version=2026-07-15$') {
        `$machine = `$Matches[1]
        if ([string]`$Method -eq 'PUT') {
            `$global:updatedBodies[`$machine] = `$Body | ConvertFrom-Json -Depth 100 -DateKind String
            if (`$global:mockScenario -eq 'Async') { return New-MockWebResponse 202 `$null @{ 'Azure-AsyncOperation' = 'https://management.azure.com/operations/payg-01' } }
            return New-MockWebResponse 200 (New-MockExtension -MachineName `$machine)
        }
        if (-not `$global:extensionGets.ContainsKey(`$machine)) { `$global:extensionGets[`$machine] = 0 }
        `$global:extensionGets[`$machine]++
        return New-MockWebResponse 200 (New-MockExtension -MachineName `$machine -Final)
    }
    if ([string]`$Uri -match '/machines/([^/?]+)\?api-version=2026-07-15$') {
        `$machine = `$Matches[1]
        `$status = if (`$global:mockScenario -eq 'Disconnected') { 'Disconnected' } else { 'Connected' }
        `$mode = if (`$global:mockScenario -eq 'MonitorMode') { 'monitor' } else { 'full' }
        return New-MockWebResponse 200 @{
            id = "/subscriptions/$subscriptionId/resourceGroups/server-rg/providers/Microsoft.HybridCompute/machines/`$machine"
            location = 'westus2'
            properties = @{ status = `$status; osName = 'Windows Server 2016'; agentConfiguration = @{ configMode = `$mode }; detectedProperties = @{ cloudProvider = 'N/A' } }
        }
    }
    return New-MockWebResponse 404 @{ error = @{ code = 'UnexpectedMockUri'; message = [string]`$Uri } }
}

`$token = [pscustomobject]@{ ExpiresOn = (Get-Date).AddMinutes(30); Token = ConvertTo-SecureString 'fictitious-user-token' -AsPlainText -Force }
if (-not [string]::IsNullOrEmpty('$Culture')) { [System.Globalization.CultureInfo]::CurrentCulture = [System.Globalization.CultureInfo]::GetCultureInfo('$Culture') }
& '$escapedScriptPath' $targetArguments $authenticationArguments -Confirm:`$false
exit `$LASTEXITCODE
"@

    try {
        $encoded = [Convert]::ToBase64String([Text.Encoding]::Unicode.GetBytes($command))
        $startInfo = [System.Diagnostics.ProcessStartInfo]::new()
        $startInfo.FileName = Join-Path $PSHOME 'pwsh.exe'
        $startInfo.Arguments = "-NoLogo -NoProfile -NonInteractive -EncodedCommand $encoded"
        $startInfo.UseShellExecute = $false
        $startInfo.RedirectStandardOutput = $true
        $startInfo.RedirectStandardError = $true
        $process = [System.Diagnostics.Process]::Start($startInfo)
        $standardOutputTask = $process.StandardOutput.ReadToEndAsync()
        $standardErrorTask = $process.StandardError.ReadToEndAsync()
        $completed = $process.WaitForExit(20000)
        if (-not $completed) { $process.Kill($true); $process.WaitForExit() }
        $output = $standardOutputTask.GetAwaiter().GetResult() + $standardErrorTask.GetAwaiter().GetResult()
        $exitCode = if ($completed) { $process.ExitCode } else { 124 }
        if (-not $completed) { $output += "`nScenario process exceeded 20 seconds." }
        $process.Dispose()
        $calls = if (Test-Path -LiteralPath $recordPath) { @(Get-Content -LiteralPath $recordPath | ForEach-Object { $_ | ConvertFrom-Json }) } else { @() }
        return [pscustomobject]@{
            ExitCode = $exitCode
            Output = ($output -replace '\s+', ' ')
            Calls = $calls
            Puts = @($calls | Where-Object Method -eq 'PUT')
        }
    } finally {
        Remove-Item -LiteralPath $recordPath, $csvPath -ErrorAction SilentlyContinue
    }
}

function Get-PutSetting {
    param([object]$Result, [int]$Index = 0)
    return ($Result.Puts[$Index].Body | ConvertFrom-Json -Depth 100 -DateKind String).properties.settings
}

Describe 'SetSQLServerPAYGLicense command and local validation' {
    It 'imports quoted comma and semicolon batches with unchanged billing acknowledgements' {
        foreach ($delimiter in @(',', ';')) {
            $rows = @(
                [pscustomobject]@{ SubscriptionId = ''; ServerResourceGroupName = 'server-rg'; ARCServerName = 'server-01'; CurrentLicenseType = 'Paid'; AcceptPaygBilling = 'TRUE'; ConsentToRecurringPAYG = ''; ConfirmPhysicalCoreLicensePayg = ''; Note = "change, tracked; `"quoted`"`nsecond line" },
                [pscustomobject]@{ SubscriptionId = $subscriptionId; ServerResourceGroupName = 'server-rg'; ARCServerName = 'server-02'; CurrentLicenseType = 'paid'; AcceptPaygBilling = 'true'; ConsentToRecurringPAYG = 'FALSE'; ConfirmPhysicalCoreLicensePayg = 'FALSE'; Note = 'second row' }
            )
            $csv = ($rows | ConvertTo-Csv -Delimiter $delimiter -NoTypeInformation) -join "`n"
            $result = Invoke-PaygScenario -CsvContent $csv -AdditionalArguments '-DryRun'
            $result.ExitCode | Should Be 0
            @($result.Calls | Where-Object { $_.Method -eq 'GET' -and $_.Uri -match "/subscriptions/$subscriptionId/.*/machines/server-0[12]\?" }).Count | Should Be 2
            $result.Puts.Count | Should Be 0
        }
    }

    It 'requires every CSV header, including optional acknowledgements, before authentication' {
        $row = [pscustomobject]@{ SubscriptionId = $subscriptionId; ServerResourceGroupName = 'server-rg'; ARCServerName = 'server-01'; CurrentLicenseType = 'Paid'; AcceptPaygBilling = 'TRUE'; ConsentToRecurringPAYG = '' }
        $csv = ($row | ConvertTo-Csv -NoTypeInformation) -join "`n"
        $result = Invoke-PaygScenario -CsvContent $csv -AdditionalArguments ''
        $result.ExitCode | Should Be 1
        $result.Output | Should Match 'missing required column.*ConfirmPhysicalCoreLicensePayg'
        $result.Calls.Count | Should Be 0
    }

    It 'exposes single and CSV parameter sets, the reviewed values, and confirmation controls' {
        $command = Get-Command $scriptPath
        (@($command.ParameterSets | Where-Object Name -eq 'Single').Count -eq 1) | Should Be $true
        (@($command.ParameterSets | Where-Object Name -eq 'Csv').Count -eq 1) | Should Be $true
        foreach ($name in @('WhatIf', 'Confirm', 'DryRun', 'AcceptPaygBilling', 'ConsentToRecurringPAYG', 'ConfirmPhysicalCoreLicensePayg')) {
            (@($command.Parameters.Keys) -contains $name) | Should Be $true
        }
        $validValues = $command.Parameters.CurrentLicenseType.Attributes | Where-Object { $_ -is [System.Management.Automation.ValidateSetAttribute] } | ForEach-Object ValidValues
        ($validValues -join ',') | Should Be 'Empty,Paid,LicenseOnly'
        foreach ($name in @('Force', 'LicenseType')) {
            (@($command.Parameters.Keys) -contains $name) | Should Be $false
        }
    }

    It 'requires billing acceptance before authentication' {
        $result = Invoke-PaygScenario -AdditionalArguments '-CurrentLicenseType Paid'
        $result.ExitCode | Should Be 1
        $result.Output | Should Match 'AcceptPaygBilling must be TRUE'
        $result.Calls.Count | Should Be 0
    }

    It 'requires a supported reviewed CurrentLicenseType on every CSV row before authentication' {
        $csv = @"
$csvHeader
$subscriptionId,server-rg,server-01,,TRUE,FALSE,FALSE
$subscriptionId,server-rg,server-02,PAYG,TRUE,FALSE,FALSE
$subscriptionId,server-rg,server-03,Free,TRUE,FALSE,FALSE
"@
        $result = Invoke-PaygScenario -CsvContent $csv -AdditionalArguments ''
        $result.ExitCode | Should Be 1
        $result.Output | Should Match 'Row 2: CurrentLicenseType is required'
        $result.Output | Should Match 'Row 3: CurrentLicenseType PAYG needs no change'
        $result.Output | Should Match 'Row 4: CurrentLicenseType must be Empty, Paid, or LicenseOnly'
        $result.Calls.Count | Should Be 0
    }

    It 'rejects a CSV batch with any invalid row before authentication' {
        $csv = @"
$csvHeader
$subscriptionId,server-rg,server-01,Paid,TRUE,FALSE,FALSE
$subscriptionId,server-rg,server-02,LicenseOnly,FALSE,FALSE,FALSE
"@
        $result = Invoke-PaygScenario -CsvContent $csv -AdditionalArguments ''
        $result.ExitCode | Should Be 1
        $result.Output | Should Match 'Row 3'
        $result.Calls.Count | Should Be 0
    }

    It 'rejects CSV files with unsupported license or billing-like columns' {
        $csv = @"
$csvHeader,LicenseType
$subscriptionId,server-rg,server-01,Paid,TRUE,FALSE,FALSE,PAYG
"@
        $result = Invoke-PaygScenario -CsvContent $csv -AdditionalArguments ''
        $result.ExitCode | Should Be 1
        $result.Output | Should Match 'unsupported columns'
        $result.Calls.Count | Should Be 0
    }
}

Describe 'SetSQLServerPAYGLicense switches only reviewed hosts to PAYG' {
    It 'switches Paid to PAYG, preserves every other setting and tag, and shows the impact warnings' {
        $result = Invoke-PaygScenario
        $result.ExitCode | Should Be 0
        $result.Puts.Count | Should Be 1
        $settings = Get-PutSetting -Result $result
        $settings.LicenseType | Should Be 'PAYG'
        $settings.enableExtendedSecurityUpdates | Should Be $false
        $settings.esuLastUpdatedTimestamp | Should Be '2026-08-01T00:00:00.000Z'
        $settings.SqlManagement.Nested.FutureFlag | Should Be 'preserve-me'
        ($null -eq $settings.PSObject.Properties['ConsentToRecurringPAYG']) | Should Be $true
        $body = $result.Puts[0].Body | ConvertFrom-Json -Depth 100
        $body.tags.owner | Should Be 'dba-team'
        ($null -eq $body.properties.PSObject.Properties['protectedSettings']) | Should Be $true
        $result.Output | Should Match "HOST-WIDE: LicenseType 'Paid' -(>|&gt;) 'PAYG'"
        $result.Output | Should Match 'SQL2022'
        $result.Output | Should Match 'BILLING'
        $result.Output | Should Match 'SOFTWARE ASSURANCE'
        $result.Output | Should Match 'CSP'
    }

    It 'switches empty, missing, and LicenseOnly values when they match the reviewed value' {
        $empty = Invoke-PaygScenario -Scenario Empty -AdditionalArguments '-CurrentLicenseType Empty -AcceptPaygBilling'
        $empty.ExitCode | Should Be 0
        (Get-PutSetting -Result $empty).LicenseType | Should Be 'PAYG'
        $empty.Output | Should Match 'UNDEFINED LICENSE TYPE'
        $missing = Invoke-PaygScenario -Scenario Missing -AdditionalArguments '-CurrentLicenseType Empty -AcceptPaygBilling'
        $missing.ExitCode | Should Be 0
        (Get-PutSetting -Result $missing).LicenseType | Should Be 'PAYG'
        $licenseOnly = Invoke-PaygScenario -Scenario LicenseOnly -AdditionalArguments '-CurrentLicenseType LicenseOnly -AcceptPaygBilling'
        $licenseOnly.ExitCode | Should Be 0
        (Get-PutSetting -Result $licenseOnly).LicenseType | Should Be 'PAYG'
        $licenseOnly.Output | Should Match 'NEW SOFTWARE CHARGES'
    }

    It 'refuses a host whose live value differs from the reviewed value' {
        foreach ($case in @(
            @{ Scenario = 'Paid'; Reviewed = 'LicenseOnly' },
            @{ Scenario = 'Empty'; Reviewed = 'Paid' },
            @{ Scenario = 'LicenseOnly'; Reviewed = 'Empty' },
            @{ Scenario = 'OtherValue'; Reviewed = 'Paid' }
        )) {
            $result = Invoke-PaygScenario -Scenario $case.Scenario -AdditionalArguments "-CurrentLicenseType $($case.Reviewed) -AcceptPaygBilling"
            $result.ExitCode | Should Be 1
            $result.Output | Should Match 'not the reviewed CurrentLicenseType'
            $result.Puts.Count | Should Be 0
        }
    }

    It 'reports a host that already uses PAYG as compliant without a PUT or consent' {
        $result = Invoke-PaygScenario -Scenario AlreadyPAYG -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -ConsentToRecurringPAYG'
        $result.ExitCode | Should Be 0
        $result.Output | Should Match 'AlreadyCompliant'
        $result.Output | Should Match 'no consent is recorded'
        $result.Puts.Count | Should Be 0
    }

    It 'records ConsentToRecurringPAYG only when requested and never rewrites an existing consent' {
        $result = Invoke-PaygScenario -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -ConsentToRecurringPAYG'
        $result.ExitCode | Should Be 0
        $settings = Get-PutSetting -Result $result
        $settings.ConsentToRecurringPAYG.Consented | Should Be $true
        ([string]$settings.ConsentToRecurringPAYG.ConsentTimestamp) | Should Match '^20\d\d-\d\d-\d\dT\d\d:\d\d:\d\dZ$'
        $result.Output | Should Match 'RECURRING BILLING CONSENT'
        $existing = Invoke-PaygScenario -Scenario ExistingConsent -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -ConsentToRecurringPAYG'
        $existing.ExitCode | Should Be 0
        ([string](Get-PutSetting -Result $existing).ConsentToRecurringPAYG.ConsentTimestamp) | Should Be '2025-01-01T00:00:00Z'
        $existing.Output | Should Match 'already recorded'
    }

    It 'records the consent timestamp in the documented UTC format under any culture' {
        foreach ($culture in @('th-TH', 'da-DK', 'tr-TR')) {
            $result = Invoke-PaygScenario -Culture $culture -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -ConsentToRecurringPAYG'
            $result.ExitCode | Should Be 0
            ([string](Get-PutSetting -Result $result).ConsentToRecurringPAYG.ConsentTimestamp) | Should Match '^20\d\d-\d\d-\d\dT\d\d:\d\d:\d\dZ$'
        }
    }

    It 'leaves an enabled ESU subscription unchanged' {
        $result = Invoke-PaygScenario -Scenario EsuEnabled
        $result.ExitCode | Should Be 0
        (Get-PutSetting -Result $result).enableExtendedSecurityUpdates | Should Be $true
        $result.Output | Should Match 'ESU is enabled and stays enabled'
    }

    It 'blocks physical-core hosts unless the PAYG billing plan of their license is confirmed' {
        foreach ($scenario in @('PhysicalCore', 'PhysicalCoreBoolean')) {
            $blocked = Invoke-PaygScenario -Scenario $scenario
            $blocked.ExitCode | Should Be 1
            $blocked.Output | Should Match 'billing plan'
            $blocked.Puts.Count | Should Be 0
        }
        $confirmed = Invoke-PaygScenario -Scenario PhysicalCore -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -ConfirmPhysicalCoreLicensePayg'
        $confirmed.ExitCode | Should Be 0
        $settings = Get-PutSetting -Result $confirmed
        $settings.LicenseType | Should Be 'PAYG'
        $settings.UsePhysicalCoreLicense.IsApplied | Should Be $true
        $settings.UsePhysicalCoreLicense.LastUpdatedTimestamp | Should Be '2026-05-01T00:00:00.000Z'
        $confirmed.Output | Should Match 'PHYSICAL-CORE LICENSE'
    }

    It 'fails closed on an unreadable physical-core setting and ignores an unneeded confirmation' {
        foreach ($json in @('{"IsApplied":"sometimes"}', '{"IsApplied":1}', '{"IsApplied":null}', '{"IsApplied":""}', '{"IsApplied":[]}', '{"IsApplied":{}}', '{"IsApplied":[false]}', '{"LastUpdatedTimestamp":"2026-05-01T00:00:00.000Z"}')) {
            $unreadable = Invoke-PaygScenario -PhysicalCoreSettingJson $json -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -ConfirmPhysicalCoreLicensePayg'
            $unreadable.ExitCode | Should Be 1
            $unreadable.Output | Should Match 'UsePhysicalCoreLicense (is not a readable Boolean|has no readable IsApplied value)'
            $unreadable.Puts.Count | Should Be 0
        }
        $notApplied = Invoke-PaygScenario -Scenario PhysicalCoreOff -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -ConfirmPhysicalCoreLicensePayg'
        $notApplied.ExitCode | Should Be 0
        $notApplied.Output | Should Match 'confirmation is ignored'
        $notApplied.Puts.Count | Should Be 1
    }

    It 'warns about Enterprise metering, free editions, and missing SQL inventory' {
        $enterprise = Invoke-PaygScenario -Scenario Enterprise
        $enterprise.ExitCode | Should Be 0
        $enterprise.Output | Should Match 'Enterprise Core'
        $free = Invoke-PaygScenario -Scenario FreeOnly
        $free.ExitCode | Should Be 0
        $free.Output | Should Match 'free Developer, Evaluation, or Express'
        $noInventory = Invoke-PaygScenario -Scenario NoInventory
        $noInventory.ExitCode | Should Be 0
        $noInventory.Output | Should Match 'cannot be listed'
    }

    It 'previews with every warning and no PUT during a dry run or WhatIf' {
        $result = Invoke-PaygScenario -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -DryRun'
        $result.ExitCode | Should Be 0
        $result.Output | Should Match 'Previewed'
        $result.Output | Should Match 'BILLING'
        $result.Puts.Count | Should Be 0
        $whatIf = Invoke-PaygScenario -AdditionalArguments '-CurrentLicenseType Paid -AcceptPaygBilling -WhatIf'
        $whatIf.ExitCode | Should Be 0
        $whatIf.Output | Should Match 'Previewed'
        $whatIf.Puts.Count | Should Be 0
    }

    It 'starts no change when any CSV target fails preflight' {
        $csv = @"
$csvHeader
$subscriptionId,server-rg,server-01,Paid,TRUE,FALSE,FALSE
$subscriptionId,server-rg,server-02,Paid,TRUE,FALSE,FALSE
"@
        $result = Invoke-PaygScenario -Scenario SecondHostLicenseOnly -CsvContent $csv -AdditionalArguments ''
        $result.ExitCode | Should Be 1
        $result.Output | Should Match 'NotStarted'
        $result.Puts.Count | Should Be 0
    }

    It 're-reads the extension before the PUT and never writes over changes made after preflight' {
        $otherValue = Invoke-PaygScenario -Scenario DriftOtherValue
        $otherValue.ExitCode | Should Be 1
        $otherValue.Output | Should Match 'not the reviewed CurrentLicenseType'
        $otherValue.Puts.Count | Should Be 0
        $sameValue = Invoke-PaygScenario -Scenario DriftSameValue
        $sameValue.ExitCode | Should Be 0
        $sameValue.Output | Should Match 'another process after preflight'
        $sameValue.Puts.Count | Should Be 0
        $setting = Invoke-PaygScenario -Scenario DriftSetting
        $setting.ExitCode | Should Be 1
        $setting.Output | Should Match 'changed after preflight'
        $setting.Puts.Count | Should Be 0
    }

    It 'fails verification when the final LicenseType is not PAYG' {
        $result = Invoke-PaygScenario -Scenario VerificationMismatch
        $result.ExitCode | Should Be 1
        $result.Output | Should Match 'did not converge'
    }

    It 'polls trusted asynchronous operations and supports service principal authentication' {
        $result = Invoke-PaygScenario -Scenario Async -ServicePrincipal
        $result.ExitCode | Should Be 0
        @($result.Calls | Where-Object Uri -eq 'https://management.azure.com/operations/payg-01').Count | Should Be 2
        @($result.Calls | Where-Object Uri -like 'https://login.microsoftonline.com/*').Count | Should Be 1
    }

    It 'blocks disconnected machines, monitor-mode agents, and unexpected extension identities without mutation' {
        foreach ($scenario in @('Disconnected', 'MonitorMode', 'WrongIdentity')) {
            $result = Invoke-PaygScenario -Scenario $scenario
            $result.ExitCode | Should Be 1
            $result.Puts.Count | Should Be 0
        }
    }
}
