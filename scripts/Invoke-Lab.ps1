#Requires -Version 5.1
#Requires -RunAsAdministrator
#Requires -Modules ActiveDirectory

<#
.SYNOPSIS
    Lab 40: Share and NTFS permissions. Breaks, resets, and verifies access to \\APP01\Finance.

.EXAMPLE
    C:\Lab\Invoke-Lab.ps1 -Action Break -Scenario 1
    C:\Lab\Invoke-Lab.ps1 -Action Verify
    C:\Lab\Invoke-Lab.ps1 -Action Reset
#>

param(
    [Parameter(Mandatory)]
    [ValidateSet('Reset', 'Break', 'Verify')]
    [string]$Action,

    [ValidateRange(1, 3)]
    [int]$Scenario
)

$ErrorActionPreference = 'Stop'
$expectedDomain = 'corp.example.test'
$computer = Get-CimInstance -ClassName Win32_ComputerSystem
if ($computer.Name -ne 'DC01' -or $computer.Domain -ne $expectedDomain -or $computer.DomainRole -ne 5) {
    throw 'Run this script on DC01, the lab domain controller.'
}
if ($Action -eq 'Break' -and -not $Scenario) {
    throw 'Choose a scenario: -Scenario 1 through 3.'
}

$domain = Get-ADDomain -Identity $expectedDomain
$domainDn = $domain.DistinguishedName
$root = "OU=Corp,$domainDn"
$servers = "OU=Servers,$root"
$users = "OU=Users,$root"
$stateFile = 'C:\Lab\state.json'
$accountsFile = 'C:\Lab\test-accounts.txt'

$financeGroup = 'Finance'
$financeUser = 'maria.g'
$otherUser = 'tom.b'
$shareName = 'Finance'

$tickets = @{
    1 = @'
TICKET 1 - Access Denied on the Finance share
From: Maria Garcia (maria.g), Finance
I can't open \\APP01\Finance. I get "Access is denied." IT says they gave the Finance group
Full Control on the share, so it should work. Please fix it today; month-end is tomorrow.
Only Finance staff may use this share.
'@
    2 = @'
TICKET 2 - Can open Finance, but not Payroll
From: Maria Garcia (maria.g), Finance
\\APP01\Finance works again, but the Payroll folder inside it says "Access is denied."
Everyone in Finance needs Payroll. Nobody else should get in.
'@
    3 = @'
TICKET 3 - Can open files on the Finance share, but can't save
From: Maria Garcia (maria.g), Finance
I can open everything on \\APP01\Finance, but when I save or create a file I get "Access is
denied." Last week this worked. IT checked the folder's Security tab and says Finance has
Modify, so it should be fine.
'@
}

function Write-Pass([string]$Message) { Write-Host "PASS  $Message" -ForegroundColor Green }
function Write-Fail([string]$Message) { Write-Host "FAIL  $Message" -ForegroundColor Red }
function Write-Hint([string]$Message) { Write-Host "      $Message" -ForegroundColor Yellow }

function Initialize-OrganizationalUnit([string]$Name, [string]$Path) {
    $dn = "OU=$Name,$Path"
    if (-not (Get-ADOrganizationalUnit -LDAPFilter "(distinguishedName=$dn)" -SearchBase $Path -SearchScope OneLevel)) {
        New-ADOrganizationalUnit -Name $Name -Path $Path -ProtectedFromAccidentalDeletion $true
    }
}

function New-LabPassword {
    $bytes = [byte[]]::new(12)
    $generator = [System.Security.Cryptography.RandomNumberGenerator]::Create()
    try { $generator.GetBytes($bytes) } finally { $generator.Dispose() }
    'Lab40!' + [Convert]::ToBase64String($bytes).Replace('/', 'x').Replace('+', 'y')
}

function Set-TestUser([string]$Sam, [string]$Name, [string]$Password) {
    $secure = ConvertTo-SecureString $Password -AsPlainText -Force
    if (-not (Get-ADUser -LDAPFilter "(sAMAccountName=$Sam)")) {
        New-ADUser -Name $Name -SamAccountName $Sam -UserPrincipalName "$Sam@$expectedDomain" -Path $users `
            -AccountPassword $secure -Enabled $true -PasswordNeverExpires $true
    } else {
        Set-ADAccountPassword -Identity $Sam -Reset -NewPassword $secure
        Enable-ADAccount -Identity $Sam
        Unlock-ADAccount -Identity $Sam
    }
}

function Invoke-OnApp01([scriptblock]$Script, [object[]]$Arguments = @()) {
    Invoke-Command -ComputerName APP01 -ScriptBlock $Script -ArgumentList $Arguments
}

function Reset-Lab {
    Initialize-OrganizationalUnit 'Corp' $domainDn
    Initialize-OrganizationalUnit 'Servers' $root
    Initialize-OrganizationalUnit 'Users' $root

    if (-not (Get-ADGroup -LDAPFilter "(sAMAccountName=$financeGroup)")) {
        New-ADGroup -Name $financeGroup -SamAccountName $financeGroup -GroupScope Global -GroupCategory Security -Path $users
    }
    $financePassword = New-LabPassword
    $otherPassword = New-LabPassword
    Set-TestUser $financeUser 'Maria Garcia' $financePassword
    Set-TestUser $otherUser 'Tom Baker' $otherPassword
    if (-not (Get-ADGroupMember $financeGroup | Where-Object SamAccountName -eq $financeUser)) {
        Add-ADGroupMember -Identity $financeGroup -Members $financeUser
    }
    Set-Content -Path $accountsFile -Value @(
        'Test accounts (lab only). Both can log on to APP01 over Remote Desktop.'
        "Finance user:     CORP\$financeUser   Password: $financePassword"
        "Non-Finance user: CORP\$otherUser     Password: $otherPassword"
    )

    $app01 = Get-ADComputer -LDAPFilter '(sAMAccountName=APP01$)'
    if (-not $app01) { throw 'APP01 has no computer account. Check the join-domain Run Command.' }
    if ($app01.DistinguishedName -ne "CN=APP01,$servers") {
        Move-ADObject -Identity $app01.DistinguishedName -TargetPath $servers
    }

    # Healthy design: the share lets any signed-in user through, and NTFS decides who gets what.
    Invoke-OnApp01 -Arguments $shareName -Script {
        param($ShareName)
        $folder = 'C:\Shares\Finance'
        $payroll = Join-Path $folder 'Payroll'
        if (Get-SmbShare -Name $ShareName -ErrorAction SilentlyContinue) {
            Remove-SmbShare -Name $ShareName -Force
        }
        if (Test-Path $folder) { Remove-Item -Path $folder -Recurse -Force }
        New-Item -ItemType Directory -Path $payroll -Force | Out-Null
        Set-Content -Path (Join-Path $folder 'Q3-budget.txt') -Value 'Q3 budget draft. Fictional lab data.'
        Set-Content -Path (Join-Path $payroll 'payroll-run.txt') -Value 'Payroll run notes. Fictional lab data.'

        icacls.exe $folder /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'BUILTIN\Administrators:(OI)(CI)F' 'CORP\Finance:(OI)(CI)M' | Out-Null
        icacls.exe $payroll /reset /T | Out-Null
        icacls.exe (Join-Path $folder 'Q3-budget.txt') /reset | Out-Null

        New-SmbShare -Name $ShareName -Path $folder -FullAccess 'NT AUTHORITY\Authenticated Users' `
            -Description 'Finance department files' | Out-Null
        Enable-NetFirewallRule -DisplayGroup 'File and Printer Sharing' -ErrorAction SilentlyContinue

        if (-not (Get-LocalGroupMember -Group 'Remote Desktop Users' | Where-Object Name -eq 'CORP\Domain Users')) {
            Add-LocalGroupMember -Group 'Remote Desktop Users' -Member 'CORP\Domain Users'
        }
    }

    Set-Content -Path $stateFile -Value (@{ Scenario = 0 } | ConvertTo-Json)
    Write-Output 'Reset complete. Finance staff can read and write \\APP01\Finance, including Payroll.'
}

function Invoke-Break([int]$Number) {
    Reset-Lab | Out-Null

    Invoke-OnApp01 -Arguments $Number, $shareName -Script {
        param($Number, $ShareName)
        $folder = 'C:\Shares\Finance'
        switch ($Number) {
            1 {
                # "Fixed" at the share level only, while NTFS no longer includes Finance.
                Revoke-SmbShareAccess -Name $ShareName -AccountName 'NT AUTHORITY\Authenticated Users' -Force | Out-Null
                Grant-SmbShareAccess -Name $ShareName -AccountName 'CORP\Finance' -AccessRight Full -Force | Out-Null
                icacls.exe $folder /remove:g 'CORP\Finance' | Out-Null
            }
            2 {
                $payroll = Join-Path $folder 'Payroll'
                icacls.exe $payroll /inheritance:r /grant:r 'SYSTEM:(OI)(CI)F' 'BUILTIN\Administrators:(OI)(CI)F' | Out-Null
            }
            3 {
                Revoke-SmbShareAccess -Name $ShareName -AccountName 'NT AUTHORITY\Authenticated Users' -Force | Out-Null
                Grant-SmbShareAccess -Name $ShareName -AccountName 'Everyone' -AccessRight Read -Force | Out-Null
            }
        }
    }

    Set-Content -Path $stateFile -Value (@{ Scenario = $Number } | ConvertTo-Json)
    Write-Output ''
    Write-Output $tickets[$Number]
    Write-Output ''
    Get-Content $accountsFile
    Write-Output ''
    Write-Output 'Reproduce it: log on to APP01 as maria.g and open \\APP01\Finance in File Explorer.'
    Write-Output 'When you think it''s fixed, run:  C:\Lab\Invoke-Lab.ps1 -Action Verify'
}

function Test-ShareAccess([string]$Sam, [string]$Root, [string]$Password) {
    $credential = [pscredential]::new("CORP\$Sam", (ConvertTo-SecureString $Password -AsPlainText -Force))
    $drive = 'LabVerify'
    $result = [ordered]@{ Connect = $false; ReadRoot = $false; WriteRoot = $false; ReadPayroll = $false; WritePayroll = $false; Error = $null }
    try {
        New-PSDrive -Name $drive -PSProvider FileSystem -Root $Root -Credential $credential -Scope Script | Out-Null
        $result.Connect = $true
        try { Get-Content "${drive}:\Q3-budget.txt" | Out-Null; $result.ReadRoot = $true } catch { }
        $probe = "verify-$([guid]::NewGuid().ToString('N')).txt"
        try { Set-Content "${drive}:\$probe" 'test'; Remove-Item "${drive}:\$probe"; $result.WriteRoot = $true } catch { }
        try { Get-Content "${drive}:\Payroll\payroll-run.txt" | Out-Null; $result.ReadPayroll = $true } catch { }
        try { Set-Content "${drive}:\Payroll\$probe" 'test'; Remove-Item "${drive}:\Payroll\$probe"; $result.WritePayroll = $true } catch { }
    } catch {
        $result.Error = $_.Exception.Message
    } finally {
        Remove-PSDrive -Name $drive -Scope Script -ErrorAction SilentlyContinue
    }
    [pscustomobject]$result
}

function Test-Lab {
    $scenario = 0
    if (Test-Path $stateFile) { $scenario = (Get-Content $stateFile -Raw | ConvertFrom-Json).Scenario }
    if ($scenario) { Write-Output "Checking scenario $scenario." }
    $failed = 0

    $financeMembers = (Get-ADGroupMember $financeGroup).SamAccountName
    if (@($financeMembers).Count -eq 1 -and $financeMembers -eq $financeUser) {
        Write-Pass 'Finance group membership is unchanged.'
    } else {
        Write-Fail 'Change permissions, not the Finance group''s membership.'
        $failed++
    }

    # Fresh passwords for the test, so the check doesn't depend on anything typed earlier.
    $financePassword = New-LabPassword
    $otherPassword = New-LabPassword
    Set-TestUser $financeUser 'Maria Garcia' $financePassword
    Set-TestUser $otherUser 'Tom Baker' $otherPassword
    Set-Content -Path $accountsFile -Value @(
        'Test accounts (lab only). Verify set new passwords.'
        "Finance user:     CORP\$financeUser   Password: $financePassword"
        "Non-Finance user: CORP\$otherUser     Password: $otherPassword"
    )

    # Different server names keep these test connections apart from your own open sessions.
    $maria = Test-ShareAccess $financeUser "\\APP01.$expectedDomain\$shareName" $financePassword
    $tom = Test-ShareAccess $otherUser "\\10.20.0.5\$shareName" $otherPassword

    if ($maria.Error -match '1219|multiple connections') {
        Write-Fail 'Windows refused a second connection to APP01 with different credentials.'
        Write-Hint 'Close your own connections to APP01 from DC01 (net use * /delete), then rerun Verify.'
        throw 'Verification stopped.'
    }

    $checks = @(
        @{ Ok = $maria.Connect -and $maria.ReadRoot; Pass = 'maria.g can open and read the Finance share.'; Fail = 'maria.g can''t read the Finance share.' }
        @{ Ok = $maria.WriteRoot; Pass = 'maria.g can save files on the Finance share.'; Fail = 'maria.g can''t save files on the Finance share.' }
        @{ Ok = $maria.ReadPayroll -and $maria.WritePayroll; Pass = 'maria.g can read and save in Payroll.'; Fail = 'maria.g can''t read and save in Payroll.' }
        @{ Ok = -not ($tom.ReadRoot -or $tom.ReadPayroll -or $tom.WriteRoot); Pass = 'tom.b (not in Finance) is denied.'; Fail = 'tom.b, who isn''t in Finance, can get into the Finance share.' }
    )
    foreach ($check in $checks) {
        if ($check.Ok) { Write-Pass $check.Pass } else { Write-Fail $check.Fail; $failed++ }
    }

    if ($failed -gt 0) {
        Write-Hint 'Check both layers on APP01: Get-SmbShareAccess Finance, and icacls C:\Shares\Finance (and Payroll).'
        Write-Hint 'The effective permission is the more restrictive of the two.'
        throw "$failed check(s) failed. Keep investigating, then rerun Verify."
    }
    Write-Pass 'All checks passed. Finance staff have the access they need, and nobody else does.'
}

switch ($Action) {
    'Reset'  { Reset-Lab }
    'Break'  { Invoke-Break $Scenario }
    'Verify' { Test-Lab }
}
