# Finding the sticks, opening their lights and remembering their order.
$StickCount = 4
$StickModel = 'USB2.0 Flash Disk'
$ConfigPath = Join-Path $ProjectRoot 'config.json'

function Get-StickLetters {
    $disks = Get-Disk | Where-Object { $_.BusType -eq 'USB' -and $_.FriendlyName -eq $StickModel }
    $letters = @($disks | Get-Partition | Where-Object DriveLetter | ForEach-Object { [string]$_.DriveLetter } | Sort-Object)
    if ($letters.Count -ne $StickCount) {
        throw "Expected $StickCount '$StickModel' sticks, found $($letters.Count)."
    }
    $letters
}

function Open-Lights([string[]]$Letters) {
    $lights = [ordered]@{}
    try {
        foreach ($letter in $Letters) {
            $lights[$letter] = New-Object StickLight "${letter}:\usb-lights-$([guid]::NewGuid()).tmp"
        }
    } catch {
        Close-Lights $lights
        throw
    }
    $lights
}

function Close-Lights($Lights) {
    foreach ($light in $Lights.Values) { $light.Dispose() }
}

function Assert-LightWorks($Light, [string]$Letter) {
    if ($Light.Error) { throw "Stick ${Letter}: stopped responding. $($Light.Error)" }
}

function Save-Order([string[]]$Order) {
    [pscustomobject]@{ Order = $Order } | ConvertTo-Json | Set-Content $ConfigPath -Encoding UTF8
}

# Returns $null when there is no setup yet or the drive letters have changed.
function Read-Order([string[]]$Letters) {
    if (-not (Test-Path $ConfigPath)) { return $null }
    $order = @((Get-Content $ConfigPath -Raw | ConvertFrom-Json).Order)
    if (Compare-Object $Letters $order) { return $null }
    $order
}
