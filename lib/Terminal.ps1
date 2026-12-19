# The terminal menu: usb-lights.ps1 -Terminal
$Speeds = [ordered]@{ Slow = 400; Normal = 200; Fast = 100 }
$KeyPollMs = 10
$IdentifyMs = 2000

# Waits for the given time; returns $true as soon as a key is pressed.
function Wait-KeyPress([double]$Milliseconds) {
    $timer = [Diagnostics.Stopwatch]::StartNew()
    while ($timer.ElapsedMilliseconds -lt $Milliseconds) {
        if ([Console]::KeyAvailable) { [void][Console]::ReadKey($true); return $true }
        Start-Sleep -Milliseconds $KeyPollMs
    }
    $false
}

function Read-Choice([string]$Prompt, [string[]]$Allowed) {
    do { $answer = (Read-Host $Prompt).Trim().ToUpper() } until ($Allowed -contains $answer)
    $answer
}

function Set-TerminalFrame($Lights, [string[]]$Order, [string]$Frame, [string]$Style) {
    for ($i = 0; $i -lt $Order.Count; $i++) {
        $light = $Lights[$Order[$i]]
        Assert-LightWorks $light $Order[$i]
        $active = $Frame[$i] -eq '1'
        if ($Style -eq 'Flicker') { $light.Set($active) } elseif ($active) { $light.Blip() }
    }
}

function Show-TerminalEffect($Lights, [string[]]$Order, $Effect, [int]$StepMs, [string]$Style) {
    Write-Host "`n$($Effect.Name) - press any key to stop"
    try {
        for ($step = 0; ; $step++) {
            $frame = Get-Frame $Effect $step
            Set-TerminalFrame $Lights $Order $frame $Style
            Write-Host "`r  $($frame.Replace('1', '[*] ').Replace('0', '[ ] '))" -NoNewline
            if (Wait-KeyPress ($StepMs * $Effect.Pace)) { break }
        }
    } finally {
        foreach ($light in $Lights.Values) { $light.Set($false) }
        Write-Host ''
    }
}

function Find-TerminalOrder($Lights) {
    $order = New-Object string[] $StickCount
    $free = @(1..$StickCount | ForEach-Object { [string]$_ })
    Write-Host "`nPosition 1 is the leftmost stick, $StickCount the rightmost."
    foreach ($letter in $Lights.Keys) {
        do {
            $Lights[$letter].Set($true)
            Start-Sleep -Milliseconds $IdentifyMs
            $Lights[$letter].Set($false)
            Assert-LightWorks $Lights[$letter] $letter
            $answer = Read-Choice "Which position flickered? ($($free -join ', '), R = repeat)" ($free + 'R')
        } while ($answer -eq 'R')
        $order[[int]$answer - 1] = $letter
        $free = @($free | Where-Object { $_ -ne $answer })
    }
    Save-Order $order
    $order
}

function Show-TerminalMenu($Items, [string]$Speed, [string]$Style, [string[]]$Order) {
    Write-Host "`n=== USB lights ===   speed: $Speed   style: $Style   order: $($Order -join ' ')"
    for ($i = 0; $i -lt $Items.Count; $i++) { Write-Host "  $($i + 1). $($Items[$i].Name)" }
    Write-Host "  S. Change speed`n  L. Change light style`n  T. Redo stick order`n  Q. Quit"
}

function Start-TerminalMenu($Lights, [string[]]$Order) {
    $items = @($Effects) + @(Read-Patterns)
    $numbers = @(1..$items.Count | ForEach-Object { [string]$_ })
    $speedNames = @($Speeds.Keys)
    $speed = 'Normal'
    $style = 'Flicker'
    while ($true) {
        Show-TerminalMenu $items $speed $style $Order
        $choice = Read-Choice 'Choose' ($numbers + 'S', 'L', 'T', 'Q')
        switch ($choice) {
            'Q' { return }
            'S' { $speed = $speedNames[($speedNames.IndexOf($speed) + 1) % $speedNames.Count] }
            'L' { $style = if ($style -eq 'Flicker') { 'Blip' } else { 'Flicker' } }
            'T' { $Order = Find-TerminalOrder $Lights }
            default { Show-TerminalEffect $Lights $Order $items[[int]$choice - 1] $Speeds[$speed] $style }
        }
    }
}

function Start-Terminal {
    $letters = Get-StickLetters
    $lights = Open-Lights $letters
    try {
        $order = Read-Order $letters
        if (-not $order) { $order = Find-TerminalOrder $lights }
        Start-TerminalMenu $lights $order
    } finally {
        Close-Lights $lights
    }
}
